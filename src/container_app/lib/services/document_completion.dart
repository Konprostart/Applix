/// Decides whether a model answer is complete, and stitches the missing tail
/// back on when it is not.
///
/// Every provider call has a hard output ceiling (`max_tokens`). A professional
/// app - several screens, a design system, CRUD and a chart - is easily longer
/// than that ceiling, and the API then returns a *valid* answer that simply
/// stops mid-token. Nothing in an older pipeline looked at `stop_reason` /
/// `finish_reason`, so the truncated document was treated as the app: the
/// `<script>` ended mid-expression, every handler died with
/// `SyntaxError: Unexpected end of input`, and the user saw a black screen or a
/// half-built screen with no explanation.
///
/// This file is the pure part of the fix: it never talks to a network and has no
/// Flutter dependency, so it is unit tested directly (see
/// `tool/dart_checks/document_completion_check.dart`).
///
/// **Classification comes first.** An answer is classified as HTML, JSON or
/// "other" *after* a wrapping markdown fence is removed. Getting this wrong is
/// not a cosmetic bug in either direction:
///
///   * A complete answer wrapped in a fence, or followed by "Let me know if you
///     want changes", used to be called truncated. The engine then asked the
///     model to "continue", wasted its whole continuation budget, appended the
///     reply ("The document is already complete.") *into* the HTML, and finally
///     refused to build a perfectly good app with "the AI output was cut off".
///   * A fenced multi-file JSON project truncated inside a CSS block used to be
///     called complete, because the JSON was only recognised when the HTML
///     fragment inside it happened to contain both `<html` and `<body`.
library;

/// What kind of artifact a model answer is.
enum answerKind { html, json, other }

class DocumentCompletion {
  /// How many times a cut-off answer is continued before giving up. Four is
  /// enough for ~5x the ceiling and still bounded if a model loops.
  static const int maxContinuations = 4;

  /// The instruction sent when an answer was cut off. It must be absolute about
  /// not repeating and not wrapping in fences: the tail is concatenated
  /// verbatim, so any prose becomes part of the document.
  static const String continuationInstruction =
      'Your previous message was cut off by the output token limit. '
      'Continue EXACTLY where it stopped. Output only the remaining characters, '
      'starting with the very next character - no repetition of what you already '
      'wrote, no summary, no apology, no markdown code fence, no opening prose. '
      'If you are in the middle of a tag, a string or a statement, keep writing '
      'it until the document is finished.';

  /// True when [answer] is recognisably unfinished.
  ///
  /// Answers that are neither HTML nor JSON (prose, a patch, a refusal) are
  /// treated as complete so this never loops on something it does not own.
  static bool isIncomplete(String answer) {
    final text = stripWrappingFence(answer.trim());
    if (text.isEmpty) return false;
    switch (classify(text)) {
      case answerKind.html:
        return !_htmlIsClosed(text);
      case answerKind.json:
        return !_bracesBalanced(text);
      case answerKind.other:
        return false;
    }
  }

  /// Classifies an answer that has already had a wrapping fence removed.
  ///
  /// The previous version guessed HTML from *substring presence* anywhere in the
  /// text, so a JSON project whose `index.html` contained `<body` and `<html`
  /// was classified as HTML - by accident. A project cut off inside `src/app.js`
  /// therefore looked complete. Structure decides now: JSON is the shape that
  /// starts with `{`; HTML is the shape that starts with a tag.
  static answerKind classify(String text) {
    final t = text.trimLeft();
    if (t.isEmpty) return answerKind.other;
    final lower = t.toLowerCase();
    if (lower.startsWith('{')) return answerKind.json;
    if (lower.startsWith('<!doctype')) return answerKind.html;
    if (lower.startsWith('<html')) return answerKind.html;
    if (lower.startsWith('<!--')) return answerKind.html;
    if (lower.startsWith('<') && lower.contains('<html'))
      return answerKind.html;
    return answerKind.other;
  }

  /// Removes a markdown fence that wraps the **whole** answer.
  ///
  /// Models very often answer with ```` ```html ... ``` ```` even when told not
  /// to. That is a formatting quirk, not truncation, and it must not trigger a
  /// continuation. Only a fence at the very start and very end is removed; a
  /// fence that appears mid-document is left alone.
  static String stripWrappingFence(String text) {
    var out = text.trim();
    if (out.isEmpty) return out;
    final open = RegExp(r'^```[a-zA-Z0-9_+-]*[ \t]*\r?\n');
    if (!open.hasMatch(out)) return out;
    out = out.replaceFirst(open, '');
    final close = RegExp(r'\r?\n?```\s*$');
    if (close.hasMatch(out)) {
      out = out.replaceFirst(close, '');
    }
    return out.trim();
  }

