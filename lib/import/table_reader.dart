import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// Reads the first sheet of a bank statement file into rows of cells.
///
/// Handles .xlsx, old binary .xls, and the text files banks often save with
/// an .xls name (tab-separated or an HTML table), plus .csv and .txt.
/// Cells are [String], [num] or null. Dates stay as the bank wrote them:
/// text, or an Excel serial number.
List<List<Object?>> readTable(Uint8List bytes) {
  if (bytes.length >= 8 && bytes[0] == 0xD0 && bytes[1] == 0xCF && bytes[2] == 0x11 && bytes[3] == 0xE0) {
    return readXls(bytes);
  }
  if (bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
    return readXlsx(bytes);
  }
  final text = _decodeText(bytes);
  if (RegExp(r'<\s*(table|tr)\b', caseSensitive: false).hasMatch(text)) return readHtmlTable(text);
  return readDelimited(text);
}

class TableReadError implements Exception {
  TableReadError(this.message);
  final String message;
  @override
  String toString() => message;
}

String _decodeText(Uint8List bytes) {
  var b = bytes;
  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) b = b.sublist(3);
  if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) {
    final codes = <int>[for (var i = 2; i + 1 < b.length; i += 2) b[i] | (b[i + 1] << 8)];
    return String.fromCharCodes(codes);
  }
  try {
    return utf8.decode(b);
  } on FormatException {
    return latin1.decode(b);
  }
}

// ---------------------------------------------------------------- text

/// CSV, tab, semicolon or pipe separated text; quotes as in RFC 4180.
List<List<Object?>> readDelimited(String text) {
  final lines = text.split(RegExp(r'\r\n|\n|\r'));
  final sample = lines.take(40).join('\n');
  int count(String c) => c.allMatches(sample).length;
  final sep = (<String>[',', '\t', ';', '|']..sort((a, b) => count(b).compareTo(count(a)))).first;
  final rows = <List<Object?>>[];
  var row = <Object?>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (quoted) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(ch);
      }
    } else if (ch == '"' && cell.toString().trim().isEmpty) {
      cell.clear();
      quoted = true;
    } else if (ch == sep) {
      row.add(cell.toString().trim());
      cell.clear();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString().trim());
      cell.clear();
      rows.add(row);
      row = <Object?>[];
    } else {
      cell.write(ch);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString().trim());
    rows.add(row);
  }
  return rows;
}

