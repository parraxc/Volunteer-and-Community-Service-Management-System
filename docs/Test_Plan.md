# Test Plan

**Volunteer and Community Service Management System**
CS 437: Database Systems Implementation. Version 2.0. Prepared by Christian Parra and Prabhas Penumatsa.

## 1. Purpose and scope

This plan says how the database is verified: what is tested, with which tools, on what data, how to run it, and what counts as passing. The requirements being tested are in the Functional Requirements Document (FR-01 to FR-25, NFR-01 to NFR-07, RQ-01 to RQ-16). The link from each requirement to its tests is the traceability matrix, `docs/traceability.csv`, which is checked automatically (section 7).

In scope: the MySQL operational database (`volunteer_db`), its procedures, triggers, views and generated roles; the audit history and the rejected-request journal; the build, release and migration process; scale and concurrency; the DuckDB warehouse and reporting database; the two ER diagrams.

Out of scope: the graphical client (it is a separate component, tested by its own authors) and the Power BI tool itself (simulated by the queries in `warehouse/queries/powerbi_pull.sql`).

## 2. Test approach

A requirement is verified by running the real database, not by reading code. Every test is automated, prints a one-line result, and has a unique name. **A test's name is its ID**, and a passing test appears as `PASS  <name>` in the verification log. Tests are layered, from the cheapest and most basic to the most expensive:

| Level | What it checks | Run by | Count in the final run |
|---|---|---|---|
| 1. Build gate | The build stops at the first error; every input matches its hash in `manifest.txt`; the consistency check (`scripts/check_consistency.sql`) fails the build if the generated grants disagree with `RoleEntitlement`, if a login holds the wrong role, or if a reference binding points at a missing column | `build.sh` | part of "clean rebuild" |
| 2. Acceptance suite | Business rules, error classes, permissions, concurrency, audit, reports: each as a positive and a negative case, run as real logins | `volunteer_DB/06_tests/run_tests.py` | 92 tests |
| 3. Verification checks | Properties of the whole database: every audited table has history and its five triggers; schema version and routine stamps; global integrity invariants; the permissions matrix; warehouse counts equal the operational counts; no credentials in Git; the traceability matrix; the warehouse ER diagram | `scripts/verify_live.sh` | One `PASS` or `FAIL` line per check, including level 2; the total is in the release log |
| 4. Migration test | Version 1 upgrades to version 2 with all data kept, ending with the structure of a fresh build | `scripts/test_migration.sh` | 18 checks |
| 5. Scale and concurrency study | Behaviour at 50,000 assignments: index effect, paging, capacity under concurrent sessions | `scripts/generate_data.py`, `scripts/scale_study.py` | S1 to S4, C1, C2 |
| 6. Diagram checks | The ER diagrams match the live schema and the warehouse schema file | `docs/er/generate_er.py --check`, `docs/er/generate_warehouse_er.py --check` | 2 |

Levels 2, 3 and 6 are part of `verify_live.sh`, so a single command runs them against the tagged release.

### Kinds of test inside the acceptance suite

- **Rule tests (positive and negative).** Each rule has a case that must succeed and a case that must be refused, for example overlap rejected and back-to-back accepted (FR-10).
- **Error-class tests.** The SQLSTATE and the message prefix are checked for invalid, conflict, not_found, forbidden, critical and retry, and for the two warnings (FR-23).
- **Permission tests.** Each role connects with its own login and attempts allowed and forbidden actions. A denied action must fail with a privilege error (FR-15).
- **Concurrency tests.** Two or more real sessions race for the last seat, for overlapping shifts and for the same approval (FR-18). A held-lock test checks that a lock timeout is reported as retry (BR-42).
- **Failure and atomicity tests.** A rejected approval leaves no hours and no approval metadata; a rolled-back or killed transaction leaves neither data nor history (FR-13, FR-16).
- **Audit tests.** One update adds exactly one history version with the old and new values and the acting staff member; history cannot be updated or deleted, even by the administrator account; the rejected-request journal survives the rollback (FR-16, FR-22).
- **Report tests.** Each of RQ-01 to RQ-10 is run against a known fixture and its result compared with the expected rows.

## 3. Environment and test data

| Item | Value |
|---|---|
| Database server | MySQL 26.7.0 on macOS |
| Warehouse | DuckDB, loaded read-only from the operational database |
| Database under test | A disposable `volunteer_db`, rebuilt from the manifest before each run (`./build.sh --rebuild`) |
| Logins | An administrator login for the build, and one temporary login per role (Manager, two Event Coordinators, Staff Member) created for each acceptance run and dropped at its end |
| Credentials | Kept in owner-only files outside the repository; the repository holds only `.example` files (NFR-07) |
| Fixture data | Acceptance tests create their own rows with identifiers 910001 to 910999, so they never collide with seed data. The suite refuses to start if those rows already exist |
| Seed data | A small fixed data set loaded by the build |
| Large data | Generated on demand by `scripts/generate_data.py --size large` from a fixed random seed (437). It is not committed |

