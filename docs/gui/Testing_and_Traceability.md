# GUI requirements, design and verification

This supplement maps the final handout's GUI flow to the extension built from main commit `b32d16fc289de291fa6bc2e091536404ef042346`. The handouts supply requirements; they do not authorize deployments, credential changes or destructive rebuilds.

## Functional requirements and evidence

| ID | Requirement | Implementation | Automated verification / live acceptance |
|---|---|---|---|
| GUI-01 | Daily operational dashboard with record drill-down | `app.js` dashboard/grid; `db.py` dashboard and date-bounded queries | Browser dashboard/navigation observed; confirm each metric against live SQL, including zero rows and multiple dates |
| GUI-02 | Generate screens and validation from metadata | `GuiEntity`, `GuiField`, information_schema, `GuiSession`; generic form renderer and server validation | `test_maintenance_and_dynamic_domain`, `test_protected_field_validation`; live add/retire a code and refresh metadata |
| GUI-03 | Workflow and reference values come from data | `AssignmentStatus`, role-filtered `AssignmentTransition`, `v_IndicatorValues`, searchable generic options endpoint | Dynamic domain test; live attendance transitions, inactive code rejection and new code selection |
| GUI-04 | Fetch only a bounded grid page per request | Parameterized LIMIT/OFFSET, maximum 100; deterministic primary-key order, search/filter | `test_server_paging`, `test_mysql_queries_bounded_and_bound_parameters`, `test_invalid_pagination`; browser Next changed 1–25 to 26–50 |
| GUI-05 | Controlled maintenance and attendance writes | `GuiSaveRecord`, `SaveAssignment`, `ApproveHours`; no arbitrary SQL/actor ID in API | Auth/CSRF/role/protected-field tests; live insert/update, last-seat race, overlap, rollback and warning cases remain required |
| GUI-06 | Attribute-level temporal audit query | Manager-only `v_AuditTrail` grid; exact composite record key; keyset pagination; rejected-attempt tab | Role-denial and keyset SQL tests; preview audit observation; live compare before/after values, identities and surviving rejection row |
| GUI-07 | Columnar warehouse and separate reporting database | Existing warehouse pipeline; `warehouse_service.py` reads four real DuckDB report tables | `test_real_reporting_sql_and_bounded_adapter` executes actual warehouse/reporting SQL against fixture data |
| GUI-08 | Intraday incremental refresh followed by reporting pull | Opt-in Manager background job: `warehouse.sh load`, then `report`; watermark and changed-row sweep | `test_existing_unapproved_changes_and_repeated_load`; live MySQL extraction, repeated load and UI refresh pending |
| GUI-09 | Authentication, role-aware actions, meaningful errors | Individual MySQL staff authentication; current active role check; server-side session; structured business errors | Auth/logout, malformed JSON, management denial, staff write denial tests; live role/ownership and warning verification pending |
| GUI-10 | Reproducible launch, design and traceability | `gui/README.md`, additive installer, read-only `check_live.py`, architecture source/export, this matrix | Shell/JS syntax and 50-test combined suite; live installer compile and clean-checkout verification pending |

## Current test evidence

On December 14, 2026, `python -m pytest gui/tests tests/audit -q` passed **50 tests** (20 GUI/service/DuckDB tests and 30 audit tests). Two existing audit contract assertions were updated to recognize `migration`, already supported by current main's build manifest. They otherwise rejected the existing v2.0 baseline before evaluating GUI behavior.

DuckDB tests execute the repository's actual schema, date dimension, initial load, incremental load and reporting SQL with a synthetic DuckDB `ods` fixture. They prove transformation/reporting behavior, including pre-approval attendance updates, cancellation, repeated loads, approved totals and quarter filtering. They do not exercise MySQL's extraction extension or measure production-scale performance.

Browser preview checks cover Manager dashboard, navigation, disjoint page navigation, audit/role visibility and metadata-rendered form controls. Preview uses SQLite and is visibly labeled. It does not prove MySQL routine syntax, real account privileges, trigger correctness, transaction concurrency or live warehouse connectivity.

The saved MySQL administrator login was denied. An attempted isolated server initialization crashed before a test server started. No changes were applied to the user's existing MySQL database, and there is **no new live MySQL pass** for this extension. The prior release's evidence does not count as evidence for these new GUI procedures.

## Live acceptance checklist

Use a disposable project/demo database and existing provisioned staff accounts. Install the extension, run `python -m gui.check_live --username ACCOUNT`, and capture commit SHA, database version, roles, timestamps and command output with the results.

1. Manager, coordinator and staff: successful individual logins; wrong password denied; mapped-but-inactive role denied; unmapped login denied. Staff should have no mutation, approved-hours, audit or warehouse access even through direct HTTP requests.
2. Compare every dashboard metric to SQL for a populated date and an empty date. Click each card and verify filters/records. Verify multiple pages, search, date and status filters with the real generated dataset.
3. As coordinator create/update volunteer, shift, skill and skill membership; as manager create/update event, staff mapping and reference value. Required/length checks, foreign keys, invalid coordinator and shift times must reject invalid data. A staff row must not create a login.
4. Create a cleared volunteer's assignment. Verify capacity, overlap, cancellation/rebooking, check-in/out, full-shift warnings and forbidden transitions. Run capacity/overlap concurrency tests using two real sessions; a GUI preview is not evidence for locking.
5. Approve owned event hours; deny another coordinator's event. Verify exact hours, ApprovedBy/ApprovedAt, repeat approval rejection and finalized attendance immutability. Browser-submitted approval fields or staff IDs must not override identity or ownership.
6. Query one changed VolunteerShift by its composite key. Verify each attribute's old/new value, validity timeline, request ID, human mapping and MySQL session actor. Cause a database-side failure and verify the business row rolled back while a rejected-attempt row survived. Client-side validation failures are not claimed as database audited operations.
7. Add a reference code in SQL/Manager screen, refresh, and select it in a coordinator form. Retire it and verify it disappears from new choices. Change allowed workflow metadata in the database and verify the choices adjust. Do not add an inconsistent new status without its required transitions.
8. Initialize warehouse/reporting once. Make a new assignment, then change existing unapproved attendance/status. Load during the day and refresh reports. Verify changed totals and no duplicate fact keys after repeating the load. Capture actual watermarks, quarterly totals and reconciliation SQL. Reporting timestamps must make stale snapshots visible.
9. Stop/restart the app and verify old sessions expire. Keep credentials out of source, screenshots and logs. Test installation from a clean current-main checkout; repeat installer to confirm existing history remains. A full core rebuild needs the addon reinstalled.

## Project-wide gaps, separate from GUI implementation

The current core authenticates the person as the MySQL connection user. Audit records contain that system/session login plus the mapped human record, but the architecture does not yet have a separate application system principal and independently authenticated on-behalf-of user. Existing roles retain direct maintenance-table grants. Thus the handout's separate-system-identity and EXECUTE-only access requirements cannot be marked complete by this GUI extension. A secure redesign must coordinate core login trust, procedure authorization and audit context; accepting a client actor ID would defeat the requirement.

The original release's tagged build, schema-version evidence, scale studies and concurrency suite remain core deliverables. This extension is untagged development work until merged/released and verified; do not describe its passing offline tests as final release traceability evidence.
