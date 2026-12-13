import 'dart:convert';

/// Category rules kept in the sheet's Rules tab, and the categoriser that
/// applies them to a transaction.
///
/// Order: amount rule, specific payee rule, a word in the UPI note or
/// narration, broad payee rule (people, shops, other), then nothing
/// (the caller shows "Uncategorized").

enum RuleType { payee, keyword, amount }

enum RuleDirection { debit, credit, any }

const String uncategorized = 'Uncategorized';

/// Categories that say little about what the money was for. A payee rule
/// with one of these loses to a word in the note.
const Set<String> broadCategories = {
  'transfers to/from people',
  'shops & merchants (upi)',
  'other',
};

bool isBroadCategory(String c) => broadCategories.contains(c.trim().toLowerCase());

bool isUncategorized(String c) {
  final v = c.trim().toLowerCase();
  return v.isEmpty || v == 'uncategorized' || v == 'uncategorised';
}

class CatRule {
  const CatRule({
    required this.type,
    required this.match,
    required this.direction,
    required this.category,
    this.amount,
    this.source = '',
    this.timesSeen = 0,
    this.row,
  });

  final RuleType type;
  final String match;
  final RuleDirection direction;
  final String category;
  final double? amount;
  final String source;
  final int timesSeen;

  /// 1-based row in the Rules tab, when the rule came from the sheet.
  final int? row;

  bool appliesTo(RuleDirection d) => direction == RuleDirection.any || direction == d;

  /// Lower-case letters and digits of [match], for payee and amount rules.
  String get key => keyOf(match);

  /// Whole words for keyword rules ("lunch, dinner" → {lunch, dinner}).
  Set<String> get words => {
        for (final w in match.split(RegExp(r'[,;\n]+')))
          if (w.trim().isNotEmpty) w.trim().toLowerCase(),
      };

  CatRule copyWith({String? category, String? source, int? row, int? timesSeen}) => CatRule(
        type: type,
        match: match,
        direction: direction,
        category: category ?? this.category,
        amount: amount,
        source: source ?? this.source,
        timesSeen: timesSeen ?? this.timesSeen,
        row: row ?? this.row,
      );

  Map<String, Object?> toJson() => {
        't': type.name,
        'm': match,
        'd': direction.name,
        'c': category,
        if (amount != null) 'a': amount,
        if (source.isNotEmpty) 's': source,
        if (timesSeen != 0) 'n': timesSeen,
        if (row != null) 'r': row,
      };

  static CatRule? fromJson(Object? j) {
    if (j is! Map) return null;
    final type = RuleType.values.where((t) => t.name == j['t']).firstOrNull;
    final dir = RuleDirection.values.where((t) => t.name == j['d']).firstOrNull;
    final match = j['m'];
    final cat = j['c'];
    if (type == null || dir == null || match is! String || cat is! String) return null;
    return CatRule(
      type: type,
      match: match,
      direction: dir,
      category: cat,
      amount: (j['a'] as num?)?.toDouble(),
      source: j['s'] as String? ?? '',
      timesSeen: (j['n'] as num?)?.toInt() ?? 0,
      row: (j['r'] as num?)?.toInt(),
    );
  }
}

String keyOf(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

const _channels = {
  'upi', 'imps', 'neft', 'rtgs', 'pos', 'card', 'ach', 'ach auto-debit', 'nach', 'ecs',
  'auto-debit', 'autopay', 'debit card', 'credit card', 'net banking', 'netbanking', 'bill pay',
};

/// The payee part of a description, as the bank wrote it: "UPI · SAMPLE
/// MART PRIVAT (lunch)" → "SAMPLE MART PRIVAT". Upper case, single spaces.
String payeeOf(String description) {
  var d = description.trim();
  final parts = d.split(RegExp(r'\s+[·|/]\s+|\s+-\s+'));
  if (parts.length > 1 && _channels.contains(parts.first.toLowerCase())) {
    d = parts.skip(1).join(' ');
  }
  d = d.replaceAll(RegExp(r'\s*\([^)]*\)\s*'), ' ');
  return d.replaceAll(RegExp(r'\s+'), ' ').trim().toUpperCase();
}

RuleDirection directionOf(double debit, double credit) =>
    debit > 0 || credit <= 0 ? RuleDirection.debit : RuleDirection.credit;

/// How well a payee rule fits a payee key: 0 = not at all. An exact match
/// beats a cut-short one (banks cut names at 8 to 20 letters), and a longer
/// shared part beats a shorter one.
int payeeScore(String ruleKey, String payeeKey, {int minPrefix = 6}) {
  if (ruleKey.isEmpty || payeeKey.isEmpty) return 0;
  if (ruleKey == payeeKey) return 1 << 20;
  if (payeeKey.length >= minPrefix && ruleKey.startsWith(payeeKey)) return payeeKey.length;
  if (ruleKey.length >= minPrefix && payeeKey.startsWith(ruleKey)) return ruleKey.length;
  return 0;
}

Set<String> _wordsOf(String s) =>
    s.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty).toSet();