  /// The document body of [answer] without surrounding fences or trailing
  /// chatter, ready to be parsed or built.
  static String unwrap(String answer) {
    var out = stripWrappingFence(answer);
    if (classify(out) == answerKind.html) out = _htmlThroughClose(out);
    return out.trim();
  }

  /// Joins a cut-off [head] with the [tail] the model continued with.
  ///
  /// Handles the three things models actually do: repeat the last line, repeat
  /// a whole block, or start with a code fence. The result is what gets parsed,
  /// so an overlap must never be duplicated - a duplicated line inside a script
  /// is a syntax error.
  ///
  /// A [tail] that is prose and does not continue the document (a refusal, a
  /// summary, "the document is already complete") is **rejected** and [head] is
  /// returned unchanged. Appending it would corrupt a working document, which is
  /// exactly what happened before: the reply was concatenated into the HTML.
  static String stitch(String head, String tail) {
    var rest = stripFences(tail);
    if (rest.isEmpty) return head;
    if (head.isEmpty) return rest;
    if (!continuesDocument(head, rest)) return head;

    // Largest overlap between the end of head and the start of tail wins.
    final max = head.length < rest.length ? head.length : rest.length;
    for (var size = max; size >= 12; size--) {
      if (head.endsWith(rest.substring(0, size))) {
        final rest2 = rest.substring(size);
        return head + rest2;
      }
    }

    // A cut between two lines leaves head without a trailing newline; models
    // usually start the continuation on a fresh line. Don't glue them together.
    if (!head.endsWith('\n') && !rest.startsWith('\n')) {
      if (_headEndsMidLine(head) || rest.trimLeft().startsWith('<')) {
        rest = '\n$rest';
      }
    }
    return head + rest;
  }

  /// True when [tail] plausibly continues [head] rather than answering it.
  ///
  /// The check is deliberately narrow, because a false rejection breaks a real
  /// continuation while a false acceptance corrupts the document. The only
  /// shape rejected is a **refusal or commentary** ("The document is already
  /// complete.", "Sorry, I can't continue."), which must never be spliced into
  /// HTML. A tail that is markup, code, text content or a bare fragment is
  /// accepted.
  ///
  /// Whether a continuation should be requested *at all* is the caller's
  /// decision ([isIncomplete]); this function only decides whether the reply can
  /// be joined.
  static bool continuesDocument(String head, String tail) {
    final rest = tail.trim();
    if (rest.isEmpty) return false;
    return !isRefusal(rest);
  }

  /// Model replies that comment on the task instead of continuing it.
  ///
  /// Kept as a small explicit list rather than a general "looks like prose"
  /// heuristic: real continuations include plain text nodes, CSS declarations
  /// and JS statements, and rejecting those silently truncates a good app.
  static bool isRefusal(String text) {
    final firstLine = text.split('\n').first.trim();
    if (firstLine.isEmpty) return false;
    return _refusalPattern.hasMatch(firstLine.toLowerCase());
  }

  static final RegExp _refusalPattern = RegExp(
    r"^(the (document|file|app|code|html) (is|was) "
    r"(already |now )?(complete|finished|done)"
    r"|i (have|already) (completed|finished)"
    r"|no (further|more) (changes|output|content|text) "
    r"(are |is )?(needed|required|necessary)"
    r"|(here is|here are|here's) the (complete|full|rest|remaining)"
    r"|(continuing|resuming|picking up)( from| where| at)?\s*[:\-]"
    r"|(sure|certainly|of course|okay|ok)\s*[,!.]"
    r"|sorry\b"
    r"|i (can't|cannot|am unable|am not able|apolog)"
    r"|unfortunately\b"
    r"|nothing (more|else) to (add|continue|output))",
    caseSensitive: false,
  );

