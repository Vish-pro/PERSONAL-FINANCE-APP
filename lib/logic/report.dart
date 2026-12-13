// Spending reports: pure calculations over plain values, so they can be
// unit-tested. A report is only its settings ([ReportSpec]); results are
// always computed fresh from the transactions and never stored.

import 'dart:convert';

import 'finance.dart' show dayOf, isSpendingCategory;

/// One spending row: a debit (or a refund credit) in a spending category.
class SpendItem {
  const SpendItem({
    required this.date,
    required this.account,
    required this.category,
    required this.description,
    required this.amount,
    this.ref,
  });

  final DateTime date;
  final String account;
  final String category;
  final String description;

  /// Debit minus credit, so a refund in the same category is negative.
  final double amount;

  /// The row this came from, for showing it in lists.
  final Object? ref;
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

/// What a report shows. Saved so it can be reopened; the figures never are.
class ReportSpec {
  const ReportSpec({
    this.categories = const {},
    this.accounts = const {},
    this.preset = RangePreset.thisMonth,
    this.customRange,
    this.compare = CompareMode.none,
    this.compareRange,
    this.grouping = Grouping.auto,
  });

  /// Empty means every spending category.
  final Set<String> categories;

  /// Empty means every account.
  final Set<String> accounts;
  final RangePreset preset;
  final DateSpan? customRange;
  final CompareMode compare;
  final DateSpan? compareRange;
  final Grouping grouping;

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
    RangePreset? preset,
    DateSpan? customRange,
    CompareMode? compare,
    DateSpan? compareRange,
    Grouping? grouping,
  }) =>
      ReportSpec(
        categories: categories ?? this.categories,
        accounts: accounts ?? this.accounts,
        preset: preset ?? this.preset,
        customRange: customRange ?? this.customRange,
        compare: compare ?? this.compare,
        compareRange: compareRange ?? this.compareRange,
        grouping: grouping ?? this.grouping,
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
        'preset': preset.name,
        'customRange': _span(customRange),
        'compare': compare.name,
        'compareRange': _span(compareRange),
        'grouping': grouping.name,
      };

  factory ReportSpec.fromJson(Map<String, Object?> j) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) =>
        values.firstWhere((v) => v.name == name, orElse: () => fallback);
    return ReportSpec(
      categories: {...((j['categories'] as List?) ?? const []).map((e) => '$e')},
      accounts: {...((j['accounts'] as List?) ?? const []).map((e) => '$e')},
      preset: pick(RangePreset.values, j['preset'], RangePreset.thisMonth),
      customRange: _readSpan(j['customRange']),
      compare: pick(CompareMode.values, j['compare'], CompareMode.none),
      compareRange: _readSpan(j['compareRange']),
      grouping: pick(Grouping.values, j['grouping'], Grouping.auto),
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

PeriodResult _period(List<SpendItem> items, ReportSpec spec, DateSpan span, Grouping g) {
  final picked = <SpendItem>[
    for (final i in items)
      if (span.contains(i.date) &&
          (spec.categories.isEmpty || spec.categories.contains(i.category)) &&
          (spec.accounts.isEmpty || spec.accounts.contains(i.account)))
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
String reportTitle(ReportSpec spec, DateTime now) {
  final cats = spec.categories.isEmpty
      ? 'All spending'
      : spec.categories.length <= 2
          ? (spec.categories.toList()..sort()).join(' + ')
          : '${spec.categories.length} categories';
  final acc = spec.accounts.isEmpty ? '' : ' · ${spec.accounts.length == 1 ? spec.accounts.first : '${spec.accounts.length} accounts'}';
  final cmp = spec.comparison(now);
  return '$cats$acc · ${spanLabel(spec.range(now))}${cmp == null ? '' : ' vs ${spanLabel(cmp)}'}';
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
  final b = StringBuffer('Period,Date,Account,Category,Description,Amount\n');
  void add(PeriodResult p) {
    final label = spanLabel(p.span);
    for (final i in p.items.reversed) {
      b.writeln([
        q(label),
        ReportSpec._d(i.date),
        q(i.account),
        q(i.category),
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
