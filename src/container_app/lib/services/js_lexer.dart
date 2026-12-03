/// A small JavaScript lexer: tells code apart from comments, string literals,
/// template literals and regular expression literals.
///
/// Why this exists. `ScriptSanitizer` decides whether a generated script is a
/// classic script or an ES module. That decision used to be made with regexes
/// over the raw text:
///
/// ```dart
/// static final RegExp _identImportFrom =
///     RegExp(r'''(^|[;{}()\s])import\s+[^;\n]*\bfrom\s*["']''', multiLine: true);
/// ```
///
/// A regex cannot see the difference between a statement and a sentence. A
/// perfectly ordinary comment -
/// `// restore: import records from "backup.json"` - matched, the script was
/// rewritten as `<script type="module">`, module scope hid every top-level
/// function from the document, and every `onclick="save()"` in the app died
/// with `ReferenceError: save is not defined`. The page still painted, so it
/// looked like a static screenshot with a broken console.
///
/// The scanner below walks the source once and returns tokens. Comments are not
/// tokens at all; string, template and regex literals are single tokens whose
/// contents are never inspected. Anything that asks "does this code contain an
/// `import` *statement*" must therefore ask the token stream, not the text.
///
/// It is intentionally not a full parser. It implements exactly the lexical
/// rules needed to classify top-level keywords, which is a much smaller and
/// much more testable promise than "parse JavaScript".
library;

enum JsTokenType { identifier, string, template, regex, number, punctuator }

class JsToken {
  final JsTokenType type;

  /// The exact source text of the token.
  final String text;
  final int start;
  final int end;

  const JsToken(this.type, this.text, this.start, this.end);

  bool get isPunctuator => type == JsTokenType.punctuator;

  bool isOperator(String value) =>
      type == JsTokenType.punctuator && text == value;

  @override
  String toString() => '${type.name}($text)@$start';
}

class JsLexer {
  JsLexer._();

  /// Keywords after which a `/` starts a regular expression, not a division.
  ///
  /// `return /re/` is a regex; `total / count` is a division. The previous
  /// token decides which, and getting it wrong would make the scanner swallow
  /// code or report a literal as code.
  static const Set<String> _expressionKeywords = {
    'return',
    'typeof',
    'instanceof',
    'in',
    'of',
    'new',
    'delete',
    'void',
    'case',
    'do',
    'else',
    'yield',
    'await',
    'throw',
  };

  /// Multi-character operators, longest first so `>>>` wins over `>>`.
  static const List<String> _operators = [
    '>>>=',
    '===',
    '!==',
    '**=',
    '<<=',
    '>>=',
    '&&=',
    '||=',
    '??=',
    '...',
    '>>>',
    '=>',
    '==',
    '!=',
    '<=',
    '>=',
    '&&',
    '||',
    '??',
    '?.',
    '++',
    '--',
    '+=',
    '-=',
    '*=',
    '/=',
    '%=',
    '&=',
    '|=',
    '^=',
    '<<',
    '>>',
    '**',
  ];

