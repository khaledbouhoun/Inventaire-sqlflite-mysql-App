# Inventaire — Offline-First Inventory App

![Flutter](https://img.shields.io/badge/Flutter-Dart%203.10+-02569B?logo=flutter)
![Platform](https://img.shields.io/badge/platform-Android-3DDC84?logo=android)
![Storage](https://img.shields.io/badge/storage-SQLite%20(sqflite)-003B57?logo=sqlite)
![State](https://img.shields.io/badge/state-GetX-8A2BE2)

A Flutter mobile app for **stock-taking (inventaire) in warehouses and stores**. Staff log in, assign QR codes to products, scan those codes, and record counted quantities. **It works without a network connection.** Everything is saved to a local SQLite database first, then uploaded to a REST API (backed by MySQL) once the server can be reached.

> The UI is in French, because the app was built for French-speaking teams.

---

## Why it exists

Warehouses often have patchy Wi-Fi or mobile coverage. A count that depends on a live connection stops or loses data whenever the signal drops. This app writes each action to the device first, keeps a counter of what is still waiting to upload, and syncs automatically when the server answers again.

## Key features

| Feature | Description |
|---|---|
| **User login** | Pick a user from the server's list, then enter a password. The server checks the credentials. |
| **Offline-first storage** | Products, QR assignments and inventory lines are stored in SQLite, and every row carries an upload flag. |
| **Automatic sync** | Watches connectivity, checks that the API is actually reachable via `/test`, and uploads pending rows at startup, after each save, and whenever the app switches from offline to online. |
| **QR assignment** | Generates a `"<code> / <name>"` QR value for products that don't have one, then records who assigned it and where (`gestqr`). |
| **QR scanning** | Uses the camera (with a flash toggle) to find a product by its QR code. |
| **Quantity entry with arithmetic** | The quantity field accepts expressions such as `12*4+3`, evaluated with `math_expressions`. |
| **Search** | Search products by code or name, with debouncing and paginated lists. |
| **Pending counters** | The home screen shows how many QR assignments and inventory lines are still waiting to upload. |
| **French formatting** | Numbers are shown in French format via `intl`. |

## Screenshots

There are no screenshots in the repository yet. See [Recommended screenshots](#recommended-screenshots).

## Tech stack

| Layer | Technology |
|---|---|
| Framework | Flutter (Dart SDK `>=3.10.0 <4.0.0`) |
| State management / DI / navigation | [GetX](https://pub.dev/packages/get) |
| Local database | [sqflite](https://pub.dev/packages/sqflite) (schema v2) |
| Networking | [http](https://pub.dev/packages/http) + [connectivity_plus](https://pub.dev/packages/connectivity_plus) |
| QR | [qr_flutter](https://pub.dev/packages/qr_flutter) (render), [qr_code_scanner_plus](https://pub.dev/packages/qr_code_scanner_plus) (scan) |
| Misc | `shared_preferences`, `intl`, `math_expressions` |
| Backend (separate project) | REST API over a MySQL database. It is **not** part of this repository. |

## Architecture at a glance

```mermaid
flowchart LR
  UI[Views<br/>lib/view] --> C[GetX Controllers<br/>lib/controoler]
  C --> DB[(SQLite<br/>DBHelper)]
  C --> API[Crud HTTP client]
  API -->|X-API-KEY| S[(REST API + MySQL)]
  AC[AppController<br/>connectivity + sync] --> DB
  AC --> API
```

For layers, data flow, the database schema and sync rules, see **[ARCHITECTURE.md](ARCHITECTURE.md)**.

## Project structure

```
lib/
├── main.dart               # Entry point, GetMaterialApp, SharedPreferences service
├── intialbindings.dart     # Global dependency injection (Crud, AppController, …)
├── class/                  # HTTP client (Crud) and request-status helpers
├── constant/               # API endpoints (linkapi.dart), colors, theme
├── controoler/             # GetX controllers: app, login, home, qr, inventaire
├── data/
│   ├── db_helper.dart      # SQLite schema, migrations and queries
│   └── model/              # Product, User, GestQr, Invontaie, settings models
├── fonctions/              # Dialogs, snackbars, exit confirmation
└── view/
    ├── screen/             # Login, Home, QR page, Inventaire, QR scanner
    └── widget/             # Reusable UI components (ui_kit, cards, …)
```

> Some folder names, such as `controoler` and `invontaire`, keep their original spelling, because renaming them would touch every import.

## Getting started

### Prerequisites

- Flutter SDK with Dart ≥ 3.10 (`flutter --version`)
- Android SDK and a device or emulator with a camera (needed for QR scanning)
- Access to a running instance of the Inventaire REST API, plus its API key

### Installation

```bash
git clone https://github.com/khaledbouhoun/Inventaire-sqlflite-mysql-App.git
cd Inventaire-sqlflite-mysql-App
flutter pub get
```

### Configuration

**1. API key (required).** The app reads it at compile time (`String.fromEnvironment('API_KEY')`, see `lib/constant/app_config.dart`). Copy the template and fill it in:

```bash
cp env.example.json env.json   # env.json is git-ignored, never commit it
```

```json
{ "API_KEY": "same value as APP_API_KEY on the Laravel server", "API_BASE_URL": "" }
```

`API_BASE_URL` is optional (default `https://inventaire.zakawatt.com/api`); use it for a local/staging server, e.g. `http://192.168.1.10:8000/api`.

Protections against a build without key:

- **Release builds fail** in Gradle when `API_KEY` is missing (`android/app/build.gradle.kts`), so a plain `flutter build apk --release` can no longer produce an APK that gets HTTP 401 on every request.
- At runtime, a missing key shows **"Configuration API invalide"** (nothing is sent); a key refused by the server shows **"Clé API refusée"** — never "Hors ligne".

### Database

You don't need to set anything up. On first launch, `DBHelper` creates `zakawatt_inventaire_Database.db` in the app's private database directory. Upgrades run automatically in `onUpgrade` and only add columns/indexes (v2: `products.prd_qte`; v3: sync status and inventory revision columns). Synchronization rules are documented in [docs/SYNC.md](docs/SYNC.md).

### Run

```bash
flutter run --dart-define-from-file=env.json
```

## Testing & quality

```bash
flutter analyze     # static analysis (flutter_lints)
flutter test        # unit + scenario tests (SQLite through sqflite_common_ffi)
```

`test/sync_scenarios_test.dart` runs the offline/sync scenarios (pending QR during refresh, failed downloads, 409/422, concurrent sync requests, network loss, app restart, logout, round change, two devices, stale offline device, retries) against a fake server implementing the Laravel rules. `test/db_migration_test.dart` upgrades a real v2 database. GitHub Actions runs analysis and tests on every push and pull request (see [.github/workflows/ci.yml](.github/workflows/ci.yml)).

## Build & deployment

Use the scripts: they check `env.json`, run the tests and build the release APK.

```powershell
.\scripts\build_release.ps1        # Windows (PowerShell)
```

```bash
scripts/build_release.sh            # Linux / macOS / Git Bash
```

Equivalent manual command:

```bash
flutter build apk --release --dart-define-from-file=env.json
# Output: build/app/outputs/flutter-apk/app-release.apk
```

VS Code: the debug / profile / release launch configurations in `.vscode/launch.json` all pass `--dart-define-from-file=env.json`.

Release builds need the permanent release key, configured in `android/key.properties` or through environment variables. They fail without it and never fall back to the debug key. Read [docs/RELEASE_SIGNING.md](docs/RELEASE_SIGNING.md) before the first release. It covers:

- creating and backing up the key;
- upgrading phones that run the debug-signed 1.0.0, using key rotation;
- verifying certificates with `scripts/signing/verify_apk_signature.sh`.

**Do not change `applicationId`** (`com.example.invontaire_local`): installed apps could then not be updated.

## API

The app uses these endpoints, all relative to `AppLink.server`. Every request carries the `X-API-KEY` header. After login it also carries the employee's token (`Authorization: Bearer`) and `X-Device-Id`.

| Method | Endpoint | Purpose |
|---|---|---|
| GET | `/test` | Checks that the server is reachable |
| GET | `/user/directory` | Lists user names for the login screen |
| POST | `/user/login` | Checks credentials (`usr_nom`, `usr_pas`, `device_name`) and returns the personal token |
| GET | `/user/me` | Returns the logged-in employee's current emplacement and round |
| POST | `/user/logout` | Revokes the token |
| GET | `/products` | Downloads the product catalogue |
| POST | `/products/{prd_no}` | Uploads a product's QR value |
| GET | `/gestqr/{lemp}/{usr}` | Downloads QR assignments for a location and user |
| POST | `/gestqr` | Uploads a QR assignment |
| GET | `/invontaies?usr_no=&lemp_no=&pntg_no=` | Downloads inventory lines |
| POST | `/invontaies` | Uploads an inventory line |

## Security

- Never commit `env.json`. It is already git-ignored.
- The API key compiled into the APK can be extracted from it. It filters casual traffic but does not identify anyone.
- Employees are identified by a personal token kept in encrypted storage. See [SECURITY.md](SECURITY.md).

To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Version history is in [CHANGELOG.md](CHANGELOG.md).

## License

No license has been chosen yet, so all rights are reserved by the author. Please ask before you reuse this code.

## Author

**Khaled Bouhoun** — [@khaledbouhoun](https://github.com/khaledbouhoun)

## Recommended screenshots

Put screenshots in `docs/screenshots/` and add them to the Screenshots section above:

| File | Screen |
|---|---|
| `01-login.png` | Login with the user picker |
| `02-home.png` | Home screen with sync status and pending counters |
| `03-qr-assign.png` | QR page with a product selected and its QR code |
| `04-scan.png` | Camera scanner |
| `05-inventaire.png` | Inventory entry with a quantity expression |
| `06-offline.png` | Offline banner with items pending |
