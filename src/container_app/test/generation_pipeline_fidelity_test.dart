// Prompt-fidelity tests.
//
// The pipeline used to treat its own design contract and the planner's output as
// more authoritative than the user's words: the request was assembled last, the
// plan called itself a "binding spec", the repair and polish passes rewrote the
// whole app from a list of audit findings, and none of them ever saw the original
// request again. These tests pin the corrected contract.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:applix/services/prompt_builder.dart';
import 'package:applix/services/user_requirements.dart';
import 'package:applix/services/app_plan.dart';
import 'package:applix/services/document_completion.dart';
import 'package:applix/services/ui_auditor.dart';
import 'package:applix/services/functionality_audit.dart';

/// A realistic request with several explicit requirements, not a toy example.
const _userPrompt = '''
Build an inventory app for a small hardware shop.

What I need:
- Track parts with quantity, unit price and a low-stock threshold
- Show a dashboard with a bar chart per category
- Search parts by name and filter by low stock only
- Warn me before deleting a part and keep the data after restarting
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('the user request is the source of truth', () {
    test('the request is sent verbatim', () async {
      final request = await PromptBuilder.buildRequest(
        appName: 'Hardware Stock',
        description: _userPrompt,
      );
      expect(request, contains(_userPrompt.trim()));
    });

    test('the request comes before the design contract', () async {
      final request = await PromptBuilder.buildRequest(
        appName: 'Hardware Stock',
        description: _userPrompt,
      );
      final atRequest = request.indexOf('APP REQUEST:');
      final atContract = request.indexOf('APPLIX DESIGN CONTRACT');
      expect(atRequest, greaterThanOrEqualTo(0));
      expect(atContract, greaterThan(atRequest),
          reason: 'the contract is a default, not the headline');
    });

    test('the request is labelled authoritative and the contract subordinate',
        () async {
      final request = await PromptBuilder.buildRequest(
        appName: 'Hardware Stock',
        description: _userPrompt,
      );
      expect(request, contains('verbatim, authoritative'));
      expect(request, contains('the request above always wins'));
    });

    test('the old "apply every technical requirement" override is gone',
        () async {
      final request = await PromptBuilder.buildRequest(
        appName: 'Hardware Stock',
        description: _userPrompt,
      );
      expect(request.contains('Apply every technical requirement from the'),
          isFalse,
          reason: 'that instruction made the contract outrank the request');
    });

    test('explicit requirements are repeated back to the model', () async {
      final request = await PromptBuilder.buildRequest(
        appName: 'Hardware Stock',
        description: _userPrompt,
      );
      expect(request, contains('USER REQUIREMENTS'));
      expect(request, contains('low-stock threshold'));
      expect(request, contains('may not be dropped'));
    });

    test('the project name is sent separately from the request', () async {
      final request = await PromptBuilder.buildRequest(
        appName: 'Hardware Stock',
        description: _userPrompt,
      );
      expect(request, contains('App name: Hardware Stock'));
      expect(request.indexOf('App name:'),
          lessThan(request.indexOf('What I need:')));
    });
  });

  group('the planner expands instead of narrowing', () {
    test('the plan block is not called a binding spec', () {
      final plan = AppPlan.parse(
          '{"name":"Stock","pitch":"p","screens":[{"id":"home","title":"Home"}],'
          '"entities":[],"acceptance":["Works"]}');
      expect(plan, isNotNull);
      final block = plan!.toPromptBlock();
      expect(block.contains('binding spec'), isFalse,
          reason: 'a "binding" plan silently overrode the request');
      expect(block, contains('the request wins'));
    });

    test('the planner request carries every explicit requirement', () async {
      final plannerRequest = await PromptBuilder.buildPlannerRequest(
        appName: 'Hardware Stock',
        description: _userPrompt,
      );
      expect(plannerRequest, contains(_userPrompt.trim()));
      expect(plannerRequest, contains('USER REQUIREMENTS'));
      expect(plannerRequest, contains('never drop, merge or narrow'));
    });

    test('the planner prompt no longer caps the request at five screens',
        () async {
      final planner = await PromptBuilder.getPlannerPrompt();
      expect(planner.contains('1-5 screens'), isFalse,
          reason: 'the cap turned larger requests into smaller plans');
      expect(planner, contains('SOURCE OF TRUTH'));
      expect(planner.toLowerCase(), contains('never to narrow'));
    });

    test('the planner prompt does not demand a chart from every app', () async {
      final planner = await PromptBuilder.getPlannerPrompt();
      expect(planner.contains('A data app gets at least one chart. '), isFalse);
      expect(planner, contains('single-purpose tool'));
    });
  });

  group('repair and polish keep the request', () {
    final issues = UiAuditor.audit(
        '<html><head></head><body><div>hi</div><script>var a=1;</script></body></html>');

    test('the polish message carries the original request', () {
      final message = UiAuditor.buildPolishMessage(issues,
          request: _userPrompt, requirements: const ['Show a bar chart']);
      expect(message, contains('Original request'));
      expect(message, contains('a bar chart per category'));
    });

    test('the polish message no longer forces a dashboard and a chart', () {
      final message = UiAuditor.buildPolishMessage(issues);
      expect(message.contains('a dashboard first screen'), isFalse,
          reason: 'that turned every app into the same dashboard template');
      expect(message.contains('dark/light switch'), isFalse);
      expect(message, contains('Do not change what the app does'));
    });

    test('the repair message carries the original request', () {
      const html =
          '<html><body><div class="ax-card">Inventory</div></body></html>';
      final found = FunctionalityAudit.blockingIssues(html);
      expect(found, isNotEmpty);
      final message = FunctionalityAudit.buildRepairMessage(found,
          request: _userPrompt, requirements: const ['Search parts by name']);
      expect(message, contains('Original request'));
      expect(message, contains('Search parts by name'));
      expect(message,
          contains('Do not turn a single-purpose tool into a dashboard'));
    });
  });

  group('requirements survive the pipeline', () {
    test('a silently removed feature is detected', () {
      final requirements = UserRequirements.extract(_userPrompt);
      expect(requirements.length, greaterThanOrEqualTo(4));

      const withoutChart = '''
        <div>Parts table: quantity, unit price, threshold</div>
        <input placeholder="search">
        <button>Filter low stock only</button>
        <button onclick="del()">Delete part</button>
        <script>iappyx.save('p', p);</script>
      ''';
      final missing = UserRequirements.missing(withoutChart, requirements);
      expect(missing.any((r) => r.text.contains('bar chart')), isTrue,
          reason: 'a removed dashboard chart must be noticed');
    });

    test('an implemented feature is never reported as missing', () {
      final requirements = UserRequirements.extract(_userPrompt);
      const implemented = '''
        <div>Parts table: quantity, unit price, low-stock threshold</div>
        <div>Dashboard</div><canvas id="category-chart"></canvas>
        <input placeholder="search parts">
        <button>Filter low stock only</button>
        <button onclick="del()">Delete part</button>
        <script>iappyx.save('p', p);</script>
      ''';
      expect(UserRequirements.missing(implemented, requirements), isEmpty);
    });

    test('the targeted repair names only what is missing', () {
      final requirements = UserRequirements.extract(_userPrompt);
      final missing = UserRequirements.missing(
          '<div>Parts table with quantity</div>', requirements);
      expect(missing, isNotEmpty);
      final message = UserRequirements.repairMessage(missing);
      for (final requirement in missing) {
        expect(message, contains(requirement.text));
      }
      expect(message, contains('without removing any feature'));
    });
  });

  group('a cut-off answer is never accepted as an app', () {
    test('a document cut before its closing tag is incomplete', () {
      expect(
          DocumentCompletion.isIncomplete(
              '<!DOCTYPE html><html><body><script>function a(){'),
          isTrue);
    });

    test('a complete document in a markdown fence is complete', () {
      expect(
          DocumentCompletion.isIncomplete(
              '```html\n<!DOCTYPE html><html><body><p>x</p></body></html>\n```'),
          isFalse,
          reason: 'fences are formatting, not truncation');
    });

    test('a JSON project cut inside a stylesheet is incomplete', () {
      expect(
          DocumentCompletion.isIncomplete(
              '```json\n{"applix":2,"files":{"index.html":"<div id=x>",'
              '"src/style.css":".card{display:flex;'),
          isTrue);
    });
  });
}
