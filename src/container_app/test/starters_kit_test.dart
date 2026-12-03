import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('starter apps use the UI kit contract', () {
    final starters = Directory('assets/starters')
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.html'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));

    // A floor, not an exact count: starters are additive (reference.html was
    // added in 0.9.18 as the professional structural example). A shrinking set
    // still fails, which is what this guards against.
    test('the starter set does not shrink', () {
      expect(starters.length, greaterThanOrEqualTo(9));
    });

    test('the professional reference starter is shipped', () {
      final names = starters.map((f) => f.uri.pathSegments.last).toList();
      expect(names, contains('reference.html'));
    });

    for (final file in starters) {
      final name = file.uri.pathSegments.last;
      final html = file.readAsStringSync();

      test('$name is themed with kit tokens and a modern font', () {
        expect(html, contains('viewport-fit=cover'), reason: name);
        expect(html, contains('system-ui'), reason: name);
        expect(html, isNot(contains('-apple-system')), reason: name);
        expect(html, contains('var(--ax-'), reason: name);
        expect(html, isNot(contains('#0d0d1a')), reason: name);
        expect(html, isNot(contains('#0f3460')), reason: name);
      });
    }

    test('the inventory starter is a complete, working data app', () {
      // Shipped in 0.9.20 as the proof that a generated app can be a real
      // application: navigation, computed analytics, CRUD and persistence.
      final inventory =
          File('assets/starters/inventory.html').readAsStringSync();
      expect(inventory, contains('mountScreens'));
      expect(inventory, contains('mountBottomNav'));
      expect(inventory, contains('barChart'));
      expect(inventory, contains('donut'));
      expect(inventory, contains('openSheet'));
      expect(inventory, contains('closeAllSheets'));
      expect(inventory, contains('confirmDialog'));
      expect(inventory, contains('iappyx.save'));
      expect(inventory, contains('iappyx.load'));
      expect(inventory, contains('reorder'));
    });

    test('todo and notes ship realistic seed data and kit components', () {
      final todo = File('assets/starters/todo.html').readAsStringSync();
      final notes = File('assets/starters/notes.html').readAsStringSync();
      expect(todo, contains('SEED'));
      expect(todo, contains('ax-check'));
      expect(todo, contains('ax-empty'));
      expect(todo, contains('iappyx.save'));
      expect(notes, contains('SEED'));
      expect(notes, contains('ax-row'));
      expect(notes, contains('ax-search'));
      expect(notes, contains('iappyx.save'));
    });
  });
}
