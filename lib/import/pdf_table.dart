import '../logic/statement.dart' show detectColumns, parseStatementDate;

/// A word on a PDF page. PDF coordinates: [top] is above [bottom].
class PdfWord {
  const PdfWord(this.text, this.left, this.top, this.right, this.bottom, {this.page = 1});

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final int page;

  double get height => (top - bottom).abs();
  double get midY => (top + bottom) / 2;
  double get midX => (left + right) / 2;
}

/// Words that sit on one printed line, split into cells where the gap
/// between words is wide.
class _Line {
  _Line(this.page, this.words);

  final int page;
  final List<PdfWord> words;

  double get top => words.map((w) => w.top).reduce((a, b) => a > b ? a : b);
  double get bottom => words.map((w) => w.bottom).reduce((a, b) => a < b ? a : b);

  List<_Cell> cells() {
    final sorted = [...words]..sort((a, b) => a.left.compareTo(b.left));
    final out = <_Cell>[];
    for (final w in sorted) {
      final gap = out.isEmpty ? double.infinity : w.left - out.last.right;
      if (gap > w.height * 0.9) {
        out.add(_Cell(w.text, w.left, w.right));
      } else {
        final last = out.removeLast();
        out.add(_Cell('${last.text} ${w.text}', last.left, w.right > last.right ? w.right : last.right));
      }
    }
    return out;
  }

  String get text => cells().map((c) => c.text).join(' ');
}

class _Cell {
  const _Cell(this.text, this.left, this.right);

  final String text;
  final double left;
  final double right;

  double get mid => (left + right) / 2;
}

List<_Line> _lines(List<PdfWord> words) {
  final sorted = [...words]
    ..sort((a, b) {
      final p = a.page.compareTo(b.page);
      if (p != 0) return p;
      final y = b.midY.compareTo(a.midY);
      return y != 0 ? y : a.left.compareTo(b.left);
    });
  final lines = <_Line>[];
  for (final w in sorted) {
    if (w.text.trim().isEmpty) continue;
    final last = lines.isEmpty ? null : lines.last;
    final tol = w.height * 0.5;
    if (last != null && last.page == w.page && (last.words.last.midY - w.midY).abs() <= tol) {
      last.words.add(w);
    } else {
      lines.add(_Line(w.page, [w]));
    }
  }
  return lines;
}

/// Rebuilds a statement table from the words of a PDF.
///
/// Finds the header line (Date, Narration, Withdrawal, ...), takes each
/// header cell's position as a column, and puts every later line's cells
/// in the column they sit under. A line with no date that sits right under
/// a transaction and only has narration text is the narration wrapping onto
/// a second line, so it is joined to the line above. Repeated headers on
/// later pages are dropped. Lines above the header are kept as single-cell
/// rows so the bank and account number can still be found.
List<List<String>> pdfWordsToTable(List<PdfWord> words) {
  final lines = _lines(words);
  int headerAt = -1;
  List<_Cell> header = const [];
  for (var i = 0; i < lines.length; i++) {
    final cells = lines[i].cells();
    if (detectColumns(cells.map((c) => c.text).toList()) != null) {
      headerAt = i;
      header = cells;
      break;
    }
  }
  if (headerAt < 0) {
    return [for (final l in lines) l.cells().map((c) => c.text).toList()];
  }
  final headerTexts = header.map((c) => c.text).toList();
  final map = detectColumns(headerTexts)!;
  final narrationCol = map.narration;

  // Column bounds: each header cell owns the span up to the next header cell.
  int columnOf(_Cell c) {
    var best = -1;
    var bestOverlap = 0.0;
    for (var i = 0; i < header.length; i++) {
      final lo = i == 0 ? double.negativeInfinity : (header[i - 1].right + header[i].left) / 2;
      final hi = i == header.length - 1 ? double.infinity : (header[i].right + header[i + 1].left) / 2;
      final overlap = (c.right < hi ? c.right : hi) - (c.left > lo ? c.left : lo);
      if (overlap > bestOverlap) {
        bestOverlap = overlap;
        best = i;
      }
    }
    if (best >= 0) return best;
    var nearest = 0;
    for (var i = 1; i < header.length; i++) {
      if ((header[i].mid - c.mid).abs() < (header[nearest].mid - c.mid).abs()) nearest = i;
    }
    return nearest;
  }

  final table = <List<String>>[
    for (final l in lines.take(headerAt)) [l.text],
    headerTexts,
  ];
  List<String>? lastRow;
  _Line? lastLine;
  for (final l in lines.skip(headerAt + 1)) {
    final cells = l.cells();
    final texts = cells.map((c) => c.text).toList();
    if (detectColumns(texts) != null) {
      lastRow = null; // header repeated on a new page
      continue;
    }
    final row = List<String>.filled(header.length, '');
    for (final c in cells) {
      final col = columnOf(c);
      row[col] = row[col].isEmpty ? c.text : '${row[col]} ${c.text}';
    }
    final hasDate = parseStatementDate(row[map.date]) != null;
    if (hasDate) {
      table.add(row);
      lastRow = row;
      lastLine = l;
      continue;
    }
    // Wrapped text stays inside its column; a footer or note starts at the
    // page margin instead.
    final onlyText =
        [
          for (var i = 0; i < row.length; i++)
            if (row[i].isNotEmpty) i,
        ].every((i) => i == narrationCol || i == map.ref) &&
        cells.every((c) => c.left >= header[columnOf(c)].left - _slack(l));
    final close = lastLine != null && lastLine.page == l.page && (lastLine.bottom - l.top) < (l.top - l.bottom) * 1.6;
    if (lastRow != null && onlyText && close) {
      for (var i = 0; i < row.length; i++) {
        if (row[i].isEmpty) continue;
        // Structured narrations (UPI-..., .../UPI/...) wrap mid-word at a
        // fixed width, so they join without a space; plain text gets one.
        final prev = lastRow[i];
        final structured = RegExp(r'^UPI-|/UPI/', caseSensitive: false).hasMatch(prev);
        final joiner = i == narrationCol && !structured && !prev.endsWith('-') && !prev.endsWith('/') ? ' ' : '';
        lastRow[i] = prev.isEmpty ? row[i] : '$prev$joiner${row[i]}';
      }
      lastLine = l;
    } else {
      table.add(row);
      lastRow = null;
      lastLine = null;
    }
  }
  return table;
}

/// How far left of its header a wrapped line may start: about one letter.
double _slack(_Line l) => l.words.first.height * 0.8;
