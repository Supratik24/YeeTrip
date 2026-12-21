# YeeTrip

**YeeTrip** is an offline-first group trip budget, expense-splitting, and itinerary planning Flutter app tailored for Indian travelers (`INR ₹` with exact integer paise math and Indian numbering like   `₹1,25,000`).

Core trip planning, budgeting, expense splitting, settle-up, maps, on-device OCR, and local Wi-Fi sharing run **without creating an account or setting up Firebase**. Cloud authentication, Gemini Vision AI receipt parsing, and Realtime Database sync require completing your own Firebase project setup (see [Setup](#setup)).

---

## Current Feature Status

### What Works Today (Local-Only / Zero Setup)

Everything below works offline out of the box using the local Drift SQLite database and `SharedPreferences`:

- **Exact Integer Paise Currency & Indian Formatting**: Stored as `int` paise (`1 INR = 100 paise`) with no floating-point money math; multi-currency expenses fetch live FX rates cached in `SharedPreferences` via `FxRateService` with automatic fallback to built-in offline reference rates (`TripCurrency`) and manual override per expense.
- **Dynamic 100% Budget Rebalancer**: Interactive category sliders across *Stay*, *Food*, *Transport*, *Activities*, *Shopping*, and *Buffer* that always rebalance cleanly to 100%, plus an offline destination-aware heuristic budget suggester.
- **Expense Logging, Personal Toggle & 4 Split Modes**: *Equal*, *Percentage*, *Shares*, and *Exact* splits with deterministic remainder handling, itemized receipt line-item splits, *Personal (don't split)* mode excluded from group settle balances (`Group` / `Personal` filter chips), recurring expense rules, tags, comments, and local receipt photo attachments.
- **Settle-Up Engine, UPI Deep Links & Settlement History**: Greedy debt simplification (`SettleCalculator`), partial settlement recording with optional UTR note & payment proof attachment, post-UPI resume settlement confirmation prompt, recorded settlement history with undo, and `upi://pay?...` deep links on mobile.
- **Trip Home Search, Filters, Duplication & Contacts/SOS**: Search trips by name/destination/traveler, filter by `All` / `Upcoming` / `Active` / `Completed`, clone any trip as a clean template (preserving travelers, budget splits, itinerary, places, and unchecked packing items), and open the Group Contacts & Emergency Card (`tel:` / WhatsApp quick actions, editable stay/cab notes, and India helplines `112`/`100`/`108`/`1363`).
- **Unified Trip Plan Hub, Checklists & Bookings/PNR Vault**: Four-tab planning hub (`Itinerary`, `Bookings`, `Packing`, `Map & Places`) plus a persistent quick-bar inside every trip, starter Indian checklist templates (*Pre-Trip Essentials*, *Group Gear*, *Beach & Goa*, *Hills & Trek*), shared gear assignment, copyable PNRs with PDF/photo ticket storage, cancellation deadline highlights, and 1-tap *Log as Expense* / *Add to Itinerary*.
- **Dashboard & Local Analytics**: Live budget totals, *"Cooked meter"* status, planned vs. actual category bars, daily spending chart, and `fl_chart` category pie chart.
- **On-Device ML Categorizer & Receipt OCR**:
  - Naive Bayes description classifier (`SmartCategorizer`) runs 100% in pure Dart.
  - Default **On-Device OCR** uses Google ML Kit (`google_mlkit_text_recognition` for Latin & Devanagari on Android/iOS) paired with the pure Dart `ReceiptParser`. *(Not available on Web/Desktop platforms.)*
- **Places, Maps & Itinerary**: Interactive `flutter_map` stops, day-wise itinerary planner, tile cache, and pin dropping.
- **Guest Mode & Profile Migration**: Create and manage trips as a guest without signing in; `ProfileMigrationService` preserves local trips and links travelers when you later sign into an account.
- **Same-Wi-Fi / Hotspot Peer Sync & Leave Sync**: Share or join a trip directly on the same local network via `LocalShareServer` (`dart:io` HTTP server on `0.0.0.0`), QR code (`qr_flutter` / `mobile_scanner`), or clickable URL — secured per session with a random 24-char URL secret path, a 2 MB request body cap, and 30-minute inactivity auto-stop. Syncs trips (including emergency notes), budget allocations, travelers, expenses (`isPersonal`), itinerary items, places, comments, recurring rules, checklist items, and bookings, with an option to leave/disconnect a room at any time.
- **Backups, Export, Reminders & Localization**: RFC 4180 CSV export, `.yeetrip` / `.json` trip backup & restore (covering expenses, `isPersonal`, emergency notes, itinerary, places, photo metadata, comments, recurring rules, checklist items, and bookings), due-on-launch local scheduled backups, scheduled local notifications with tap-to-trip routing, Android home-screen widget, Light/Dark Material 3 themes, in-app **English / हिन्दी (Hindi)** switcher, and an in-app Privacy Policy viewer ([`PRIVACY.md`](PRIVACY.md)).

### New in this release

- **Quick add in one sentence**: tap ✨ on Expenses and type or dictate *"Paid 1200 for dinner with Rahul and Priya"* (English/Hindi/Hinglish). An offline parser fills amount, payer, split and category; Gemini refines it when Firebase is configured.
- **GST / service charge / tip chips** in itemized splits, shared in proportion to what each person ordered.
- **WhatsApp settle-up reminders** with a ready UPI link, plus a one-tap group summary share.
- **Lock a settled trip** so expenses become read-only (unlock any time from Settle up).
- **Friends & balances**: running totals per friend across all trips (matched by phone, else name).
- **PDF trip report** (Settings → Data export): budget vs. spend, categories, balances, settle-up plan, all expenses.
- **Fresh UI**: violet/coral theme, rounded cards, animated budget hero, smooth page/tab transitions and staggered list animations (respects the OS *reduce motion* setting).
- **Safer sync**: unguessable invite codes (`GOA-7K2M-9XQ4-HT3P`, legacy codes still join), tightened RTDB rules, hybrid-logical-clock timestamps and field-level merges so concurrent edits to different fields are both kept.

### Optional External APIs (Work Without Firebase)

- **Geoapify Maps, Geocoding & Routing (`env.json`)**:
  - With a `GEOAPIFY_API_KEY` (via `--dart-define-from-file=env.json` or entered in-app on the Places screen), YeeTrip uses Geoapify HD map tiles, autocomplete search, reverse geocoding, and road routing.
  - **Without a key**, the app falls back gracefully to OpenStreetMap / Carto / ArcGIS tiles and Komoot Photon + OSM Nominatim + OSRM public endpoints, showing a non-blocking banner prompting you to add a key if desired.

### Features Requiring Firebase Setup (Not Configured in Git)

This repository does **not** commit `lib/firebase_options.dart`, `android/app/google-services.json`, or `ios/Runner/GoogleService-Info.plist`, and `lib/main.dart` catches unconfigured Firebase startup gracefully so offline mode continues to work. Until you configure your own Firebase project:

- **Firebase Authentication** (`Email/Password` sign-in/signup/reset, `+91 Phone OTP`, and `Google Sign-In` via Firebase credentials): throws a setup-required message at runtime when Firebase is not initialized. Guest mode works without Firebase.
- **Firebase Realtime Database Cloud Sync**: Defaults to `https://yeetrip-sync-default-rtdb.firebaseio.com` (overridable via `--dart-define=CLOUD_SYNC_URL=...` or inside the Cloud Sync sheet) and attaches Firebase Auth ID tokens to `yeetrip_rooms/<room>` REST requests. Requires Firebase Auth + RTDB security rules deployed in Firebase Console; otherwise sync stays on local persistent cache + optional Same-Wi-Fi P2P sync.
- **Gemini Vision AI (Receipt Scanning & AI Budget Suggester)**: Uses Firebase AI Logic (`firebase_ai`, Gemini Developer API, default `gemini-3.5-flash-lite`) protected by `firebase_app_check`. Without Firebase initialized, receipt scanning stays on **On-Device OCR** and budget suggestions fall back to the **offline heuristic engine**.

### Experimental ("Labs") & Debug-Only Features

- **Settings → Labs (Off by default)**:
  - **Spending Streaks** card on Dashboard
  - **Spending Velocity & Pace Forecast** card on Dashboard
  - **Trip Photo Gallery** shortcut on Dashboard
  - **Payment Notification Listener** (Android-only `NotificationListenerService` parsing local UPI/bank notifications into quick-log expense banners; disabled by default and requires explicit Android Notification Access)
- **Debug Builds Only (`kDebugMode`)**:
  - Sample test receipts inside the receipt scanner sheet
  - *"Explore with demo trip"* (`DemoDataSeeder`) button on the empty Trips screen

---

## Screenshots (Placeholders)

> Add screenshots under `docs/screenshots/` before publishing to Play Store or tagging a release.

| Screen | Placeholder Path | What to Capture |
| :--- | :--- | :--- |
| Trips & Budget Overview | `docs/screenshots/01_trips_dashboard.png` | Trip list & Dashboard with Cooked meter and charts |
| Add Expense & 4-Way Split | `docs/screenshots/02_expense_split.png` | Expense entry with category suggestion & split modes |
| Places & Route Map | `docs/screenshots/03_places_map.png` | Stop pins, day filter, and route polyline |
| Settle-Up & UPI | `docs/screenshots/04_settle_upi.png` | Simplified transfers with UPI pay actions |
| Wi-Fi & Cloud Sync | `docs/screenshots/05_sync_qr.png` | QR / link sharing sheet |

<!-- Uncomment once screenshot files are added:
![Trips Dashboard](docs/screenshots/01_trips_dashboard.png)
![Expense Split](docs/screenshots/02_expense_split.png)
![Places Map](docs/screenshots/03_places_map.png)
![Settle Up](docs/screenshots/04_settle_upi.png)
![Sync QR](docs/screenshots/05_sync_qr.png)
-->

---

## Setup

### Prerequisites

- Flutter SDK (`3.47+` stable) and Dart SDK (`^3.13.7`)
- Android Studio / Android SDK (`minSdk >= 24`) for Android builds
- Optional: Java JDK (`keytool`) for release keystore creation, Firebase CLI + FlutterFire CLI for Firebase features

Install dependencies and generate Drift / localization code if needed:

```bash
flutter pub get
```

---

### 1. Geoapify & Build-Time Environment (`env.json`)

Copy [`env.example.json`](env.example.json) to `env.json` (already listed in [`.gitignore`](.gitignore)) and add your Geoapify API key:

```bash
cp env.example.json env.json
```

```json
{
  "GEOAPIFY_API_KEY": "YOUR_GEOAPIFY_API_KEY"
}
```

Optional build-time overrides you can also add to `env.json` or pass with `--dart-define`:

- `GEMINI_MODEL`: overrides the default `gemini-3.5-flash-lite` model used by `GeminiReceiptScannerService`.
- `CLOUD_SYNC_URL`: overrides the default Firebase RTDB base URL (`https://yeetrip-sync-default-rtdb.firebaseio.com`).

Run the app with your env file:

```bash
flutter run --dart-define-from-file=env.json
```

> Without `env.json`, Geoapify defaults to an empty string (`""`), Places maps/search fall back to OpenStreetMap / Photon / Nominatim / OSRM, and you can still enter a Geoapify key later inside the app.

---

### 2. Firebase Setup (`flutterfire configure`)

Skip this step if you only want local offline use + Same-Wi-Fi P2P sync. To enable **Firebase Auth**, **Firebase Realtime Database cloud sync**, and **Gemini Vision AI**:

1. Install the Firebase and FlutterFire CLIs and run configuration from the repo root:
   ```bash
   firebase login
   dart pub global activate flutterfire_cli
   flutterfire configure
   ```
   This generates `lib/firebase_options.dart`, `android/app/google-services.json`, and `ios/Runner/GoogleService-Info.plist`. Also apply the Google Services Gradle plugin if required by your generated Android setup and pass `DefaultFirebaseOptions.currentPlatform` to `Firebase.initializeApp(...)` in [`lib/main.dart`](lib/main.dart).
2. In **Firebase Console**:
   - **Authentication**: Enable **Email/Password**, **Phone** (for `+91` OTP; add your Android SHA-1/SHA-256 fingerprints), and **Google** (add SHA-1/SHA-256 and Web client configuration).
   - **Realtime Database**: Create an RTDB instance matching `CLOUD_SYNC_URL` and deploy the member-scoped rules from [`database.rules.json`](database.rules.json) (`firebase deploy --only database`) restricting `yeetrip_rooms/$roomCode` read/write access to authenticated trip members (`members/$uid == true`).
   - **Firebase AI Logic (Gemini Developer API)**: Enable Firebase AI Logic in your project.
   - **App Check**: Register your Android app with **Play Integrity** (release) and add debug tokens from Logcat when running debug builds (`AndroidDebugProvider`).

---

### 3. Android Release Signing (`android/key.properties`)

[`android/app/build.gradle.kts`](android/app/build.gradle.kts) reads release signing credentials from `android/key.properties` and enables `isMinifyEnabled = true` and `isShrinkResources = true` (using [`android/app/proguard-rules.pro`](android/app/proguard-rules.pro)). If `android/key.properties` does not exist, release builds fall back to **debug signing** so local test builds do not fail. Both `key.properties` and `*.jks` / `*.keystore` are gitignored.

Create a release keystore on Windows (example using PowerShell / `keytool`):

```powershell
keytool -genkeypair -v -keystore android\app\yeetrip-release.jks -storetype PKCS12 -keyalg RSA -keysize 2048 -validity 10000 -alias yeetrip
```

Create `android/key.properties` (never commit this file):

```properties
storePassword=YOUR_STORE_PASSWORD
keyPassword=YOUR_KEY_PASSWORD
keyAlias=yeetrip
storeFile=yeetrip-release.jks
```

Build a signed Android App Bundle (`.aab`) for Google Play or a release `.apk`:

```bash
flutter build appbundle --release --dart-define-from-file=env.json
flutter build apk --release --dart-define-from-file=env.json
```

---

## Code Quality, Tests & CI

- **Strict Static Analysis**: [`analysis_options.yaml`](analysis_options.yaml) enables `strict-casts`, `strict-inference`, `strict-raw-types`, `prefer_const_constructors`, `avoid_dynamic_calls`, `unawaited_futures`, and `prefer_final_locals`.
- **Tests**: The [`test/`](test) directory contains 54 `*_test.dart` files covering pure-Dart money/split/rebalance/settle/ML logic, conflict resolution, `LocalShareServer` security, `AuthService`, Drift database & migrations, widget tests, and responsive layouts.
- **CI**: [`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs `flutter pub get`, `flutter analyze`, and `flutter test` on every push and pull request.

Run locally:

```bash
flutter analyze
flutter test
```

*(Note: Web builds under `web/` include `sqlite3.wasm` and `drift_worker.js` for Drift WebAssembly storage, while ML Kit OCR, the `dart:io` Wi-Fi share server, contacts import, Android home widgets, and the Android payment notification listener are native/mobile-specific.)*

---

## Project Structure

```text
lib/
├── main.dart                     # App startup, optional Firebase & App Check init
├── app.dart                      # MaterialApp.router, light/dark themes, EN/HI l10n
├── core/
│   ├── auth/                     # FirebaseAuthBackend, AuthService, guest migration
│   ├── constants/                # Categories, budget templates, offline currency rates
│   ├── ml/                       # Naive Bayes categorizer, heuristic/AI budget, velocity, streaks
│   ├── notifications/            # Local reminder scheduling & rule engine
│   ├── services/                 # Deep links, home widget, payment listener, image store
│   ├── sync/                     # ConflictResolver, LocalShareServer, REST RTDB sync, engine
│   └── ...                       # Money paise math, ReceiptParser, ML Kit & Gemini scanners, Labs
├── data/
│   ├── local/                    # Drift SQLite tables, database, native & WASM connections
│   └── repositories/             # Trip, Expense, Itinerary, Places, Gallery, Comments, Recurring
├── features/
│   ├── auth/                     # Auth modal & profile edit dialog
│   ├── budget/                   # 6-category 100% rebalancer UI
│   ├── dashboard/                # Cooked meter, metrics, fl_chart analytics, Labs cards
│   ├── expenses/                 # Expense form, 4 split modes, receipt scanner sheet
│   ├── gallery/                  # Trip photo gallery (Labs)
│   ├── itinerary/                # Day-by-day schedule view
│   ├── places/                   # flutter_map canvas, search/routing, Geoapify key banner
│   ├── settings/                 # Labs toggle, CSV/JSON export, backups, privacy dialog, account
│   ├── settle/                   # Settlement balances & UPI launcher
│   ├── splash/                   # Animated splash screen
│   ├── sync/                     # Cloud & Same-Wi-Fi share sheet, QR scanner, join dialog
│   └── trips/                    # Trip list, setup/edit, contact picker, debug demo seeder
└── l10n/                         # app_en.arb & app_hi.arb + generated localizations
```

---

## Roadmap

- Complete production Firebase project provisioning (`flutterfire configure`, deployed RTDB member rules, App Check Play Integrity enforcement, and verified Auth flows).
- Capture real app screenshots and store graphics for Play Store submission.
- Add live opt-in FX rate fetching with cached fallback for international trips.
- Promote **Spending Velocity**, **Spending Streaks**, and **Photo Gallery** out of **Labs** after field testing.
- Validate end-to-end iOS build, signing, and App Store packaging.

---

## Privacy

See [`PRIVACY.md`](PRIVACY.md) for details on Contacts, Camera, Notifications, the opt-in Labs Payment Notification Listener, On-Device vs. Gemini Vision receipt scanning, Firebase Authentication/RTDB sync, and Same-Wi-Fi sync.
