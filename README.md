# Volunteer and Community Service Management System

CS 437 database project by Christian Parra and Prabhas Penumatsa. See Functional Requirements.md and Technical Design Document.md for scope and design.

A MySQL database for managing nonprofit volunteers, skills, background checks,
events, shifts, attendance, and approved hours. Business rules (workflow, roles,
validation, reference values) live in the database as data, triggers, and stored
procedures. Every change is recorded in generated history tables, and a separate
DuckDB data warehouse and reporting database support analysis.

Built and tested on MySQL 26.7.0 (macOS).

```
MySQL (ODS)  --load-->  warehouse.duckdb  --report-->  reporting.duckdb  --pull-->  dashboard queries
```

## Prerequisites

- A running MySQL server and an account that can create databases, users, and roles (for example `root`)
- The `mysql` command-line client on your PATH (macOS: `export PATH="$PATH:/usr/local/mysql/bin"`)
- bash and git
- Python 3.9 or newer (generates the audit history tables during the build)
- DuckDB, only for the warehouse (macOS: `brew install duckdb`)

## Quick start

1. Clone the repository and change into it.

2. Put your MySQL login in an option file **outside the repository**:

   ```bash
   cat > ~/.volunteer_build.cnf <<'CNF'
   [client]
   user=root
   password=YOUR_PASSWORD
   CNF
   chmod 600 ~/.volunteer_build.cnf
   ```

3. Build the database:

   ```bash
   ./build.sh
   ```

   `build.sh` reads `~/.volunteer_build.cnf` automatically. To use a different file,
   set `BUILD_CNF` to its path first.

4. Read the log. Every run writes `logs/build_<timestamp>.log` with the commit,
   the manifest hash, each step, and the result of the consistency check.

## What the build does

`./build.sh` runs the steps in `manifest.txt` in order and stops at the first error.

1. Verifies the SHA-256 of every file listed in `manifest.txt`. If any file differs
   from the manifest, the build stops before touching the database.
2. **Refuses to overwrite** an existing `volunteer_db`. To drop and rebuild it:
   `./build.sh --rebuild` (this deletes the database and everything in it).
3. Creates the foundation: accounts, tables, reference data, views.
4. Installs the audit infrastructure, runs the history generator against the live
   table definitions, and installs the generated history tables and triggers
   (see "Audit history" below).
5. Installs the stored procedures and business triggers, then loads the seed data.
   Seed data goes in after the history triggers, so it is captured too.
6. Applies the definer grants and the audit read access, then generates the role
   grants from the `RoleEntitlement` table and applies them.
7. Runs `scripts/check_consistency.sql`. The build fails if the grants and the data disagree.

## Releases: a tag is a build input

A tag only counts as a release if the build takes it as input and proves it.

```bash
git tag -a v1.0 -m "Final release"
./build.sh --tag v1.0 --rebuild
```

What this does:

1. Checks that the tag exists, then checks out exactly that commit into a
   temporary clean worktree. Your own working tree is ignored, so uncommitted
   changes cannot leak into a release.
2. Builds `volunteer_db` using that checkout's own `build.sh` and `manifest.txt`
   (the same hash-verified build as a normal run).
3. Runs that checkout's `scripts/verify_live.sh --no-build` against the result.
4. Copies the logs into `logs/` and writes `logs/release_<tag>_<time>.log`,
   which records the tag, the full commit SHA, the verification counts and
   whether the checkout was clean. It exits non-zero if the build or the
   verification fails.

Add `--no-verify` to build the tag without running the suite.

`--rebuild` drops `volunteer_db`, exactly as in a normal build.

### Evidence

The evidence for a release is the set of logs from its tagged run, copied to
`docs/evidence/` and committed after the tag. Each log records the tagged
commit, so the counts submitted are the counts for the release. Only files
under `docs/` may differ between the tag and the final commit.

### Verification suite

`./scripts/verify_live.sh` rebuilds the database and checks audit history,
workflow errors, error preservation and permissions, printing `PASS` or
`FAIL` for each check. Options: `--no-build` (use the current database, which
must be freshly built) and `--with-schema` (also run the schema-change tests,
ending with another rebuild). It needs login files outside the repository
(`~/.volunteer_build.cnf`, `~/.volunteer_test_mgr.cnf`,
`~/.volunteer_test_coord1.cnf`, `~/.volunteer_test_staff.cnf`, each chmod 600).

