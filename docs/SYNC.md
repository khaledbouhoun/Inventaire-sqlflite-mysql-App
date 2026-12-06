# Offline-first synchronization

The Laravel API (MySQL) is the source of truth for data that has been
synchronized. SQLite on the phone is the working copy: employees keep working
offline, and nothing they record is removed until the server has confirmed it.

## Rules

1. A record that is **pending** (`0`) or **needs attention** (`2`) is never
   deleted or overwritten by a refresh.
2. Server data is merged only after a **successful** download. A failed request
   (network, timeout, 5xx, 401) leaves local tables exactly as they were.
3. `GET /gestqr/{lemp}/{usr}` answering **404 "Record not found"** is a valid
   empty list. Synchronized rows are replaced; pending rows are kept.
4. Pending work is uploaded **before** every refresh, and uploads and merges
   share one lock, so they never interleave.
5. Logging out does not delete local data. Every query shown to an employee is
   scoped to that employee (user + emplacement + round). The upload queue sends
   pending work from **every** employee who used the phone.

## Sync states

The existing columns are reused: `products.uploaded`, `gestqr.is_uploaded` and
`invontaie.is_uploaded`.

| Value | Meaning | Retried automatically |
|---|---|---|
| `0` | Pending | yes, with backoff |
| `1` | Synchronized | — |
| `2` | Needs attention (refused by the server) | no; the employee retries it or resolves it |

Each table also has `sync_error_code`, `sync_error`, `last_sync_attempt` and
`retry_count`. Schema v3 adds these columns; the migration only adds things.

## HTTP outcome → action (`lib/sync/sync_policy.dart`)

| Answer | Action |
|---|---|
| 200 / 201 | Mark synchronized. Store the server number or revision from `data`. |
| 409 (QR) | Compare the `data` record, or look it up with `GET /gestqr?lemp_no&usr_no&prd_no`. If it is the same (emplacement, user, product), mark it synchronized. Otherwise state 2 `conflict`. |
| 409 (inventory) | If the server value equals the local one, mark it synchronized. Otherwise state 2 `conflict`, and keep the server value (`inv_server_*`) beside the local one. |
| 404 | State 2 `not_found` (the product was deleted on the server). |
| 422 | State 2 `validation`, or `not_found` when a referenced product/user is invalid. Laravel messages are stored in `sync_error`. |
| 401 / 403 / no API key | Stop the queue and set `authBlocked`. Records are untouched, with no retry loop. The queue resumes on a successful probe or a manual retry. |
| 5xx, 408, 429 | Keep pending, `retry_count + 1`, and retry with backoff (5 s → 5 min). |
| Network error / timeout | Stop the pass, keep pending, and retry with backoff or when connectivity returns. |

## Queue (`lib/sync/sync_service.dart`)

- One pass runs at a time. A request that arrives during a pass is **queued**
  and runs right after it. Nothing is skipped.
- Triggers: app start, connectivity restored, app resumed, a record saved,
  a QR generated, pull-to-refresh, a periodic timer (every 2 min while work is
  pending), backoff retries, and manual retry.
- A record is marked synchronized only if it has not been edited since it was
  sent (`inv_client_rev`). A newer edit stays pending and is sent next.

## Inventory conflict policy

**Identity:** a line is identified by `(inv_lemp_no, inv_pntg_no, inv_usr_no, inv_prd_no)`,
that is emplacement + round + user + product. Both SQLite and MySQL use it.
MySQL has a unique index on it when existing data allows one.

**Device clocks are never used** to decide which write wins. `inv_date` is for
display only. The server keeps a revision `inv_rev` instead:

- Each local line has a stable client id `inv_uuid` and a local edit counter
  `inv_client_rev`. It remembers the server revision its value is based on
  (`inv_rev`, sent as `base_rev`).
- The server applies a write if:
  - the line does not exist yet, so it is created with revision 1; or
  - the last write came from the same `inv_uuid` and the `inv_client_rev` is
    newer. An older or equal `inv_client_rev` is a replay: it returns
    `200 already_applied` and changes nothing. This makes retries idempotent; or
  - `base_rev` equals the current `inv_rev`, meaning the client saw the latest
    value.
- Otherwise the server answers **409 `stale_revision`** with the current line.
  The phone keeps its value, shows both values and lets the employee choose:
  - **Envoyer ma valeur** resends with `base_rev` set to the revision just
    seen. This is an explicit, deliberate overwrite.
  - **Garder la valeur du serveur** replaces the local value with the
    server's.
- A back-office correction (`POST /invontaies/{id}`) increments `inv_rev` and
  clears the writer, so a phone holding an older value gets a 409.
- Legacy APKs (no `inv_uuid`) keep last-write-wins only on lines that no
  revision-aware client has written. On other lines they get a 409, so an old
  offline phone can no longer silently overwrite a newer count.

Lines that were pending when a phone upgraded to schema v3 start at
`inv_rev = 1`. Their first upload therefore behaves like the old version did
against legacy server lines.

## Logout and exit (`lib/sync/sync_guard.dart`)

1. Count unsynchronized records across the whole device.
2. If the server is reachable, send them, with a progress dialog.
3. Count again. If any remain, a warning explains that they stay on the phone
   and will be sent later. It also warns that they are lost if app data is
   cleared or the app is uninstalled. The employee can cancel.

**Sauvegarder la base** (Home menu) copies the whole SQLite file, with every
table and pending row, to `Download/inventaire_backup_<date>.db`. If that folder
cannot be written, the copy goes next to the database.
