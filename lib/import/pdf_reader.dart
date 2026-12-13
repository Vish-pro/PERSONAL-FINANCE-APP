import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import 'pdf_table.dart';

/// Asks for a locked PDF's password. [wrong] is true after a wrong one.
/// Return null to give up. The password is only passed to the PDF library
/// and is never saved.
typedef PasswordPrompt = Future<String?> Function({required bool wrong});

class PdfLockedError implements Exception {
  const PdfLockedError();
}

class PdfReadError implements Exception {
  const PdfReadError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Reads the words of every page of a statement PDF, on the device, and
/// rebuilds its table.
Future<List<List<String>>> readPdfTable(Uint8List bytes, {required PasswordPrompt askPassword}) async {
  await pdfrxFlutterInitialize();
  var asked = 0;
  PdfDocument doc;
  try {
    doc = await PdfDocument.openData(
      bytes,
      passwordProvider: () async {
        final p = await askPassword(wrong: asked > 0);
        asked++;
        return p;
      },
      firstAttemptByEmptyPassword: true,
    );
  } on PdfPasswordException {
    throw const PdfLockedError();
  } on PdfException catch (e) {
    throw PdfReadError('Could not open this PDF (${e.message}).');
  }
  try {
    final words = <PdfWord>[];
    for (final page in doc.pages) {
      final text = await page.loadText();
      if (text == null) continue;
      words.addAll(wordsOf(text.fullText, text.charRects, page.pageNumber));
    }
    if (words.isEmpty) {
      throw const PdfReadError(
        'This PDF has no text in it (it may be a scan), so it can\'t be read. '
        'Download the statement as Excel or CSV instead.',
      );
    }
    return pdfWordsToTable(words);
  } finally {
    await doc.dispose();
  }
}

/// Splits a page's characters into words with their boxes.
List<PdfWord> wordsOf(String text, List<PdfRect> rects, int page) {
  final out = <PdfWord>[];
  final buf = StringBuffer();
  double l = 0, t = 0, r = 0, b = 0;
  void flush() {
    if (buf.isNotEmpty) out.add(PdfWord(buf.toString(), l, t, r, b, page: page));
    buf.clear();
  }

  final n = text.length < rects.length ? text.length : rects.length;
  for (var i = 0; i < n; i++) {
    final ch = text[i];
    final rc = rects[i];
    if (ch.trim().isEmpty) {
      flush();
      continue;
    }
    // A big jump left or a change of line also ends a word.
    if (buf.isNotEmpty && (rc.left < r - 1 || (rc.bottom > t) || (rc.top < b))) flush();
    if (buf.isEmpty) {
      l = rc.left;
      t = rc.top;
      r = rc.right;
      b = rc.bottom;
    } else {
      if (rc.right > r) r = rc.right;
      if (rc.top > t) t = rc.top;
      if (rc.bottom < b) b = rc.bottom;
    }
    buf.write(ch);
  }
  flush();
  return out;
}
