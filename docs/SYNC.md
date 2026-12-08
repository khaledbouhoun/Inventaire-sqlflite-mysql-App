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
   only the logged-in employee's pending work, with their token; another
   employee's work stays on the phone until they log in.
6. A deletion made on the server reaches the phone through the change feed.
   It removes only synchronized lines; a pending value becomes a conflict
   that the employee resolves (see "Remote deletions").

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
| 401 / 403 API key refused, or no API key | Stop the queue and set `authBlocked`. Records are untouched, with no retry loop. The queue resumes on a successful probe or a manual retry. |
| 401 `invalid_token` / `token_required` | Stop the queue and set `sessionExpired`. Records stay pending. The employee is asked to log in again; the queue resumes after login. |
| 403 `forbidden_employee` / `admin_required` | State 2 `forbidden`: this record cannot be sent with the current account. No retry loop. |
| **429**, or 503 with `Retry-After` | **Stop the pass at once.** Records stay pending and nothing is flagged. No request is sent before `Retry-After` (default 60 s), not even a manual retry. Then one pass runs automatically. |
| 5xx, 408 | Keep pending, `retry_count + 1`, and retry with backoff (5 s → 5 min). |
| Network error / timeout | Stop the pass, keep pending, and retry with backoff or when connectivity returns. |

## Queue (`lib/sync/sync_service.dart`)

- One pass runs at a time. A request that arrives during a pass is **queued**
  and runs right after it. Nothing is skipped.
- Triggers: app start, connectivity restored, app resumed, a record saved,
  a QR generated, pull-to-refresh, a periodic timer (every 2 min while work is
  pending), backoff retries, and manual retry.
- A record is marked synchronized only if it has not been edited since it was
  sent (`inv_client_rev`). A newer edit stays pending and is sent next.
- Only the **logged-in employee's** inventory and QR records are sent, with
  their token. With nobody logged in, nothing is sent. Product QR values are
  shared and sent by whoever is logged in.

## QR generation: one request (`POST /gestqr/generate`)

Generating a QR saves two rows locally in one transaction: the product's QR
value (`products.uploaded = 0`) and the employee's QR record
(`gestqr.is_uploaded = 0`). The sync pass sends such a pair as **one
request**, `POST /gestqr/generate`, which the server applies in one
transaction. It counts as one item in the pending counter and as one
upload in the sync report.

- 201, or 409 for the same (emplacement, user, product): both rows are
  marked synchronized together.
- Refused (403, 422, unverifiable 409): both rows go to state 2 together.
- Transient (5xx, timeout, network): both stay pending; the same pass never
  resends them with the former requests.
- A product value whose record belongs to another employee waits for that
  employee's next login, so the pair still goes in one request.

Leftovers use the former requests: a value whose record is already
synchronized goes alone to `POST /products/{prd_no}`, and a record whose
value is already synchronized goes alone to `POST /gestqr`. Rows queued by
the previous app version are the same pending rows, so they upload after the
update without any conversion: complete pairs as one request, half-sent ones
as the missing half.

Server without the endpoint (404/405): the app switches to the two former
requests until it restarts.

## Quantities (`lib/sync/quantity_expression.dart`)

The quantity is always computed from the expression. The phone and the server
use the same grammar: numbers with `.` or `,`, `+ - * / ^`, and parentheses.

* An invalid expression (`2*(`, `1/0`…) is refused by the form and by
  `saveInventoryCount`. It is never saved as 0.
