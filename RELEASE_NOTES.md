# Release notes — employee app 1.1.0+2 (December 2026)

Branch `claude/zealous-mendel-y1wava`. Requires the backend from the same
branch (deploy the backend first). Full system notes: backend repository,
`RELEASE_NOTES.md`.

## For employees

- Personal login: each employee signs in with their own account; the session
  survives restarts so offline work continues.
- Counts and QR codes are saved on the phone first and sent automatically
  when the network is back. Nothing is deleted when the server or network
  fails.
- If the office deleted or corrected a line, the phone receives it. When the
  phone has its own unsent value for that line, it asks: keep my value or
  accept the server's. Discarded values can be restored from the history.
- Logout keeps unsent work on the phone and warns about it.

## Technical

- SQLite schema v5 (migrates automatically from 1.0.0, additive, pending
  rows preserved; covered by `test/db_migration_test.dart`).
- Change-feed cursor (`GET /api/invontaies/changes`), tombstones, conflict
  states, 429/503 back-off with `Retry-After`.
- Build without `API_KEY`: the app shows "not configured" and sends nothing.
- Production URL: `https://inventaire.zakawatt.com/api` (overridable with
  `API_BASE_URL` in `env.json`).

## Distribution

Standard Flutter **debug** APK (`scripts\build_debug.ps1`), no custom signing
key. Read `docs/EMPLOYEE_APP_UPGRADE_GUIDE.md` before installing over 1.0.0:
it updates in place only if 1.0.0 was signed with this PC's debug key.

## Verification (2026-12-07)

- `flutter analyze`: no errors or warnings (hints only).
- `flutter test`: 93 passed (+2 live tests skipped by default).
- Live integration against a real API + MySQL (isolated): 2/2 scenarios passed.
- APK build: to run on the Windows PC (`docs/LOCAL_BUILD_GUIDE.md`).

## Known limits

- QR deletions on the server are not propagated to phones.
- Phones still on 1.0.0 do not receive deletions.
