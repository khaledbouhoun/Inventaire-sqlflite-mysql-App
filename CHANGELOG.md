# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
The app version in `pubspec.yaml` is `1.0.0+1`. No tagged releases exist yet, so this history comes from the git log.

## [Unreleased]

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
