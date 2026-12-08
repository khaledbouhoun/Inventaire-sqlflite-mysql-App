# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
The app version in `pubspec.yaml` is `1.1.0+2`. No tagged releases exist yet, so this history comes from the git log.

## [1.1.0+2] — production readiness

Requires the backend from the same branch. Read the deployment sequence in
the backend's `docs/AUTH.md` and `docs/RELEASE_SIGNING.md` first.

### Security
- **Personal employee tokens.** Login sends `device_name` and receives a
  Sanctum token, stored with `flutter_secure_storage` and sent as a Bearer
  header with an installation id.
- The session survives restarts, so offline work continues.
- Logout revokes the token and keeps the local data.
- An expired token pauses synchronization until the employee logs in again.
- Only the logged-in employee's records are uploaded and shown on the issues
  screen.
- The login screen uses `/user/directory` (names only); the employee context
  uses `/user/me`.

### Fixed
- **A QR generation is sent as one request** (`POST /gestqr/generate`)
  instead of two, so the product value and the QR record can no longer be
  half sent, and the counters show one item and one upload per QR.
  Pending rows from the previous version upload unchanged; servers without
  the endpoint get the two former requests.
- **429 stops the sync pass immediately**, and so does a 503 with
  `Retry-After`. No request is sent before `Retry-After`, not even a manual
  retry.
- An invalid quantity expression is refused instead of being saved as 0.
  The phone and the server use the same grammar.
- Conflict resolution is **guarded** against stale screens. It applies only
  to the exact conflict displayed (local edit counter, server revision,
  owner); otherwise nothing changes.

### Added
- Confirmation for both conflict actions.
- Quantities shown as "expression = value", with the server revision, the
  update date and an "administrator correction" flag.
- History of discarded values, with **Restaurer ma saisie**.
- SQLite schema v4 (additive): `inv_server_updated_at`,
  `inv_server_corrected`, and the `conflict_history` table.
- Release signing with a permanent key, with no debug fallback.
- Key rotation and certificate verification scripts
  (`scripts/signing/`), and `docs/RELEASE_SIGNING.md`.

## [Unreleased before 1.1.0]

### Fixed — offline sync data integrity (see docs/SYNC.md)
- Home refresh no longer deletes or overwrites pending QR records, locally generated QR values or pending inventory lines; a failed download (network, 5xx, 401) never touches local data; `GET /gestqr` 404 is treated as an empty list.
- `Product.fromJson` no longer turns a pending QR value into "uploaded" when a row is reloaded.
- Records refused by the server are flagged (`2` = needs attention) with a French reason instead of staying pending forever; 409 is verified before being treated as success; 401 stops the queue instead of retrying.
- Synchronization requests are queued instead of being silently dropped while another sync runs; uploads and refreshes no longer race.
- Inventory lines are matched on Product + Round + User + Emplacement: a line from another round is never reused.
- Older offline uploads can no longer overwrite newer inventory counts (server revision + explicit conflict resolution).
- Database backup used a wrong file name and exported nothing.

### Added
- `SyncService` (queue, exponential backoff, triggers on start / resume / connectivity / save), sync status card (pending QR, pending inventory, to check, last sync, error detail), "Éléments à vérifier" screen with conflict resolution, pending-data warning on logout and exit, "Sauvegarder la base" menu entry.
- SQLite schema v3 (additive): `sync_error`, `sync_error_code`, `last_sync_attempt`, `retry_count`, inventory `inv_uuid`, `inv_client_rev`, `inv_rev`, `inv_server_*`, identity indexes.
- Release builds fail without `API_KEY`; `scripts/build_release.{ps1,sh}`; distinct "Configuration API invalide" / "Clé API refusée" states.
- Automated tests (41) covering the offline/sync scenarios and the v2 → v3 migration.

### Added
- Project documentation: README, ARCHITECTURE, CONTRIBUTING, SECURITY, CHANGELOG.
- `env.example.json` template and a CI workflow that runs static analysis.

### Removed
- Three unused dependencies: `crypto`, `animated_custom_dropdown` and `image`.

### Security
- The API key is now read from a compile-time environment variable (`API_KEY`) instead of being hard-coded. `env.json` is git-ignored.

### Fixed
- Sync now checks the API's `/test` endpoint and handles switching between offline and online more reliably.

### Changed
- The remaining UI labels are now in French, and numbers use French formatting.
- Database schema v2 adds `products.prd_qte`; batch sync now runs atomically in a transaction.
- The Android UI was redesigned, and the QR ticket list now shows only `prd_qte`.
- Gradle and Kotlin versions were updated.

### Fixed (earlier)
- The API key header is now sent on every request.
- Login validation now requires both a user and a password (`OR` → `AND`).
- Dead endpoints were removed and the database backup path was corrected.

## [1.0.0] — initial development

- First version: login, product download, QR assignment and scanning, inventory entry, and offline-first SQLite storage with automatic sync.
