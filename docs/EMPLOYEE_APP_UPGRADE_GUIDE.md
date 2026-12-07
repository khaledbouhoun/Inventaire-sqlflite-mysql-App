# Employee app upgrade guide: 1.0.0 → 1.1.0 (debug APK)

Decision of 2026-12-07: the new version is distributed as the **standard
Flutter debug APK** (`flutter build apk --debug`). No custom signing key is
created or used.

The one rule: **never uninstall the app on a phone that still has unsent
counts.** Uninstalling deletes the phone's SQLite database.

## 1. Why the signature matters

Android installs an update over an existing app only when both are signed
with the same certificate and have the same `applicationId`
(`com.example.invontaire_local`, unchanged).

Version 1.0.0 was built from the default Flutter template, which signs
*release* APKs with the **debug key of the PC that built it**
(`%USERPROFILE%\.android\debug.keystore`). A debug APK is signed with the same
kind of key. So:

* if 1.0.0 was built on **this same PC** (same `debug.keystore`), the new
  debug APK **updates it in place** and keeps all its data;
* if 1.0.0 was built on another PC, or `debug.keystore` was recreated since,
  Android refuses the update ("App not installed" / `INSTALL_FAILED_UPDATE_INCOMPATIBLE`).
  Nothing is lost, but the app cannot be updated without the procedure in §4.

Version 1.1.0+2 has `versionCode` 2 (> 1), so the update is accepted when the
certificates match.

## 2. Check the certificates first (read-only)

On the build PC, after `.\scripts\build_debug.ps1` (it prints the new APK's
certificate). With one 1.0.0 phone connected by USB (USB debugging on):

```powershell
adb shell pm path com.example.invontaire_local
#   package:/data/app/~~xxxx/com.example.invontaire_local-yyyy/base.apk
adb pull /data/app/~~xxxx/com.example.invontaire_local-yyyy/base.apk installed-1.0.0.apk
& "$env:LOCALAPPDATA\Android\sdk\build-tools\<version>\apksigner.bat" verify --print-certs installed-1.0.0.apk
& "$env:LOCALAPPDATA\Android\sdk\build-tools\<version>\apksigner.bat" verify --print-certs build\app\outputs\flutter-apk\app-debug.apk
```

`adb pull` only copies the installed APK; it changes nothing on the phone.
Compare the two `Signer #1 certificate SHA-256 digest` lines.

## 3. Certificates match: in-place update

For each phone:

1. Server already upgraded (backend first, `ALLOW_LEGACY_CLIENTS=true`).
2. On the phone (still 1.0.0): connect to the network and send everything
   (sync). Avoid pulling to refresh the home screen before the sync
   (1.0.0 could drop QR codes that were not uploaded yet).
3. Install over it, **without uninstalling**:
   `adb install -r app-debug.apk` (or open the APK on the phone and choose
   *Update*).
4. Open the app: the database migrates to schema v5 automatically; pending
   records are kept. The employee logs in again (personal token).
5. Check the sync badge: 0 pending / 0 errors, and the back-office shows the
   phone's counts.

If step 3 says "App not installed", stop: go to §4. Do not uninstall.

## 4. Certificates differ: safe clean-install plan

The update is impossible without uninstalling, and uninstalling erases the
phone's data. Do it only when the phone has nothing left to send:

1. Keep the server in transition mode (`ALLOW_LEGACY_CLIENTS=true`) so 1.0.0
   can still upload.
2. On the 1.0.0 phone: sync until the app shows nothing pending. Stop new
   counting on that phone.
3. Verify on the server (back-office, filter on the employee / emplacement /
   round) that **every** count shown on the phone is present with the same
   quantity. Note any QR generated on the phone and check it exists on the
   server.
4. Only after that check, and with the owner's approval for that phone:
   uninstall 1.0.0, install the debug APK, log in. The phone downloads its
   lines from the server (change feed).
5. Do phones one at a time. A phone that cannot reach the server keeps 1.0.0
   until it has synced.

Release 1.0.0 is not debuggable, so its SQLite file cannot be copied off the
phone without root; the server check in step 3 is the backup.

## 5. Notes on the debug APK

* Larger and slower to start than a release build; behaviour and data are
  the same.
* Every future update must be built on the **same PC** (same
  `debug.keystore`). Back up `%USERPROFILE%\.android\debug.keystore` somewhere
  safe and private; if it is lost, phones can only be updated by the
  clean-install plan above.
* Build it with the API key (`--dart-define-from-file=env.json`); otherwise
  the app shows "not configured" and never sends anything.