A rebuild drops `volunteer_db`, so the suite is run only against a database that holds nothing worth keeping. The warehouse is rebuilt after any rebuild of the operational database.

## 4. How to run

| Purpose | Command |
|---|---|
| Everything for a release | `./scripts/verify_live.sh` (rebuilds, then runs levels 2, 3 and 6) |
| A tagged release in a clean worktree | `./build.sh --tag <tag> --rebuild` |
| Acceptance suite alone | `./build.sh --rebuild`, then `python3 volunteer_DB/06_tests/run_tests.py --admin-cnf ~/.volunteer_build.cnf --allow-test-writes` |
| Migration test | `./scripts/test_migration.sh` |
| Scale study | `python3 scripts/generate_data.py --size large`, then `python3 scripts/scale_study.py` |
| Traceability result for a release | `python3 scripts/trace_check.py --log <release log> --tag <tag> --release --out docs/evidence/trace_report_<tag>.md` |

`verify_live.sh` writes `logs/verify_<time>.log`. Its first lines record the commit and whether the worktree was clean.

## 5. Entry and exit criteria

A run may start when the worktree is committed, the manifest hashes match, and the database is freshly rebuilt.

A release passes when all of the following hold:

1. `verify_live.sh` reports no failed result.
2. `test_migration.sh` reports all 18 checks passing.
3. The scale study meets its targets: the one-week range query under 10 ms at 50,000 assignments, keyset paging faster than deep OFFSET paging, and exactly 100 seats held after 400 attempts on 100 seats.
4. `trace_check.py` in release mode reports no failed requirement and no problem: the log's commit equals the tag's commit, the worktree was clean, only `docs/` changed after the tag, and the evidence files exist.

## 6. Test inventory

The complete list, one row per requirement with the exact test names, is `docs/traceability.csv`, and section 8 of the FRD shows the same list beside each acceptance criterion. Summary by area:

| Area | Requirements | Main tests |
|---|---|---|
| Data and keys | FR-01 to FR-07 | fixture entities, parent-row and key rules, role and login rules |
| Assignment rules | FR-08 to FR-11, FR-17, FR-19 | duplicate, background check, overlap, capacity, attendance and status, protected changes |
| Hours approval | FR-12 to FR-14 | completed only, event coordinator or manager, one record, nothing left behind on failure |
| Permissions and identity | FR-15, FR-24 | allowed and denied actions per role; approver is the connected login |
| Audit and journal | FR-16, FR-22 | history coverage and triggers, immutability, rollback, journal survival |
| Workflow and reference data | FR-20, FR-21 | transition table, final statuses, indicator values, decoded views |
| Errors | FR-23 | SQLSTATE class and message for each error class, and the warnings |
| Concurrency | FR-18 | simultaneous capacity, overlap and approval |
| Warehouse | FR-25, RQ-12 to RQ-16 | build, count reconciliation, reporting tables, Power BI queries |
| Reports | RQ-01 to RQ-11 | fixture-based result checks, manager-only access |
| Build, release, versions | NFR-01 to NFR-03 | clean rebuild, release log, schema version, stamps, migration |
| Diagrams, scale, hygiene | NFR-04 to NFR-07 | diagram checks, scale study, credential scan, traceability |

## 7. Traceability and evidence

The matrix is kept current by an automatic check. At the end of every `verify_live.sh` run, `scripts/trace_check.py` confirms that:

- every requirement has a design decision, at least one database object or file, and at least one test or evidence file;
- every database object named exists in the live schema, and every file named is tracked in Git;
- every test named appears as a `PASS` line in the log of the same run;
- the requirement IDs in the FRD and in the matrix are the same set.

If any of these fail, the verification fails. For the release, the same check runs against the release log with `--tag` and `--release` (section 4), and its report is saved in `docs/evidence/`. Because the log records the commit and the checker compares it with the tag, the results are tied to the tagged release and cannot belong to older code.

## 8. What testing found

The suite earned its place by finding real defects during the final week. Each one was fixed and now has a test:

| Found by | Defect | Fix |
|---|---|---|
| Report tests | Five reports (RQ-02, RQ-03, RQ-04, RQ-09, RQ-10) still read columns and a table that the schema had since replaced | Reports rewritten against the current schema |
| Permission tests | The Staff Member role could not read `AssignmentStatus`, so the roster and capacity reports failed for it | Entitlement rows added; grants regenerated from data |
| Error-class tests (BR-44) | The early check-out warning was cleared by the next statement and never reached the caller | `SaveAssignment` now ends with a single warning signal |
| Build gate | A temporary test login left behind by an interrupted run made the next build fail its consistency check | `verify_live.sh` removes stale test logins before it builds |
| Invariant checks | The integrity query still referred to a removed column | Rewritten around the current status and approval columns |

## 9. Known limits of the testing

- The graphical client is not covered here.
- The scale results come from one machine; they show the effect of the indexes and the paging design, not production capacity.
- `v_AuditTrail` takes about 0.9 seconds per page at roughly 700,000 history rows. This is a documented limit, not a failure.
- Warehouse tests check that the build succeeds and that the loaded counts equal the operational counts. The incremental load is exercised by the build and load scripts but has no separate pass-fail test in the suite.
- The assumption that unverifying a volunteer's background check does not block an existing assignment (AS-16) is stated but not covered by a test.

