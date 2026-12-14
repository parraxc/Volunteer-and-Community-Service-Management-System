# Volunteer Operations GUI

A local browser interface for the `v2.0.1` release database. It uses a Python Flask application service, the existing MySQL ODS and procedures, and the existing separate DuckDB reporting database. It does not require Node or a frontend build.

## Try the interface immediately

From the repository root, with Python 3.10 or newer:

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r gui/requirements.txt
python -m gui.app --demo --port 5050
```

Open <http://127.0.0.1:5050>. Click **Manager**, **Coordinator**, or **Staff**. Preview accounts use password `demo`. Preview uses 125 fictional volunteers in an in-memory SQLite database, with the operational date set to December 14, 2026. Changes disappear when the process stops. The banner identifies this mode on every screen. Preview reports are simplified sample grids; preview is not evidence that MySQL triggers, transactions, concurrency or extraction work. Warehouse results are never fabricated.

## Connect the actual project database

1. Use a database built from the `v2.0.1` release (schema version 2). For a new database, follow the root README's build instructions first. Do not rebuild an existing database just to install this GUI.
2. Put `mysql` on PATH. Keep the administrator's option file outside Git, with file permissions `600`, as described in the root README. Then run:

   ```bash
   export BUILD_CNF="$HOME/.volunteer_build.cnf"
   bash gui/install.sh
   ```

   Alternatively, use an existing MySQL CLI login path:

   ```bash
   export GUI_ADMIN_LOGIN_PATH=volunteer-admin
   bash gui/install.sh
   ```

   The additive installer creates two metadata tables and two guarded procedures, adds their grants, and regenerates temporal-history triggers/views without deleting existing history. MySQL DDL commits individually: if installation fails, fix the reported issue and rerun it during a maintenance window. It never drops the database or resets sample data. Re-run it after a fresh core build; the original release manifest intentionally remains unchanged. The GUI SQL is installed by this script and is deliberately not listed in `manifest.txt`, so the core build and its hash check stay unchanged. It adds `GuiEntity`, `GuiField` and their history objects, which are not drawn in the core ER diagram: the ER diagram and `scripts/verify_live.sh` describe and verify the core database as built, before the extension is installed. Run the verification first, then install the GUI.
3. Start the real adapter:

   ```bash
   export GUI_MYSQL_HOST=127.0.0.1
   export GUI_MYSQL_PORT=3306
   python -m gui.app --port 5050
   ```

4. Sign in with an **individual staff MySQL account**, not root or the locked `volunteer_proc` account. Its username must match `StaffMember.DbUsername`; its default active MySQL role must match the role mapping. Account provisioning is still an administrator task in `scripts/provison_accounts.sql`. The administrator login used by the installer is never used by the web app.

Other settings: `GUI_MYSQL_SOCKET`, `GUI_MYSQL_DATABASE` (normally `volunteer_db`), and `GUI_MYSQL_SSL_CA`. A remote MySQL host requires a CA file and certificate/hostname verification. The SQL extension targets `volunteer_db`, matching the core project.

Passwords stay in process memory for the signed-in session; the browser receives an opaque session identifier. Sessions expire after one idle hour and reset when the server restarts. Use the loopback default for the classroom demo. A network deployment additionally needs HTTPS, `GUI_COOKIE_SECURE=1`, a private stable `GUI_SECRET_KEY`, and a production WSGI server. This in-memory session store is for one application process.

## What each role can do

Navigation and form actions come from the database's `RoleEntitlement` and GUI metadata, so the authoritative answer is your current metadata. With the current seed:

- Manager: maintain events, staff and reference codes; schedule/record attendance; approve any event; read audit history and warehouse reports.
- Event Coordinator: maintain volunteers, shifts, skills and skill memberships; schedule/record attendance; approve only their own events.
- Staff Member: browse permitted operational records and reports; no workflow writes, audit history, approved-hours data or warehouse screen.

The maintenance screens do not delete records. Retire reference codes using `IsActive`. Skill memberships can be added and viewed; rekeying/removal is deliberately not exposed because the current model has no protected removal workflow. Staff forms map existing database accounts; saving a staff row does not create a MySQL login.

## Demo walkthrough

1. Sign in as Manager. Pick an event date in **Daily dashboard**. It is a single-day view: it counts only shifts that start on the chosen date, so it shows 0 on a day with nothing scheduled. With the large data set, 2026-12-12 and 2026-06-06 have data. Click an events, shifts, assignments, pending approval, approved hours or background-clearance metric to open its filtered grid.
2. On Volunteers, change page size and click Next/Previous. Search by name/email. The service requests one page, with a maximum of 100 rows; it never sends the whole table to the browser. Existing data-generation instructions in the root README provide a larger real ODS fixture when needed.
3. Sign in as Coordinator. Create a volunteer and verify their background check. Use **Assignments → Assign volunteer**, choose a volunteer/shift, and save. Only metadata-defined workflow transitions are offered. Record check-in/check-out; the database remains the final authority for capacity, overlap, status and approval rules.
4. Approve a completed assignment for an owned event. Approval writes through `ApproveHours`; it does not let the browser set approval fields or hours directly. Try the same operation for another coordinator's event to demonstrate rejection using real MySQL.
5. Sign back in as Manager. Use **Audit trail**, table `VolunteerShift`, and an exact record key such as `{"VolunteerID":1,"ShiftID":1}`. Successful changes show one row per changed attribute. Full event details include the request ID, system actor and human mapping. The rejected-attempt tab reads the separate committed rejection log. Audit time is UTC; attendance timestamps follow the existing event-local DATETIME convention.
6. Add a SHIFT_ROLE reference value, then refresh metadata/reopen the Shift form as Coordinator: its searchable choices come from the reference view without a frontend code change. Workflow status changes additionally require valid workflow metadata and permissions; this GUI is not a workflow designer.
7. Show the separate warehouse/reporting flow below.

## Warehouse and reporting

Install the DuckDB command-line tool (2.0.1 or newer) and initialize the existing pipeline once from Terminal. The Python `duckdb` package used by the app (`gui/requirements.txt` pins `duckdb>=2.0.1,<3`) must have the same major version as the command-line tool, because DuckDB's file format changes between major versions. A mismatch makes the reporting pages fail with an `IOException` about the database file version. Upgrade the package with `python -m pip install -U "duckdb>=2.0.1"`.

```bash
bash warehouse/warehouse.sh build
bash warehouse/warehouse.sh report
```

These commands use `BUILD_CNF` (or the pipeline's default client file). Use a narrowly scoped extraction account for warehouse runs. Do not give the web session the administrator credential. The reporting screen reads the real `warehouse/reporting.duckdb` file and shows quarterly event hours, role hours, coordinator workload and volunteer totals.

To allow Managers to trigger a non-destructive intraday load:

```bash
export BUILD_CNF=/absolute/path/to/private/extraction-client.cnf
export GUI_ALLOW_WAREHOUSE_LOAD=1
python -m gui.app --port 5050
```

Click **Load ODS changes + refresh reports** after changing operational records. The server runs `warehouse.sh load`, then `warehouse.sh report`, as a background job. It never offers a build/rebuild/drop action. The screen shows the reporting timestamp and load watermark. Loads use the approval watermark with its existing overlap plus a comparison sweep for changed attendance, status and event/date mapping. Repeated loads upsert the same assignment key. The `rows_loaded` figure in the log counts the rows processed in that run, not the size of the warehouse: the first load after a large import processes every new assignment, while later runs re-read the recently approved rows that fall inside the five-minute overlap window, so the figure stays high until a newer approval moves the watermark. Repeating a load leaves the warehouse unchanged, and `scripts/verify_live.sh` checks that (FR-25). No scheduler is needed for a manual intraday demonstration; repeat the command through your scheduler if automatic refresh is required.

`GUI_REPORTING_DB` and `GUI_WAREHOUSE_DB` can select other files for read-only viewing. Web-triggered loading requires the default repository paths, which the existing shell pipeline uses. Coordinate external load jobs with the web app; the in-process lock cannot serialize an unrelated CLI process.

## Verification

```bash
python -m pip install -r gui/requirements-dev.txt
python -m pytest gui/tests tests/audit -q
node --check gui/static/app.js   # optional local syntax check; Node is not needed to run the app
bash -n gui/install.sh
```

The automated tests cover authentication/CSRF, malformed payloads, role denials, protected fields, metadata reference changes, bounded/disjoint pages, SQL parameter binding, keyset audit pagination, and actual DuckDB incremental/reporting SQL using a synthetic ODS fixture. These do not replace MySQL integration tests.

After installation, run the read-only live smoke check (password is prompted):

```bash
python -m gui.check_live --username YOUR_STAFF_LOGIN
```

Run the live acceptance checklist in [Testing and traceability](../docs/gui/Testing_and_Traceability.md) before presenting. The extension has been installed and exercised against a live MySQL 26.7.0 server built from this release. The installer completed, and `gui.check_live` passed all 22 read checks as a manager. Write paths were tried end to end with real accounts: a manager's event save succeeded; a business-rule violation (a coordinator who is not an Event Coordinator, and an event-date change after shifts exist) was refused and recorded in `AuditRejectedAttempt` under the person's own login; a staff login was refused by MySQL itself (`EXECUTE command denied` on `GuiSaveRecord`); and a coordinator approved a completed assignment for an owned event with the **Approve hours** button. The offline suite reports 50 passed. These GUI checks were run by hand. The repeatable `scripts/verify_live.sh` run covers the warehouse load behavior (FR-25).

## Security and scope inherited from main

All GUI maintenance writes call `GuiSaveRecord`; assignment and approval use the existing procedures. Values are bound parameters, identifiers are checked against metadata, and approval fields/primary-key edits are blocked. The browser never supplies an acting staff ID. Both the MySQL session login and its mapped staff identity are available in audit details.

The current core authenticates each human through their own MySQL session. It does **not** implement a shared application system account plus an independently authenticated on-behalf-of principal. Existing operational roles also retain their original direct maintenance-table grants. The GUI does not widen those roles' business entitlements or claim that the final handout's separate-system-identity/EXECUTE-only principle has been completed. Changing that architecture requires coordinated core authentication, procedure, audit and grant changes; passing an arbitrary staff ID or session variable would not safely solve it. Other project-wide release, scale and concurrency evidence remains the responsibility of the existing core verification process.