class Categoriser {
  Categoriser(List<CatRule> rules)
      : _payee = [for (final r in rules) if (r.type == RuleType.payee && r.key.isNotEmpty) r],
        _keyword = [for (final r in rules) if (r.type == RuleType.keyword) r],
        _amount = [for (final r in rules) if (r.type == RuleType.amount && r.amount != null) r];

  final List<CatRule> _payee;
  final List<CatRule> _keyword;
  final List<CatRule> _amount;

  bool get isEmpty => _payee.isEmpty && _keyword.isEmpty && _amount.isEmpty;

  /// The best payee rule for [description], specific or broad.
  CatRule? payeeRule(String description, RuleDirection dir, {bool? broad}) {
    final pk = keyOf(payeeOf(description));
    CatRule? best;
    var bestScore = 0;
    for (final r in _payee) {
      if (!r.appliesTo(dir)) continue;
      if (broad != null && isBroadCategory(r.category) != broad) continue;
      final s = payeeScore(r.key, pk);
      if (s == 0) continue;
      // Later rows win ties, so a rule set in the app beats an older one.
      if (s > bestScore || (s == bestScore && r.timesSeen >= (best?.timesSeen ?? 0))) {
        best = r;
        bestScore = s;
      }
    }
    return best;
  }

  /// The category for a transaction, or null when no rule fits.
  String? categorise({required String description, required double debit, required double credit}) {
    final dir = directionOf(debit, credit);
    final amount = debit > 0 ? debit : credit;
    final dk = keyOf(description);
    for (final r in _amount) {
      if (r.appliesTo(dir) && (r.amount! - amount).abs() < 0.5 && r.key.isNotEmpty && dk.contains(r.key)) {
        return r.category;
      }
    }
    final specific = payeeRule(description, dir, broad: false);
    if (specific != null) return specific.category;
    final words = _wordsOf(description);
    for (final r in _keyword) {
      if (r.appliesTo(dir) && r.words.any(words.contains)) return r.category;
    }
    return payeeRule(description, dir, broad: true)?.category;
  }
}

/// Reads the Rules tab (header row included). Columns are found by their
/// header, so the tab can gain columns or be reordered.
List<CatRule> parseRules(List<List<Object?>> rows) {
  if (rows.isEmpty) return const [];
  final header = [for (final h in rows.first) (h?.toString() ?? '').trim().toLowerCase()];
  int col(String prefix) => header.indexWhere((h) => h.startsWith(prefix));
  final cType = col('type'), cMatch = col('match'), cDir = col('direction');
  final cAmt = col('amount'), cCat = col('category'), cSrc = col('source'), cSeen = col('times');
  if (cType < 0 || cMatch < 0 || cCat < 0) return const [];
  final out = <CatRule>[];
  for (var i = 1; i < rows.length; i++) {
    final r = rows[i];
    String cell(int c) => c >= 0 && c < r.length ? (r[c]?.toString() ?? '').trim() : '';
    final type = switch (cell(cType).toLowerCase()) {
      'payee' => RuleType.payee,
      'keyword' || 'note word' || 'word' => RuleType.keyword,
      'amount' => RuleType.amount,
      _ => null,
    };
    final match = cell(cMatch);
    final cat = cell(cCat);
    if (type == null || match.isEmpty || cat.isEmpty) continue;
    final dir = switch (cell(cDir).toLowerCase()) {
      'debit' || 'out' => RuleDirection.debit,
      'credit' || 'in' => RuleDirection.credit,
      _ => RuleDirection.any,
    };
    final amountText = cell(cAmt).replaceAll(RegExp(r'[^0-9.\-]'), '');
    out.add(CatRule(
      type: type,
      match: match,
      direction: dir,
      category: cat,
      amount: double.tryParse(amountText),
      source: cell(cSrc),
      timesSeen: int.tryParse(cell(cSeen).replaceAll(RegExp(r'\.0+$'), '')) ?? 0,
      row: i + 1,
    ));
  }
  return out;
}

