# Security Policy

## Reporting a vulnerability

Please **do not open a public issue** for a security problem. Report it privately through GitHub's
[private vulnerability reporting](https://github.com/khaledbouhoun/Inventaire-sqlflite-mysql-App/security/advisories/new). Include:

- the affected file or feature,
- the steps to reproduce,
- the impact.

You will get an acknowledgement as soon as possible. Please give the maintainer reasonable time to release a fix before you disclose anything.

## Supported versions

Only the latest commit on `main` is supported.

## Security practices for this project

- **Secrets:** the API key is provided at build time through `env.json` (git-ignored) and `--dart-define-from-file`. Never commit real keys. Because any key compiled into an APK can be extracted, the server must not rely on that key alone to authorise requests.
- **Transport:** production must use HTTPS. Use `http://` only for local development.
- **Credentials:** the password is sent only to `/user/login` and is never stored on the device.
- **Local data:** the SQLite database is kept in app-private storage. Treat a rooted or shared device as untrusted.
- **Logging:** never log credentials, keys or full response bodies.

## Known limitation: shared API key in the APK

The `X-API-KEY` header is the same for every installation and is compiled into
the APK (`--dart-define`). Anyone with the APK can extract it (`strings`,
`apktool`), so it must be treated as **public**: it keeps away casual traffic,
it does **not** authenticate an employee, and it cannot be revoked per device.

Recommended next step (kept out of this change to preserve the current API
contract and the installed APKs):

1. Issue a per-employee token at login (Laravel Sanctum is already installed:
   `POST /api/user/login` returns `$user->createToken('mobile')->plainTextToken`).
2. Store it on the phone (Android Keystore-backed storage) and send it as
   `Authorization: Bearer …`.
3. Protect write routes with `auth:sanctum` and derive `inv_usr_no` /
   `gqr_usr_no` from the token instead of trusting the request body.
4. Keep the API key during the transition, then retire it.

Rotating the API key: change `APP_API_KEY` on the server **and** ship a new APK
built with the new key. Old APKs then show "Clé API refusée" and stop sending
(their pending data stays on the phone and is sent once the new APK is
installed over the old one — do not uninstall first).
