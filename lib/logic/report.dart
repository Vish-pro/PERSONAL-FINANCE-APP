// Spending reports: pure calculations over plain values, so they can be
// unit-tested. A report is only its settings ([ReportSpec]); results are
// always computed fresh from the transactions and never stored.

import 'dart:convert';

import 'finance.dart' show dayOf, isSpendingCategory;

/// One spending row: a debit (or a refund credit) in a spending category.
class SpendItem {
  SpendItem({
    required this.date,
    required this.account,
    required this.category,
    required this.description,
    required this.amount,
    this.ref,
    String? merchant,
    String? merchantKey,
  })  : merchant = merchant ?? merchantOf(description, category),
        merchantKey = merchantKey ?? merchantKeyOf(merchant ?? merchantOf(description, category));

  final DateTime date;
  final String account;
  final String category;
  final String description;

  /// Debit minus credit, so a refund in the same category is negative.
  final double amount;

  /// The row this came from, for showing it in lists.
  final Object? ref;

  /// Shop or payee, cleaned from the description, e.g. "Demo Cafe".
  final String merchant;

  /// Groups spelling variants of one merchant together.
  final String merchantKey;

  SpendItem withMerchant(String name, String key) => SpendItem(
        date: date,
        account: account,
        category: category,
        description: description,
        amount: amount,
        ref: ref,
        merchant: name,
        merchantKey: key,
      );
}

/// Payment channels that come before the payee in a description, as in
/// "UPI · DEMO CAFE PRIVATE LIMIT".
const _channels = {
  'upi', 'imps', 'neft', 'rtgs', 'pos', 'card', 'ach', 'ach auto-debit', 'nach', 'ecs',
  'auto-debit', 'autopay', 'debit card', 'credit card', 'net banking', 'netbanking', 'bill pay',
};

const _honorifics = {'mr', 'mrs', 'ms', 'miss', 'dr', 'm/s'};

/// Company words that only add noise; banks cut names at about 20 letters, so
/// cut-off forms ("privat", "limit", "lt") are listed too.
const _companyWords = {
  'private', 'privat', 'priva', 'pvt', 'limited', 'limite', 'limit', 'limi', 'li', 'ltd', 'lt', 'llp', 'll',
  'inc',
  'india', 'co', 'company', 'corp', 'corporation', 'the',
};

String _title(String w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1).toLowerCase();

/// The shop or payee for a description: the part after the payment channel
/// ("UPI · SAMPLE MART" → "Sample Mart"), without honorifics or a note in brackets.
/// Falls back to the description itself, or the category when it's empty.
String merchantOf(String description, [String category = '']) {
  var d = description.trim();
  final parts = d.split(RegExp(r'\s+[·|/]\s+|\s+-\s+'));
  if (parts.length > 1 && _channels.contains(parts.first.toLowerCase())) {
    d = parts.skip(1).join(' ');
  }
  d = d.replaceAll(RegExp(r'\s*\([^)]*\)\s*'), ' ').trim();
  var words = d.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  while (words.length > 1 && _honorifics.contains(words.first.toLowerCase().replaceAll('.', ''))) {
    words = words.sublist(1);
  }
  while (words.length > 1 && _companyWords.contains(words.last.toLowerCase().replaceAll('.', ''))) {
    words = words.sublist(0, words.length - 1);
  }
  if (words.isEmpty) return category.isEmpty ? 'Unknown' : category;
  final allCaps = words.every((w) => w == w.toUpperCase());
  return (allCaps ? words.map(_title) : words).join(' ');
}

