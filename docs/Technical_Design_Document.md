# Technical Design Document

## 1. Project Identification

| Item | Information |
|---|---|
| Project title | Volunteer and Community Service Management System |
| Prepared by | Christian Parra, Prabhas Penumatsa |
| Course | CS 437: Database Systems Implementation |
| Version | 2.0 |

This document explains how the system is built and why. The FRD says what the system must do. The Test Plan says how it is verified. Column-level detail is not typed into this document: it is generated from the live schema into `docs/er/data_dictionary.md`, so it cannot drift from the database.

## 2. Design Overview

The system is a relational database for a nonprofit organization. It manages staff, volunteers, events, shifts, skills, assignments, attendance and approved service hours. Staff use individual database logins. Volunteers are records and do not log in.

The design rests on a few decisions, each of which is explained in section 6:

- **The database enforces the rules.** Keys, checks, triggers and two controlled procedures (`SaveAssignment`, `ApproveHours`) enforce every rule, so no client can bypass them.
- **Workflow, permissions and lists are data.** Assignment statuses and their allowed transitions, role entitlements and the lists of allowed values are rows in tables, not code. Changing them is a data change that is itself audited.
- **Every change is recorded.** Each business and configuration table has a generated history table, written in the same transaction as the change. Rejected requests are recorded in a separate journal that survives the rollback.
- **Errors have classes.** Every rejection reaches the caller as one of six error classes with a fixed SQLSTATE.
- **The whole system rebuilds from the repository.** One command builds the database from a hashed manifest. A release is a Git tag, and its verification results are tied to that tag.
- **A warehouse reads the operational database.** A DuckDB star schema and reporting tables serve analysis and the Power BI pull queries, without touching operational tables.

Scope and rules are in the FRD. In brief, an event has one date and one coordinator; a shift belongs to one event; a volunteer can hold many non-overlapping shifts and many skills; approved hours come only from a completed assignment and cannot be changed afterwards.

## 3. Technical Environment

| Component | Design selection | Purpose / verification |
|---|---|---|
| Operational DBMS | MySQL Community Server 26.7.0 (`SELECT VERSION()` is recorded in the release log). `CHECK` constraints need 8.0.16 or later | Foreign keys, transactions, row locks, triggers, procedures |
| Storage engine | InnoDB for every table | Foreign-key enforcement, transactional changes, row locking |
| Character set | utf8mb4 | Names and descriptions are not limited to ASCII |
| Name handling | `lower_case_table_names=2` (macOS) | `information_schema` shows table names in capitals, so scripts compare names in lower case |
| Warehouse | DuckDB, loaded from the operational database without writing to it | Star schema and reporting tables; no write path into MySQL |
| Tooling | Bash, Python 3, `mysql` client, draw.io command line (diagram export only) | Build, verification, generators |
| Source control | GitHub repository; a release is an annotated tag | Reproducible build and release evidence |
| Operating environment | Local installation on macOS; scripts avoid macOS-only features | The actual environment is stated, not assumed |
| Credentials | Owner-only option files outside the repository; the repository holds only `.example` files | A test fails if a credential file or a literal password is tracked (NFR-07) |

MySQL is used because the FRD specifies it. A single server is enough for the course workload. No ORM, web framework or application server is required: the graphical client, owned by the other team member, connects with the same logins and calls the same procedures.

## 4. Architecture and Scope

### 4.1 System architecture

```mermaid
flowchart LR
    M[Manager client] --> A[Individual MySQL logins and roles]
    C[Event Coordinator client] --> A
    S[Staff Member client] --> A
    A --> R[Reads: tables and views]
    A --> P[Writes: tables and the two procedures]
    P --> V[Constraints and validation triggers]
    V --> D[(Operational tables)]
    V --> H[History triggers]
    H --> HT[(History tables)]
    P -. rejected request .-> J[(AuditRejectedAttempt)]
    D --> W[Warehouse load]
    W --> WH[(DuckDB warehouse)]
    WH --> RP[Reporting tables and Power BI pull queries]
```

The client is the integration boundary. Deployment credentials (the build login) are separate from operational staff logins. Roles and grants are generated from `RoleEntitlement` (section 6.4).

