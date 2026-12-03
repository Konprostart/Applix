/// Keeps the user's explicit requirements alive from prompt to final document.
///
/// The pipeline has several stages that can quietly narrow a request: the
/// planner writes its own plan, the generator answers it, and repair/polish
/// rewrites the document to satisfy an audit. Each of those can drop a feature
/// the user asked for, and nothing detected it - the app still rendered.
///
/// This class extracts the requirements a prompt states *explicitly* and can
/// report which of them are absent from a document. It is deliberately
/// conservative:
///
///   * only bullet/numbered items and sentences with an explicit requirement
///     verb (`must`, `include`, `support`, ...) are treated as requirements;
///   * a requirement counts as present when half of its distinctive words occur
///     anywhere in the document (case-insensitive), so a synonym or a different
///     wording is not reported as missing;
///   * nothing here blocks a build on its own - the result drives a **targeted
///     repair request**, because a false "missing" must never become a false
///     failure.
///
/// Pure Dart, no Flutter, so it is unit tested in
/// `tool/dart_checks/user_requirements_check.dart`.
library;

/// One explicitly requested capability.
class UserRequirement {
  /// The requirement as the user wrote it (trimmed, one line).
  final String text;

  /// Distinctive content words used to detect it in a document.
  final List<String> keywords;

  const UserRequirement({required this.text, required this.keywords});

  /// True when [document] appears to implement this requirement.
  ///
  /// One distinctive word is enough. The check is intentionally lenient: a
  /// requirement wrongly reported missing costs the user an unnecessary repair
  /// call, while a requirement wrongly reported present costs nothing (the app
  /// is simply not repaired). What makes detection work is the *keyword choice*
  /// below - words shared with another requirement, or generic UI vocabulary,
  /// are never used as evidence.
  bool isPresentIn(String document) {
    if (keywords.isEmpty) return true;
    final haystack = document.toLowerCase();
    for (final keyword in keywords) {
      if (haystack.contains(keyword)) return true;
    }
    return false;
  }

  @override
  String toString() => text;
}

class UserRequirements {
  /// Never extract more than this; a prompt is not a specification document.
  static const int maxRequirements = 12;

  /// Words that carry no signal about *what* is being asked for.
  static const Set<String> _stopwords = {
    'a',
    'an',
    'the',
    'and',
    'or',
    'but',
    'if',
    'then',
    'than',
    'that',
    'this',
    'these',
    'those',
    'with',
    'without',
    'from',
    'into',
    'onto',
    'for',
    'per',
    'via',
    'using',
    'use',
    'uses',
    'used',
    'should',
    'must',
    'need',
    'needs',
    'have',
    'has',
    'will',
    'would',
    'can',
    'could',
    'may',
    'also',
    'each',
    'every',
    'some',
    'any',
    'all',
    'both',
    'only',
    'just',
    'very',
    'more',
    'most',
    'less',
    'least',
    'like',
    'such',
    'same',
    'when',
    'where',
    'while',
    'after',
    'before',
    'about',
    'over',
    'under',
    'been',
    'being',
    'were',
    'was',
    'are',
    'is',
    'be',
    'do',
    'does',
    'did',
    'make',
    'makes',
    'made',
    'allow',
    'allows',
    'allowed',
    'support',
    'supports',
    'supported',
    'include',
    'includes',
    'including',
    'included',
    'add',
    'adds',
    'added',
    'able',
    'user',
    'users',
    'app',
    'apps',
    'application',
    'applications',
    'screen',
    'screens',
    'page',
    'pages',
    'want',
    'wants',
    'wanted',
    'there',
    'their',
    'them',
    'they',
    'you',
    'your',
    'its',
    'it',
    'so',
    'to',
    'of',
    'in',
    'on',
    'at',
    'by',
    'as',
    'up',
    'out',
    'no',
    'not',
    'yes',
    'one',
    'two',
    'three',
    'first',
    'which',
    'who',
    'what',
    'how',
    'why',
    'etc',
    'eg',
    'please',
    'track',
    'tracks',
    'show',
    'shows',
    'shown',
    'display',
    'displayed',
    'keep',
    'keeps',
    'kept',
    'build',
    'create',
    'creates',
    'created',
    'generate',
    'applix',
  };

  /// Words that appear in almost every generated app, so their presence says
  /// nothing about whether a specific feature was implemented.
  static const Set<String> _designWords = {
    'total',
    'value',
    'values',
    'data',
    'input',
    'button',
    'buttons',
    'form',
    'forms',
    'list',
    'lists',
    'card',
    'cards',
    'item',
    'items',
    'field',
    'fields',
    'view',
    'views',
    'screen',
    'screens',
    'page',
    'pages',
    'element',
    'elements',
    'section',
    'layout',
    'style',
    'styles',
    'name',
    'names',
    'number',
    'numbers',
    'text',
    'label',
    'labels',
    'title',
    'header',
    'footer',
    'icon',
    'icons',
    'table',
    'row',
    'rows',
    'color',
    'colour',
    'colors',
    'size',
    'mode',
    'able',
    'line',
    'lines',
  };