/// Lower-case letters and digits only, so "Big Daddy's", "BIG DADDYS" and
/// "Big Daddys" share one key.
String merchantKeyOf(String merchant) => merchant.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// Merges merchants whose key is cut short by the bank ("samplesupermart"
/// and "samplesupermarts") and gives each group its most used name.
List<SpendItem> groupMerchants(List<SpendItem> items, {int minPrefix = 6}) {
  final counts = <String, Map<String, int>>{};
  for (final i in items) {
    final names = counts[i.merchantKey] ??= {};
    names.update(i.merchant, (c) => c + 1, ifAbsent: () => 1);
  }
  final keys = counts.keys.toList()..sort((a, b) => a.length.compareTo(b.length));
  final canon = <String, String>{};
  for (final k in keys) {
    String? into;
    if (k.length >= minPrefix) {
      for (final shorter in keys) {
        if (shorter.length >= k.length) break;
        if (shorter.length >= minPrefix && k.startsWith(shorter)) {
          into = canon[shorter] ?? shorter;
          break;
        }
      }
    }
    canon[k] = into ?? k;
  }
  final names = <String, Map<String, int>>{};
  counts.forEach((k, m) {
    final target = names[canon[k]!] ??= {};
    m.forEach((n, c) => target.update(n, (v) => v + c, ifAbsent: () => c));
  });
  final display = {
    for (final e in names.entries)
      e.key: (e.value.entries.toList()
            ..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : b.key.length.compareTo(a.key.length)))
          .first
          .key,
  };
  return [
    for (final i in items) i.withMerchant(display[canon[i.merchantKey]]!, canon[i.merchantKey]!),
  ];
}

/// Merchants by total spent, largest first: key → (name, total, count).
List<({String key, String name, double total, int count})> merchantTotals(Iterable<SpendItem> items) {
  final m = <String, ({String key, String name, double total, int count})>{};
  for (final i in items) {
    final o = m[i.merchantKey];
    m[i.merchantKey] = (
      key: i.merchantKey,
      name: i.merchant,
      total: (o?.total ?? 0) + i.amount,
      count: (o?.count ?? 0) + 1,
    );
  }
  return m.values.toList()..sort((a, b) => b.total.compareTo(a.total));
}

/// A spending item for one raw row, or null when the row is not spending.
/// Only spending categories count, so transfers, card bill payments, EMIs,
/// income and the like are left out and nothing is counted twice.
SpendItem? toSpendItem({
  required DateTime date,
  required String account,
  required String category,
  required String description,
  required double debit,
  required double credit,
  Object? ref,
}) =>
    !isSpendingCategory(category) || (debit == 0 && credit == 0)
        ? null
        : SpendItem(
            date: date,
            account: account,
            category: category,
            description: description,
            amount: debit - credit,
            ref: ref,
          );

/// Inclusive start, exclusive end, both at midnight.
class DateSpan {
  const DateSpan(this.start, this.end);
  final DateTime start;
  final DateTime end;

  int get days => end.difference(start).inDays;
  bool contains(DateTime t) => !t.isBefore(start) && t.isBefore(end);

  bool get monthAligned =>
      start.day == 1 && end.day == 1 && (end.year * 12 + end.month) > (start.year * 12 + start.month);
  int get months => (end.year * 12 + end.month) - (start.year * 12 + start.month);

  /// The span of the same length just before this one. Whole-month spans
  /// move by whole months, so "June" compares with "May".
  DateSpan previous() {
    if (monthAligned) {
      return DateSpan(DateTime(start.year, start.month - months), start);
    }
    return DateSpan(DateTime(start.year, start.month, start.day - days), start);
  }

  @override
  bool operator ==(Object other) => other is DateSpan && other.start == start && other.end == end;
  @override
  int get hashCode => Object.hash(start, end);
}

enum RangePreset { thisMonth, lastMonth, last3Months, last6Months, thisYear, last12Months, custom }

const rangePresetLabels = <RangePreset, String>{
  RangePreset.thisMonth: 'This month',
  RangePreset.lastMonth: 'Last month',
  RangePreset.last3Months: 'Last 3 months',
  RangePreset.last6Months: 'Last 6 months',
  RangePreset.thisYear: 'This year',
  RangePreset.last12Months: 'Last 12 months',
  RangePreset.custom: 'Pick dates',
};

