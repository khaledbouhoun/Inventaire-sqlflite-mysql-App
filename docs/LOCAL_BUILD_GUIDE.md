# Local build guide — Android employee app

## Requirements

Flutter stable (tested with 3.50/3.51, Dart >= 3.10), Android SDK with
build-tools, a JDK (Android Studio's `jbr` is fine). Check with
`flutter doctor -v`.

## Configuration (never committed)

```powershell
copy env.example.json env.json
# edit env.json: "API_KEY" = the APP_API_KEY of the Laravel server
# optional:      "API_BASE_URL" = "http://<pc-ip>:8000/api" for a local/staging server
git check-ignore env.json     # must print env.json
```

## Test and build (Windows PowerShell)

```powershell
git clone -b claude/zealous-mendel-y1wava https://github.com/khaledbouhoun/inventaire-sqlflite-mysql-app android-app
cd android-app
flutter pub get
flutter analyze          # expected: hints only (avoid_print, file_names), no error/warning
flutter test             # expected: All tests passed (93, 2 skipped = live integration)
.\scripts\build_debug.ps1                       # = flutter build apk --debug --dart-define-from-file=env.json
#   or with the existing key file:
.\scripts\build_debug.ps1 -EnvFile C:\Projects\inventaire\invontaire_local\env.json
```

Output: `build\app\outputs\flutter-apk\app-debug.apk`. Before installing it on
a phone that runs 1.0.0, follow `docs/EMPLOYEE_APP_UPGRADE_GUIDE.md`.

`flutter build apk --release` is intentionally refused while no release key
is configured (see `docs/RELEASE_SIGNING.md`); do not work around it with a
temporary key.

## Live integration test (isolated server only)

`test/integration/live_api_test.dart` runs the phone's real sync engine and
SQLite schema against a real API. It is skipped unless `LIVE_API_URL` is set.
**Never point it at production**: it creates, edits and deletes lines.

1. Run the backend locally on an empty database (backend
   `docs/LOCAL_BUILD_GUIDE.md`), then create:
   * emplacements 1 and 2, round 1 (`pointage`);
   * users `employe_a` (7, emplacement 1, round 1, role employee),
     `employe_b` (8, emplacement 2, round 1, employee), `chef` (9, admin),
     all with password `secret`;
   * products `P1` … `P5`.
2. Run:

```powershell
$env:LIVE_API_URL = 'http://127.0.0.1:8000/api'; $env:LIVE_API_KEY = '<local APP_API_KEY>'
flutter test test/integration/live_api_test.dart
```

Covered: two employees online/offline, automatic sync, ownership (403),
duplicate upload, admin deletion with a pending local edit (conflict, keep
my value), deletion of a synchronized line, admin restore, two phones of the
same employee (stale copy → conflict, take the server value), account
switching with pending work, QR generated offline surviving a refresh, 409
on product/emplacement/round in use, long-offline phone over several feed
pages. Reset the database before each run.
