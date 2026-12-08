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

## Authentication: personal tokens (since 1.1.0)

The `X-API-KEY` header is the same for every installation and is compiled into
the APK, so anyone holding the APK can extract it. It is therefore treated as
**public**: it keeps casual traffic away and identifies nobody.

**Identity comes from a personal token.** At login the app sends
`device_name`, and the server returns a Sanctum token for that employee on
this phone.

* The token is stored with `flutter_secure_storage`, which uses
  Keystore-backed encryption. It is never stored in SharedPreferences,
  SQLite or the database backup.
* It is sent as `Authorization: Bearer …` with every request, together with
  a random installation id (`X-Device-Id`) used for rate limiting.
* The server derives the employee from the token. It refuses any
  `inv_usr_no` / `gqr_usr_no` that belongs to someone else (403), and
  employees cannot read other employees' records.
* Administrative actions require an administrator token. They are:
  - corrections and deletions of inventory lines;
  - user registration, password and role changes;
  - imports, and product, emplacement and round changes.
* Logout revokes the token on the server, when reachable, and deletes it
  from the phone. **Local data, pending records included, is kept.**
* An expired or revoked token (401 `invalid_token`) stops synchronization.
  The employee is asked to log in again, and nothing is lost.

### Shared phones

Pending records are uploaded **only with their owner's token**. If employee A
logs out with unsent work and employee B logs in on the same phone:

* B's session never sends A's records;
* the issues screen shows B only B's conflicts;
* A's records stay on the phone until A logs in again on it.

The logout warning says so. If A cannot come back, the data can still be
recovered from the backup (*Sauvegarder la base*).

### Transition

During the rollout, the server can still serve old APKs without a token
(`ALLOW_LEGACY_CLIENTS=true`). That mode is **insecure** and must be turned
off once every phone runs 1.1.0 or later. See the backend's `docs/AUTH.md`.

Rotating the API key: change `APP_API_KEY` on the server **and** ship a new
APK built with the new key. Old APKs then show "Clé API refusée" and stop
sending. Their pending data stays on the phone and is sent once the new APK
is installed over the old one. Do not uninstall first.

### Release signing

Release APKs are signed with a permanent release key kept outside Git. They
are never signed with the debug key. See
[docs/RELEASE_SIGNING.md](docs/RELEASE_SIGNING.md).
