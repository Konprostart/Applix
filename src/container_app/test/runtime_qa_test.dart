import 'package:flutter_test/flutter_test.dart';
import 'package:applix/services/runtime_probe.dart';
import 'package:applix/services/runtime_qa.dart';

RuntimeReport _report({List<String> errors = const [], bool blank = false}) =>
    RuntimeReport.fromJson({
      'ready': true,
      'loaded': true,
      'domReady': true,
      'textLength': blank ? 0 : 80,
      'interactive': blank ? 0 : 3,
      'bodyChildren': blank ? 0 : 2,
      'visuals': 0,
      'errors': errors,
    });

void main() {
  group('RuntimeQa', () {
    test('passes a clean report', () async {
      final outcome = await RuntimeQa.verify(() async => _report());
      expect(outcome.blocked, isFalse);
      expect(outcome.passed, isTrue);
      expect(outcome.message, contains('without JavaScript errors'));
    });

    test('blocks a fatal startup error', () async {
      final outcome = await RuntimeQa.verify(
          () async => _report(errors: ['TypeError: app is not defined']));
      expect(outcome.blocked, isTrue);
      expect(outcome.passed, isFalse);
      expect(outcome.message, contains('TypeError'));
    });

    test('blocks a blank screen', () async {
      final outcome = await RuntimeQa.verify(() async => _report(blank: true));
      expect(outcome.blocked, isTrue);
      expect(outcome.message, contains('blank'));
    });

    test('blocks a cancelled check', () async {
      final outcome = await RuntimeQa.verify(() async => null);
      expect(outcome.cancelled, isTrue);
      expect(outcome.blocked, isTrue);
    });

    test('does not block inconclusive reports', () async {
      final inconclusive = await RuntimeQa.verify(
          () async => RuntimeReport.inconclusive('no report'));
      expect(inconclusive.blocked, isFalse);
      expect(inconclusive.passed, isFalse);
    });

    test('blocks a real module resolution failure', () async {
      final modules = await RuntimeQa.verify(() async => _report(errors: [
            'Failed to resolve module specifier "./ui.js"',
          ]));
      expect(modules.blocked, isTrue);
    });

    test('does not turn a verifier exception into a false failure', () async {
      final outcome = await RuntimeQa.verify(() async => throw StateError('no WebView'));
      expect(outcome.blocked, isFalse);
      expect(outcome.message, contains('unavailable'));
    });

    test('evaluate maps a report without running anything', () {
      final outcome = RuntimeQa.evaluate(_report());
      expect(outcome.blocked, isFalse);
      expect(outcome.report, isNotNull);
    });

    test('blocks an app whose every control did nothing when tapped', () async {
      // The runtime signature of a static mockup: it paints, it has controls,
      // and clicking them changes nothing.
      final inert = RuntimeReport.fromJson({
        'ready': true,
        'loaded': true,
        'textLength': 900,
        'interactive': 6,
        'bodyChildren': 3,
        'visuals': 0,
        'errors': <String>[],
        'sampled': 5,
        'responded': 0,
      });
      expect(inert.inert, isTrue);
      final outcome = await RuntimeQa.verify(() async => inert);
      expect(outcome.blocked, isTrue);
      expect(outcome.message, contains('static mockup'));
    });

    test('a hardware app is exempt from the click probe', () async {
      // A torch/vibrate/camera button answers through a bridge, so no DOM
      // mutation is expected; blocking it would be a false failure.
      final inert = RuntimeReport.fromJson({
        'ready': true,
        'textLength': 400,
        'interactive': 3,
        'bodyChildren': 2,
        'sampled': 3,
        'responded': 0,
      });
      final outcome = await RuntimeQa.verify(() async => inert, hardwareApp: true);
      expect(outcome.blocked, isFalse);
    });

    test('an app with no clickable controls is not inert', () {
      final outcome = RuntimeQa.evaluate(RuntimeReport.fromJson({
        'ready': true,
        'textLength': 120,
        'interactive': 0,
        'bodyChildren': 1,
        'sampled': 0,
        'responded': 0,
      }));
      expect(outcome.blocked, isFalse);
    });
  });
}