DateSpan resolvePreset(RangePreset p, DateTime now) {
  final m = DateTime(now.year, now.month);
  final next = DateTime(now.year, now.month + 1);
  switch (p) {
    case RangePreset.thisMonth:
    case RangePreset.custom:
      return DateSpan(m, next);
    case RangePreset.lastMonth:
      return DateSpan(DateTime(now.year, now.month - 1), m);
    case RangePreset.last3Months:
      return DateSpan(DateTime(now.year, now.month - 2), next);
    case RangePreset.last6Months:
      return DateSpan(DateTime(now.year, now.month - 5), next);
    case RangePreset.thisYear:
      return DateSpan(DateTime(now.year), DateTime(now.year + 1));
    case RangePreset.last12Months:
      return DateSpan(DateTime(now.year, now.month - 11), next);
  }
}

enum CompareMode { none, previous, custom }

enum Grouping { auto, day, week, month }

/// What a pivot groups rows or columns by.
enum PivotField { none, category, merchant, account, month, week, day }

/// What each pivot cell shows.
enum PivotValue { sum, count, average }

const pivotFieldLabels = <PivotField, String>{
  PivotField.none: 'Nothing',
  PivotField.category: 'Category',
  PivotField.merchant: 'Shop / payee',
  PivotField.account: 'Account',
  PivotField.month: 'Month',
  PivotField.week: 'Week',
  PivotField.day: 'Day',
};

const pivotValueLabels = <PivotValue, String>{
  PivotValue.sum: 'Total spent',
  PivotValue.count: 'Number of entries',
  PivotValue.average: 'Average per entry',
};

bool isTimeField(PivotField f) => f == PivotField.month || f == PivotField.week || f == PivotField.day;

/// What a report shows. Saved so it can be reopened; the figures never are.
class ReportSpec {
  const ReportSpec({
    this.categories = const {},
    this.accounts = const {},
    this.merchants = const {},
    this.search = '',
    this.preset = RangePreset.thisMonth,
    this.customRange,
    this.compare = CompareMode.none,
    this.compareRange,
    this.grouping = Grouping.auto,
    this.pivotRows = PivotField.category,
    this.pivotCols = PivotField.none,
    this.pivotValue = PivotValue.sum,
  });

  /// Empty means every spending category.
  final Set<String> categories;

  /// Empty means every account.
  final Set<String> accounts;

  /// Merchant keys ([merchantKeyOf]); empty means every shop.
  final Set<String> merchants;

  /// Words to find in the description or merchant; empty means no search.
  final String search;
  final RangePreset preset;
  final DateSpan? customRange;
  final CompareMode compare;
  final DateSpan? compareRange;
  final Grouping grouping;
  final PivotField pivotRows;
  final PivotField pivotCols;
  final PivotValue pivotValue;

  DateSpan range(DateTime now) =>
      preset == RangePreset.custom && customRange != null ? customRange! : resolvePreset(preset, now);

  DateSpan? comparison(DateTime now) => switch (compare) {
        CompareMode.none => null,
        CompareMode.previous => range(now).previous(),
        CompareMode.custom => compareRange,
      };

  ReportSpec copyWith({
    Set<String>? categories,
    Set<String>? accounts,
    Set<String>? merchants,
    String? search,
    RangePreset? preset,
    DateSpan? customRange,
    CompareMode? compare,
    DateSpan? compareRange,
    Grouping? grouping,
    PivotField? pivotRows,
    PivotField? pivotCols,
    PivotValue? pivotValue,
  }) =>
      ReportSpec(
        categories: categories ?? this.categories,
        accounts: accounts ?? this.accounts,
        merchants: merchants ?? this.merchants,
        search: search ?? this.search,
        preset: preset ?? this.preset,
        customRange: customRange ?? this.customRange,
        compare: compare ?? this.compare,
        compareRange: compareRange ?? this.compareRange,
        grouping: grouping ?? this.grouping,
        pivotRows: pivotRows ?? this.pivotRows,
        pivotCols: pivotCols ?? this.pivotCols,
        pivotValue: pivotValue ?? this.pivotValue,
      );

