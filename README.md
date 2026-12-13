# Money: personal finance app (Android + Windows)

**Download the newest build:** [Android APK](https://github.com/Vish-pro/PERSONAL-FINANCE-APP/releases/latest/download/money-android.apk) · [Windows zip](https://github.com/Vish-pro/PERSONAL-FINANCE-APP/releases/latest/download/money-windows.zip). Every push to `main` refreshes these.

One Flutter codebase. GitHub Actions builds an Android APK and a Windows app on every push to `main`.

**Screens**

- **Overview:** total across bank accounts, each account's balance with a 30-day day-by-day line, this month's spend against budget, card usage.
- **Spending:** day, week and month views; a week strip of daily totals; categories with progress bars against monthly budgets (prorated per day/week); the period's transactions.
- **Card:** limit, used, available, due date, and a warning from 25% that turns red at 30% of the limit (the line is adjustable).
- **EMIs:** each loan's EMI, EMIs paid, amount paid and amount left.
- **Add entry:** money in or out, offline; synced to the sheet when possible.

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
2. **OAuth consent screen:** user type *External*, add your Gmail as a test user, and add the scope `.../auth/spreadsheets`.
   - In *Testing* status Google expires refresh tokens after 7 days, so you'd sign in again weekly. To avoid that, set it to *In production*. As an unverified personal app you'll see an "unverified app" warning on sign-in; continue past it. No verification is needed for your own use.
3. **Credentials → Create OAuth client ID**, three times:
   - **Android**: package name `space.vishwa.finance_app`, SHA-1 of your release key (step 2 below).
   - **Web application**: no redirect URIs needed. Its client ID is `GOOGLE_WEB_CLIENT_ID` (Android sign-in uses it as the server client ID).
   - **Desktop app**: gives `GOOGLE_DESKTOP_CLIENT_ID` and `GOOGLE_DESKTOP_CLIENT_SECRET` for Windows. Google treats desktop client secrets as non-confidential, but they still stay out of the repo.

### 2. Android signing key

Google sign-in on Android is tied to the key's SHA-1, so the APK needs the same key every build.

```bash
keytool -genkeypair -v -keystore money-release.jks -alias money -keyalg RSA -keysize 2048 -validity 10000
keytool -list -v -keystore money-release.jks -alias money   # copy the SHA1 line into the Android OAuth client
base64 -w0 money-release.jks > money-release.jks.b64        # PowerShell: [Convert]::ToBase64String([IO.File]::ReadAllBytes("money-release.jks"))
```

Keep `money-release.jks` and its password somewhere safe (a password manager). Lose it and you'll have to uninstall the app to install a new build.

### 3. GitHub secrets

Repo → *Settings → Secrets and variables → Actions → New repository secret*:

| Secret | Value |
| --- | --- |
| `GOOGLE_WEB_CLIENT_ID` | Web client ID |
| `GOOGLE_DESKTOP_CLIENT_ID` | Desktop client ID |
| `GOOGLE_DESKTOP_CLIENT_SECRET` | Desktop client secret |
| `ANDROID_KEYSTORE_BASE64` | Contents of `money-release.jks.b64` |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore password |
| `ANDROID_KEY_ALIAS` | `money` (or your alias) |
| `ANDROID_KEY_PASSWORD` | Key password (if different from the keystore's) |

Then re-run the **Build** workflow (Actions → Build → Run workflow).

## Install

- **Builds:** Actions → latest **Build** run → *Artifacts*: `money-android` (APK) and `money-windows` (zip). Tag a commit `v1.0.0` to get a GitHub Release with both attached.
- **Android:** unzip, open the APK on the phone, allow "install unknown apps" for your browser or file manager.
- **Windows:** unzip anywhere, run `finance_app.exe`. SmartScreen may warn because it's unsigned: *More info → Run anyway*.
- In the app: **Settings → Sign in with Google**, then paste your sheet's link or ID under **Sheet ID**. The repo is public, so the sheet ID is never built into the app; it stays on your device. On Windows, sign-in opens your browser and returns to the app.

## Development

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # after changing lib/data/db.dart
flutter analyze && flutter test
flutter run -d windows --dart-define-from-file=dart_defines.json
```

`dart_defines.json` (git-ignored) holds the same keys as the secrets above, for example `{"GOOGLE_DESKTOP_CLIENT_ID": "...", "GOOGLE_DESKTOP_CLIENT_SECRET": "..."}`.

Tests use made-up data only. Never commit real account numbers, balances, keystores or `key.properties`.

### Layout

```
lib/
  config.dart            build-time settings and sheet ranges
  auth/google_auth.dart  Android (google_sign_in) and Windows (OAuth loopback) sign-in
  data/db.dart           SQLite schema and queries (drift)
  data/sheet_parse.dart  sheet cell parsing, dedupe keys
  data/sync.dart         pull / push / dedupe
  logic/finance.dart     balances, periods, budgets, card levels
  ui/                    screens
test/                    unit, sync (fake Sheets API) and widget tests
```
