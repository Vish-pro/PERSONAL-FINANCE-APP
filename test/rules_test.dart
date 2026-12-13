import 'package:finance_app/logic/rules.dart';
import 'package:flutter_test/flutter_test.dart';

// Made-up payees only.
final _rows = <List<Object?>>[
  ['Type', 'Match', 'Direction', 'Amount (₹)', 'Category', 'Who', 'Source', 'Notes', 'Short forms (SBI 8 / Canara 9)', 'Times seen'],
  ['Payee', 'DEMO BAKERY HOUSE MANG', 'Debit', '', 'Food & dining', '', 'Past rows', '', 'DEMO BAK / DEMO BAKE', 4],
  ['Payee', 'SAMPLE PERSON', 'Debit', '', 'Transfers to/from people', '', 'Past rows', '', '', 2],
  ['Payee', 'SAMPLE PERSON', 'Credit', '', 'Refunds & reversals', '', 'Past rows', '', '', 1],
  ['Payee', 'TEST MART', 'Debit', '', 'Shops & merchants (UPI)', '', 'Past rows', '', '', 9],
  ['Keyword', 'lunch, dinner, coffee', 'Debit', '', 'Food & dining', '', 'Suggested', ''],
  ['Keyword', 'petrol, fuel', 'Debit', '', 'Fuel & vehicle', '', 'Suggested', ''],
  ['Amount', 'PAYGATE', 'Debit', 6198, 'Education', '', 'Old tracker', ''],
  ['', '', '', '', '', '', '', ''],
];

void main() {
  final rules = parseRules(_rows);
  final cat = Categoriser(rules);
  String? c(String d, {double debit = 100, double credit = 0}) =>
      cat.categorise(description: d, debit: debit, credit: credit);

  test('parses rules by header and keeps sheet rows', () {
    expect(rules, hasLength(7));
    expect(rules.first.row, 2);
    expect(rules.last.amount, 6198);
    expect(rules[4].words, {'lunch', 'dinner', 'coffee'});
  });

  test('payee rules match exact names and bank short forms', () {
    expect(c('UPI · DEMO BAKERY HOUSE MANG'), 'Food & dining');
    expect(c('UPI · DEMO BAK'), 'Food & dining'); // SBI cuts at 8
    expect(c('UPI · DEMO BAKE'), 'Food & dining'); // Canara at 9
    expect(c('UPI · SAMPLE PERSON', debit: 0, credit: 50), 'Refunds & reversals');
    expect(c('UPI · SAMPLE PERSON'), 'Transfers to/from people');
  });

  test('order: amount, specific payee, note word, broad payee', () {
    expect(c('ACH auto-debit · Paygate (fees)', debit: 6198), 'Education');
    expect(c('ACH auto-debit · Paygate (fees)', debit: 10), isNull);
    // A broad payee rule loses to a word in the note.
    expect(c('UPI · TEST MART · petrol'), 'Fuel & vehicle');
    expect(c('UPI · TEST MART'), 'Shops & merchants (UPI)');
    // A specific payee rule beats the note.
    expect(c('UPI · DEMO BAKERY HOUSE MANG · petrol'), 'Food & dining');
    // Whole words only.
    expect(c('UPI · UNKNOWN SHOP · coffeemaker'), isNull);
    expect(c('UPI · UNKNOWN SHOP · Coffee'), 'Food & dining');
  });

  test('a rule set in the app replaces the old one and round-trips', () {
    final merged = mergeRule(rules, const CatRule(
        type: RuleType.payee,
        match: 'TEST MART',
        direction: RuleDirection.debit,
        category: 'Groceries',
        source: 'Set in app'));
    expect(merged, hasLength(rules.length));
    final again = decodeRules(encodeRules(merged));
    expect(Categoriser(again).categorise(description: 'UPI · TEST MART', debit: 10, credit: 0), 'Groceries');
    expect(again.firstWhere((r) => r.match == 'TEST MART').row, 5);
  });

  test('helpers', () {
    expect(payeeOf('UPI · Demo Shop (snacks)'), 'DEMO SHOP');
    expect(samePayee('DEMO BAKERY HOUSE MANG', 'UPI · DEMO BAK'), isTrue);
    expect(samePayee('DEMO BAKERY', 'UPI · OTHER'), isFalse);
    expect(shortForms('DEMO BAKERY'), 'DEMO BAK / DEMO BAKE');
    expect(isUncategorized(''), isTrue);
    expect(isUncategorized('Uncategorised'), isTrue);
    expect(isUncategorized('Other'), isFalse);
    final cols = RuleColumns(_rows.first);
    final row = cols.newRow(
        const CatRule(type: RuleType.payee, match: 'NEW SHOP', direction: RuleDirection.debit, category: 'Groceries', source: 'Set in app'),
        'NEW SHOP / NEW SHOP', 3);
    expect(row, ['Payee', 'NEW SHOP', 'Debit', '', 'Groceries', '', 'Set in app', '', 'NEW SHOP / NEW SHOP', 3]);
    expect(cols.updates(7, 'Groceries').map((u) => u.range), ['Rules!E7', 'Rules!G7']);
    final changes = [
      const CategoryChange(base: 'b', payee: 'P', direction: RuleDirection.credit, category: 'X', applyToPayee: true)
    ];
    expect(decodeChanges(encodeChanges(changes)).single.direction, RuleDirection.credit);
  });
}