  static String _d(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  static Map<String, String>? _span(DateSpan? s) => s == null ? null : {'start': _d(s.start), 'end': _d(s.end)};
  static DateSpan? _readSpan(Object? o) {
    if (o is! Map) return null;
    final a = DateTime.tryParse('${o['start']}');
    final b = DateTime.tryParse('${o['end']}');
    return a == null || b == null || !b.isAfter(a) ? null : DateSpan(a, b);
  }

  Map<String, Object?> toJson() => {
        'categories': (categories.toList()..sort()),
        'accounts': (accounts.toList()..sort()),
        if (merchants.isNotEmpty) 'merchants': (merchants.toList()..sort()),
        if (search.trim().isNotEmpty) 'search': search.trim(),
        'preset': preset.name,
        'customRange': _span(customRange),
        'compare': compare.name,
        'compareRange': _span(compareRange),
        'grouping': grouping.name,
        'pivotRows': pivotRows.name,
        'pivotCols': pivotCols.name,
        'pivotValue': pivotValue.name,
      };

  factory ReportSpec.fromJson(Map<String, Object?> j) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) =>
        values.firstWhere((v) => v.name == name, orElse: () => fallback);
    return ReportSpec(
      categories: {...((j['categories'] as List?) ?? const []).map((e) => '$e')},
      accounts: {...((j['accounts'] as List?) ?? const []).map((e) => '$e')},
      merchants: {...((j['merchants'] as List?) ?? const []).map((e) => '$e')},
      search: j['search'] is String ? j['search'] as String : '',
      preset: pick(RangePreset.values, j['preset'], RangePreset.thisMonth),
      customRange: _readSpan(j['customRange']),
      compare: pick(CompareMode.values, j['compare'], CompareMode.none),
      compareRange: _readSpan(j['compareRange']),
      grouping: pick(Grouping.values, j['grouping'], Grouping.auto),
      pivotRows: pick(PivotField.values, j['pivotRows'], PivotField.category),
      pivotCols: pick(PivotField.values, j['pivotCols'], PivotField.none),
      pivotValue: pick(PivotValue.values, j['pivotValue'], PivotValue.sum),
    );
  }

  /// Stable identity for de-duplicating saved reports.
  String get key => jsonEncode(toJson());

  @override
  bool operator ==(Object other) => other is ReportSpec && other.key == key;
  @override
  int get hashCode => key.hashCode;
}

/// One bar of the trend chart.
class Bucket {
  Bucket(this.start, this.end, this.label);
  final DateTime start;
  final DateTime end;
  final String label;
  double total = 0;
}

class PeriodResult {
  PeriodResult(this.span, this.items, this.byCategory, this.buckets);
  final DateSpan span;

  /// Newest first.
  final List<SpendItem> items;
  final Map<String, double> byCategory;
  final List<Bucket> buckets;
  late final merchants = merchantTotals(items);
  double get total => byCategory.values.fold(0.0, (s, v) => s + v);
}

class ReportResult {
  ReportResult(this.main, this.other, this.grouping);
  final PeriodResult main;
  final PeriodResult? other;
  final Grouping grouping;

  /// Categories in either period, largest in the main period first.
  List<String> get categories {
    final all = <String>{...main.byCategory.keys, ...?other?.byCategory.keys}.toList();
    all.sort((a, b) {
      final c = (main.byCategory[b] ?? 0).compareTo(main.byCategory[a] ?? 0);
      return c != 0 ? c : (other?.byCategory[b] ?? 0).compareTo(other?.byCategory[a] ?? 0);
    });
    return all;
  }