### 4.2 Information flow for hours

```mermaid
flowchart TD
    EC[Event Coordinator] -->|volunteer, shift, times| SA[SaveAssignment]
    SA -->|validated by triggers| VS[(VolunteerShift)]
    EC -->|approve completed assignment| AH[ApproveHours]
    AH -->|approved by, approved at| VS
    AH --> VH[(VolunteerHours)]
    VS --> HIST[(History tables)]
    VH --> HIST
    VS --> WHL[Warehouse load]
    VH --> WHL
    WHL --> WHR[Reporting tables]
```

### 4.3 Scope and boundaries

Included: staff and roles, events, shifts, volunteers and background-check status, skills, assignments, attendance, hours approval, history and journal, role entitlements and reference lists, reports, the warehouse and reporting tables, the build and release process, migrations, scale and concurrency studies, and fictional data.

Excluded: public registration, the web or mobile client, automatic background-check expiry, overnight shifts, correction of approved hours, and long-term community outcomes. Operational roles cannot delete records. Provisioning logins is a deployment activity.

## 5. Entity-Relationship Design

### 5.1 Relationships and participation

| Relationship | Cardinality and participation |
|---|---|
| StaffMember coordinates Event | A staff member coordinates 0..N events; each event has exactly one coordinator (total on the event side). The coordinator must have the Event Coordinator role (BR-05). |
| Role classifies StaffMember | A role has 0..N staff members; each staff member has exactly one role (BR-06). |
| Event contains Shift | An event has 0..N shifts; each shift belongs to exactly one event. |
| Volunteer, Shift and VolunteerShift | Many-to-many, resolved by VolunteerShift with composite key (VolunteerID, ShiftID). |
| AssignmentStatus classifies VolunteerShift | Each assignment has exactly one status (BR-15). |
| AssignmentTransition constrains AssignmentStatus changes | Each row names a from-status, a to-status and the role allowed to make the change (BR-20). |
| VolunteerShift produces VolunteerHours | An assignment has 0..1 hours record; each hours record belongs to exactly one assignment. VolunteerHours is a weak entity identified by the assignment key. |
| StaffMember approves VolunteerShift | A staff member approves 0..N assignments; an assignment has 0..1 approver. |
| Volunteer, Skill and VolunteerSkill | Many-to-many, resolved by VolunteerSkill with composite key (VolunteerID, SkillCode). |
| Role grants RoleEntitlement over Asset | A role has 0..N entitlements; each entitlement names one securable asset and the action allowed. |
| Indicator, IndicatorValue and IndicatorBinding | An indicator is a named list of allowed values; a binding attaches a list to one table column (BR-39). |
| Every audited table has one History table | One-to-many: each change adds a version row. The data dictionary lists the columns. |

### 5.2 Diagrams (the contract)

**Operational database (ODS)**

![ODS ER diagram](er/ods.png)


The two ER diagrams are generated, not drawn by hand (edited for better visualization), and checked against the schema on every verification run:

| Diagram | Files | Generator and check |
|---|---|---|
| Operational database | `docs/er/ods.drawio`, `.svg`, `.png`, `ods_keys.md` | `docs/er/generate_er.py`; `--check` fails when the diagram no longer matches the live schema |
| Warehouse | `docs/er/warehouse.drawio`, `.svg`, `.png`, `warehouse_keys.md` | `docs/er/generate_warehouse_er.py`; `--check` fails when the diagram no longer matches `warehouse/01_schema.sql` |

The diagram is the contract in the sense that a schema change which is not in the diagram fails verification (NFR-04). The editable `.drawio` file keeps any box positions moved by hand when it is regenerated.

### 5.3 Weak entities and attribute types

VolunteerHours is existence- and identification-dependent on VolunteerShift: its complete primary key is also a foreign key to the assignment. VolunteerShift and VolunteerSkill are associative entities with composite keys. Identifiers are key attributes. Remaining capacity and total approved hours are derived by queries and are never stored. `HoursWorked` is a stored, immutable derived value calculated at approval. A volunteer's skills are a conceptual multivalued attribute represented by VolunteerSkill. Names and phone numbers are atomic text.

