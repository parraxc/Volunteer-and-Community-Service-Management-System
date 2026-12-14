# Volunteer and Community Service Management System

CS 437 database project by Christian Parra and Prabhas Penumatsa. The documents are in [Functional Requirements](docs/Functional_Requirements.md) (what it must do), [Technical Design](docs/Technical_Design_Document.md)
(how it is built), and `traceability.csv` (each requirement linked to its
design, objects, tests and evidence).

A MySQL database for managing nonprofit volunteers, skills, background checks,
events, shifts, attendance, and approved hours. Business rules (workflow, roles,
validation, reference values) live in the database as data, triggers, and stored
procedures. Every change is recorded in generated history tables, and a separate
DuckDB data warehouse and reporting database support analysis.

Built and tested on MySQL 26.7.0 (macOS).

```
MySQL (ODS)  --load-->  warehouse.duckdb  --report-->  reporting.duckdb  --pull-->  dashboard queries
```

## Browser GUI

The browser interface is in [gui/](gui/README.md). It is an extension to the core release: `bash gui/install.sh` adds two metadata tables (`GuiEntity`, `GuiField`), two guarded procedures (`GuiSession`, `GuiSaveRecord`), their grants and regenerated history objects to a database built by `./build.sh`. It is deliberately not listed in `manifest.txt`, so the core build and its hash check are unchanged, and the two extension tables are not drawn in the core ER diagram. Install it after the core verification: `./scripts/verify_live.sh` and `./build.sh --rebuild` recreate the database without it, so rerun the installer after any rebuild (and rebuild the warehouse).

```bash
python3 -m venv .venv && source .venv/bin/activate     # the GUI needs Python 3.10 or newer
python -m pip install -r gui/requirements.txt
export BUILD_CNF="$HOME/.volunteer_build.cnf"
bash gui/install.sh
export GUI_ALLOW_WAREHOUSE_LOAD=1                       # optional: enables the manager's warehouse refresh button
python -m gui.app --port 5050
```

Every person signs in with their own MySQL account, whose name must match `StaffMember.DbUsername`; there is no shared application account, and each change is recorded under that person's login. The dashboard is a single-day view (choose a date that has data). The `duckdb` command-line tool and the Python `duckdb` package must have the same major version (2.x), or the warehouse pages fail with an `IOException`. See [GUI requirements and verification](docs/gui/Testing_and_Traceability.md) for test evidence and remaining live/security requirements.

## Prerequisites

- A running MySQL server and an account that can create databases, users, and roles (for example `root`)
- The `mysql` command-line client on your PATH (macOS: `export PATH="$PATH:/usr/local/mysql/bin"`)
- bash and git
- Python 3.9 or newer (generates the audit history tables during the build); the browser GUI needs Python 3.10 or newer
- DuckDB, only for the warehouse and the GUI's reporting pages (macOS: `brew install duckdb`). Use version 2.0.1 or newer, and keep the GUI's Python `duckdb` package on the same major version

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
3. Creates the foundation: accounts, tables, reference data, views, and the `SchemaVersion`
   register (version 1).
4. Installs the audit infrastructure, runs the history generator against the live
   table definitions, and installs the generated history tables and triggers
   (see "Audit history" below).
5. Installs the stored procedures and business triggers, then loads the seed data.
   Seed data goes in after the history triggers, so it is captured too.
6. Applies the definer grants and the audit read access, then generates the role
   grants from the `RoleEntitlement` table and applies them.
7. Applies the migrations (later schema versions, manifest kind `migration`) and stamps each
   `SchemaVersion` row with the commit and a checksum. `--schema-version N` stops the build at
   version N (see "Schema versions").
8. Runs `scripts/check_consistency.sql`. The build fails if the grants and the data disagree.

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
It also checks that the ER diagram matches the live schema, that `SchemaVersion` is at the latest
version, and that every routine carries a version stamp.