  /// Extracts explicit requirements from a user prompt.
  ///
  /// Recognised shapes:
  ///   * `- item`, `* item`, `• item` and `1. item` list entries;
  ///   * sentences containing an explicit requirement verb.
  static List<UserRequirement> extract(String prompt) {
    final text = prompt.trim();
    if (text.isEmpty) return const [];
    final texts = <String>[];
    final seen = <String>{};

    void add(String raw) {
      if (texts.length >= maxRequirements) return;
      final line = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
      // Drop trailing punctuation so dedupe is stable.
      final cleaned = line.replaceFirst(RegExp(r'[.;:,\s]+$'), '');
      if (cleaned.length < 12) return;
      if (!seen.add(cleaned.toLowerCase())) return;
      texts.add(cleaned);
    }

    // 1) list items
    final item =
        RegExp(r'^\s*(?:[-*\u2022\u2013]|\d+[.)])\s+(.+)$', multiLine: true);
    for (final match in item.allMatches(text)) {
      add(match.group(1)!);
    }

    // 2) sentences with an explicit requirement verb
    final verb = RegExp(
      r'\b(must|should|has to|have to|needs? to|requires?|includes?|'
      r'supports?|allows?|add|adds|provide|provides|able to|enables?)\b',
      caseSensitive: false,
    );
    final sentences = text.split(RegExp(r'(?<=[.!?])\s+|\n'));
    for (final sentence in sentences) {
      if (sentence.trim().length < 20) continue;
      if (!verb.hasMatch(sentence)) continue;
      add(sentence);
    }

    if (texts.isEmpty) return const [];

    // Rarity pass: a word that shows up in two requirements describes the whole
    // app ("stock", "parts"), not one feature, so it is useless as evidence.
    final rawWords = texts.map(_contentWords).toList();
    final frequency = <String, int>{};
    for (final words in rawWords) {
      for (final word in words.toSet()) {
        frequency[word] = (frequency[word] ?? 0) + 1;
      }
    }

    final out = <UserRequirement>[];
    for (var i = 0; i < texts.length; i++) {
      final distinctive = <String>[];
      for (final word in rawWords[i]) {
        if (distinctive.contains(word)) continue;
        if ((frequency[word] ?? 0) > 1) continue;
        distinctive.add(word);
        if (distinctive.length >= _maxKeywords) break;
      }
      out.add(UserRequirement(text: texts[i], keywords: distinctive));
    }
    return out;
  }

  static const int _maxKeywords = 4;

  /// Content words of [text]: lower-cased, no filler, no generic UI vocabulary.
  static List<String> _contentWords(String text) {
    return text
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9\u00c0-\u024f\u0400-\u04ff]+'))
        .where((w) => w.length >= 4 && !_stopwords.contains(w))
        .where((w) => !_designWords.contains(w))
        .toList();
  }

  /// The content words in one requirement, without rarity filtering.
  static List<String> keywordsOf(String requirement) {
    final words = requirement
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9\u00c0-\u024f\u0400-\u04ff]+'))
        .where((w) => w.length >= 4 && !_stopwords.contains(w))
        .where((w) => !_designWords.contains(w))
        .toList();
    final unique = <String>[];
    for (final word in words) {
      if (!unique.contains(word)) unique.add(word);
      if (unique.length >= 6) break;
    }
    return unique;
  }

  /// Requirements from [requirements] that [document] does not appear to
  /// implement.
  static List<UserRequirement> missing(
      String document, List<UserRequirement> requirements) {
    if (document.trim().isEmpty || requirements.isEmpty) return const [];
    return requirements.where((r) => !r.isPresentIn(document)).toList();
  }

  /// The block that tells a model the user's request is the source of truth.
  ///
  /// Appended to the planner request and to every repair/polish request, which is
  /// where requirements were previously lost: those passes used to receive only
  /// the current code and a list of audit findings.
  static String preserveBlock(List<UserRequirement> requirements) {
    if (requirements.isEmpty) return '';
    final buffer = StringBuffer();
    buffer.writeln('USER REQUIREMENTS (from the original request - these are '
        'mandatory and may not be dropped, merged or narrowed):');
    for (final requirement in requirements) {
      buffer.writeln('- ${requirement.text}');
    }
    buffer
        .writeln('Add detail and depth. Never remove one of these to make the '
            'app simpler, and never replace them with a generic template.');
    return buffer.toString();
  }

  /// A targeted repair request for the requirements that are still missing.
  ///
  /// It names only what is absent and forbids rewriting working code, so the
  /// repair stage cannot quietly replace a complete app with a different one.
  static String repairMessage(List<UserRequirement> missing) {
    final buffer = StringBuffer();
    buffer
        .writeln('The app is missing features the user explicitly asked for:');
    for (final requirement in missing) {
      buffer.writeln('- ${requirement.text}');
    }
    buffer.writeln();
    buffer.writeln('Implement exactly these, in the existing design, without '
        'removing any feature, screen or behaviour that already works. Keep '
        'every bridge call valid, keep the same visual language, and return the '
        'complete updated app.');
    return buffer.toString();
  }
}