## 6. Design Decisions

### 6.1 Identity (who acted)

The acting staff member is never a parameter. `SaveAssignment` and `ApproveHours` take no staff argument; they match `USER()` to `StaffMember.DbUsername` (BR-28). A login with no `StaffMember` row is rejected. The full connected actor string is kept in history rows, so changes made by a deployment account (which has no `StaffMember` row) are still attributed. Inside a definer routine `CURRENT_USER()` returns the definer, so `USER()` is used on purpose.

The build ends with a consistency gate (`scripts/check_consistency.sql`). It fails the build if any login holds an operational role without a `StaffMember` row, if the generated grants disagree with `RoleEntitlement`, or if a reference binding points at a missing column.

### 6.2 Workflow as data

Statuses live in `AssignmentStatus`. Each row says whether the status holds a seat, whether it expects a check-in and a check-out, and whether it is set by an attendance event (the `ExpectsCheckIn`, `ExpectsCheckOut` and `SetByEvent` columns). Allowed changes live in `AssignmentTransition`, with the role permitted to make each one. The `VolunteerShift` triggers read these tables for BR-15, BR-16, BR-20 and BR-35. Adding a status or a transition is therefore a data change, recorded in history, with no trigger rewrite.

Current workflow: Scheduled goes to In-Progress, Completed, No-Show or Cancelled; In-Progress goes to Completed; Cancelled goes back to Scheduled (re-running BR-11, BR-12 and BR-13); Completed and No-Show are final. A role with no matching transition row is rejected as forbidden; a change no role may make is rejected as a conflict.

### 6.3 Reference and indicator data

Lists of allowed values are `Indicator` rows with `IndicatorValue` entries. `IndicatorBinding` attaches a list to a table column, for example `Shift.ShiftRole`. The function `fn_indicator_check` is called by the `Shift` triggers; a bound column must hold an active value, and a column with no binding is a critical configuration error (BR-39). Values cannot be deleted and their codes cannot change (BR-40). The views `v_IndicatorValues` and `v_ShiftDecoded` show codes with their meaning.

### 6.4 Roles and entitlements as data

`Role`, `Asset` (the securable objects) and `RoleEntitlement` define who may do what. The build generates the MySQL roles and grants from these rows (the generated `02_roles.generated.sql`), and the build fails if grants and rows disagree (BR-27). `v_RoleEntitlements` shows the result. Operational roles receive no `DELETE`, no DDL and no `GRANT OPTION`, and no direct `INSERT` or `UPDATE` on `VolunteerShift` or `VolunteerHours`. Assignment changes go through `EXECUTE` on `SaveAssignment`, and approval through `EXECUTE` on `ApproveHours`. Both procedures run as the restricted definer `volunteer_proc`, created by `01_definer_roles.sql`, which holds only the privileges those routines need.

### 6.5 Error taxonomy

Every rejection carries one of these classes. Triggers and procedures raise them with `SIGNAL`; the procedures also translate native database errors (BR-43).

| Class | SQLSTATE | Used for |
|---|---|---|
| invalid | 45100 | A value or reference that is not acceptable, such as a missing referenced record or a failed check |
| conflict | 45200 | The request clashes with current state, such as a duplicate record or a status change no role may make |
| not_found | 45300 | The named record does not exist |
| forbidden | 45400 | The role may not perform the action |
| critical | 45900 | A configuration or internal failure, carrying the original error number |
| retry | 40001 | Deadlock or lock timeout; nothing was saved and the caller may repeat the request (BR-42) |
| warning | 01000 | A call that succeeded but the caller should know something (BR-44) |

A call delivers at most one warning message, because MySQL keeps only the last signal. `SaveAssignment` therefore ends with a single `SIGNAL` that names the condition that applies (check-out before the shift ends, or the assignment filled the shift).

### 6.6 History and the rejected-request journal

`audit/generate_history.py` generates, for each audited business and configuration table, a `<Table>History` table and the `AFTER INSERT`, `AFTER UPDATE` and `AFTER DELETE` triggers that write it (BR-29). The version row is written in the same transaction as the change, so a rolled-back or killed transaction leaves no history. History rows cannot be changed or deleted by any role, and `BEFORE UPDATE` and `BEFORE DELETE` triggers on each history table reject the attempt (BR-30). The views `v_AuditTrail` and the per-table timeline views present history to readers; read access is granted by `audit/02_read_access.sql`.

