# Money: personal finance app (Android + Windows)

**Download the newest build:** [Android APK](https://github.com/Vish-pro/PERSONAL-FINANCE-APP/releases/latest/download/money-android.apk) · [Windows zip](https://github.com/Vish-pro/PERSONAL-FINANCE-APP/releases/latest/download/money-windows.zip). Every push to `main` refreshes these.

**Money Tracker, the build to share:** [Android APK](https://github.com/Vish-pro/PERSONAL-FINANCE-APP/releases/latest/download/money-tracker-android.apk) · [Windows zip](https://github.com/Vish-pro/PERSONAL-FINANCE-APP/releases/latest/download/money-tracker-windows.zip). Install, sign in with Google, done: it makes its own "Personal Finance Tracker" sheet in that person's Drive and fills it from bank statements they import.

### Two builds

| | Money (`personal`) | Money Tracker (`share`) |
|---|---|---|
| Android app ID | `space.vishwa.finance_app` | `space.vishwa.finance_app.share` (installs beside the other) |
| Sheet | ID set in Settings (or `SHEET_ID`) | Made in the user's own Drive on first sign-in, with Transactions, Rules (13 starter keyword rules), Credit Card and EMI tabs |
| Google scope | `spreadsheets` | `drive.file`: only files the app made itself |
| Settings | Client and sheet ID can be changed | Nothing to fill in |

Both are the same code; `--dart-define=APP_EDITION=share` (and the Android `share` flavor) picks the second. The database and saved sign-in are kept apart, so both can sit on one Windows PC. To let Money Tracker find its sheet again after a reinstall, turn on the **Google Drive API** in the Cloud project; without it the app still works but makes a new sheet after a reinstall.

One Flutter codebase. GitHub Actions builds an Android APK and a Windows app on every push to `main`.

**Screens**

- **Overview:** total across bank accounts, each account's balance with a 30-day day-by-day line, this month's spend against budget, card usage.
- **Spending:** day, week and month views; a week strip of daily totals; categories with progress bars against monthly budgets (prorated per day/week); the period's transactions.
- **Latest spending and View all:** the 10 newest expenses on the Spending tab; View all lists every expense month by month with a category split.
- **Reports:** any mix of categories, accounts and dates (presets or your own), compared with the period before or any other period; bar or line trend, category donut, side-by-side category bars, each with its table. Figures are worked out fresh every time; only report settings (recent and pinned) are kept on the device. Download any report as PDF (charts and tables) or CSV (pivot table, or every entry).
- **Shops and pivot:** each expense gets a clean shop or payee name from its description ("UPI · DEMO CAFE PRIVATE LIMIT" → "Demo Cafe"); spelling variants and names the bank cut short are grouped. Filter reports by one or more shops, or search the description text. The pivot groups rows by category, shop, account, month, week or day, with an optional second field across the top, showing total, count or average; tap any number to see the entries behind it.
- **Automatic categories:** on every sync the app reads the sheet's **Rules** tab (columns found by header: Type, Match, Direction, Amount, Category, Source, Short forms, Times seen) and fills in rows with no category. Order: amount rule, specific payee rule (matches bank short forms such as 8 or 9 letter cuts), a whole word in the UPI note or narration, broad payee rule (people, shops, other), else *Uncategorized*. The chosen category is written back to the Transactions tab.
- **Change a category:** tap any entry. Keep "Always use this for this payee" ticked to change every entry from that payee and save a payee rule in the Rules tab (or update the existing one), so future entries get it too. Works offline; it reaches the sheet on the next sync.
- **Card:** limit, used, available, due date, and a warning from 25% that turns red at 30% of the limit (the line is adjustable).
- **EMIs:** each loan's EMI, EMIs paid, amount paid and amount left.
- **Add entry:** money in or out, offline; the category is suggested from the rules as you type; synced to the sheet when possible.
- **Import a statement** (Settings, or the Overview while empty): pick an Excel (.xls, .xlsx), CSV or PDF statement. It's read on the device. HDFC and SBI layouts are recognised, other banks by their column names, and anything else by picking the columns yourself. Locked PDFs ask for the password every time; it's never saved. Scanned (image-only) PDFs can't be read.
  - Narrations are cleaned to the same "UPI · NAME (note)" form the mail update writes, categorised from the Rules tab, and the UPI or bank reference goes in the Source column.
  - **Duplicates:** a matching reference is a duplicate; otherwise the same account, day, amount, direction and payee. Each existing entry matches once, so two real ₹20 teas on one day are both kept. Overlapping statements, and PDF and Excel copies of one statement, dedupe against each other; when Excel matches a line that came from a PDF, the Excel narration (complete, not cut at line ends) replaces it. The same amount a day apart, or on the same day with another payee, is shown as "check" and left unticked. You get "X new, Y skipped as duplicates" at the end.

## How data works

The app is offline-first. This repo is public: it holds code only. Your sheet ID, transactions, OAuth settings and signing key never go in it.

Everything lives in SQLite on the device (via [drift](https://drift.simonbinder.eu/)); the Google Sheet is the feed.

On open, on resume, on pull-to-refresh and after each new entry, the app syncs:

1. **Pull** `Transactions!A2:I`, `'Credit Card'!B5:B6` (limit, spent not yet paid) and `EMI!A4:P`.
2. **Push** entries made in the app by **appending rows to the Transactions tab only**. Nothing else in the sheet is written.
3. **Dedupe:** an app entry is not pushed if the sheet already has a row with the same date + account + amount + description (case and punctuation ignored). This stops double counting when the nightly email update has already added it.
4. Synced rows are replaced with the sheet's current rows, so edits and deletions made in the sheet show up in the app. Entries that haven't synced yet are never touched; you can long-press one to delete it.

Identical rows on the same day (two ₹100 UPI payments to the same person) are kept as separate rows.

The card "used" figure starts from the sheet's B6. Card entries you add in the app are added to it; when B6 changes in the sheet, the sheet's figure takes over again.

Spending excludes transfers, self transfers, card bill payments, EMIs, fixed deposits, income, refunds and cashback. Everything else counts, including new categories.

## One-time setup

### 1. Google Cloud project (for Sheets access)

1. In [Google Cloud Console](https://console.cloud.google.com/), create a project and enable the **Google Sheets API**.
2. **Google Auth Platform → Branding / Audience:** user type *External*, add your Gmail as a test user.
   - In *Testing* status Google expires refresh tokens after 7 days, so you'd sign in again weekly. To avoid that, publish it (*In production*). As an unverified personal app you'll see an "unverified app" warning on sign-in; continue past it. No verification is needed for your own use (under 100 users).
3. **Google Auth Platform → Clients → Create client**, type **Desktop app**. Copy its client ID and secret, or download its JSON.
4. Either build it in (add `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET` as GitHub secrets, step 3) or, in the app on each device, open **Settings → Google sign-in client**, paste the client ID (or the whole JSON) and the secret, and Save. Then **Sign in with Google**.

A client entered in Settings replaces the built-in one; **Use built-in** in that dialog switches back. Anyone with the APK can extract a built-in client secret. Google treats Desktop secrets as non-confidential, but if it leaks you can rotate it in Google Cloud and push again.

One Desktop client serves Android and Windows. Sign-in opens the browser, Google redirects to `127.0.0.1` on the device, and the app keeps the refresh token in the OS secure store. It doesn't depend on the APK's signing key, so there's no SHA-1 to register. Google treats Desktop client secrets as non-confidential, but they still stay out of this repo.

**Before a public launch:** the `spreadsheets` scope is *sensitive*, so more than 100 users needs Google's app verification. Money Tracker already uses `drive.file` (access only to sheets the app creates), which is non-sensitive. While the consent screen is in *Testing*, add each person's Gmail under **Audience → Test users**. A store release should also use an Android OAuth client with a fixed signing key (step 2).

### 2. Android signing key (optional for now)

Without these secrets each CI build signs with a fresh debug key, so a new APK won't install over the old one: uninstall first. Your synced data comes back from the sheet; entries still waiting to sync are lost. To fix that:

```bash
keytool -genkeypair -v -keystore money-release.jks -alias money -keyalg RSA -keysize 2048 -validity 10000
base64 -w0 money-release.jks > money-release.jks.b64        # PowerShell: [Convert]::ToBase64String([IO.File]::ReadAllBytes("money-release.jks"))
```

Keep `money-release.jks` and its password somewhere safe (a password manager). Lose it and you'll have to uninstall the app to install a new build.

### 3. GitHub secrets (optional)

Repo → *Settings → Secrets and variables → Actions → New repository secret*:

| Secret | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | Contents of `money-release.jks.b64` |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore password |
| `ANDROID_KEY_ALIAS` | `money` (or your alias) |
| `ANDROID_KEY_PASSWORD` | Key password (if different from the keystore's) |
| `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET` | Desktop client ID and secret to build into the app (optional; without them, enter the client in Settings). The older names `GOOGLE_DESKTOP_CLIENT_ID` / `_SECRET` still work. |

Then push to `main` or re-run the **Build** workflow.

## Install

- **Builds:** use the download links at the top, or Actions → latest **Build** run → *Artifacts*.
- **Android:** unzip, open the APK on the phone, allow "install unknown apps" for your browser or file manager.
- **Windows:** unzip anywhere, run `finance_app.exe`. SmartScreen may warn because it's unsigned: *More info → Run anyway*.
- In the app: **Sign in with Google** (add your client under **Settings → Google sign-in client** first if the build has none built in), then paste your sheet's link or ID under **Sheet ID**. The repo is public, so the sheet ID is never built into the app; it stays on your device. Sign-in opens your browser; when it says you can close the page, switch back to the app.

## Development

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # after changing lib/data/db.dart
flutter analyze && flutter test
flutter run -d windows --dart-define-from-file=dart_defines.json
flutter run -d android --flavor personal --dart-define-from-file=dart_defines.json
# the build to share:
flutter run -d android --flavor share --dart-define-from-file=dart_defines.json --dart-define=APP_EDITION=share
```

Android needs `--flavor personal` or `--flavor share`.

`dart_defines.json` (git-ignored) holds the same keys as the secrets above, for example `{"GOOGLE_DESKTOP_CLIENT_ID": "...", "GOOGLE_DESKTOP_CLIENT_SECRET": "..."}`.

Tests use made-up data only. Never commit real account numbers, balances, keystores or `key.properties`.

### Layout

```
lib/
  config.dart            build-time settings and sheet ranges
  auth/google_auth.dart  Google sign-in (OAuth Desktop client, browser loopback) for Android and Windows
  data/db.dart           SQLite schema and queries (drift)
  data/sheet_parse.dart  sheet cell parsing, dedupe keys
  data/sync.dart         pull / push / dedupe
  data/tracker_sheet.dart  makes the shared build's sheet in the user's Drive
  import/table_reader.dart xlsx, xls, CSV and HTML-table readers (no extra packages)
  import/pdf_reader.dart   PDF text on the device (pdfrx), password asked each time
  import/pdf_table.dart    rebuilds a statement table from PDF word positions
  logic/statement.dart     statement columns, narration clean-up, duplicate check
  logic/finance.dart     balances, periods, budgets, card levels
  ui/                    screens
test/                    unit, sync (fake Sheets API) and widget tests
```
