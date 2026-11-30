# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
The app version in `pubspec.yaml` is `1.0.0+1`. No tagged releases exist yet, so this history comes from the git log.

## [Unreleased]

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