A request rejected inside `SaveAssignment` or `ApproveHours` is rolled back, and then recorded in `AuditRejectedAttempt` by `RecordRejectedAttempt` in a separate transaction, so the record of the rejection survives the rollback (BR-41).

The schema owner can still alter these controls. Immutability is a guarantee about operational roles, not about a malicious administrator.

### 6.7 Rebuildable build

`./build.sh --rebuild` drops and recreates `volunteer_db` from the files listed in `manifest.txt`. The manifest records each input's hash; the build refuses an input that does not match. It stops at the first error and does not use force or continue options. The 25 steps run in this order:

| Phase | Inputs |
|---|---|
| Account | `00_setup/account.sql` |
| Tables and data | `01_tables/01_tables.sql`; `02_reference_data.sql`; `03_views.sql`; `04_schema_version.sql` |
| Audit | audit infrastructure; the generated history SQL |
| Routines | `SaveAssignment`, `ApproveHours` and `RecordRejectedAttempt`; `fn_indicator_check` |
| Triggers | `03_triggers/01` to `06` |
| Seed | `04_seed/01_sample_data.sql` |
| Security | `01_definer_roles.sql`; the generated `02_roles.generated.sql`; `audit/02_read_access.sql` |
| Migration | `migrations/002_scale_indexes.sql` (schema version 2) |
| Gate | `scripts/check_consistency.sql` |

`scripts/update_manifest.sh` refreshes the hashes after a deliberate edit. The build only drops `volunteer_db`; it is meant for a disposable database.

### 6.8 A tag is a release

A release is an annotated Git tag. `./build.sh --tag <tag> --rebuild` builds the tag from a clean worktree and runs that tag's own `scripts/verify_live.sh --no-build`. The verification log records the commit and whether the worktree was clean. `scripts/trace_check.py --tag <tag> --release` then confirms that the log's commit equals the tag's commit, that the worktree was clean, and that only `docs/` has changed since the tag. Evidence therefore belongs to the tagged release and cannot belong to older code.

### 6.9 Versioned schema

`SchemaVersion` records the applied version and a checksum for each migration. Version 1 is the initial build; version 2 adds the scale indexes. After version 1, schema changes are made only through numbered migrations run by `scripts/migrate.sh`; an applied migration cannot be edited (BR-45). `scripts/test_migration.sh` builds version 1, loads data, upgrades, and checks that all data is kept and that the structure equals a fresh build.

### 6.10 Proof at scale

`scripts/generate_data.py` produces large data from a fixed seed (437); the data is never committed. `scripts/scale_study.py` measures, at 50,000 assignments:

| Study | Result recorded in the study log |
|---|---|
| S1 week-range lookup | About 48 to 52 times faster with the index |
| S2 covering index for capacity reads | About 7.8 to 12 times faster |
| S3 keyset paging against deep `OFFSET` | About 250 to 290 times faster |
| S4 `v_AuditTrail` | About 0.9 seconds per page at roughly 700,000 history rows; this is a documented limit |
| C1, C2 concurrent capacity | 400 simultaneous attempts on 100 seats leave exactly 100 held |

## 7. Relational Schema and Data Dictionary

Primary keys, foreign keys, unique keys and checks are enforced by the database. All foreign keys use `RESTRICT`. Surrogate integer keys are `AUTO_INCREMENT`; junction tables use composite keys with no generated component.

The complete column list (types, nullability, defaults, keys, checks), foreign keys, indexes, views, routines and triggers are in the generated file `docs/er/data_dictionary.md`. Regenerate it after any schema change:

```sh
python3 docs/er/generate_dictionary.py
```

Table groups:

| Group | Tables |
|---|---|
| Business | StaffMember, Event, Shift, Volunteer, VolunteerShift, VolunteerHours, Skill, VolunteerSkill |
| Workflow | AssignmentStatus, AssignmentTransition |
| Reference lists | Indicator, IndicatorValue, IndicatorBinding |
| Security | Role, Asset, RoleEntitlement |
| Control | SchemaVersion |
| Journal | AuditRejectedAttempt |
| History | One `<Table>History` table for each audited table |

