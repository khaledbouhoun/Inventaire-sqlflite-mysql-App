# Release checklist — employee app

The full system checklist (backend, migration, Windows) is in the backend
repository: `docs/RELEASE_CHECKLIST.md`. App part:

- [ ] `env.json` with the server's `APP_API_KEY`; `git check-ignore env.json` prints it.
- [ ] `flutter pub get`, `flutter analyze` (no error), `flutter test` (all pass).
- [ ] `.\scripts\build_debug.ps1` → `build\app\outputs\flutter-apk\app-debug.apk`.
- [ ] Backend deployed first, `ALLOW_LEGACY_CLIENTS=true`.
- [ ] Certificate check against one 1.0.0 phone (`EMPLOYEE_APP_UPGRADE_GUIDE.md` §2): match / no match written down.
- [ ] Pilot phone: synced on 1.0.0 → `adb install -r` → login → count → sync → 0 pending.
- [ ] Other phones one at a time; never uninstall a phone with unsent counts.
- [ ] Back up `%USERPROFILE%\.android\debug.keystore` (private, outside Git): future updates need it.
