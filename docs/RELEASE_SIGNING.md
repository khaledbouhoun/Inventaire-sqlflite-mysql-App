# Release signing (Android)

> **Current decision (2026-12-07): no release key is created or used.** The
> employee app is distributed as the standard Flutter **debug** APK, see
> `docs/EMPLOYEE_APP_UPGRADE_GUIDE.md`. This document only applies if a
> permanent release key is decided later.

Android installs an update **only if it is signed with the same key** as the
installed app (or with a key that the installed key has delegated to via
key rotation, Android 9+). If the key changes, the update is refused and
the only way out is to uninstall, **which deletes every inventory count still
waiting on the phone**.

Up to version 1.0.0+1, release APKs were signed with the **debug key** of the
PC that built them (`signingConfig = signingConfigs.getByName("debug")`).
From 1.1.0+2 on, the release build:

* uses a **permanent release key**, read from `android/key.properties`
  (git-ignored) or from environment variables;
* **fails** when that key is not configured. There is no debug fallback.

Never change `applicationId` (`com.example.invontaire_local`). Another ID
would install a second, empty app beside the old one.

## 1. Create the release key (once)

Do this on the build PC, in a folder **outside the repository** (for example
`D:\secure\inventaire\`):

```bash
scripts/signing/create_release_keystore.sh /secure/inventaire/inventaire-release.jks
```

PowerShell equivalent (JDK `keytool`):

```powershell
keytool -genkeypair -v -keystore D:\secure\inventaire\inventaire-release.jks -storetype PKCS12 `
  -alias inventaire-release -keyalg RSA -keysize 4096 -validity 10950 -dname "CN=Inventaire, O=Zakawatt, C=DZ"
```

Use a strong password and store it in a password manager. Never put the
password in a script, a command line saved in history, or Git.

Then write the certificate's SHA-256 (`keytool -list -v -keystore … -alias
inventaire-release`, line `SHA256:`) into
`android/signing/expected-certificates.txt` as `release_sha256=…`, and commit
that file. Fingerprints are public; they are not secrets.

## 2. Back up the key (mandatory)

Losing the keystore or its password means that **no future update can ever be
installed** over the app. Keep at least two copies, in different places:

1. an encrypted copy, such as a password-protected archive or a password
   manager attachment, kept off the build PC;
2. an offline copy, such as a USB key in a safe.

Each copy holds:

* `inventaire-release.jks` and its password;
* the old debug keystore, `%USERPROFILE%\.android\debug.keystore`. You need
  it for the key rotation below, as long as phones run 1.0.0;
* `signing-lineage.bin`, created in step 4.

Test a restore at least once: build from the backup copy and check the
fingerprints (step 5).

## 3. Configure the build

Create `android/key.properties`. It is git-ignored and must never be committed.

```properties
storeFile=D:/secure/inventaire/inventaire-release.jks
storePassword=...
keyAlias=inventaire-release
keyPassword=...
```

Alternatively, set these environment variables:

* `ANDROID_KEYSTORE_PATH`
* `ANDROID_KEYSTORE_PASSWORD`
* `ANDROID_KEY_ALIAS`
* `ANDROID_KEY_PASSWORD`

Then build with `scripts/build_release.ps1` or `scripts/build_release.sh`.

## 4. Upgrading phones that run 1.0.0 (debug-signed)

Can the installed APKs be upgraded without uninstalling? **Only if the
original debug keystore still exists.** That is the
`%USERPROFILE%\.android\debug.keystore` of the PC that built 1.0.0.
Check it now:

```powershell
keytool -list -v -keystore $env:USERPROFILE\.android\debug.keystore -storepass android -alias androiddebugkey
```

Then compare its SHA-256 with the APK installed on a phone. Either:

* copy the installed APK (`adb shell pm path com.example.invontaire_local`,
  then `adb pull`) and run `apksigner verify --print-certs`; or
* compare with the APK file that was distributed.

### If the debug key is available

Use **key rotation**, so phones move to the release key and stay
upgradable:

```bash
# Once: lineage "debug key -> release key" (debug keystore password: android)
OLD_KS_PASS=android NEW_KS_PASS='<release password>' \
  scripts/signing/create_rotation_lineage.sh ~/.android/debug.keystore androiddebugkey \
  /secure/inventaire/inventaire-release.jks inventaire-release /secure/inventaire/signing-lineage.bin

# Each release while 1.0.0 phones may still exist:
OLD_KS_PASS=android NEW_KS_PASS='<release password>' \
  scripts/signing/sign_with_rotation.sh build/app/outputs/flutter-apk/app-release.apk \
  /secure/inventaire/app-release-1.1.0.apk ~/.android/debug.keystore androiddebugkey \
  /secure/inventaire/inventaire-release.jks inventaire-release /secure/inventaire/signing-lineage.bin
```

The result is signed as follows:

* **v1/v2 signature with the debug key.** Android 7.0–8.1 (API 24–27)
  accepts it as an update, because it is the same key as before.
* **v3 signature with the release key, plus the lineage.** Android 9+
  accepts it as an update, because the lineage proves that the debug key
  handed over to the release key.

Set `legacy_sha256=` in `android/signing/expected-certificates.txt` to the
debug key's SHA-256 while you make rotation builds. On Windows, run these
scripts from Git Bash, or run the same `apksigner` commands (`apksigner.bat`
in the SDK `build-tools` folder).

This was tested with throwaway keys:

* the rotated APK verifies with the old certificate for API 24–27 and with
  the new one for API 28+;
* the verify script rejects a plain debug-signed APK, an APK signed with an
  unexpected key, and a rotated APK checked against the wrong expectations.

### If the debug key is lost

An update is impossible, **and uninstalling would delete pending data.**
Follow this order on every phone:

1. Keep 1.0.0 installed. Connect to the server and let it send everything
   until the counters show 0 pending and 0 refused. Resolve any conflicts.
2. Make a backup: menu → *Sauvegarder la base* (copy in `Download/`). Copy it
   to a PC.
3. Only when the counters are at 0 **and** the backup is copied, uninstall
   1.0.0 and install 1.1.0.

Never uninstall a phone that still shows pending or refused items.

## 5. Check every APK before distributing it

```bash
scripts/signing/verify_apk_signature.sh path/to/app-release.apk
```

The script fails (exit code 1) when any of these is true:

* the signature is invalid;
* the APK is debug-signed without a declared rotation;
* any certificate differs from `android/signing/expected-certificates.txt`;
* in rotation mode, Android 7–8 would not see the old key, or the lineage
  is missing.

This keeps the signing certificate the same from one release to the next.

## 6. Versioning

Each APK must have a higher `versionCode` than the installed one.
1.1.0+2 means `versionName` 1.1.0 and `versionCode` 2. Android refuses to
install an APK with an equal or lower code as an update.
