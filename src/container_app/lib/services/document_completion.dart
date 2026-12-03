/// Decides whether a model answer is complete, and stitches the missing tail
/// back on when it is not.
///
/// Every provider call has a hard output ceiling (`max_tokens`). A professional
/// app - several screens, a design system, CRUD and a chart - is easily longer
/// than that ceiling, and the API then returns a *valid* answer that simply
/// stops mid-token. Nothing in the old pipeline looked at `stop_reason` /
/// `finish_reason`, so the truncated document was treated as the app: the
/// `<script>` ended mid-expression, every handler died with
/// `SyntaxError: Unexpected end of input`, and the user saw a black screen or a
/// half-built screen with no explanation.
///
/// This file is the pure part of the fix: it never talks to a network and has no
/// Flutter dependency, so it is unit tested directly (see
/// `test/document_completion_test.dart` and `tools/quality/`).
library;

class DocumentCompletion {
  /// How many times a cut-off answer is continued before giving up. Three is
  /// enough for ~4x the ceiling and still bounded if a model loops.
  static const int maxContinuations = 3;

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
  /// A JSON project answer is finished when its braces balance; an HTML answer
  /// when it closes `</html>`. Answers that are neither (prose, a patch) are
  /// treated as complete so this never loops on something it does not own.
  static bool isIncomplete(String answer) {
    final text = answer.trim();
    if (text.isEmpty) return false;
    if (_looksLikeHtml(text)) return !_htmlIsClosed(text);
    if (text.startsWith('{')) return !_bracesBalanced(text);
    return false;
  }

  /// Joins a cut-off [head] with the [tail] the model continued with.
  ///
  /// Handles the three things models actually do: repeat the last line, repeat
  /// a whole block, or start with a code fence. The result is what gets parsed,
  /// so an overlap must never be duplicated - a duplicated line inside a script
  /// is a syntax error.
  static String stitch(String head, String tail) {
    var rest = stripFences(tail);
    if (rest.isEmpty) return head;
    if (head.isEmpty) return rest;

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

  /// Removes a leading/trailing markdown fence and a leading "continuing..."
  /// sentence, which would otherwise be injected into the document.
  static String stripFences(String text) {
    var out = text.replaceFirst(RegExp(r'^\s*'), '');
    // ```html / ```json / ```
    final open = RegExp(r'^```[a-zA-Z0-9_-]*\s*\n');
    if (open.hasMatch(out)) out = out.replaceFirst(open, '');
    // A lone explanatory first line ending in ':' with no markup.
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

  static bool _looksLikeHtml(String text) {
    final lower = text.toLowerCase();
    return lower.startsWith('<!doctype html') ||
        lower.startsWith('<html') ||
        (lower.contains('<body') && lower.contains('<html'));
  }

  static bool _htmlIsClosed(String text) {
    final lower = text.toLowerCase().trimRight();
    if (!lower.endsWith('</html>')) return false;
    // `</html>` inside a string literal is not a closing tag; require the script
    // and style blocks to be balanced too.
    return _countOpen(lower, '<script') == _countOpen(lower, '</script') &&
        _countOpen(lower, '<style') == _countOpen(lower, '</style');
  }

  static int _countOpen(String text, String needle) {
    var count = 0;
    var from = 0;
    while (true) {
      final at = text.indexOf(needle, from);
      if (at < 0) return count;
      count++;
      from = at + needle.length;
    }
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
