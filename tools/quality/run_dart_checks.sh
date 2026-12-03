#!/bin/sh
# Runs the pure-Dart quality checks (no Flutter SDK required).
#
# These live in src/container_app/tool/dart_checks/ rather than test/ on
# purpose: `flutter test` collects everything matching test/**/*_test.dart, and a
# plain main() without the test() API fails the suite. Keeping them out of that
# namespace is what lets them run in an environment without Flutter at all.
set -e
DART=${DART:-dart}
cd "$(dirname "$0")/../../src/container_app"
for check in tool/dart_checks/*_check.dart; do
  echo "== $check"
  "$DART" run "$check"
done
