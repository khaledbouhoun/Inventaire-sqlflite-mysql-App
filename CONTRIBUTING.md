# Contributing

Thank you for wanting to improve Inventaire.

## Setup

1. Fork the repository, then clone your fork:
   ```bash
   git clone https://github.com/<your-user>/Inventaire-sqlflite-mysql-App.git
   cd Inventaire-sqlflite-mysql-App
   flutter pub get
   ```
2. Create your local configuration: `cp env.example.json env.json` and add an API key for a development server.
3. Point `AppLink.server` in `lib/constant/linkapi.dart` at your server. **Do not commit** a local URL.
4. Run the app: `flutter run --dart-define-from-file=env.json`

## Branches

Branch off `main` and name the branch by its purpose: `feat/<topic>`, `fix/<topic>`, `docs/<topic>` or `chore/<topic>`.

## Commit messages

Use [Conventional Commits](https://www.conventionalcommits.org/), for example `feat(sync): retry with backoff` or `fix(db): …`.

## Code style

- Format the files you change with `dart format`, and follow `.editorconfig`.
- `flutter analyze` must report no errors or warnings.
- Put logic in controllers, not in widgets.
- Write every database change through `DBHelper`. If you change the schema, bump `version` and add an `onUpgrade` step. Never edit `_onCreate` alone.
- New user-facing text must be in French.
- Use `debugPrint` rather than `print` in new code.

## Tests

```bash
flutter test
```

Please add tests for any logic you change. The most useful places to start are the models (`fromJson`/`toJson`), `DBHelper` (with `sqflite_common_ffi`) and the quantity-expression evaluation.

## Pull requests

1. Make sure `flutter analyze` and `flutter test` both pass.
2. Update `CHANGELOG.md` under **[Unreleased]**.
3. Explain what changed and why. For UI changes, include screenshots.
4. Never include secrets, `env.json` or database files.