Design points that the dictionary shows but does not explain:

- `Volunteer.VolunteerPhoneNumber` is text, to preserve leading zeros, plus signs and formatting. No background-check documents or dates are stored; only a verified flag.
- `VolunteerShift` carries attendance (`CheckInTime`, `CheckOutTime`) and approval (`ApprovedBy`, `ApprovedAt`). `ApprovedAt` is the authoritative approval indicator. `ApprovedBy` and `ApprovedAt` are both NULL or both set, and an approval requires a Completed assignment.
- `VolunteerHours.HoursWorked` is `DECIMAL(5,2)`, greater than zero, and calculated as `ROUND(TIMESTAMPDIFF(SECOND, CheckInTime, CheckOutTime) / 3600.0, 2)`. A rounded result of zero or less is rejected.
- Shift and attendance times are event-local values supplied by the caller. Approval and history times are UTC.
- Passwords are never stored in any table.

## 8. Normalization Analysis

The operational relations satisfy 3NF under the dependencies below. Reports compute totals; no running aggregate is stored.

| Relation | Functional dependencies and reasoning |
|---|---|
| StaffMember | StaffID → name, role, login; the login is another candidate key. Role descriptions live in Role. |
| Event | EventID → name, date, coordinator. Staff details stay in StaffMember. |
| Shift | ShiftID → event, role, capacity, start, end. Event name and date are not copied. |
| Volunteer | VolunteerID → name, phone, email, background-check flag. Skills are rows, not repeating columns. |
| VolunteerShift | (VolunteerID, ShiftID) → status, times, approval. Every non-key attribute depends on the whole key. |
| VolunteerHours | (VolunteerID, ShiftID) → HoursWorked. An approval snapshot, kept consistent by atomic approval and immutability. |
| Skill, VolunteerSkill | SkillCode → name, description; the junction stores only its composite key. |
| AssignmentStatus, AssignmentTransition | Each status has its own flags; a transition is identified by (from, to, role). No status flag is repeated in the assignments. |
| Indicator, IndicatorValue, IndicatorBinding | A value depends on its list; a binding depends on the table and column it names. |
| Role, Asset, RoleEntitlement | An entitlement depends on the complete (role, asset, action) combination. |
| History tables and the journal | Deliberate historical snapshots of earlier row states, not current master data. |

1NF: each column holds one value and memberships are separate rows. 2NF: assignment facts depend on the whole composite key. 3NF: descriptive facts about staff, events, volunteers, skills, statuses and roles are stored once and reached by key. Stored `HoursWorked` is a deliberate derived value, protected by atomic approval and immutability.

## 9. Integrity and Business-Rule Enforcement

Rule numbers are those of the FRD (BR-01 to BR-45).

