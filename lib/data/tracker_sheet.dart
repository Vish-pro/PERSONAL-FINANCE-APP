import 'package:flutter/foundation.dart' show debugPrint;
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis/sheets/v4.dart' as sheets;
import 'package:http/http.dart' as http;

import '../config.dart';

/// Makes the tracker sheet for the shared build, in the signed-in person's
/// own Drive, with the same tabs as the original: Transactions, Rules,
/// Credit Card and EMI. With the `drive.file` scope the app can only see
/// files it made, so the sheet is tagged and found again after a reinstall.

const _tagKey = 'moneyTrackerSheet';
const _tagValue = '1';

const transactionsHeader = <String>[
  'Date',
  'Account',
  'Description',
  'Category',
  'Debit (₹)',
  'Credit (₹)',
  'Balance after (₹)',
  'Source',
  'Inferred?',
];

const rulesHeader = <String>[
  'Type',
  'Match',
  'Direction',
  'Amount (₹)',
  'Category',
  'Who',
  'Source',
  'Notes',
  'Short forms (SBI 8 / Canara 9)',
  'Times seen',
];

/// Starter rules: words in a UPI note or narration. Generic on purpose, no
/// names of people or shops.
const starterKeywordRules = <(String, String)>[
  ('lunch, dinner, breakfast, snacks, tea, coffee, juice, food, hotel, restaurant', 'Food & dining'),
  ('grocery, groceries, vegetables, veggies, milk, fruits, provisions', 'Groceries'),
  ('petrol, fuel, diesel, service, parking, puncture', 'Fuel & vehicle'),
  ('xerox, print, printout, photocopy, stationery', 'Printing & stationery'),
  ('temple, pooja, puja, seva, donation, offering, hundi', 'Donations & temple'),
  ('medicine, medical, pharmacy, doctor, hospital, clinic, tablets', 'Medical & pharmacy'),
  ('movie, cinema', 'Entertainment'),
  ('netflix, spotify, prime, hotstar, subscription', 'Subscriptions'),
  ('recharge, mobile, electricity, wifi, broadband, bill', 'Bills & utilities'),
  ('bus, train, auto, cab, taxi, trip, ticket, travel', 'Travel'),
  ('clothes, shirt, dress, shoes, gift', 'Shopping'),
  ('fees, college, exam, course', 'Education'),
  ('rent', 'Bills & utilities'),
];

List<List<Object?>> starterRulesRows() => [
  rulesHeader,
  for (final (words, category) in starterKeywordRules)
    ['Keyword', words, 'Debit', '', category, '', 'Starter', 'Words in the UPI note or narration', '', ''],
];

const emiHeader = <String>[
  'Loan',
  'Lender',
  'Principal (₹)',
  'EMI (₹)',
  'Tenure (months)',
  'Start date',
  'Interest %',
  '',
  '',
  'EMIs paid',
  'Amount paid (₹)',
  'Status',
  '',
  'Amount left (₹)',
  'Next due',
  'Notes',
];

sheets.Sheet _tab(String title, int id, {int frozenRows = 1}) => sheets.Sheet(
  properties: sheets.SheetProperties(
    title: title,
    sheetId: id,
    gridProperties: sheets.GridProperties(frozenRowCount: frozenRows),
  ),
);

/// Finds the tracker this app made earlier in the person's Drive, or makes
/// a new one. Returns its ID.
Future<String> findOrCreateTracker(http.Client client) async {
  final files = drive.DriveApi(client).files;
  // Finding an earlier tracker needs the Drive API turned on in the Google
  // Cloud project. Without it, a new sheet is made each time instead of
  // failing.
  try {
    final found = await files.list(
      q:
          "appProperties has { key='$_tagKey' and value='$_tagValue' } and trashed = false "
          "and mimeType = 'application/vnd.google-apps.spreadsheet'",
      orderBy: 'createdTime desc',
      pageSize: 1,
      $fields: 'files(id)',
    );
    final existing = found.files?.firstOrNull?.id;
    if (existing != null) return existing;
  } on drive.DetailedApiRequestError catch (e) {
    debugPrint('Could not look for an earlier tracker: ${e.status} ${e.message}');
  }

  final api = sheets.SheetsApi(client);
  final made = await api.spreadsheets.create(
    sheets.Spreadsheet(
      properties: sheets.SpreadsheetProperties(
        title: AppConfig.trackerTitle,
        locale: 'en_IN',
        timeZone: 'Asia/Kolkata',
      ),
      sheets: [
        _tab('Transactions', 0),
        _tab('Rules', 1),
        _tab('Credit Card', 2, frozenRows: 0),
        _tab('EMI', 3, frozenRows: 3),
      ],
    ),
  );
  final id = made.spreadsheetId!;
  await api.spreadsheets.values.batchUpdate(
    sheets.BatchUpdateValuesRequest(
      valueInputOption: 'RAW',
      data: [
        sheets.ValueRange(range: 'Transactions!A1:I1', values: [transactionsHeader]),
        sheets.ValueRange(range: 'Rules!A1:J', values: starterRulesRows()),
        sheets.ValueRange(
          range: "'Credit Card'!A1:B6",
          values: [
            ['Credit card'],
            ['Fill in B5 and B6 if you use a credit card. The app keeps the rest.'],
            [],
            [],
            ['Credit limit (₹)', ''],
            ['Spent, not yet paid (₹)', ''],
          ],
        ),
        sheets.ValueRange(
          range: 'EMI!A1:P3',
          values: [
            ['Loans and EMIs'],
            ['One loan per row, from row 4.'],
            emiHeader,
          ],
        ),
      ],
    ),
    id,
  );
  try {
    await files.update(drive.File(appProperties: {_tagKey: _tagValue}), id);
  } on drive.DetailedApiRequestError catch (e) {
    debugPrint('Could not tag the tracker: ${e.status} ${e.message}');
  }
  return id;
}

String sheetLink(String id) => 'https://docs.google.com/spreadsheets/d/$id/edit';