## 10. Results for release v2.1

These results are for the release tag below. Each figure comes from a log in `docs/evidence/`, and each log records the commit it ran against, so the figures belong to this tag and no other.

| Item | Result | Source |
|---|---|---|
| Release tag | v2.1 | `git tag` |
| Release commit | e6982f05c30f960e068b521753993e2c2d4dc631 | `git rev-parse v2.1^{commit}` |
| Worktree clean at release | yes | `release_v2.1_20261214_172704.log` (checkout: clean) |
| MySQL version | 26.7.0 | `verify_20261214_172705.log` header |
| Build from the tag | passed: clean checkout, 25 build steps, consistency gate with no rows (STATUS: RELEASE OK) | `release_v2.1_20261214_172704.log` |
| Verification checks | 168 passed, 0 failed | `RESULT:` line of `verify_20261214_172705.log` |
| Warehouse incremental load (FR-25) | four checks, all inside the 168: the load runs; a repeated load leaves a fingerprint over every fact row unchanged; an approval made through `ApproveHours` is carried into its warehouse row | `verify_20261214_172705.log` |
| Migration test | 18 of 18 checks passed | `schema_migration_20261214_171758.log` |
| Data load for the scale study | seed 437, 50,605 assignments, 32,774 approved | `generate_large_seed437_20261214_171349.txt` |
| Scale study (schema version 1) | one-week range filter: 49.3 times faster with an index; covering index for the range read: 9.3 times faster than no index; last page by keyset against OFFSET: 188.7 times faster; 400 attempts on 100 seats: exactly 100 held, no deadlocks | `scale_study_20261214_171407.txt` |
| GUI offline tests | 50 passed | `gui_offline_tests_20261214.txt` |
| Traceability | 48 requirements: 48 passed, 0 pending evidence, 0 failed, 0 problems | `trace_report_v2.1.md` |

The tagged run reports 168 results. A plain `./scripts/verify_live.sh` reports one more, a "clean rebuild" line, because that script then does its own rebuild; the tagged build rebuilds from a clean checkout of the tag instead (section 4). Timing figures vary from run to run, so the v2.0 and v2.1 scale studies are both kept as evidence and the README quotes ranges.

The browser GUI (`gui/`) is part of this release and is installed on top of the build by `gui/install.sh`; it is not in the build manifest and not in the tagged verification run. Its live checks were run by hand on a database built from this code base: the installer completed, the read-only live check passed 22 of 22, a manager's write succeeded, rule violations were refused and logged under the person's own login, a staff login was refused by MySQL itself, and a coordinator approved an owned event's assignment. The repeatable evidence for the GUI is the 50 offline tests above.

A release passes when the exit criteria in section 5 hold. Known limits are in section 9.

### Earlier release: v2.0

These results are for the release tag below. Each figure comes from a log in `docs/evidence/`, and each log records the commit it ran against, so the figures belong to this tag and no other.

| Item | Result | Source |
|---|---|---|
| Release tag | v2.0 | `git tag` |
| Release commit | 1d222c54046124d8f02057691e1fdf85a93df28d | `git rev-parse v2.0^{commit}` |
| Worktree clean at release | yes | `verify_20261213_225218.log` header |
| MySQL version | 26.7.0 | `verify_20261213_225218.log` header |
| Build from the tag | passed: clean checkout, 25 build steps, consistency gate with no rows (STATUS: RELEASE OK) | `release_v2.0_20261213_225217.log` |
| Verification checks | 164 passed, 0 failed | `RESULT:` line of `verify_20261213_225218.log` |
| Acceptance suite | all of its tests are inside the 164 passed checks, 0 failed | `verify_20261213_225218.log` |
| Migration test | 18 of 18 checks passed | `schema_migration_20261213_225214.log` |
| Scale study (50,605 assignments) | one-week range filter: 44.4 times faster with an index; covering index for the range read: 9.7 times faster than no index; last page by keyset against OFFSET: 249.4 times faster; 400 attempts on 100 seats: exactly 100 held | `scale_study_20261213_225214.txt` |
| Traceability | 48 requirements: 48 passed, 0 pending evidence, 0 failed, 0 problems | `trace_report_v2.0.md` |

The tagged run reports 164 results. A plain `./scripts/verify_live.sh` reports one more, a "clean rebuild" line, because that script then does its own rebuild; the tagged build rebuilds from a clean checkout of the tag instead (section 4).

A release passes when the exit criteria in section 5 hold. Known limits are in section 9.


## GUI extension supplement

GUI verification: [requirements and traceability](gui/Testing_and_Traceability.md), [technical design](gui/Technical_Design.md), and [setup and demo guide](../gui/README.md). This extension is part of release v2.1. It has repeatable offline evidence (50 tests) and was exercised by hand against a live MySQL server as described in section 10. The documented system-identity/EXECUTE-only architecture gap remains open: each person signs in with their own MySQL account, and there is no shared application account.