| Rule | Enforcement |
|---|---|
| BR-01, BR-02 | Primary keys on Event and Volunteer |
| BR-03, BR-04 | `NOT NULL` foreign keys: Shift to Event, Event to StaffMember |
| BR-05 | `BEFORE INSERT` and `BEFORE UPDATE` triggers on Event check the coordinator's role |
| BR-06 | Foreign key from StaffMember to Role |
| BR-07 | Same-row `CHECK` constraints on Shift |
| BR-08 | `BEFORE INSERT` and `BEFORE UPDATE` triggers on Shift compare with the event date |
| BR-09, BR-10 | VolunteerShift junction table and composite primary key; a duplicate is reported as a conflict |
| BR-11 | `BEFORE INSERT` and `BEFORE UPDATE` triggers on VolunteerShift |
| BR-12 | Trigger locks the Shift row, then counts seat-holding assignments; `SaveAssignment` locks Volunteer and Shift first |
| BR-13 | Trigger checks overlap; `SaveAssignment` locks the Volunteer row, so one person's requests are serialized |
| BR-14 | Attendance columns exist only on VolunteerShift |
| BR-15, BR-16 | Foreign key to AssignmentStatus; triggers compare the times with the status flags |
| BR-17, BR-18 | `BEFORE UPDATE` trigger on the shift window and event date; `CHECK` that check-out is later than check-in |
| BR-19 | `BEFORE DELETE` trigger on VolunteerShift; no `DELETE` grants |
| BR-20 | `BEFORE UPDATE` trigger reading AssignmentTransition and the caller's role |
| BR-21, BR-22 | `ApproveHours` validates scope and completion, calculates and rounds the hours, and writes approval and hours in one transaction |
| BR-23 | `CHECK (HoursWorked > 0)` |
| BR-24 | `BEFORE UPDATE` trigger rejects any change once `ApprovedAt` is set |
| BR-25 | VolunteerSkill composite key and foreign keys |
| BR-26 | `StaffMember.DbUsername` unique and not null |
| BR-27 | Entitlement rows generate the roles and grants; the build gate compares them |
| BR-28 | The two procedures take no staff parameter and use `USER()` |
| BR-29, BR-30 | Generated history triggers; no `UPDATE` or `DELETE` on history for any role, plus rejecting triggers |
| BR-31, BR-32, BR-33 | `BEFORE UPDATE` triggers on Event, Shift and StaffMember (section 11) |
| BR-34, BR-35 | `SaveAssignment` and the `BEFORE INSERT` trigger set the initial state; the `BEFORE UPDATE` trigger sets the status from recorded times using `SetByEvent` |
| BR-36 | `BEFORE UPDATE` and `BEFORE DELETE` triggers on VolunteerHours; no `UPDATE` or `DELETE` grants |
| BR-37 | `SaveAssignment` locks Volunteer, Shift, then assignment under `READ COMMITTED` |
| BR-38 | `BEFORE UPDATE` trigger on VolunteerShift |
| BR-39, BR-40 | `fn_indicator_check` in the Shift triggers; triggers on IndicatorValue |
| BR-41 | Handlers in both procedures write AuditRejectedAttempt through `RecordRejectedAttempt` |
| BR-42, BR-43, BR-44 | Exit handlers translate errors into classes; one final warning signal in `SaveAssignment` |
| BR-45 | Manifest kind `migration`, `scripts/migrate.sh`, and checksums in SchemaVersion |

## 10. Concurrent Scheduling

A count followed by an insert without serialization is not safe. Assignment writes go through `SaveAssignment`, which owns the transaction. It sets `READ COMMITTED`, then locks the Volunteer row, the Shift row and the assignment row, in that order, with `SELECT ... FOR UPDATE`, then writes. The `VolunteerShift` triggers do the eligibility, capacity, overlap, transition and attendance checks.

MySQL does not allow a trigger to take a locking read on the table that fired it (error 1442). The trigger therefore locks the Shift row, which is a different table, and counts assignments with a plain read. Under `READ COMMITTED` that read sees rows committed by a request that held the lock first.

The Volunteer lock serializes competing schedules for one person; the Shift lock serializes competing claims on capacity. The overlap test is `new.Start < existing.End AND new.End > existing.Start`, so back-to-back shifts are allowed. Cancelled rows are excluded, which also excludes the row being reactivated.

Transactions are short. A deadlock or lock timeout rolls back and returns the retry class (SQLSTATE 40001); the caller repeats the whole request. The procedures assume no transaction is already open, because `START TRANSACTION` would commit it. Concurrency is verified by the two-session tests in the acceptance suite and by the capacity race in the scale study (section 6.10).

## 11. Parent Edits and Historical Consistency

Once an event has shifts, its date cannot change (BR-31). Once a shift has any assignment, including a Cancelled one, its event, start, end and capacity cannot change (BR-32). A staff member cannot leave the Event Coordinator role while coordinating an event (BR-33). The volunteer and shift of an assignment never change (BR-38).

An `UPDATE` takes an exclusive lock on its row, so these edits serialize with `SaveAssignment` and `ApproveHours`, which lock the Shift and Event rows. An approval and a coordinator reassignment cannot interleave, so past approvals are not rewritten. Revoking a background check blocks new or reactivated assignments; it does not remove existing attendance or approved hours (assumption AS-16).

