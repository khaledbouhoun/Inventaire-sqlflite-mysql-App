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
