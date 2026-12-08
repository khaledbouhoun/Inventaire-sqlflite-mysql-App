# Architecture

## Overview

Inventaire is a single Flutter client built on **GetX**. Views stay thin; each screen has a controller that holds its state and logic. All persistence goes through one SQLite helper (`DBHelper`), and all network calls go through one HTTP wrapper (`Crud`). A permanent `AppController` owns connectivity state and background sync.

```mermaid
flowchart TB
  subgraph Presentation
    V1[Login] --- V2[Home] --- V3[QrPage] --- V4[Invontaire] --- V5[QRViewExample scanner]
  end
  subgraph Controllers
    LC[LoginController] 
    HC[HomeController]
    QC[QrController]
    IC[InvontaireController]
    AC[AppController - permanent]
  end
  subgraph Data
    DB[DBHelper - sqflite singleton]
    CR[Crud - http + X-API-KEY]
  end
  V1-->LC; V2-->HC; V3-->QC; V4-->IC
  LC-->CR; HC-->CR; HC-->DB; QC-->DB; IC-->DB; IC-->CR
  AC-->DB; AC-->CR
  CR-->API[(REST API / MySQL)]
```

## Modules

| Module | Responsibility |
|---|---|
| `main.dart` | Initialises `SharedPreferences` (`MyServices`) and starts `GetMaterialApp` on `Login`. |
| `intialbindings.dart` | Registers `Crud`, `AppLink`, `Dialogfun` and the permanent `AppController`. |
| `class/crud.dart` | GET/POST wrapper. Calls `/test` before each request and decodes large responses on a background isolate. A 200/201 response marks the app online. |
| `controoler/app_controller.dart` | Listens to connectivity and the app lifecycle, verifies that the server is reachable, holds the pending counters (QR assignments and inventory lines), and uploads pending products, QR assignments and inventory lines. |
| `controoler/login_controller.dart` | Loads the users and posts the credentials to `/user/login`. |
| `controoler/home_controller.dart` | Downloads products and QR assignments, stores them in SQLite, and links to the other screens. |
| `controoler/qr_controller.dart` | Paginated, debounced product search; generates a QR value and saves it with a transaction. |
| `controoler/invontaire_controller.dart` | Loads inventory lines (local data first, then the server), selects products by search or scan, evaluates quantity expressions, and saves locally before syncing. |
| `data/db_helper.dart` | Schema, migrations, batched inserts and upload flags. |

## Login flow

```mermaid
sequenceDiagram
  participant U as User
  participant L as LoginController
  participant S as API
  L->>S: GET /user
  U->>L: select user + password
  L->>S: POST /user/login {usr_nom, usr_pas}
  S-->>L: 200 | 401
  L->>U: Home(arguments: user) or error snackbar
```

Every request carries the static `X-API-KEY` header. The app gets no session token: the logged-in user is passed to `Home` as a navigation argument and is not saved to disk.

## Offline-first data flow

```mermaid
sequenceDiagram
  participant C as Controller
  participant D as SQLite
  participant Q as SyncService
  participant S as API
  C->>D: save row (state 0 = pending)
  C->>Q: requestSync() (queued if a pass is running)
  Q->>S: POST pending rows (one pass at a time, shared lock)
  alt 200/201
    Q->>D: state 1 (only if not edited meanwhile)
  else 409 / 404 / 422
    Q->>D: verify, else state 2 + reason (kept)
  else offline / 5xx
    Q->>Q: keep pending, retry with backoff
  else 401
    Q->>Q: pause queue ("Clé API refusée")
  end
  Note over Q,S: refresh = upload first, then download + non-destructive merge
```

Full rules, states and the inventory conflict policy: [docs/SYNC.md](docs/SYNC.md).
`AppController` owns connectivity monitoring and the app lifecycle; `SyncService`
(`lib/sync/`) owns every upload, download, retry and status counter.

## Database (schema v3)

```mermaid
erDiagram
  products {
    TEXT prd_no PK
    TEXT prd_nom
    TEXT prd_qr
    REAL prd_qte
    INTEGER uploaded
  }
  gestqr {
    INTEGER gqr_no PK
    INTEGER gqr_lemp_no PK
    INTEGER gqr_usr_no PK
    TEXT gqr_prd_no
    TEXT gqr_date
    INTEGER is_uploaded
  }
  invontaie {
    INTEGER inv_no PK
    INTEGER inv_lemp_no
    INTEGER inv_pntg_no
    INTEGER inv_usr_no
    TEXT inv_prd_no
    TEXT inv_exp
    REAL inv_qte
    TEXT inv_date
    INTEGER is_uploaded
  }
  products ||--o{ gestqr : "gqr_prd_no"
  products ||--o{ invontaie : "inv_prd_no"
```

The relationships in the diagram are logical only; no foreign keys are declared. `invontaie` also stores denormalised display names (`inv_lemp_nom`, `inv_pntg_nom`, `inv_usr_nom`, `inv_prd_nom`). `lemp` is the location (*emplacement*) and `pntg` is the stock-take point (*pointage*). Migration v1 → v2 adds `products.prd_qte`; v2 → v3 adds the sync columns (`sync_error`, `sync_error_code`, `last_sync_attempt`, `retry_count`, and for `invontaie` `inv_uuid`, `inv_client_rev`, `inv_rev`, `inv_server_no`, `inv_server_qte`, `inv_server_exp`, `inv_server_rev`) plus identity indexes. Downloads are merged inside a transaction and never delete or overwrite rows in state 0 or 2.

## Technical decisions

- **GetX** handles state, dependency injection and routing in one lightweight package.
- **The local database is the source of truth for the UI.** Screens read from SQLite, and the network only adds to it, so the app behaves the same whether it is online or offline.
- **Per-row upload flags** let any upload be retried at any time and keep each row's status visible to the user.
- **The API key is injected at compile time** (`--dart-define-from-file`) so it stays out of source control.
- **Large JSON responses are decoded on an isolate**, which keeps the UI responsive while big product catalogues sync.

## External integrations

The only external integration is the REST API at `AppLink.server`, listed in the README's [API table](README.md#api). The camera is used for scanning through `qr_code_scanner_plus`.