## 12. Database Objects

### 12.1 Procedures and functions

| Object | Responsibility |
|---|---|
| `SaveAssignment` | Parameters: volunteer, shift, status, check-in and check-out times (NULL leaves a value unchanged). Identifies the caller from `USER()`, owns the transaction, locks Volunteer, Shift and assignment, then inserts or updates. The triggers validate. Accepts no approval data. Ends with at most one warning signal. Runs as `volunteer_proc`. |
| `ApproveHours` | Parameters: volunteer and shift only. Identifies the caller from `USER()`, owns the transaction, approves and creates the hours record atomically. Runs as `volunteer_proc`. |
| `RecordRejectedAttempt` | Writes a rejected request to AuditRejectedAttempt in its own transaction. |
| `fn_indicator_check` | Returns whether a value is an active member of the list bound to a column. |

### 12.2 ApproveHours algorithm

1. Resolve `USER()` to exactly one StaffMember. Keep the full actor string for history.
2. Begin a transaction. Lock the Volunteer and Shift rows in the scheduling lock order, then the Event and VolunteerShift rows.
3. Require that the caller's entitlement covers this event (the assigned coordinator for an Event Coordinator, any event for a Manager, read from `RoleEntitlement`), that the status is Completed with valid check-in and check-out, and that approval fields are NULL. Reject a missing assignment or an existing hours row.
4. Calculate the rounded hours (section 7). Reject a result of zero or less.
5. Set `ApprovedBy` and `ApprovedAt`, and insert the single `VolunteerHours` row. History triggers record both changes.
6. Commit only if everything succeeded. An exit handler rolls back, records the rejection in the journal, and re-raises the error in its class. A concurrent duplicate approval produces one success and one rejection, never two hours rows.

Approval fields are not writable through `SaveAssignment` or any grant. Triggers enforce immutability after approval; routine privileges decide who can approve.

### 12.3 Triggers

Validation triggers enforce the rules in section 9 so that no write path can bypass them. The complete trigger list, with table, timing and event, is generated into the data dictionary. Rejected or rolled-back writes leave no history. Failed logins and privilege errors need server-level security logging and are out of scope.

The required "trigger that makes an update" is the `BEFORE UPDATE` trigger on VolunteerShift that sets `NEW.Status` from the times being recorded (BR-35). It changes the incoming row; it does not issue a second `UPDATE` on the table that fired it.

### 12.4 Environment evidence

Run in each demonstration connection and keep the output with the release evidence:

```sql
SELECT VERSION() AS ServerVersion, @@version_comment AS Distribution,
       @@session.sql_mode AS SqlMode, @@session.transaction_isolation AS IsolationLevel,
       @@session.time_zone AS SessionTimeZone, USER() AS ConnectedActor,
       CURRENT_USER() AS AuthenticatedAccount;
SHOW SESSION STATUS LIKE 'Ssl_cipher';
SHOW GRANTS;
```

A blank TLS cipher is expected on a local Unix socket and does not prove remote encryption. Record the connection method beside the output.

## 13. Indexing and Performance

Primary and unique keys come from the schema. Foreign-key indexes are created automatically. Migration 002 adds the indexes measured in studies S1 and S2 (week-range lookup and capacity/roster reads). Each retained index is justified by a measured result in `logs/scale_study_*.txt`, copied to `docs/evidence/` for the release. Indexes add write and history cost, so an index with no measured benefit is not kept.

Keyset paging is used for large lists because it stays fast on deep pages (study S3). `v_AuditTrail` reads many history tables and is the known slow path (study S4); filtering by table, key and date range is the intended use.

Growth is handled by measuring first (rows, latency, history size, index use), then tuning queries and indexes, before considering replication or partitioning. No scalability claim is made beyond the measured results.

## 14. Reports and Warehouse

### 14.1 Operational reports

RQ-01 to RQ-10 are scripts in `volunteer_DB/05_reports/`; RQ-11 reads `AuditRejectedAttempt`. They are plain `SELECT` statements; access follows the grants, and a report filter is never treated as row-level security. Date ranges on `EventDate` are inclusive; timestamp ranges are half-open `[start, end)`. Each report is verified against a known fixture by the acceptance suite. The report definitions are in the FRD.