String encodeRules(List<CatRule> rules) => jsonEncode([for (final r in rules) r.toJson()]);

List<CatRule> decodeRules(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final list = jsonDecode(raw);
    if (list is! List) return const [];
    return [for (final j in list) ?CatRule.fromJson(j)];
  } on FormatException {
    return const [];
  }
}

/// A category picked in the app, waiting to reach the sheet.
class CategoryChange {
  const CategoryChange({
    required this.base,
    required this.payee,
    required this.direction,
    required this.category,
    required this.applyToPayee,
  });

  /// Base key of the entry that was changed.
  final String base;

  /// Payee as the bank wrote it; empty when the entry has none.
  final String payee;
  final RuleDirection direction;
  final String category;

  /// Also change every entry with this payee and save a payee rule.
  final bool applyToPayee;

  CatRule get rule => CatRule(
        type: RuleType.payee,
        match: payee,
        direction: direction,
        category: category,
        source: 'Set in app',
      );

  Map<String, Object?> toJson() => {
        'b': base,
        'p': payee,
        'd': direction.name,
        'c': category,
        'all': applyToPayee,
      };

  static CategoryChange? fromJson(Object? j) {
    if (j is! Map) return null;
    final dir = RuleDirection.values.where((t) => t.name == j['d']).firstOrNull;
    if (dir == null || j['b'] is! String || j['c'] is! String) return null;
    return CategoryChange(
      base: j['b'] as String,
      payee: j['p'] as String? ?? '',
      direction: dir,
      category: j['c'] as String,
      applyToPayee: j['all'] == true,
    );
  }
}

String encodeChanges(List<CategoryChange> c) => jsonEncode([for (final x in c) x.toJson()]);

List<CategoryChange> decodeChanges(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final list = jsonDecode(raw);
    if (list is! List) return const [];
    return [for (final j in list) ?CategoryChange.fromJson(j)];
  } on FormatException {
    return const [];
  }
}

/// Whether a payee rule for [payee] would cover [description].
bool samePayee(String payee, String description) =>
    payeeScore(keyOf(payee), keyOf(payeeOf(description))) > 0;

/// Short forms the Rules tab keeps: the first 8 (SBI) and 9 (Canara) letters.
String shortForms(String payee) {
  String cut(int n) => payee.length <= n ? payee : payee.substring(0, n);
  return '${cut(8)} / ${cut(9)}';
}

String directionLabel(RuleDirection d) => switch (d) {
      RuleDirection.debit => 'Debit',
      RuleDirection.credit => 'Credit',
      RuleDirection.any => '',
    };

/// Replaces the payee rule with the same payee and direction, or adds it.
List<CatRule> mergeRule(List<CatRule> rules, CatRule rule) {
  var replaced = false;
  final out = <CatRule>[
    for (final r in rules)
      if (!replaced && r.type == rule.type && r.key == rule.key && r.direction == rule.direction)
        () {
          replaced = true;
          return r.copyWith(category: rule.category, source: rule.source);
        }()
      else
        r,
  ];
  if (!replaced) out.add(rule);
  return out;
}

String _colLetter(int i) {
  var n = i + 1;
  var s = '';
  while (n > 0) {
    final m = (n - 1) % 26;
    s = String.fromCharCode(65 + m) + s;
    n = (n - 1) ~/ 26;
  }
  return s;
}

/// Where each field sits in the Rules tab, read from its header row.
class RuleColumns {
  RuleColumns(List<Object?> header)
      : _h = [for (final h in header) (h?.toString() ?? '').trim().toLowerCase()];
  final List<String> _h;

  int _col(String prefix) => _h.indexWhere((h) => h.startsWith(prefix));

  /// Cells that change a rule's category and mark it as set in the app.
  List<({String range, String value})> updates(int row, String category) => [
        if (_col('category') >= 0) (range: 'Rules!${_colLetter(_col('category'))}$row', value: category),
        if (_col('source') >= 0) (range: 'Rules!${_colLetter(_col('source'))}$row', value: 'Set in app'),
      ];

  List<Object?> newRow(CatRule r, String shortForms, int timesSeen) {
    final row = List<Object?>.filled(_h.length, '');
    void put(String prefix, Object? v) {
      final c = _col(prefix);
      if (c >= 0) row[c] = v;
    }

    put('type', 'Payee');
    put('match', r.match);
    put('direction', directionLabel(r.direction));
    put('category', r.category);
    put('source', r.source);
    put('short', shortForms);
    put('times', timesSeen);
    return row;
  }
}
