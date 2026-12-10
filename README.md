# Volunteer and Community Service Management System

CS 437 database project by Christian Parra and Prabhas Penumatsa. See Functional Requirements.md and Technical Design Document.md for scope and design.

A MySQL database for managing nonprofit volunteers, skills, background checks,
events, shifts, attendance, and approved hours. Business rules (workflow, roles,
validation) live in the database as data, triggers, and stored procedures.

Built and tested on MySQL 26.7.0 (macOS).

## Prerequisites

- A running MySQL server and an account that can create databases, users, and roles (for example `root`)
- The `mysql` command-line client on your PATH (macOS: `export PATH="$PATH:/usr/local/mysql/bin"`)
- bash and git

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

1. Verifies the SHA-256 of every file listed in `manifest.txt`. If any file differs
   from the manifest, the build stops before touching the database.
2. **Refuses to overwrite** an existing `volunteer_db`. To drop and rebuild it:
   `./build.sh --rebuild`.
3. Runs the manifest steps in order and stops at the first error: accounts, tables,
   reference data, views, routines, triggers, seed data, definer grants.
4. Generates the role grants from the `RoleEntitlement` table and applies them.
5. Runs `scripts/check_consistency.sql`. The build fails if the grants and the data disagree.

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
| `mgr_test` | Manager | Everything a coordinator can, on every event; manage staff and events |
| `coord_test1`, `coord_test2` | Event Coordinator | Save assignments; approve hours for their own events |
| `staff_test` | Staff Member | Read-only |

Identity comes from the connected login, not from a parameter: the database maps
`USER()` to `StaffMember.DbUsername`.

## Repository layout

| Path | Contents |
|---|---|
| `build.sh` | The one entry point |
| `manifest.txt` | Ordered list of build steps with SHA-256 hashes |
| `volunteer_DB/00_setup` .. `04_seed` | Accounts, tables and reference data, routines, triggers, seed data |
| `volunteer_DB/05_reports` | Reporting queries (run by hand) |
| `volunteer_DB/06_tests` | Test scripts |
| `volunteer_DB/07_security` | Definer grants and the generated role grants |
| `scripts/` | Generators and helpers called by the build |
| `logs/` | Build logs (not committed) |

## Changing a file

Every file in `manifest.txt` is hash-checked. After editing one on purpose, record
the new hash and rebuild:

```bash
./scripts/update_manifest.sh
./build.sh --rebuild
```

`volunteer_DB/07_security/02_roles.generated.sql` is produced by the build. Do not edit it by hand.

## Troubleshooting

| Message | Meaning |
|---|---|
| `database volunteer_db already exists` | Nothing was changed. Use `./build.sh --rebuild` |
| `MISMATCH <file>` | The file differs from the manifest. If the change was intended, run `./scripts/update_manifest.sh` |
| `Access denied ... using password: NO` | The login file was not found. Check `~/.volunteer_build.cnf` or `BUILD_CNF` |
| `mysql client not found` | Add the MySQL `bin` folder to PATH |
| `check ... returned rows` | The grants and the data disagree. The rows printed say which |
## Principle 2 audit work

The local audit extension is documented in [audit/README.md](audit/README.md). It supplies generated per-table history and durable rejected-procedure logging. It has offline checks, but live MySQL verification and GUI integration are still pending.