  /// Change from the comparison period to the main one, as a fraction.
  double? get change {
    final o = other;
    if (o == null || o.total == 0) return null;
    return (main.total - o.total) / o.total;
  }
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String spanLabel(DateSpan s) {
  if (s.monthAligned) {
    final last = DateTime(s.end.year, s.end.month - 1);
    final a = '${_months[s.start.month - 1]} ${s.start.year}';
    if (s.months == 1) return a;
    if (s.start.year == last.year && s.start.month == 1 && s.months == 12) return '${s.start.year}';
    return '$a – ${_months[last.month - 1]} ${last.year}';
  }
  final last = s.end.subtract(const Duration(days: 1));
  String d(DateTime x) => '${x.day} ${_months[x.month - 1]} ${x.year}';
  return s.days == 1 ? d(s.start) : '${d(s.start)} – ${d(last)}';
}

Grouping effectiveGrouping(Grouping g, DateSpan s) {
  if (g != Grouping.auto) return g;
  if (s.days <= 31) return Grouping.day;
  if (s.days <= 92) return Grouping.week;
  return Grouping.month;
}

List<Bucket> bucketsFor(DateSpan s, Grouping g) {
  final out = <Bucket>[];
  switch (g) {
    case Grouping.day:
    case Grouping.auto:
      for (var d = s.start; d.isBefore(s.end); d = DateTime(d.year, d.month, d.day + 1)) {
        out.add(Bucket(d, DateTime(d.year, d.month, d.day + 1), '${d.day}'));
      }
    case Grouping.week:
      var d = DateTime(s.start.year, s.start.month, s.start.day - (s.start.weekday - 1));
      while (d.isBefore(s.end)) {
        final e = DateTime(d.year, d.month, d.day + 7);
        final from = d.isBefore(s.start) ? s.start : d;
        out.add(Bucket(from, e.isAfter(s.end) ? s.end : e, '${from.day} ${_months[from.month - 1]}'));
        d = e;
      }
    case Grouping.month:
      var d = DateTime(s.start.year, s.start.month);
      while (d.isBefore(s.end)) {
        final e = DateTime(d.year, d.month + 1);
        final from = d.isBefore(s.start) ? s.start : d;
        out.add(Bucket(from, e.isAfter(s.end) ? s.end : e,
            s.months > 12 || s.start.year != DateTime(s.end.year, s.end.month - 1).year
                ? "${_months[d.month - 1]} '${(d.year % 100).toString().padLeft(2, '0')}"
                : _months[d.month - 1]));
        d = e;
      }
  }
  return out;
}

bool _matches(SpendItem i, List<String> words) {
  if (words.isEmpty) return true;
  final hay = '${i.description} ${i.merchant}'.toLowerCase();
  final squashed = hay.replaceAll(RegExp(r'[^a-z0-9]'), '');
  return words.every((w) => hay.contains(w) || squashed.contains(w.replaceAll(RegExp(r'[^a-z0-9]'), '')));
}

PeriodResult _period(List<SpendItem> items, ReportSpec spec, DateSpan span, Grouping g) {
  final words = spec.search.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  final picked = <SpendItem>[
    for (final i in items)
      if (span.contains(i.date) &&
          (spec.categories.isEmpty || spec.categories.contains(i.category)) &&
          (spec.accounts.isEmpty || spec.accounts.contains(i.account)) &&
          (spec.merchants.isEmpty || spec.merchants.contains(i.merchantKey)) &&
          _matches(i, words))
        i,
  ]..sort((a, b) => b.date.compareTo(a.date));
  final byCat = <String, double>{};
  for (final i in picked) {
    byCat.update(i.category, (v) => v + i.amount, ifAbsent: () => i.amount);
  }
  byCat.removeWhere((_, v) => v <= 0);
  final buckets = bucketsFor(span, g);
  var b = 0;
  for (final i in picked.reversed) {
    final day = dayOf(i.date);
    while (b < buckets.length - 1 && !day.isBefore(buckets[b].end)) {
      b++;
    }
    if (buckets.isNotEmpty) buckets[b].total += i.amount;
  }
  for (final x in buckets) {
    if (x.total < 0) x.total = 0;
  }
  return PeriodResult(span, picked, byCat, buckets);
}

ReportResult runReport(List<SpendItem> items, ReportSpec spec, DateTime now) {
  final main = spec.range(now);
  final g = effectiveGrouping(spec.grouping, main);
  final cmp = spec.comparison(now);
  return ReportResult(
    _period(items, spec, main, g),
    cmp == null ? null : _period(items, spec, cmp, g),
    g,
  );
}

/// A short title, for example "Food & dining · Jun 2026 vs May 2026".
String reportTitle(ReportSpec spec, DateTime now, {Map<String, String> merchantNames = const {}}) {
  final shops = spec.merchants.isEmpty
      ? ''
      : spec.merchants.length <= 2
          ? '${(spec.merchants.map((k) => merchantNames[k] ?? k).toList()..sort()).join(' + ')} · '
          : '${spec.merchants.length} shops · ';
  final find = spec.search.trim().isEmpty ? '' : ' · "${spec.search.trim()}"';
  final cats = spec.categories.isEmpty && spec.merchants.isNotEmpty
      ? ''
      : spec.categories.isEmpty
      ? 'All spending'
      : spec.categories.length <= 2
          ? (spec.categories.toList()..sort()).join(' + ')
          : '${spec.categories.length} categories';
  final acc = spec.accounts.isEmpty ? '' : ' · ${spec.accounts.length == 1 ? spec.accounts.first : '${spec.accounts.length} accounts'}';
  final cmp = spec.comparison(now);
  final head = cats.isEmpty ? shops.replaceAll(RegExp(r' · $'), '') : '$shops$cats';
  return '$head$find$acc · ${spanLabel(spec.range(now))}${cmp == null ? '' : ' vs ${spanLabel(cmp)}'}';
}

/// Spending grouped by calendar month, newest month first.
class MonthGroup {
  MonthGroup(this.month, this.items);
  final DateTime month;
  final List<SpendItem> items;
  double get total => items.fold(0.0, (s, i) => s + i.amount);
  Map<String, double> get byCategory {
    final m = <String, double>{};
    for (final i in items) {
      m.update(i.category, (v) => v + i.amount, ifAbsent: () => i.amount);
    }
    m.removeWhere((_, v) => v <= 0);
    return Map.fromEntries(m.entries.toList()..sort((a, b) => b.value.compareTo(a.value)));
  }
}

List<MonthGroup> byMonth(List<SpendItem> items) {
  final map = <DateTime, List<SpendItem>>{};
  for (final i in items) {
    (map[DateTime(i.date.year, i.date.month)] ??= []).add(i);
  }
  final keys = map.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final k in keys) MonthGroup(k, map[k]!..sort((a, b) => b.date.compareTo(a.date))),
  ];
}