  /// Tokenizes [code]. Comments and whitespace are dropped.
  static List<JsToken> tokenize(String code) {
    final tokens = <JsToken>[];
    final n = code.length;
    var i = 0;

    while (i < n) {
      final c = code.codeUnitAt(i);

      // whitespace
      if (c == 0x20 ||
          c == 0x09 ||
          c == 0x0A ||
          c == 0x0D ||
          c == 0x0B ||
          c == 0x0C ||
          c == 0xA0) {
        i++;
        continue;
      }

      // comments and the regex/division ambiguity
      if (c == 0x2F /* / */) {
        if (i + 1 < n && code.codeUnitAt(i + 1) == 0x2F) {
          final end = code.indexOf('\n', i);
          i = end == -1 ? n : end + 1;
          continue;
        }
        if (i + 1 < n && code.codeUnitAt(i + 1) == 0x2A) {
          final end = code.indexOf('*/', i + 2);
          i = end == -1 ? n : end + 2;
          continue;
        }
        if (_regexAllowed(tokens)) {
          final end = _regexEnd(code, i);
          if (end > i + 1) {
            tokens.add(
                JsToken(JsTokenType.regex, code.substring(i, end), i, end));
            i = end;
            continue;
          }
        }
        tokens.add(JsToken(JsTokenType.punctuator, '/', i, i + 1));
        i++;
        continue;
      }

      // string literal
      if (c == 0x22 /* " */ || c == 0x27 /* ' */) {
        final end = _stringEnd(code, i);
        tokens.add(JsToken(JsTokenType.string, code.substring(i, end), i, end));
        i = end;
        continue;
      }

      // template literal (including `${ ... }` expressions)
      if (c == 0x60 /* ` */) {
        final end = templateEnd(code, i);
        tokens
            .add(JsToken(JsTokenType.template, code.substring(i, end), i, end));
        i = end;
        continue;
      }

      // number
      if (_isDigit(c) ||
          (c == 0x2E && i + 1 < n && _isDigit(code.codeUnitAt(i + 1)))) {
        final end = _numberEnd(code, i);
        tokens.add(JsToken(JsTokenType.number, code.substring(i, end), i, end));
        i = end;
        continue;
      }

      // identifier / keyword
      if (_isIdentStart(c)) {
        var j = i + 1;
        while (j < n && _isIdentPart(code.codeUnitAt(j))) {
          j++;
        }
        tokens.add(JsToken(JsTokenType.identifier, code.substring(i, j), i, j));
        i = j;
        continue;
      }

      // punctuator
      var matched = '';
      for (final op in _operators) {
        if (code.startsWith(op, i)) {
          matched = op;
          break;
        }
      }
      final length = matched.isEmpty ? 1 : matched.length;
      final text = matched.isEmpty ? String.fromCharCode(c) : matched;
      tokens.add(JsToken(JsTokenType.punctuator, text, i, i + length));
      i += length;
    }
    return tokens;
  }

  /// The `import` keyword used as an **ES module import statement**.
  ///
  /// Excluded on purpose:
  ///   * `import` inside a comment or a string - it is not a token at all;
  ///   * `obj.import` and `obj?.import` - a property name;
  ///   * `{ import: 1 }` - an object key;
  ///   * `import('x')` and `import.meta` - both are legal in a classic script,
  ///     so converting the tag to a module for them would break the app for no
  ///     reason.
  static bool isStaticImportStatement(List<JsToken> tokens, int index) {
    final token = tokens[index];
    if (token.type != JsTokenType.identifier || token.text != 'import') {
      return false;
    }
    if (index > 0) {
      final prev = tokens[index - 1];
      if (prev.isOperator('.')) return false;
    }
    if (index + 1 >= tokens.length) return false;
    final next = tokens[index + 1];
    if (next.isOperator('(') || next.isOperator('.')) return false;
    if (next.isOperator(':')) return false;
    return next.type == JsTokenType.string ||
        next.type == JsTokenType.identifier ||
        next.isOperator('{') ||
        next.isOperator('*');
  }

  /// The `export` keyword of an ES module export declaration.
  static bool isExportKeyword(List<JsToken> tokens, int index) {
    final token = tokens[index];
    if (token.type != JsTokenType.identifier || token.text != 'export') {
      return false;
    }
    if (index > 0) {
      final prev = tokens[index - 1];
      if (prev.isOperator('.') || prev.isOperator('?.')) return false;
    }
    if (index + 1 >= tokens.length) return false;
    final next = tokens[index + 1];
    if (next.isOperator(':') || next.isOperator('=') || next.isOperator('(')) {
      return false; // object key or a function call such as export()
    }
    return true;
  }

  static bool _regexAllowed(List<JsToken> tokens) {
    if (tokens.isEmpty) return true;
    final prev = tokens.last;
    switch (prev.type) {
      case JsTokenType.number:
      case JsTokenType.string:
      case JsTokenType.template:
      case JsTokenType.regex:
        return false;
      case JsTokenType.identifier:
        return _expressionKeywords.contains(prev.text);
      case JsTokenType.punctuator:
        // After `)` or `]` an operand just ended: `(a)/b` is a division.
        if (prev.text == ')' || prev.text == ']') return false;
        return true;
    }
  }