* The server also refuses an `inv_qte` that does not match `inv_exp` (422).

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
  The phone keeps its value and shows both values. Each is shown as
  "expression = quantity", together with:
  - the server revision;
  - the date the server line was last modified;
  - whether an administrator corrected it.

  The employee then chooses one of two actions, and **both ask for
  confirmation**:
  - **Envoyer ma valeur** resends with `base_rev` set to the revision just
    seen. This is an explicit, deliberate overwrite.
  - **Garder la valeur du serveur** replaces the local value with the
    server's. The local value is first saved in the `conflict_history`
    table and can be **restored** from the issues screen ("Restaurer ma
    saisie"). It is then sent again as a new edit, under the normal
    conflict rules.

  Both actions are **guarded**. They run in a transaction and apply only if
  the line is still, in the database, the conflict that was displayed:
  - same local edit counter;
  - same server revision;
  - still in conflict;
  - owned by the logged-in employee.

  A new local edit, a refresh that brought a newer server value, a double
  tap, or another employee's session gets `stale` / `forbidden`. Nothing
  changes, and the screen reloads.
- The issues screen lists only the logged-in employee's records.
- A back-office correction (`POST /invontaies/{id}`, administrators only)
  increments `inv_rev`, clears the writer and marks the line corrected. A
  phone holding an older value gets a 409, and the conflict shows the
  correction.
- Legacy APKs (no `inv_uuid`) are served only during the transition
  (`ALLOW_LEGACY_CLIENTS`). They keep last-write-wins only on lines that no
  revision-aware client wrote and no administrator corrected. Otherwise they
  get a 409 (`upgrade_required` / `correction_protected`).

Lines that were pending when a phone upgraded to schema v3 start at
`inv_rev = 1`. Their first upload therefore behaves like the old version did
against legacy server lines.

SQLite schema v4 (additive) adds:

* `inv_server_updated_at` and `inv_server_corrected`;
* the `conflict_history` table.

## Remote deletions (schema v5)

The server keeps a deleted line as a **tombstone** and announces every change
in the feed `GET /invontaies/changes?since=<cursor>` (see the backend's
`docs/SYNC_PROTOCOL.md`). Schema v5 (additive) adds:

* `invontaie.inv_server_deleted` (0/1);
* the `sync_cursor` table: one cursor per employee
  (`inv_changes:<usrNo>`), the last `inv_seq` applied.

### Pull step

After the uploads, every pass with a logged-in employee reads the feed
(at least every 10 minutes, even when nothing is pending). Pages of 500,
at most 40 pages per pass; the rest is read in the next pass.

`DBHelper.applyInventoryChanges` applies a page **and** its cursor in one
SQLite transaction, so the cursor never moves past a change that was not
applied. If the request fails (network, 5xx, 429) or the payload is not
valid, nothing is applied and the cursor does not move. Applying the same
page twice changes nothing.

| Local line | Server change | Result |
|---|---|---|
| Synchronized (1) | updated | local value replaced by the server value |
| Synchronized (1) | **deleted** | local line removed |
| Pending (0) or needs attention (2) | updated | local value kept; an open conflict shows the new server value; a pending edit meets the usual 409 on upload |
| Pending (0) or needs attention (2) | **deleted** | local value kept, state 2 `conflict`, `inv_server_deleted = 1` |
| none | updated | line added |
| none | deleted | nothing |

A pending edit is never removed by the pull. An upload that meets a
tombstone gets 409 `deleted_on_server` and becomes the same conflict, so the
old value is **not** sent again and the line is **not** recreated.

### Resolving a deleted line (`Problèmes de synchronisation`)

The conflict shows "Ligne supprimée sur le serveur" and offers:

* **Accepter la suppression**: the local line is removed. Its value is
  first saved in `conflict_history`, so it can still be restored from the
  history.
* **Rétablir avec ma valeur**: the value is sent with `base_rev` = the
  tombstone revision. The server restores the line (200 `restored`). If the
  line was deleted outside the API (no tombstone), `base_rev = 0` recreates
  it. Either way it is an explicit choice by the employee.

If the line is deleted again or edited on the server before the upload, the
server answers 409 again and the conflict is shown again.

### Older servers and older phones

* A server without the feed answers 404. The phone stops asking for the
  session and behaves as before (upload only).
* Phones 1.0.0 and 1.1.0 do not read the feed: a deleted line stays on them
  until that inventory screen is refreshed, and their edits to it are
  refused (409) and shown as failed.

## Logout and exit (`lib/sync/sync_guard.dart`)

1. Count unsynchronized records across the whole device.
2. If the server is reachable, send them, with a progress dialog.
3. Count again. If any remain, a warning explains that they stay on the phone
   and will be sent when the same employee logs in again on this phone (for
   logout) or at the next start (for exit). It also warns that they are lost if app data is
   cleared or the app is uninstalled. The employee can cancel.

**Sauvegarder la base** (Home menu) copies the whole SQLite file, with every
table and pending row, to `Download/inventaire_backup_<date>.db`. If that folder
cannot be written, the copy goes next to the database.