/// CSV of the report's rows, one line per spending item.
String reportCsv(ReportResult r) {
  String q(String s) => '"${s.replaceAll('"', '""')}"';
  final b = StringBuffer('Period,Date,Account,Category,Merchant,Description,Amount\n');
  void add(PeriodResult p) {
    final label = spanLabel(p.span);
    for (final i in p.items.reversed) {
      b.writeln([
        q(label),
        ReportSpec._d(i.date),
        q(i.account),
        q(i.category),
        q(i.merchant),
        q(i.description),
        i.amount.toStringAsFixed(2),
      ].join(','));
    }
  }

  add(r.main);
  if (r.other != null) add(r.other!);
  return b.toString();
}

/// A report's settings kept on this device so it can be reopened. Only the
/// settings are kept; figures are worked out again each time.
class SavedReport {
  const SavedReport(this.spec, {required this.usedAt, this.pinned = false});
  final ReportSpec spec;
  final DateTime usedAt;
  final bool pinned;

  Map<String, Object?> toJson() =>
      {'spec': spec.toJson(), 'usedAt': usedAt.toIso8601String(), 'pinned': pinned};

  static SavedReport? fromJson(Object? o) {
    if (o is! Map || o['spec'] is! Map) return null;
    return SavedReport(
      ReportSpec.fromJson(Map<String, Object?>.from(o['spec'] as Map)),
      usedAt: DateTime.tryParse('${o['usedAt']}') ?? DateTime.fromMillisecondsSinceEpoch(0),
      pinned: o['pinned'] == true,
    );
  }
}

/// Pinned first, then most recently used.
List<SavedReport> decodeSavedReports(String? raw) {
  if (raw == null || raw.isEmpty) return [];
  try {
    final list = jsonDecode(raw);
    if (list is! List) return [];
    return _ordered([for (final o in list) ?SavedReport.fromJson(o)]);
  } on FormatException {
    return [];
  }
}