  /// Removes a leading/trailing markdown fence and a leading "continuing..."
  /// sentence, which would otherwise be injected into the document.
  static String stripFences(String text) {
    var out = text.replaceFirst(RegExp(r'^\s*'), '');
    // ```html / ```json / ```
    final open = RegExp(r'^```[a-zA-Z0-9_-]*\s*\n');
    if (open.hasMatch(out)) out = out.replaceFirst(open, '');
    // A lone explanatory first line with no markup.
    final firstBreak = out.indexOf('\n');
    if (firstBreak > 0 && firstBreak < 120) {
      final firstLine = out.substring(0, firstBreak).trim();
      final looksLikeProse = RegExp(r'(continu|here (is|are)|remaining|resum)',
              caseSensitive: false)
          .hasMatch(firstLine);
      final looksLikeCode = RegExp(r'[<{>;=]').hasMatch(firstLine);
      if (looksLikeProse && !looksLikeCode) {
        out = out.substring(firstBreak + 1);
      }
    }
    // A closing fence at the very end.
    out = out.replaceFirst(RegExp(r'\n?```\s*$'), '');
    return out;
  }

  /// A document is closed when it reaches `</html>`, ignoring anything a model
  /// appended after it (prose, a note, an HTML comment).
  ///
  /// Inside the document, every `<script>` must have its `</script>` and every
  /// `<style>` its `</style>`. The scan is **tag-driven**: it jumps from an
  /// opening tag straight to the next closing tag, so a `<script` or `</style>`
  /// that appears inside a JavaScript string literal cannot unbalance the count.
  static bool _htmlIsClosed(String text) {
    final lower = text.toLowerCase();
    if (!lower.contains('</html>')) return false;
    if (!_tagsBalanced(lower, 'script')) return false;
    if (!_tagsBalanced(lower, 'style')) return false;
    return true;
  }

  /// Every `<tag>` inside [text] must be followed by a matching `</tag>`.
  ///
  /// Comments are skipped as units, so a commented-out `<script>` does not
  /// demand a closing tag.
  static bool _tagsBalanced(String text, String tag) {
    final open = RegExp('<$tag\\b');
    final close = RegExp('</$tag\\s*>');
    var from = 0;
    var depth = 0;
    while (from < text.length) {
      final o = open.firstMatch(text.substring(from));
      final c = close.firstMatch(text.substring(from));
      if (o == null) break;
      // A comment that starts before the next opening tag may swallow it.
      final comment = text.indexOf('<!--', from);
      if (comment >= 0 && comment < from + o.start) {
        final endComment = text.indexOf('-->', comment);
        if (endComment < 0) return true; // unterminated comment: not our call
        from = endComment + 3;
        continue;
      }
      if (c != null && c.start < o.start) {
        // A closing tag with nothing open means the document is malformed; the
        // runtime reports it, and continuing here would only misfire.
        from = from + c.end;
        continue;
      }
      depth++;
      final openEnd = text.indexOf('>', from + o.start);
      if (openEnd < 0) return false;
      from = openEnd + 1;
      // Jump straight to the matching close so string literals inside the body
      // that contain `<tag` are never counted.
      final nextClose = close.firstMatch(text.substring(from));
      if (nextClose == null) return false;
      depth--;
      from = from + nextClose.end;
    }
    return depth == 0;
  }

  /// Returns [text] up to and including the last `</html>`, dropping trailing
  /// prose or commentary the model added afterwards.
  static String _htmlThroughClose(String text) {
    final lower = text.toLowerCase();
    final at = lower.lastIndexOf('</html>');
    if (at < 0) return text;
    return text.substring(0, at + '</html>'.length);
  }

  /// Counts `{` / `}` outside of string literals, so a `}` inside a CSS or JS
  /// string does not make a truncated JSON block look balanced.
  static bool _bracesBalanced(String text) {
    var depth = 0;
    var inString = false;
    var quote = '';
    var escaped = false;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == '\\') {
          escaped = true;
        } else if (ch == quote) {
          inString = false;
        }
        continue;
      }
      if (ch == '"' || ch == "'") {
        inString = true;
        quote = ch;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) return true;
      }
    }
    return false;
  }

  /// True when the head stops in the middle of a line of code, which means the
  /// continuation must not be glued to the previous token.
  static bool _headEndsMidLine(String head) {
    final lastNewline = head.lastIndexOf('\n');
    if (lastNewline < 0) return false;
    final line = head.substring(lastNewline + 1).trimRight();
    if (line.isEmpty) return false;
    // A line that ends a statement is a safe join point.
    return !(line.endsWith(';') ||
        line.endsWith('{') ||
        line.endsWith('}') ||
        line.endsWith('>') ||
        line.endsWith(','));
  }
}
