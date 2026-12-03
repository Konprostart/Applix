// Tests the requirements tracker: an explicitly requested feature must be
// noticed when planning, generation or a repair pass silently drops it.
//
// Runs without Flutter (pure Dart):
//   dart run tool/dart_checks/user_requirements_check.dart
import '../../lib/services/user_requirements.dart';

int _failures = 0;
int _checks = 0;

void check(String name, bool ok, [String? detail]) {
  _checks++;
  if (ok) return;
  _failures++;
  print('FAIL  $name${detail == null ? '' : '  ($detail)'}');
}

/// A realistic prompt: a paragraph plus four explicit requirements.
const _prompt = '''
Build an inventory app for a small hardware shop. It works offline.

What I need:

- Track parts with name, SKU, quantity, unit price and a low-stock threshold
- Show the total stock value on a dashboard with a bar chart per category
- Let me search parts by name or SKU and filter by low stock only
- Warn me before deleting a part and keep the data after restarting the app
''';

void main() {
  final requirements = UserRequirements.extract(_prompt);
  check('a realistic prompt yields several requirements',
      requirements.length >= 4, '${requirements.length}');
  check(
      'list items become requirements',
      requirements.any((r) => r.text.contains('Track parts')),
      requirements.map((r) => r.text).join(' | '));
  check('every requirement keeps its keywords',
      requirements.every((r) => r.keywords.isNotEmpty));

  // ── the app the user actually asked for ──
  const complete = '''
    <div class="ax-page">
      <header class="ax-appbar">Dashboard</header>
      <input placeholder="Search by name or SKU">
      <table>
        <tr><th>Part</th><th>SKU</th><th>Quantity</th><th>Unit price</th></tr>
        <tr><td>Copper pipe 2 m</td><td>SKU-1</td><td>12</td><td>1.50</td></tr>
      </table>
      <div class="ax-card">Total stock value Eur 526.40</div>
      <svg class="bar-chart" data-category="pipe"></svg>
      <button>Filter low stock only</button>
      <button onclick="deletePart()">Delete part</button>
      <script>iappyx.save('parts', parts); function deletePart(){confirmDialog({})}</script>
    </div>
  ''';
  check(
      'a complete app satisfies every requirement',
      UserRequirements.missing(complete, requirements).isEmpty,
      UserRequirements.missing(complete, requirements)
          .map((r) => r.text)
          .join(' | '));

  // ── the failure this exists to catch: a repair that drops a feature ──
  const noChart = '''
    <div class="ax-page">
      <input placeholder="Search by name or SKU">
      <table>
        <tr><th>Part</th><th>SKU</th><th>Quantity</th><th>Unit price</th></tr>
        <tr><td>Copper pipe 2 m</td><td>SKU-1</td><td>12</td><td>1.50</td></tr>
      </table>
      <div class="ax-card">Total stock value Eur 526.40</div>
      <button>Filter low stock only</button>
      <button onclick="deletePart()">Delete part</button>
      <script>iappyx.save('parts', parts);</script>
    </div>
  ''';
  final missingChart = UserRequirements.missing(noChart, requirements);
  check('a dropped chart is detected', missingChart.isNotEmpty,
      'nothing detected');
  check(
      'the detected requirement names the chart',
      missingChart.any((r) => r.text.toLowerCase().contains('chart')),
      missingChart.map((r) => r.text).join(' | '));

  // ── a document that implements nothing ──
  const mockup = '<div class="ax-card"><h1>Inventory</h1></div>';
  check(
      'an empty mockup misses several requirements',
      UserRequirements.missing(mockup, requirements).length >= 3,
      '${UserRequirements.missing(mockup, requirements).length}');

  // ── conservative: a synonym must not be reported as missing ──
  const synonyms = '''
    <div>Parts table with sku, quantity, unit price, threshold</div>
    <div>Stock value dashboard</div>
    <canvas id="category-chart"></canvas>
    <input type="search" placeholder="search">
    <button>Only low stock</button>
    <script>iappyx.save('x', 1);</script>
  ''';
  final synonymMissing = UserRequirements.missing(synonyms, requirements);
  check(
      'reworded but implemented features are not reported',
      synonymMissing.length <= 1,
      synonymMissing.map((r) => r.text).join(' | '));

  // ── the preserve block and the repair message carry the text verbatim ──
  final block = UserRequirements.preserveBlock(requirements);
  check('preserve block lists every requirement',
      requirements.every((r) => block.contains(r.text)));
  check(
      'preserve block forbids dropping them',
      block.toLowerCase().contains('never remove') ||
          block.toLowerCase().contains('may not be dropped'));
  final repair = UserRequirements.repairMessage(missingChart);
  check('repair message names the missing requirement',
      missingChart.every((r) => repair.contains(r.text)));
  check('repair message forbids removing working features',
      repair.toLowerCase().contains('without removing'));

  // ── extraction edge cases ──
  check('an empty prompt yields nothing', UserRequirements.extract('').isEmpty);
  check('a one-word prompt yields nothing',
      UserRequirements.extract('inventory').isEmpty);
  check(
      'a numbered list is parsed',
      UserRequirements.extract(
                  '1. Track customer phone numbers and email addresses\n'
                  '2. Show a sales report per month')
              .length ==
          2);
  check(
      'duplicate requirements are collapsed',
      UserRequirements.extract('- Track customer phone numbers\n'
                  '- Track customer phone numbers')
              .length ==
          1);
  check(
      'keyword extraction drops filler words',
      !UserRequirements.keywordsOf('the app must include a nice screen')
          .contains('app'));
  check(
      'requirements are capped',
      UserRequirements.extract(
                  List.generate(30, (i) => '- feature number $i needs widgets')
                      .join('\n'))
              .length <=
          UserRequirements.maxRequirements);

  print(_failures == 0
      ? 'user_requirements: $_checks/$_checks passing'
      : 'user_requirements: $_failures of $_checks FAILED');
  if (_failures != 0) throw StateError('user_requirements tests failed');
}