  /// Index just past a regex literal, or [i] when this is not a valid regex.
  static int _regexEnd(String code, int i) {
    final n = code.length;
    var j = i + 1;
    var inClass = false;
    var bodyLength = 0;
    while (j < n) {
      final c = code.codeUnitAt(j);
      if (c == 0x5C /* \ */) {
        j += 2;
        bodyLength++;
        continue;
      }
      if (c == 0x0A) return i; // unterminated: it was a division after all
      if (c == 0x5B /* [ */) {
        inClass = true;
        j++;
        continue;
      }
      if (c == 0x5D /* ] */) {
        inClass = false;
        j++;
        continue;
      }
      if (c == 0x2F /* / */ && !inClass) {
        if (bodyLength == 0) return i;
        j++;
        // flags
        while (j < n && _isIdentPart(code.codeUnitAt(j))) {
          j++;
        }
        return j;
      }
      bodyLength++;
      j++;
    }
    return i;
  }

  /// Index just past the string literal that starts at [i].
  static int _stringEnd(String code, int i) {
    final quote = code.codeUnitAt(i);
    final n = code.length;
    var j = i + 1;
    while (j < n) {
      final c = code.codeUnitAt(j);
      if (c == 0x5C /* \ */) {
        j += 2;
        continue;
      }
      if (c == quote) return j + 1;
      if (c == 0x0A) return j; // unterminated: stop at the line break
      j++;
    }
    return n;
  }

  /// Index just past the template literal that starts at [i].
  static int templateEnd(String code, int i) {
    final n = code.length;
    var j = i + 1;
    while (j < n) {
      final c = code.codeUnitAt(j);
      if (c == 0x5C /* \ */) {
        j += 2;
        continue;
      }
      if (c == 0x60 /* ` */) return j + 1;
      if (c == 0x24 /* $ */ && j + 1 < n && code.codeUnitAt(j + 1) == 0x7B) {
        j = _expressionEnd(code, j + 2);
        continue;
      }
      j++;
    }
    return n;
  }

  /// Scans a `${ ... }` expression starting just after `${`.
  static int _expressionEnd(String code, int start) {
    final n = code.length;
    var depth = 1;
    var j = start;
    var lastSignificant = 0;
    while (j < n) {
      final c = code.codeUnitAt(j);
      if (c == 0x2F /* / */ && j + 1 < n) {
        final d = code.codeUnitAt(j + 1);
        if (d == 0x2F) {
          final end = code.indexOf('\n', j);
          j = end == -1 ? n : end + 1;
          continue;
        }
        if (d == 0x2A) {
          final end = code.indexOf('*/', j + 2);
          j = end == -1 ? n : end + 2;
          continue;
        }
        if (_regexAllowedInExpression(lastSignificant)) {
          final end = _regexEnd(code, j);
          if (end > j + 1) {
            j = end;
            lastSignificant = 0x72;
            continue;
          }
        }
      }
      if (c == 0x22 || c == 0x27) {
        j = _stringEnd(code, j);
        lastSignificant = 0x73;
        continue;
      }
      if (c == 0x60) {
        j = templateEnd(code, j);
        lastSignificant = 0x74;
        continue;
      }
      if (c == 0x7B /* { */) depth++;
      if (c == 0x7D /* } */) {
        depth--;
        if (depth == 0) return j + 1;
      }
      if (c > 0x20) lastSignificant = c;
      j++;
    }
    return n;
  }

  static bool _regexAllowedInExpression(int last) {
    const allowed = {
      0x28,
      0x2C,
      0x3D,
      0x3A,
      0x5B,
      0x21,
      0x26,
      0x7C,
      0x3F,
      0x7B,
      0x7D,
      0x3B,
      0x2B,
      0x2D,
      0x2A,
      0x25,
      0x7E,
      0x5E,
      0x3C,
      0x3E,
    };
    return last == 0 || allowed.contains(last);
  }

  static int _numberEnd(String code, int i) {
    final n = code.length;
    var j = i;
    var seenExponent = false;
    while (j < n) {
      final c = code.codeUnitAt(j);
      if (_isIdentPart(c) || c == 0x2E || c == 0x5F) {
        if (c == 0x65 || c == 0x45) seenExponent = true; // e / E
        j++;
        continue;
      }
      if ((c == 0x2B || c == 0x2D) && seenExponent) {
        j++;
        seenExponent = false;
        continue;
      }
      break;
    }
    return j;
  }

  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

  static bool _isIdentStart(int c) =>
      (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      c == 0x24 ||
      c == 0x5F ||
      c > 0x7F;

  static bool _isIdentPart(int c) => _isIdentStart(c) || _isDigit(c);
}