String encodeSavedReports(List<SavedReport> list) =>
    jsonEncode([for (final r in list) r.toJson()]);

List<SavedReport> _ordered(List<SavedReport> list) => list
  ..sort((a, b) => a.pinned != b.pinned ? (a.pinned ? -1 : 1) : b.usedAt.compareTo(a.usedAt));

/// Moves [spec] to the top of the recent list; keeps every pinned report and
/// at most [keepRecent] unpinned ones.
List<SavedReport> recordReportUse(List<SavedReport> list, ReportSpec spec, DateTime now,
    {int keepRecent = 15}) {
  final old = list.where((r) => r.spec == spec).firstOrNull;
  final rest = list.where((r) => r.spec != spec).toList();
  final updated = _ordered([SavedReport(spec, usedAt: now, pinned: old?.pinned ?? false), ...rest]);
  var unpinned = 0;
  return [
    for (final r in updated)
      if (r.pinned || ++unpinned <= keepRecent) r,
  ];
}

List<SavedReport> setReportPinned(List<SavedReport> list, ReportSpec spec, bool pinned, DateTime now) {
  final found = list.any((r) => r.spec == spec);
  return _ordered([
    for (final r in list)
      r.spec == spec ? SavedReport(r.spec, usedAt: r.usedAt, pinned: pinned) : r,
    if (!found) SavedReport(spec, usedAt: now, pinned: pinned),
  ]);
}

List<SavedReport> removeSavedReport(List<SavedReport> list, ReportSpec spec) =>
    [for (final r in list) if (r.spec != spec) r];


// ---------------------------------------------------------------------------
// Pivot

class PivotCell {
  final List<SpendItem> items = [];
  double sum = 0;
  int get count => items.length;
  double value(PivotValue v) => switch (v) {
        PivotValue.sum => sum,
        PivotValue.count => count.toDouble(),
        PivotValue.average => count == 0 ? 0 : sum / count,
      };
  void add(SpendItem i) {
    items.add(i);
    sum += i.amount;
  }
}

class PivotHeader {
  const PivotHeader(this.key, this.label);
  final String key;
  final String label;
}

const pivotOtherKey = '\u0000other';
const pivotTotalKey = '\u0000total';

class PivotResult {
  PivotResult({
    required this.rowsField,
    required this.colsField,
    required this.value,
    required this.rows,
    required this.cols,
    required this.cells,
    required this.rowTotals,
    required this.colTotals,
    required this.total,
  });

  final PivotField rowsField;
  final PivotField colsField;
  final PivotValue value;
  final List<PivotHeader> rows;

  /// Empty when there is no column field.
  final List<PivotHeader> cols;
  final Map<String, Map<String, PivotCell>> cells;
  final Map<String, PivotCell> rowTotals;
  final Map<String, PivotCell> colTotals;
  final PivotCell total;

  PivotCell? cell(String row, String col) => cells[row]?[col];
  double rowValue(String row) => rowTotals[row]?.value(value) ?? 0;
}

const _mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

PivotHeader _headerFor(SpendItem i, PivotField f) {
  final d = i.date;
  String two(int n) => n.toString().padLeft(2, '0');
  switch (f) {
    case PivotField.none:
      return const PivotHeader(pivotTotalKey, 'Total');
    case PivotField.category:
      return PivotHeader(i.category, i.category);
    case PivotField.merchant:
      return PivotHeader(i.merchantKey, i.merchant);
    case PivotField.account:
      return PivotHeader(i.account, i.account);
    case PivotField.month:
      return PivotHeader('${d.year}-${two(d.month)}', '${_mon[d.month - 1]} ${d.year}');
    case PivotField.week:
      final m = DateTime(d.year, d.month, d.day - (d.weekday - 1));
      return PivotHeader('${m.year}-${two(m.month)}-${two(m.day)}', '${m.day} ${_mon[m.month - 1]} ${m.year}');
    case PivotField.day:
      return PivotHeader('${d.year}-${two(d.month)}-${two(d.day)}', '${d.day} ${_mon[d.month - 1]} ${d.year}');
  }
}

