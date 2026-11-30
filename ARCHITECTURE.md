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
  participant A as AppController
  participant S as API
  C->>D: insert row (is_uploaded = 0)
  C->>A: refreshPendingCounts()
  A->>S: GET /test (5 s timeout)
  alt reachable
    A->>S: POST pending rows one by one
    S-->>A: 200/201
    A->>D: mark uploaded = 1
  else unreachable
    A->>A: markOffline(), keep rows pending
  end
```

Sync starts in three situations:

1. The app starts and the database opens.
2. The online state changes from offline to online. Three things can trigger that change: a connectivity event, the app returning to the foreground (`verifyOnline` on resume), or the user pulling to refresh.
3. A QR code is generated or an inventory line is saved.

`connectivity_plus` alone doesn't prove the server is up, so every sync calls `GET /test` first. That check also works on a local network with no internet access. If an upload fails during a sync, the server is checked again and the rest of the loop stops when it's unreachable.

## Database (schema v2)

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

The relationships in the diagram are logical only; no foreign keys are declared. `invontaie` also stores denormalised display names (`inv_lemp_nom`, `inv_pntg_nom`, `inv_usr_nom`, `inv_prd_nom`). `lemp` is the location (*emplacement*) and `pntg` is the stock-take point (*pointage*). Migration v1 → v2 adds `products.prd_qte`. Bulk downloads replace local rows inside a single transaction and batch.

## Technical decisions

- **GetX** handles state, dependency injection and routing in one lightweight package.
- **The local database is the source of truth for the UI.** Screens read from SQLite, and the network only adds to it, so the app behaves the same whether it is online or offline.
- **Per-row upload flags** let any upload be retried at any time and keep each row's status visible to the user.
- **The API key is injected at compile time** (`--dart-define-from-file`) so it stays out of source control.
- **Large JSON responses are decoded on an isolate**, which keeps the UI responsive while big product catalogues sync.

## External integrations

The only external integration is the REST API at `AppLink.server`, listed in the README's [API table](README.md#api). The camera is used for scanning through `qr_code_scanner_plus`.