Each manifest line has a kind:

| Kind | What the build does with it |
|---|---|
| `sql` | Runs the file against `volunteer_db` |
| `gen` | Runs a generator script; the SQL it produces is listed as a following `sql` step |
| `check` | Runs a query file; the build fails if it returns any rows |
| `input` | Verifies the hash only. Used for files a generator reads, such as `audit/generate_history.py` |

## Test logins

The build does not create people. To create the test logins (`mgr_test`,
`coord_test1`, `coord_test2`, `staff_test`), copy the example provisioning script,
set your own passwords, and run it after a successful build:

```bash
cp scripts/provision_accounts.sql.example scripts/provision_accounts.sql
# edit the passwords in scripts/provision_accounts.sql (this file is gitignored)
mysql --defaults-extra-file="$HOME/.volunteer_build.cnf" < scripts/provision_accounts.sql
```

| Login | Role | Can do |
|---|---|---|
| `mgr_test` | Manager | Everything a coordinator can, on every event; manage staff and events; read the audit trail |
| `coord_test1`, `coord_test2` | Event Coordinator | Save assignments; approve hours for their own events |
| `staff_test` | Staff Member | Read-only |

Identity comes from the connected login, not from a parameter: the database maps
`USER()` to `StaffMember.DbUsername`.

## Business rules stored as data

- **Workflow:** assignment statuses and the allowed transitions between them are rows in
  `AssignmentStatus` and `AssignmentTransition`, not code.
- **Permissions:** `Role`, `Asset`, and `RoleEntitlement` say who may do what. Roles and
  grants are generated from these tables during the build.
- **Reference values:** `Indicator`, `IndicatorValue`, and `IndicatorBinding` hold coded
  values such as shift roles. A value is retired by setting `IsActive` to false, never deleted.
  `v_ShiftDecoded` and `v_IndicatorValues` give the decoded descriptions and dropdown lists.
- **Errors:** every error message has the form `class: text`.

| Class | Code | Meaning |
|---|---|---|
| invalid | 45100 | The request is not valid |
| conflict | 45200 | The request conflicts with current data |
| not_found | 45300 | A referenced row does not exist |
| forbidden | 45400 | The login may not do this |
| critical | 45900 | Unexpected failure |
| retry | 40001 | Deadlock or lock timeout; safe to try again |

## Audit history

Every table that records business state has a generated history table, and every
insert, update, and delete is recorded by trigger inside the same transaction as the
change. Nothing here is written by hand: `audit/generate_history.py` reads the live
table definitions during the build and produces the history tables and triggers.

- `<Table>History` stores a full snapshot of each version, the before and after values
  as JSON, the operation, the database-clock time (UTC), the connected database account,
  and the mapped staff member.
- `<Table>Timeline` views derive each version's validity window without ever changing old rows.
  A delete is kept as a final row.
- `v_AuditTrail` is a read view with one row per changed attribute, intended for a paged
  audit grid. Managers can read it. `query_examples.sql` shows bounded queries by record.
- History rows cannot be updated or deleted through normal table access, and no operational
  role has write access to them.
- **Rejected attempts:** when `SaveAssignment` or `ApproveHours` rejects a request, the
  business work is rolled back and then a separate transaction records the rejection and
  its submitted values, so the evidence survives the rollback. Call these procedures in
  autocommit mode. Wrapping a call in an outer transaction would let the rejection record
  commit that transaction.

Schema changes reach the history tables by running the build (or the generator, with
writers stopped). An `ALTER TABLE` on its own does not update them.

Known limits:

- Rejected-attempt logging covers failures inside the two procedures above. A rejected
  direct table write, a denied `EXECUTE`, or a failure before the procedure starts is not
  recorded there.
- The first snapshot of reference data loaded before history was installed is a baseline,
  not the original creation event.
- A database administrator can still change grants, drop tables, or remove triggers.
- DDL and `TRUNCATE` do not fire row triggers.
- The warehouse and reporting databases are outside the history generator.

Offline tests for the generator:

```bash
python3 -m unittest discover -s tests/audit -v
```

