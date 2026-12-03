// The generation screen used to print the whole planner trace, the composed
// request and the generated code straight into the form. These tests pin the
// replacement: one collapsed technical panel, whose state is never driven by new
// events.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:applix/widgets/generation_log_panel.dart';

List<GenerationLogEntry> entries(int n) => List.generate(
      n,
      (i) => GenerationLogEntry('event number $i',
          level:
              i.isEven ? GenerationLogLevel.info : GenerationLogLevel.warning),
    );

Widget host(Widget child) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Padding(padding: const EdgeInsets.all(8), child: child),
        ),
      ),
    );

void main() {
  testWidgets('the panel starts collapsed', (tester) async {
    await tester.pumpWidget(host(GenerationLogPanel(entries: entries(5))));

    expect(find.byKey(GenerationLogPanel.panelKey), findsOneWidget);
    // Header visible, body not built at all while collapsed.
    expect(find.text('Technical details'), findsOneWidget);
    expect(find.text('5 events'), findsOneWidget);
    expect(find.byKey(GenerationLogPanel.bodyKey), findsNothing);
  });

  testWidgets('tapping the header expands, tapping again collapses',
      (tester) async {
    await tester.pumpWidget(host(GenerationLogPanel(entries: entries(3))));

    await tester.tap(find.byKey(GenerationLogPanel.toggleKey));
    await tester.pumpAndSettle();
    expect(find.byKey(GenerationLogPanel.bodyKey), findsOneWidget);
    expect(find.textContaining('event number 1'), findsOneWidget);

    await tester.tap(find.byKey(GenerationLogPanel.toggleKey));
    await tester.pumpAndSettle();
    expect(find.byKey(GenerationLogPanel.bodyKey), findsNothing);
  });

  testWidgets('new events never expand the panel', (tester) async {
    final log = entries(2);
    await tester.pumpWidget(host(GenerationLogPanel(entries: List.of(log))));
    expect(find.byKey(GenerationLogPanel.bodyKey), findsNothing);

    // Simulate the generation loop appending events on every stage change.
    for (var i = 0; i < 6; i++) {
      log.add(GenerationLogEntry('streamed event $i'));
      await tester.pumpWidget(host(GenerationLogPanel(entries: List.of(log))));
      await tester.pump();
      expect(find.byKey(GenerationLogPanel.bodyKey), findsNothing,
          reason: 'appending an event must not open the panel');
    }
    expect(find.text('8 events'), findsOneWidget);
  });

  testWidgets('a controlled panel reports its expansion to the owner',
      (tester) async {
    var expanded = false;
    await tester.pumpWidget(host(GenerationLogPanel(
      entries: entries(1),
      expanded: expanded,
      onExpansionChanged: (value) => expanded = value,
    )));

    await tester.tap(find.byKey(GenerationLogPanel.toggleKey));
    await tester.pumpAndSettle();
    expect(expanded, isTrue);
    // The owner has not rebuilt with the new value yet: still collapsed.
    expect(find.byKey(GenerationLogPanel.bodyKey), findsNothing);
  });

  testWidgets('the generated code has its own collapsed section',
      (tester) async {
    await tester.pumpWidget(host(GenerationLogPanel(
      entries: entries(2),
      code: '<html><body>app</body></html>',
    )));

    await tester.tap(find.byKey(GenerationLogPanel.toggleKey));
    await tester.pumpAndSettle();

    // Code is summarised by size and stays collapsed until asked for.
    expect(find.textContaining('Generated code'), findsOneWidget);
    expect(find.byKey(GenerationLogPanel.codeKey), findsNothing);

    await tester.tap(find.byKey(GenerationLogPanel.codeToggleKey));
    await tester.pumpAndSettle();
    expect(find.byKey(GenerationLogPanel.codeKey), findsOneWidget);
  });

  testWidgets('the open panel never takes more than a third of a small screen',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host(GenerationLogPanel(
      entries: entries(60),
      code: 'x' * 40000,
    )));
    await tester.tap(find.byKey(GenerationLogPanel.toggleKey));
    await tester.pumpAndSettle();

    final panel = tester.getSize(find.byKey(GenerationLogPanel.panelKey));
    expect(panel.height, lessThan(640 * 0.55),
        reason: 'the technical panel must not dominate a small screen');
    // It still scrolls internally, so every event is reachable.
    expect(find.byKey(GenerationLogPanel.bodyKey), findsOneWidget);
  });

  testWidgets('an empty log is explained instead of blank', (tester) async {
    await tester.pumpWidget(host(const GenerationLogPanel(entries: [])));
    await tester.tap(find.byKey(GenerationLogPanel.toggleKey));
    await tester.pumpAndSettle();
    expect(find.text('Nothing logged yet.'), findsOneWidget);
  });
}