List<List<Object?>> readHtmlTable(String html) {
  String clean(String s) => s
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll(RegExp(r'&#(\d+);'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return [
    for (final tr in RegExp(r'<tr\b[^>]*>(.*?)</tr>', caseSensitive: false, dotAll: true).allMatches(html))
      [
        for (final td in RegExp(r'<t[dh]\b[^>]*>(.*?)</t[dh]>', caseSensitive: false, dotAll: true).allMatches(tr[1]!))
          clean(td[1]!),
      ],
  ];
}

// ---------------------------------------------------------------- xlsx

List<List<Object?>> readXlsx(Uint8List bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  String? file(String name) {
    final f = zip.findFile(name);
    return f == null ? null : utf8.decode(f.content);
  }

  final shared = <String>[];
  final sst = file('xl/sharedStrings.xml');
  if (sst != null) {
    for (final si in XmlDocument.parse(sst).findAllElements('si')) {
      shared.add(si.findAllElements('t').map((t) => t.innerText).join());
    }
  }
  var sheetPath = 'xl/worksheets/sheet1.xml';
  final wb = file('xl/workbook.xml');
  final rels = file('xl/_rels/workbook.xml.rels');
  if (wb != null && rels != null) {
    final first = XmlDocument.parse(wb).findAllElements('sheet').firstOrNull;
    final rid = first?.attributes.where((a) => a.name.local == 'id').firstOrNull?.value;
    for (final r in XmlDocument.parse(rels).findAllElements('Relationship')) {
      if (r.getAttribute('Id') == rid) {
        final t = r.getAttribute('Target') ?? '';
        sheetPath = t.startsWith('/') ? t.substring(1) : 'xl/$t';
      }
    }
  }
  final sheet =
      file(sheetPath) ??
      zip.files
          .where((f) => f.name.startsWith('xl/worksheets/') && f.name.endsWith('.xml'))
          .map((f) => utf8.decode(f.content))
          .firstOrNull;
  if (sheet == null) throw TableReadError('This Excel file has no sheet in it.');

  final rows = <int, Map<int, Object?>>{};
  var nextRow = 0;
  for (final r in XmlDocument.parse(sheet).findAllElements('row')) {
    final rowIndex = (int.tryParse(r.getAttribute('r') ?? '') ?? nextRow + 1) - 1;
    nextRow = rowIndex + 1;
    final cells = rows[rowIndex] = {};
    var nextCol = 0;
    for (final c in r.findElements('c')) {
      final ref = c.getAttribute('r');
      final col = ref == null ? nextCol : _colIndex(ref);
      nextCol = col + 1;
      final type = c.getAttribute('t');
      final v = c.findElements('v').firstOrNull?.innerText;
      Object? value;
      switch (type) {
        case 's':
          final i = int.tryParse(v ?? '');
          value = i != null && i < shared.length ? shared[i] : null;
        case 'inlineStr':
          value = c.findAllElements('t').map((t) => t.innerText).join();
        case 'str' || 'e':
          value = v;
        case 'b':
          value = v == '1' ? 'TRUE' : 'FALSE';
        default:
          value = v == null ? null : (num.tryParse(v) ?? v);
      }
      cells[col] = value;
    }
  }
  return _dense(rows);
}

int _colIndex(String ref) {
  var n = 0;
  for (final ch in ref.codeUnits) {
    if (ch < 65 || ch > 90) break;
    n = n * 26 + (ch - 64);
  }
  return n - 1;
}

List<List<Object?>> _dense(Map<int, Map<int, Object?>> rows) {
  if (rows.isEmpty) return const [];
  final last = rows.keys.reduce((a, b) => a > b ? a : b);
  return [
    for (var r = 0; r <= last; r++)
      () {
        final m = rows[r];
        if (m == null || m.isEmpty) return <Object?>[];
        final width = m.keys.reduce((a, b) => a > b ? a : b) + 1;
        return [for (var c = 0; c < width; c++) m[c]];
      }(),
  ];
}

// ---------------------------------------------------------------- xls

/// Old binary Excel (BIFF8 inside a compound file). Reads the first sheet's
/// text, numbers and formula results.
List<List<Object?>> readXls(Uint8List bytes) {
  final stream = _CompoundFile(bytes).stream(const ['Workbook', 'Book']);
  if (stream == null) throw TableReadError('This .xls file has no workbook in it.');
  return _Biff(stream).firstSheet();
}

class _CompoundFile {
  _CompoundFile(this.b) : bd = ByteData.sublistView(b) {
    sectorSize = 1 << bd.getUint16(30, Endian.little);
    miniSectorSize = 1 << bd.getUint16(32, Endian.little);
    final fatSectors = bd.getUint32(44, Endian.little);
    final dirStart = bd.getUint32(48, Endian.little);
    miniCutoff = bd.getUint32(56, Endian.little);
    final miniFatStart = bd.getUint32(60, Endian.little);
    var difatStart = bd.getUint32(68, Endian.little);
    final difat = <int>[for (var i = 0; i < 109; i++) bd.getUint32(76 + i * 4, Endian.little)];
    var guard = 0;
    while (difatStart < 0xFFFFFFFA && guard++ < 10000) {
      final off = _offset(difatStart);
      final per = sectorSize ~/ 4 - 1;
      for (var i = 0; i < per; i++) {
        difat.add(bd.getUint32(off + i * 4, Endian.little));
      }
      difatStart = bd.getUint32(off + per * 4, Endian.little);
    }
    for (final s in difat.take(fatSectors)) {
      if (s >= 0xFFFFFFFA) continue;
      final off = _offset(s);
      for (var i = 0; i < sectorSize ~/ 4 && off + i * 4 + 4 <= b.length; i++) {
        fat.add(bd.getUint32(off + i * 4, Endian.little));
      }
    }
    final dir = _chain(dirStart, fat, sectorSize, _offset);
    for (var i = 0; i + 128 <= dir.length; i += 128) {
      final e = ByteData.sublistView(dir, i, i + 128);
      final nameLen = e.getUint16(64, Endian.little);
      final name = String.fromCharCodes([
        for (var j = 0; j + 1 < nameLen - 2 && j < 64; j += 2) e.getUint16(j, Endian.little),
      ]);
      entries.add((
        name: name,
        type: e.getUint8(66),
        start: e.getUint32(116, Endian.little),
        size: e.getUint32(120, Endian.little),
      ));
    }
    if (miniFatStart < 0xFFFFFFFA) {
      final mf = _chain(miniFatStart, fat, sectorSize, _offset);
      final mfd = ByteData.sublistView(mf);
      for (var i = 0; i + 4 <= mf.length; i += 4) {
        miniFat.add(mfd.getUint32(i, Endian.little));
      }
    }
    final root = entries.where((e) => e.type == 5).firstOrNull;
    if (root != null) miniStream = _chain(root.start, fat, sectorSize, _offset);
  }

  final Uint8List b;
  final ByteData bd;
  late final int sectorSize;
  late final int miniSectorSize;
  late final int miniCutoff;
  final fat = <int>[];
  final miniFat = <int>[];
  Uint8List miniStream = Uint8List(0);
  final entries = <({String name, int type, int start, int size})>[];

  int _offset(int sector) => (sector + 1) * sectorSize;

  Uint8List _chain(int start, List<int> table, int size, int Function(int) offset, [Uint8List? source]) {
    final src = source ?? b;
    final out = BytesBuilder(copy: false);
    var s = start;
    var guard = 0;
    while (s < 0xFFFFFFFA && s < table.length + 1 && guard++ < 1 << 20) {
      final off = offset(s);
      if (off < 0 || off >= src.length) break;
      out.add(Uint8List.sublistView(src, off, (off + size).clamp(0, src.length)));
      if (s >= table.length) break;
      s = table[s];
    }
    return out.toBytes();
  }

  Uint8List? stream(List<String> names) {
    for (final n in names) {
      final e = entries.where((x) => x.type == 2 && x.name == n).firstOrNull;
      if (e == null) continue;
      final data = e.size < miniCutoff
          ? _chain(e.start, miniFat, miniSectorSize, (s) => s * miniSectorSize, miniStream)
          : _chain(e.start, fat, sectorSize, _offset);
      return Uint8List.sublistView(data, 0, e.size.clamp(0, data.length));
    }
    return null;
  }
}

class _Biff {
  _Biff(this.b) : bd = ByteData.sublistView(b);
  final Uint8List b;
  final ByteData bd;

  List<List<Object?>> firstSheet() {
    final sst = <String>[];
    final rows = <int, Map<int, Object?>>{};
    var pos = 0;
    var sheetsSeen = 0;
    var inSheet = false;
    int? pendingRow, pendingCol;
    while (pos + 4 <= b.length) {
      final type = bd.getUint16(pos, Endian.little);
      final len = bd.getUint16(pos + 2, Endian.little);
      final start = pos + 4;
      if (start + len > b.length) break;
      // Gather CONTINUE records for SST.
      if (type == 0x00FC) {
        final parts = <Uint8List>[Uint8List.sublistView(b, start, start + len)];
        var next = start + len;
        while (next + 4 <= b.length && bd.getUint16(next, Endian.little) == 0x003C) {
          final l = bd.getUint16(next + 2, Endian.little);
          parts.add(Uint8List.sublistView(b, next + 4, next + 4 + l));
          next += 4 + l;
        }
        sst.addAll(_readSst(parts));
        pos = next;
        continue;
      }
      final d = ByteData.sublistView(b, start, start + len);
      void put(int r, int c, Object? v) => (rows[r] ??= {})[c] = v;
      switch (type) {
        case 0x0809: // BOF
          if (len >= 4 && d.getUint16(2, Endian.little) == 0x0010) {
            sheetsSeen++;
            inSheet = sheetsSeen == 1;
          }
        case 0x000A: // EOF
          if (inSheet) return _dense(rows);
        case 0x00FD when inSheet && len >= 10: // LABELSST
          final i = d.getUint32(6, Endian.little);
          put(d.getUint16(0, Endian.little), d.getUint16(2, Endian.little), i < sst.length ? sst[i] : null);
        case 0x0203 when inSheet && len >= 14: // NUMBER
          put(d.getUint16(0, Endian.little), d.getUint16(2, Endian.little), d.getFloat64(6, Endian.little));
        case 0x027E when inSheet && len >= 10: // RK
          put(d.getUint16(0, Endian.little), d.getUint16(2, Endian.little), _rk(d.getUint32(6, Endian.little)));
        case 0x00BD when inSheet && len >= 6: // MULRK
          final r = d.getUint16(0, Endian.little);
          var c = d.getUint16(2, Endian.little);
          for (var o = 4; o + 6 <= len - 2; o += 6) {
            put(r, c++, _rk(d.getUint32(o + 2, Endian.little)));
          }
        case 0x0204 when inSheet && len >= 8: // LABEL
          put(
            d.getUint16(0, Endian.little),
            d.getUint16(2, Endian.little),
            _string(Uint8List.sublistView(b, start + 6, start + len), 0, wide16: true).$1,
          );
        case 0x0006 when inSheet && len >= 20: // FORMULA
          final r = d.getUint16(0, Endian.little), c = d.getUint16(2, Endian.little);
          if (d.getUint16(12, Endian.little) == 0xFFFF) {
            if (d.getUint8(6) == 0) {
              pendingRow = r;
              pendingCol = c;
            } else if (d.getUint8(6) == 1) {
              put(r, c, d.getUint8(8) == 1 ? 'TRUE' : 'FALSE');
            }
          } else {
            put(r, c, d.getFloat64(6, Endian.little));
          }
        case 0x0207 when inSheet && pendingRow != null: // STRING after FORMULA
          put(pendingRow, pendingCol!, _string(Uint8List.sublistView(b, start, start + len), 0, wide16: true).$1);
          pendingRow = null;
      }
      pos = start + len;
    }
    return _dense(rows);
  }

  static num _rk(int rk) {
    num v;
    if (rk & 2 != 0) {
      v = rk.toSigned(32) >> 2;
    } else {
      final bytes = ByteData(8)..setUint32(4, rk & 0xFFFFFFFC, Endian.little);
      v = bytes.getFloat64(0, Endian.little);
    }
    return rk & 1 != 0 ? v / 100 : v;
  }

  /// A BIFF8 unicode string at [o] in [data]; returns it and the next offset.
  static (String, int) _string(Uint8List data, int o, {bool wide16 = true}) {
    final d = ByteData.sublistView(data);
    final cch = d.getUint16(o, Endian.little);
    final flags = data[o + 2];
    var p = o + 3;
    var runs = 0, ext = 0;
    if (flags & 0x08 != 0) {
      runs = d.getUint16(p, Endian.little);
      p += 2;
    }
    if (flags & 0x04 != 0) {
      ext = d.getUint32(p, Endian.little);
      p += 4;
    }
    final high = flags & 0x01 != 0;
    final codes = <int>[];
    for (var i = 0; i < cch && p < data.length; i++) {
      if (high) {
        if (p + 1 >= data.length) break;
        codes.add(d.getUint16(p, Endian.little));
        p += 2;
      } else {
        codes.add(data[p++]);
      }
    }
    return (String.fromCharCodes(codes), p + runs * 4 + ext);
  }

  /// Shared strings, which may be split across CONTINUE records; a split in
  /// the middle of a string's characters starts with a fresh flags byte.
  static List<String> _readSst(List<Uint8List> parts) {
    final out = <String>[];
    if (parts.isEmpty || parts.first.length < 8) return out;
    final unique = ByteData.sublistView(parts.first).getUint32(4, Endian.little);
    var part = 0;
    var p = 8;
    Uint8List cur = parts[0];
    bool advance() {
      if (p < cur.length) return true;
      part++;
      if (part >= parts.length) return false;
      cur = parts[part];
      p = 0;
      return true;
    }

    int u8() {
      if (!advance()) throw RangeError('sst');
      return cur[p++];
    }

    int u16() => u8() | (u8() << 8);
    int u32() => u16() | (u16() << 16);

    try {
      while (out.length < unique) {
        if (!advance()) break;
        final cch = u16();
        final flags = u8();
        final runs = flags & 0x08 != 0 ? u16() : 0;
        final ext = flags & 0x04 != 0 ? u32() : 0;
        var high = flags & 0x01 != 0;
        final codes = <int>[];
        while (codes.length < cch) {
          if (p >= cur.length) {
            part++;
            if (part >= parts.length) break;
            cur = parts[part];
            p = 0;
            high = cur[p++] & 0x01 != 0;
          }
          codes.add(high ? u16() : u8());
        }
        for (var i = 0; i < runs * 4 + ext; i++) {
          u8();
        }
        out.add(String.fromCharCodes(codes));
      }
    } on RangeError {
      // Truncated table: keep what was read.
    }
    return out;
  }
}