/// Groups [items] by [spec]'s rows and columns. Time fields run in date
/// order; others run largest first. Past [maxCols] columns, the smallest go
/// into one "Other" column. Rows are never cut.
PivotResult runPivot(List<SpendItem> items, ReportSpec spec, {int maxCols = 12}) {
  final rowsField = spec.pivotRows == PivotField.none ? PivotField.category : spec.pivotRows;
  final colsField = spec.pivotCols == rowsField ? PivotField.none : spec.pivotCols;
  final rowLabels = <String, String>{};
  final colLabels = <String, String>{};
  final rowTotals = <String, PivotCell>{};
  final colTotals = <String, PivotCell>{};
  final total = PivotCell();
  for (final i in items) {
    final r = _headerFor(i, rowsField);
    rowLabels[r.key] = r.label;
    (rowTotals[r.key] ??= PivotCell()).add(i);
    total.add(i);
    if (colsField != PivotField.none) {
      final c = _headerFor(i, colsField);
      colLabels[c.key] = c.label;
      (colTotals[c.key] ??= PivotCell()).add(i);
    }
  }

  List<String> order(Map<String, PivotCell> totals, PivotField f) {
    final keys = totals.keys.toList();
    if (isTimeField(f)) return keys..sort();
    return keys
      ..sort((a, b) {
        final c = totals[b]!.sum.compareTo(totals[a]!.sum);
        return c != 0 ? c : a.compareTo(b);
      });
  }

  final rowKeys = order(rowTotals, rowsField);
  var colKeys = colsField == PivotField.none ? <String>[] : order(colTotals, colsField);
  Set<String> folded = {};
  if (colKeys.length > maxCols) {
    final keep = isTimeField(colsField)
        ? colKeys.sublist(colKeys.length - (maxCols - 1)) // latest periods
        : colKeys.take(maxCols - 1).toList();
    folded = colKeys.where((k) => !keep.contains(k)).toSet();
    final other = PivotCell();
    for (final k in folded) {
      for (final i in colTotals[k]!.items) {
        other.add(i);
      }
    }
    colTotals[pivotOtherKey] = other;
    colLabels[pivotOtherKey] = isTimeField(colsField) ? 'Earlier' : 'Other';
    colKeys = isTimeField(colsField) ? [pivotOtherKey, ...keep] : [...keep, pivotOtherKey];
  }

  final cells = <String, Map<String, PivotCell>>{};
  if (colsField != PivotField.none) {
    for (final i in items) {
      final r = _headerFor(i, rowsField).key;
      var c = _headerFor(i, colsField).key;
      if (folded.contains(c)) c = pivotOtherKey;
      ((cells[r] ??= {})[c] ??= PivotCell()).add(i);
    }
  }

  return PivotResult(
    rowsField: rowsField,
    colsField: colsField,
    value: spec.pivotValue,
    rows: [for (final k in rowKeys) PivotHeader(k, rowLabels[k]!)],
    cols: [for (final k in colKeys) PivotHeader(k, colLabels[k]!)],
    cells: cells,
    rowTotals: rowTotals,
    colTotals: colTotals,
    total: total,
  );
}

/// The pivot as CSV: one row per pivot row, a column per pivot column, and
/// a total. Amounts as plain numbers; counts as whole numbers.
String pivotCsv(PivotResult p) {
  String q(String s) => '"${s.replaceAll('"', '""')}"';
  String n(PivotCell? c) {
    final v = c?.value(p.value) ?? 0;
    return p.value == PivotValue.count ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  }

  final b = StringBuffer()
    ..writeln([
      q('${pivotFieldLabels[p.rowsField]} (${pivotValueLabels[p.value]})'),
      for (final c in p.cols) q(c.label),
      q('Total'),
    ].join(','));
  for (final r in p.rows) {
    b.writeln([q(r.label), for (final c in p.cols) n(p.cell(r.key, c.key)), n(p.rowTotals[r.key])].join(','));
  }
  b.writeln([q('Total'), for (final c in p.cols) n(p.colTotals[c.key]), n(p.total)].join(','));
  return b.toString();
}
