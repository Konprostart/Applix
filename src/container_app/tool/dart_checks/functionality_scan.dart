/// Scans a directory of apps with [FunctionalityAudit] and prints the verdict.
///
/// Used to prove the gate has no false positives on the shipped corpus, and to
/// show exactly why a mockup is rejected:
///
///   dart run tool/dart_checks/functionality_scan.dart ../../assets/starters
///   dart run tool/dart_checks/functionality_scan.dart ../../../demos
///
/// Exit code 0 when every file passes, 1 when any file fails.
library;

import 'dart:io';

import '../../lib/services/functionality_audit.dart';

void main(List<String> args) {
  final roots = args.isEmpty ? <String>['../../assets'] : args;
  var scanned = 0;
  var failed = 0;

  for (final root in roots) {
    final dir = Directory(root);
    if (!dir.existsSync()) {
      stderr.writeln('not a directory: $root');
      exitCode = 2;
      return;
    }
    final files = dir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.html'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      scanned++;
      final issues =
          FunctionalityAudit.audit(file.readAsStringSync(), files: const {});
      final blocking = issues.where((i) => i.blocking).toList();
      if (blocking.isEmpty) {
        stdout.writeln('ok    ${file.path}');
        for (final issue in issues) {
          stdout.writeln('        (advisory) $issue');
        }
      } else {
        failed++;
        stdout.writeln('FAIL  ${file.path}');
        for (final issue in issues) {
          stdout.writeln('        ${issue.blocking ? '' : '(advisory) '}$issue');
        }
      }
    }
  }
  stdout.writeln('$scanned scanned, ${scanned - failed} ok, $failed failed');
  exitCode = failed == 0 ? 0 : 1;
}
