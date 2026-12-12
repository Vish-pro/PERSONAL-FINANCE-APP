/// Build-time configuration, supplied with `--dart-define` (see README).
///
/// Nothing here is committed with real values: OAuth client IDs and the
/// sheet ID come from GitHub Actions secrets or your local build command.
abstract final class AppConfig {
  /// Google Sheet that the nightly email routine feeds. Can also be set in
  /// the app's Settings screen, which takes precedence.
  static const String defaultSheetId = String.fromEnvironment('SHEET_ID');

  /// Web OAuth client ID, used as `serverClientId` by Google Sign-In on Android.
  static const String googleWebClientId =
      String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');

  /// Desktop OAuth client used by the Windows loopback sign-in flow.
  static const String googleDesktopClientId =
      String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_ID');
  static const String googleDesktopClientSecret =
      String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_SECRET');

  static const List<String> sheetsScopes = <String>[
    'https://www.googleapis.com/auth/spreadsheets',
  ];
}

/// Tab and range names in the tracker sheet.
abstract final class SheetLayout {
  static const String transactionsRead = 'Transactions!A2:I';
  static const String transactionsAppend = 'Transactions!A:I';
  static const String cardValues = "'Credit Card'!B5:B6";
  static const String loans = 'EMI!A4:P60';
}
