# Principle 2 — implementation and verification notes

Requirements source: Items For DB Final (1).pdf, pages 2 and 4. Baseline repository: 166e16c. Work branch: feat/principle-2-audit. This implementation has been reviewed and tested offline only; no database rebuild or database writes were performed during verification.

## What this change does

1. `generate_history.py` reads installed MySQL information_schema definitions and generates a typed `<Table>History` table for every base table in the ODS except the legacy generic log, rejected-attempt journal, and reserved generated history tables. Current source coverage: 16 business/reference/entitlement tables, 62 columns.
2. Generated AFTER INSERT/UPDATE/DELETE triggers append complete snapshots and before/after JSON inside the original business transaction. They record database UTC time, connected database account, mapped staff identity, request correlation, key, and operation. Generated BEFORE UPDATE/DELETE triggers reject history modification. No operational role is granted snapshot-table writes.
3. `<Table>Timeline` views derive the next version's start as AuditValidTo, so closing a validity interval never mutates old history. DELETE is a tombstone with zero-length validity. Times are database operation/observation times, not exact transaction commit times. VersionId breaks timestamp ties. Windows only describe committed surviving events; uncommitted versions disappear on rollback.
4. `v_AuditTrail` is a denormalized read view with one row per changed attribute, suitable for a paged audit grid. Manager read access is registered in RoleEntitlement before role generation. `query_examples.sql` shows bounded, record-filtered queries; it does not implement a GUI.
5. Six terminal exception handlers in each core procedure capture diagnostics, roll back the business transaction, call internal RecordRejectedAttempt, and then return the original/mapped error. The helper starts a NEW transaction, inserts a durable rejection row with submitted values, commits, and returns. It must never run before business rollback or be called in a live caller-owned transaction.

## Why failed-attempt logging survives rollback

```text
Business transaction begins
  business validation or write fails
ROLLBACK business work (including successful-history trigger writes)
RecordRejectedAttempt begins a new transaction
  INSERT rejection with original diagnostics and submitted values
COMMIT rejection
Return the error to caller
```

MySQL triggers do not provide autonomous transactions. Putting rejection logging inside the failing business trigger would roll it back too. The separate transaction here is explicit and occurs only after rollback. This is designed behavior, not a claim that it has been demonstrated on MySQL yet. If rejection storage fails, the helper raises a critical audit-unavailable error; it does not report successful evidence capture.

## Scope boundaries — do not overclaim

- Durable rejected-attempt logging currently covers errors handled INSIDE SaveAssignment and ApproveHours. Direct table-write rejections, an EXECUTE denial before procedure entry, invalid parameter conversion before entry, and network/server failure before logging are not captured by these handlers. A service/server audit boundary must cover those routes. Successful direct base-table DML is captured by generated triggers.
- System actor is USER(); human is derived from its StaffMember mapping. This works for current individual database logins. A future shared application account needs a trusted end-user session mapping; no caller-supplied actor ID or editable session variable is used as authentication here. @audit_request_id is only correlation, not authority.
- Successful reference-data inserts performed BEFORE history installation are represented by installation-time BASELINE snapshots. They are not reconstructed original creation events.
- All currently audited snapshots are append-only under normal table DML. A database administrator can still alter grants, truncate/drop tables, or remove triggers. This is not administrator-proof tamper evidence.
- DDL and bulk replacement through TRUNCATE/partition exchange are not row-trigger events. Production migrations must forbid or separately audit those operations.
- Existing generic AuditLog and report 10 remain for compatibility. New comprehensive history is queried through v_AuditTrail; legacy queries alone do not demonstrate the new coverage.
- The GUI is not in this repository. The view/query source is provided; application-service and screen integration remain separate work.
- Warehouse/reporting databases are outside this ODS history generator's schema scope. If editable warehouse controls need audit, apply a reviewed equivalent there.

## Schema evolution

Run generation and installation in maintenance mode before writers resume. Added base columns generate nullable history columns; supported lossless VARCHAR/CHAR, integer, and DECIMAL widening is generated automatically. Incompatible narrowing, charset changes, and unsupported types stop generation for explicit migration review. Removed source columns are retained in historical storage and in the audit grid. No historical data is discarded to make schemas look identical. Existing nullable values represent fields that did not exist in older versions. A schema migration that changes existing row values/defaults must explicitly append migration-time snapshots; DDL does not fire row triggers.

Initial baseline times reflect when the snapshot was observed. Do not interpret the first baseline as the original creation timestamp. History regeneration drops/recreates generated capture triggers, so it is not safe to perform while uncontrolled writes are running.

## Build integration

The manifest installs infrastructure after base definitions/reference views, verifies generator Python as a `file` input, runs the generator, installs generated DDL, then installs business routines/triggers and seed data. Audit read entitlements are added before generated roles. `file` means hash verification only and is supported by build.sh. The generated SQL is NOT a manually maintained source file; the checked-in placeholder is replaced from live metadata during a future build. New dependency: Python 3.9+.

Never run `./build.sh --rebuild` just to inspect this work: it deletes volunteer_db. No such build was run for this review. Applying the new manifest is a future deployment action, not an accomplished verification step.

## Offline verification performed

Command: `python3 -m unittest discover -s tests/audit -v`

30 tests pass, covering generated event/protection triggers, typed snapshots, before/after capture, UTC/session identity, append-only validity design, identifier handling, column additions, lossless widening, rejected narrowing, retained removed columns, current-source coverage, procedure handler ordering, attempted-value capture, entitlement-helper restrictions, manifest hashes, and dependency order. Shell syntax checks and git diff whitespace checks pass. An offline preview was generated from the current CREATE TABLE declarations: 16 history tables and 48 capture triggers across all 62 source columns. The preview uses a source fixture, not installed-server metadata. This proves generator/source contracts, not MySQL SQL compilation, grants, transactional semantics, or concurrency.

## Live tests still required (not executed)

| Test | Required evidence |
|---|---|
| Successful update | Base value changes; matching typed history and changed-attribute grid row; actor/time/request visible |
| Business rollback | Base value and same-transaction history both revert |
| Failed approval/assignment | Error returned; no partial base/history changes; one rejection row remains after reconnect |
| Late failure | Inject a rehearsed test-only hours-insert failure; approval metadata/history roll back while rejection persists |
| Append-only | UPDATE/DELETE on history and rejection rows rejected; operational roles have no write grants |
| Permissions | Manager can read query view/rejection rows; other roles cannot unless explicitly entitled |
| Schema generation | Add test column, regenerate, verify new history column/trigger/grid; safe widen succeeds; narrow stops |
| All tables | Change Shift, StaffMember, indicator/workflow/entitlement data and verify each source-specific history |
| Regeneration | Baselines not duplicated and old versions retained; stop writers during installation |
| Error preservation | Each handler returns intended SQLSTATE while the journal retains original database diagnostics |

## Demo explanation

“Our history tables are generated from the live table definitions. Successful changes and their history commit or roll back together. When a core procedure rejects an operation, it first rolls back the business work, then commits a separate rejected-attempt record before returning the error. Managers can query old/new attribute values through an audit-grid view.”

Only describe the above as proven after the live tests have actually run. Keep executed evidence tied to the exact release commit.