The run covers the acceptance suite (see "Testing and traceability"), the global integrity checks, the
permission matrix, that no credential file or literal password is tracked by Git, that the warehouse
builds and its row counts equal the MySQL counts, that the warehouse ER diagram matches
`warehouse/01_schema.sql`, and that the traceability matrix is complete against this run's own log.
Before it builds, it drops any leftover `vt_*` test logins (an interrupted acceptance run can leave them,
and the build's consistency check rejects them). It needs `duckdb` as well, because it rebuilds the
warehouse, and it writes `logs/verify_<time>.log`, whose first lines record the commit and whether the
worktree was clean.

Each manifest line has a kind:

| Kind | What the build does with it |
|---|---|
| `sql` | Runs the file against `volunteer_db` |
| `gen` | Runs a generator script; the SQL it produces is listed as a following `sql` step |
| `check` | Runs a query file; the build fails if it returns any rows |
| `file` | Verifies the hash only. Used for files a generator reads, such as `audit/generate_history.py` |
| `migration` | Runs a numbered schema migration (`migrations/NNN_name.sql`) unless `--schema-version` stops the build before it, then stamps its `SchemaVersion` row |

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
| warning | 01000 | The call succeeded; the message names a condition to know about. A call delivers at most one warning |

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
  audit grid. Managers can read it. `audit/query_examples.sql` shows bounded queries by record.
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

## Schema versions

Git versions the files; the database versions itself. The table `SchemaVersion` has one row per
schema version (version, description, time applied, git commit, checksum). Version 1 is the baseline
that the manifest builds. Every later version is one numbered file under `migrations/` (manifest kind
`migration`) whose last statement inserts its own `SchemaVersion` row. The build and the migration
runner then stamp that row with the commit and the SHA-256 of the file (for version 1, the SHA-256 of
`manifest.txt`, which pins every build input).

Every stored routine carries a stamp in its comment, `schema_version=N`, so the running version of
each routine can be read from the database:

```sql
SELECT ROUTINE_NAME, ROUTINE_COMMENT FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = 'volunteer_db';
SELECT Version, Description, AppliedAt, GitCommit, Checksum FROM SchemaVersion ORDER BY Version;
```

| Command | What it does |
|---|---|
| `./build.sh --rebuild` | Drops and rebuilds to the latest version (development, tests, grading only) |
| `./build.sh --rebuild --schema-version 1` | Builds only the baseline |
| `./scripts/migrate.sh --status` | Shows the current version and what is pending |
| `./scripts/migrate.sh` | Applies pending migrations to the existing database, in order. Never drops anything |
| `./scripts/test_migration.sh` | Builds version 1, loads data, migrates, and proves the data survived and that the migrated database equals a fresh build of the latest version |

Rules the runner enforces: a migration file must match its hash in `manifest.txt`; a migration that was
already applied must not have been edited since (its stored checksum is compared); versions must follow
each other without gaps. A mistake in an applied migration is fixed with a new migration, never an edit.
MySQL does not roll back schema changes, so take a backup before migrating a database that holds real data.

Current versions: 1 = baseline; 2 = covering index `ix_vs_checkin_out` on
`VolunteerShift (CheckInTime, CheckOutTime)`, the index the scale study proved useful.
`SchemaVersion` is not audited (it is the record of the schema, not business data).

## ER diagrams

The ER diagram is the contract for the schema. `docs/er/ods.drawio` is the source and is generated from
the live database, so it cannot silently disagree with it:

```bash
python3 docs/er/generate_er.py                          # rewrite ods.drawio from the live schema (box positions are kept)
python3 docs/er/generate_er.py --check                  # exit 1 if the diagram and the schema differ
python3 docs/er/generate_er.py --markdown docs/er/ods_keys.md   # keys and participation, as a table
python3 docs/er/generate_er.py --export                 # PNG and SVG through the draw.io command line
```

The exports (`ods.png`, `ods.svg`) are regenerated from the `.drawio` file, never edited. Entities are
classified as strong, weak (the key is borrowed from one parent, drawn with a thick identifying line) or
associative (the key joins two or more parents). Relationships use crow's-foot notation with mandatory
and optional ends. If the schema and the diagram disagree, treat it as a bug: `verify_live.sh` fails.
After any schema change or migration, regenerate the diagram and commit it with the change.

The warehouse has its own diagram, generated from `warehouse/01_schema.sql`:

```bash
python3 docs/er/generate_warehouse_er.py            # writes warehouse.drawio, warehouse.svg, warehouse_keys.md
python3 docs/er/generate_warehouse_er.py --check    # exit 1 if the diagram and the schema file differ
python3 docs/er/generate_warehouse_er.py --export   # warehouse.png through the draw.io command line
```

`verify_live.sh` checks it too. The column-level detail (types, nullability, defaults, keys, checks,
indexes, views, routines and triggers) is generated from the live database into `docs/er/data_dictionary.md`
and is read-only output of `python3 docs/er/generate_dictionary.py`. Regenerate it after any schema change.

## Testing and traceability

Tests run against a real database, as real logins. Each test has a unique name, and that name is its ID.

| Level | What it checks | Command |
|---|---|---|
| Build gate | Hashes, stop on first error, grants agree with `RoleEntitlement` | `./build.sh --rebuild` |
| Acceptance suite | Each business rule as a positive and a negative case, error classes, permissions, concurrency, history, reports | run by `verify_live.sh`, or alone (below) |
| Verification checks | Whole-database properties, credentials, warehouse reconciliation, diagrams, traceability | `./scripts/verify_live.sh` |
| Migration test | Version 1 to latest keeps all data and equals a fresh build | `./scripts/test_migration.sh` |
| Scale and concurrency | Index effect, paging, capacity race | `scripts/generate_data.py`, `scripts/scale_study.py` |

The acceptance suite alone (after a fresh `./build.sh --rebuild`):

```bash
python3 volunteer_DB/06_tests/run_tests.py --admin-cnf ~/.volunteer_build.cnf --allow-test-writes
```

It creates its own fixtures (identifiers 910001 to 910999) and temporary logins named `vt_<who>_<tag>@localhost`,
and drops the logins when it ends. It refuses to start if its fixtures already exist, so rebuild before each run.
`volunteer_DB/06_tests/01_environment_and_invariants.sql` holds read-only diagnostics.

**Traceability.** `docs/traceability.csv` links every requirement in the FRD (FR, NFR and RQ IDs) to a design
decision, the database objects or files that implement it, the tests that verify it, and release evidence where a
test cannot show it. `scripts/trace_check.py` checks the matrix:

```bash
python3 scripts/trace_check.py --log logs/verify_<time>.log        # check against a verification log
```

It confirms that every object named exists in the live schema, every file named is tracked in Git, every test named
appears as a `PASS` line in the log, and the requirement IDs equal those in the FRD. `verify_live.sh` runs it at the end
of every run. For a release, add `--tag <tag> --release --out docs/evidence/trace_report_<tag>.md`: it then also checks
that the log's commit equals the tag's commit, that the worktree was clean, that only `docs/` changed after the tag,
and that the evidence files exist. A requirement whose evidence is not yet in `docs/evidence/` shows as pending
during development and fails in release mode.

## Scale testing

`scripts/generate_data.py` fills the database through the real stored procedures as `mgr_test`, so the
business rules and the audit triggers run on every row. It is deterministic (`--seed`, default 437).

```bash
./build.sh --rebuild --schema-version 1   # the study compares against the baseline, before migration 002 adds its index
python3 scripts/generate_data.py --size small      # about 1,200 assignments
python3 scripts/generate_data.py --size large      # about 50,000 assignments; about 250,000 rows including history
python3 scripts/scale_study.py                     # needs the large data set
```

`scripts/scale_study.py` measures, with the SQL and the `EXPLAIN` plan next to each result, and saves
`logs/scale_study_<time>.txt`:

| Study | Result on the large data set (macOS laptop, MySQL 26.7.0, in memory) |
|---|---|
| Range filter on `VolunteerShift.CheckInTime`, one week of 50,000 rows | table scan to index range scan, roughly 40 to 50 times faster |
| Same range returning columns, covering index `(CheckInTime, CheckOutTime)` | roughly 9 to 10 times faster than no index, and faster than a plain index |
| Last page of `VolunteerShiftHistory`, `OFFSET` against a keyset cursor | roughly 190 to 250 times faster, identical rows |
| `v_AuditTrail`, one page of 50 (about 700,000 rows) | about 0.9 s; not optimised, reported as measured |
| 8 sessions competing for a 100-seat shift (400 attempts) | exactly 100 seats held, the rest refused with `conflict`, no deadlocks |
| `SaveAssignment` throughput, 1 session against 8 on separate shifts and volunteers | modest scaling (about 1.3 times); cause not isolated |

The measured logs for a release are kept in `docs/evidence/`. The generator adds data and the study
leaves its test events in the database; rebuild before generating again, and rebuild the warehouse after
any rebuild of the MySQL database.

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

## Release checklist

Run on a clean, committed tree, on a disposable database. Each `--rebuild` deletes `volunteer_db`.

1. `./build.sh --rebuild --schema-version 1`, then `python3 scripts/generate_data.py --size large`, then `python3 scripts/scale_study.py`. The study must run on version 1: on version 2 the index already exists and the comparison shows nothing.
2. `./scripts/test_migration.sh`, then `./scripts/verify_live.sh`.
3. Copy the logs into `docs/evidence/`. The file names must contain `generate_large`, `scale_study`, `migration` and
   `release`, because the traceability matrix finds its evidence by those names.
4. Commit, then cut the tag: `git tag -a <tag> -m "<message>"`. Only `docs/` may change after this point.
5. `./build.sh --tag <tag> --rebuild` (from a clean clone, if possible) writes `logs/release_<tag>_<time>.log`.
6. `python3 scripts/trace_check.py --log docs/evidence/<release log> --tag <tag> --release --out docs/evidence/trace_report_<tag>.md`
7. Fill in the results section of `docs/Test_Plan.md`, commit under `docs/`, and `git push origin <tag>`.

Rehearse the whole list first on a release-candidate tag (for example `v2.0-rc1`).

## Repository layout

| Path | Contents |
|---|---|
| `build.sh` | The one entry point for the MySQL database |
| `manifest.txt` | Ordered list of build steps with SHA-256 hashes |
| `volunteer_DB/00_setup` .. `04_seed` | Accounts, tables and reference data, routines, triggers, seed data |
| `volunteer_DB/05_reports` | Reporting queries (run by hand) |
| `volunteer_DB/06_tests` | Acceptance suite (`run_tests.py`) and the read-only invariants query |
| `volunteer_DB/07_security` | Definer grants and the generated role grants |
| `audit/` | Audit infrastructure, history generator, generated history SQL, audit read access |
| `tests/audit/` | Offline tests for the history generator |
| `warehouse/` | DuckDB warehouse and reporting scripts |
| `gui/` | Browser interface (Flask); installed by `gui/install.sh`, see `gui/README.md` |
| `scripts/` | Generators and helpers called by the build, plus `verify_live.sh`, `migrate.sh`, `test_migration.sh`, `generate_data.py`, `scale_study.py`, `trace_check.py` |
| `migrations/` | Numbered schema migrations (version 2 and later) |
| `docs/` | `Functional_Requirements.md`, `Technical_Design_Document.md`, `Test_Plan.md`, `traceability.csv` |
| `docs/er/` | ER diagrams for the MySQL database (`ods.*`) and the warehouse (`warehouse.*`), their generators, the keys tables and the generated `data_dictionary.md` |
| `docs/evidence/` | Logs of the tagged release run (verification, migration test, data generation, scale study) and the traceability report |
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
| The GUI warehouse page fails with an `IOException` about the database file version | The Python `duckdb` package is older than the command-line tool: `python -m pip install -U "duckdb>=2.0.1"` |
| `warehouse.duckdb already exists` | Use `./warehouse/warehouse.sh build --rebuild` |
| `no warehouse yet: run build first` | Run `./warehouse/warehouse.sh build` before `load` or `report` |
| `no reporting database yet: run report first` | Run `./warehouse/warehouse.sh report` before `pull` |
| `ERROR 1356 ... View ... references invalid table(s)` when reading `v_AuditTrail` | The audit account lacks its database-level `SELECT` grant (see `audit/00_infrastructure.sql`); rebuild |
| `MIGRATION FAILED: ... was edited after it was applied` | Never edit an applied migration; restore it from git and add a new migration |
| `MIGRATION FAILED: cannot read SchemaVersion` | The database was built before schema versions existed; `./build.sh --rebuild` |
| Build fails at the last step with `check_consistency returned rows` after an interrupted test run | Leftover `vt_*` test logins hold a role with no `StaffMember` row. `verify_live.sh` removes them; by hand: drop every MySQL user whose name starts with `vt_`, then rebuild |
| The acceptance suite refuses to start | Its fixtures (identifiers 910001 to 910999) already exist. Run `./build.sh --rebuild` first |
| `warehouse ... matches the operational database` fails | The warehouse is older than the MySQL database. Run `./warehouse/warehouse.sh build --rebuild` |
| `traceability matrix is complete and consistent` fails | A requirement names a missing object, file or test, or the FRD and the matrix list different IDs. The failing lines are printed with the check |
| `ER diagram matches the live schema` or `warehouse ER diagram matches the schema file` fails | Regenerate the diagram with the matching `generate_*_er.py` and commit it |
