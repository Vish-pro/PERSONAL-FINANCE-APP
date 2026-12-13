/// Build-time configuration, supplied with `--dart-define` (see README).
///
/// Nothing here is committed with real values. Normally all of it is entered
/// in the app's Settings screen instead.
abstract final class AppConfig {
  /// Google Sheet that the nightly email routine feeds. Can also be set in
  /// the app's Settings screen, which takes precedence.
  static const String defaultSheetId = String.fromEnvironment('SHEET_ID');

  /// Optional built-in Desktop OAuth client for the browser sign-in flow on
  /// Android and Windows. Usually left empty and entered in Settings.
  static const String googleDesktopClientId =
      String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_ID');
  static const String googleDesktopClientSecret =
      String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_SECRET');

  /// Which build this is: `personal` (Vishwa's, sheet chosen in Settings,
  /// fed by the mail update) or `share` (for friends: signs in with Google
  /// and makes its own tracker sheet in their Drive, nothing to fill in).
  static const String edition = String.fromEnvironment('APP_EDITION', defaultValue: 'personal');
  static const bool isShare = edition == 'share';

  static const String appName = isShare ? 'Money Tracker' : 'Money';

  /// The shared build only asks for files it makes itself (`drive.file`),
  /// so it can't see anything else in the person's Drive.
  static const List<String> sheetsScopes = isShare
      ? <String>['https://www.googleapis.com/auth/drive.file']
      : <String>['https://www.googleapis.com/auth/spreadsheets'];

  /// Local database and saved sign-in are kept apart per build, so both can
  /// sit on one Windows PC without sharing a Google account.
  static const String dbName = isShare ? 'finance_share' : 'finance';
  static const String storagePrefix = isShare ? 'share_' : '';

  /// Name of the sheet the shared build makes.
  static const String trackerTitle = 'Personal Finance Tracker';
}

/// Tab and range names in the tracker sheet.
abstract final class SheetLayout {
  static const String transactionsRead = 'Transactions!A2:I';
  static const String transactionsAppend = 'Transactions!A:I';
  static const String cardValues = "'Credit Card'!B5:B6";
  static const String loans = 'EMI!A4:P60';
  static const String rules = 'Rules!A1:J';
  static const String rulesAppend = 'Rules!A:J';

  /// Category cell of a Transactions data row (0-based, row 0 is sheet row 2).
  static String categoryCell(int dataRow) => 'Transactions!D${dataRow + 2}';
}