### 14.2 Warehouse design

`warehouse/warehouse.sh` builds and loads the DuckDB warehouse. It only reads the operational database; ad-hoc queries (`sql FILE`) see it attached read-only as `ods`.

| Object | Role |
|---|---|
| `dim_date`, `dim_volunteer`, `dim_event`, `dim_shift` | Dimensions |
| `fact_assignment` | One row per assignment, key (volunteer_id, shift_id); `fact_assignment_approved` is its approved subset |
| `load_watermark`, `load_log` | Incremental load position and load history |
| `rpt_hours_by_quarter_event`, `rpt_hours_by_quarter_role`, `rpt_coordinator_workload`, `rpt_volunteer_summary` | Reporting tables that serve RQ-12 to RQ-16 |
| `warehouse/queries/powerbi_pull.sql` | The pull queries a Power BI model would use |

Commands: `build [--rebuild]`, `load`, `report`, `pull` and `sql FILE`. The warehouse must be rebuilt after any rebuild of the operational database. Verification reconciles each dimension and the fact table against the operational counts (FR-25). The warehouse diagram is generated from `warehouse/01_schema.sql` (section 5.2).

## 15. Security, Privacy and Backup

### 15.1 Access

The permission matrix is the content of `RoleEntitlement`, shown by `v_RoleEntitlements`; the FRD lists it by role. No operational role has `DELETE`, DDL or `GRANT OPTION`. Audit and history tables are read-only for every operational role.

### 15.2 Identity, encryption and privacy

One database login per staff member, mapped to `DbUsername`. Operational logins are unique across allowed hosts; anonymous and shared logins are excluded. Only fictional contact data is used. Require TLS with certificate verification for remote connections; record whether a demonstration used a local socket. At-rest protection relies on host and disk protection; native tablespace encryption is not asserted. Credentials stay in owner-only files outside the repository, and a verification test fails if any are tracked.

### 15.3 Backup and recovery

The repository preserves schema, routines, triggers, roles and seed data, so recovery of fictional data means rebuilding the tagged release (section 6.7). A consistent logical backup with `mysqldump --routines --triggers` can be restored into a separate empty database. Logins are provisioned by their own process and are not part of a schema dump. Backups of contact data stay out of the repository. Production recovery objectives are out of scope.

## 16. Verification

How the system is verified, with the commands, the six test levels, the entry and exit criteria and the defects found, is in the Test Plan. In short:

- `build.sh` stops on any error and runs the consistency gate.
- The acceptance suite (`volunteer_DB/06_tests/run_tests.py`) runs each rule as a positive and a negative case, as real logins.
- `scripts/verify_live.sh` runs the suite and the whole-database checks, the credential scan, the warehouse reconciliation, the diagram checks and the traceability check, and writes a log recording the commit.
- `scripts/test_migration.sh` proves the upgrade path, and `scripts/scale_study.py` proves behaviour at scale.

## 17. Requirement Traceability

`docs/traceability.csv` links each requirement (FR-01 to FR-25, NFR-01 to NFR-07, RQ-01 to RQ-16) to its design decision, the database objects or files that implement it, the tests that verify it, and release evidence where needed. `scripts/trace_check.py` checks the matrix at the end of every verification run: each object must exist in the live schema, each test must appear as `PASS` in the same run's log, and the requirement IDs must equal those in the FRD. For a release, the same check runs against the release log and the tag, and its report is saved in `docs/evidence/`. The design decisions in section 6 are the ones the matrix cites.

## 18. Revision History

| Version | Date | Change |
|---|---|---|
| 1.5 | 2026-10-22 | Nine tables; single JSON `AuditLog`; fixed status list; `make_build_all.sh`; planned tests T01 to T24 with no results |
| 2.0 | 2026-12-13 | Per-table generated history and rejected-request journal; workflow, roles and reference lists as data; error taxonomy; manifest-driven `build.sh` with consistency gate; release tags and schema versions with migrations; scale and concurrency studies; DuckDB warehouse; generated ER diagrams and data dictionary; traceability matrix with automatic check; executed test results replace the planned test list |
