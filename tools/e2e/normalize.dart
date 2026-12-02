// The app-side half of the pipeline, run with the real sources.
//
// The installed APK is produced in two steps with two code bases:
//
//   1. Dart   - create_screen.dart: ScriptSanitizer + DevTextSanitizer
//   2. Kotlin - AppGenerator: UI kit stylesheet + runtime guard, then assets
//
// This script is step 1, using the same files the Flutter app imports, so a
// fixture goes through the real code and not a re-implementation. Only
// dart:core/convert/io are touched, so the Dart SDK alone is enough.
//
//   dart tools/e2e/normalize.dart < project.json > normalized.json
//   dart tools/e2e/normalize.dart --batch < projects.json > normalized.json
//
// project.json:  {"html":"...","files":{"src/app.js":"..."}}
// normalized.json:{"html":"...","files":{...}}
// --batch:       {"items":[{...}, ...]} -> {"items":[{...}, ...]}
import 'dart:convert';
import 'dart:io';

import '../../src/container_app/lib/services/script_sanitizer.dart';
import '../../src/container_app/lib/services/dev_text_sanitizer.dart';

Map<String, dynamic> _prepare(Map<String, dynamic> input) {
  final html = (input['html'] as String?) ?? '';
  final files = <String, String>{};
  final rawFiles = input['files'];
  if (rawFiles is Map) {
    rawFiles.forEach((k, v) => files['$k'] = '$v');
  }

  final normalized = ScriptSanitizer.normalize(html, files);
  final out = DevTextSanitizer.removeDevText(normalized.html);
  return {'html': out, 'files': normalized.files};
}

Future<void> main(List<String> args) async {
  final input = jsonDecode(await utf8.decodeStream(stdin));
  if (args.contains('--batch')) {
    final items = (input as Map<String, dynamic>)['items'] as List;
    stdout.write(jsonEncode({
      'items': items.map((e) => _prepare(e as Map<String, dynamic>)).toList(),
    }));
  } else {
    stdout.write(jsonEncode(_prepare(input as Map<String, dynamic>)));
  }
}