## Data warehouse and reporting (DuckDB)

The warehouse is separate from MySQL and reads from it. It never writes to MySQL and
the MySQL connection is read-only. It is not part of `build.sh`.

```bash
./warehouse/warehouse.sh build            # create warehouse.duckdb and run the full load
./warehouse/warehouse.sh build --rebuild  # delete and recreate it
./warehouse/warehouse.sh load             # incremental load of new and changed rows
./warehouse/warehouse.sh report           # rebuild reporting.duckdb from the warehouse
./warehouse/warehouse.sh pull             # run the dashboard queries against reporting.duckdb
./warehouse/warehouse.sh sql FILE         # run any SQL file against the warehouse
```

It uses the same login file as the build (`~/.volunteer_build.cnf`) and writes a log
for each run to `logs/warehouse_<command>_<timestamp>.log`.

| File | Purpose |
|---|---|
| `warehouse/01_schema.sql` | Star schema: `fact_assignment` and the `dim_date`, `dim_volunteer`, `dim_event`, `dim_shift` dimensions, plus the `load_watermark` and `load_log` bookkeeping tables |
| `warehouse/02_dim_date.sql` | Generates one row per day, 2024 to 2028 |
| `warehouse/03_initial_load.sql` | Full copy from MySQL, then seeds the watermark and prints a reconciliation |
| `warehouse/04_incremental_load.sql` | Loads only rows approved after the watermark (with a 5 minute overlap) or not yet loaded; safe to run repeatedly |
| `warehouse/05_reporting.sql` | Builds the pre-aggregated `rpt_*` tables in `reporting.duckdb` |
| `warehouse/queries/powerbi_pull.sql` | The queries a BI tool would send to the reporting database |
| `warehouse/warehouse.sh` | The one entry point for all of the above |

The warehouse and the reporting database are snapshots. After the data in MySQL changes,
run `load`, then `report`, then `pull`. If you rebuild the MySQL database with
`./build.sh --rebuild`, also run `./warehouse/warehouse.sh build --rebuild`.

## Repository layout

| Path | Contents |
|---|---|
| `build.sh` | The one entry point for the MySQL database |
| `manifest.txt` | Ordered list of build steps with SHA-256 hashes |
| `volunteer_DB/00_setup` .. `04_seed` | Accounts, tables and reference data, routines, triggers, seed data |
| `volunteer_DB/05_reports` | Reporting queries (run by hand) |
| `volunteer_DB/06_tests` | Test scripts |
| `volunteer_DB/07_security` | Definer grants and the generated role grants |
| `audit/` | Audit infrastructure, history generator, generated history SQL, audit read access |
| `tests/audit/` | Offline tests for the history generator |
| `warehouse/` | DuckDB warehouse and reporting scripts |
| `scripts/` | Generators and helpers called by the build |
| `logs/` | Build and warehouse logs (not committed) |

## Changing a file

Every file in `manifest.txt` is hash-checked. After editing one on purpose, record
the new hash and rebuild:

```bash
./scripts/update_manifest.sh
./build.sh --rebuild
```

Two files are produced by the build and must not be edited by hand:
`volunteer_DB/07_security/02_roles.generated.sql` and `audit/history.generated.sql`.

## Troubleshooting

| Message | Meaning |
|---|---|
| `database volunteer_db already exists` | Nothing was changed. Use `./build.sh --rebuild` |
| `MISMATCH <file>` | The file differs from the manifest. If the change was intended, run `./scripts/update_manifest.sh` |
| `Access denied ... using password: NO` | The login file was not found. Check `~/.volunteer_build.cnf` or `BUILD_CNF` |
| `mysql client not found` | Add the MySQL `bin` folder to PATH |
| `check ... returned rows` | The grants and the data disagree. The rows printed say which |
| `python3: command not found` or a Python version error | Install Python 3.9 or newer |
| `duckdb not found` | `brew install duckdb` |
| `warehouse.duckdb already exists` | Use `./warehouse/warehouse.sh build --rebuild` |
| `no warehouse yet: run build first` | Run `./warehouse/warehouse.sh build` before `load` or `report` |
| `no reporting database yet: run report first` | Run `./warehouse/warehouse.sh report` before `pull` |