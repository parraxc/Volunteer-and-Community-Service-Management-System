#!/usr/bin/env bash
# Build version 1, load data, apply the migration, show the data survived,
# then show that a fresh build of the latest version equals the migrated database.
#
#   ./scripts/test_migration.sh
#
# WARNING: rebuilds volunteer_db twice. Everything in it is lost (the data generator is run in between).
# Login files: ~/.volunteer_build.cnf (admin) and ~/.volunteer_test_mgr.cnf (used by the data generator).
set -uo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

if [ -z "${MIG_LOGGING:-}" ]; then
  mkdir -p logs
  export MIG_LOGGING=1
  export MIG_LOG="logs/schema_migration_$(date +%Y%m%d_%H%M%S).log"
  "$0" "$@" 2>&1 | tee "$MIG_LOG"
  exit "${PIPESTATUS[0]}"
fi

BUILD_CNF="${BUILD_CNF:-$HOME/.volunteer_build.cnf}"
export BUILD_CNF
[ -f "$BUILD_CNF" ] || { echo "missing login file: $BUILD_CNF" >&2; exit 2; }

PASS=0; FAIL=0
ok()  { printf 'PASS  %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf 'FAIL  %s   (%s)\n' "$1" "$2"; FAIL=$((FAIL + 1)); }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected [$3], got [$2]"; fi; }
q()   { mysql --defaults-extra-file="$BUILD_CNF" -N -B volunteer_db -e "$1" 2>&1; }

signature() {   # a hash of the structure: columns, indexes, foreign keys, routines (with stamps), triggers, views
  q "SELECT CONCAT_WS('|','col',LOWER(TABLE_NAME),COLUMN_NAME,COLUMN_TYPE,IS_NULLABLE,COALESCE(COLUMN_DEFAULT,'~'),EXTRA,COLUMN_KEY)
       FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='volunteer_db' AND LOWER(TABLE_NAME)<>'schemaversion'
     UNION ALL SELECT CONCAT_WS('|','idx',LOWER(TABLE_NAME),INDEX_NAME,SEQ_IN_INDEX,COLUMN_NAME,NON_UNIQUE)
       FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='volunteer_db'
     UNION ALL SELECT CONCAT_WS('|','fk',CONSTRAINT_NAME,LOWER(TABLE_NAME),COLUMN_NAME,LOWER(REFERENCED_TABLE_NAME),REFERENCED_COLUMN_NAME)
       FROM information_schema.KEY_COLUMN_USAGE WHERE TABLE_SCHEMA='volunteer_db' AND REFERENCED_TABLE_NAME IS NOT NULL
     UNION ALL SELECT CONCAT_WS('|','routine',ROUTINE_TYPE,ROUTINE_NAME,ROUTINE_COMMENT,SECURITY_TYPE,DEFINER)
       FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA='volunteer_db'
     UNION ALL SELECT CONCAT_WS('|','trg',TRIGGER_NAME,LOWER(EVENT_OBJECT_TABLE),ACTION_TIMING,EVENT_MANIPULATION)
       FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA='volunteer_db'
     UNION ALL SELECT CONCAT_WS('|','view',LOWER(TABLE_NAME),VIEW_DEFINITION)
       FROM information_schema.VIEWS WHERE TABLE_SCHEMA='volunteer_db'" \
    | LC_ALL=C sort -u | shasum -a 256 | cut -d' ' -f1
}

snapshot() {    # CHECKSUM TABLE of every data table (not the version register)
  local list
  list="$(q "SELECT GROUP_CONCAT(CONCAT('volunteer_db.\`',TABLE_NAME,'\`') ORDER BY TABLE_NAME) FROM information_schema.TABLES
              WHERE TABLE_SCHEMA='volunteer_db' AND TABLE_TYPE='BASE TABLE' AND TABLE_NAME<>'SchemaVersion'")"
  q "CHECKSUM TABLE $list" | LC_ALL=C sort -u
}

echo "schema migration test started $(date '+%Y-%m-%d %H:%M:%S %z')"
echo "commit:   $(git rev-parse HEAD 2>/dev/null || echo none)"
if [ -n "$(git status --porcelain 2>/dev/null)" ]; then echo "worktree: DIRTY"; else echo "worktree: clean"; fi
LATEST=$(( $(grep -c '^migration ' manifest.txt) + 1 ))
echo "latest schema version in the manifest: $LATEST"

echo
echo "== build version 1 only"
./build.sh --rebuild --schema-version 1 > /tmp/mig_build1.out 2>&1
eq "build to version 1 succeeds" "$?" "0"
eq "database is at version 1" "$(q "SELECT MAX(Version) FROM SchemaVersion")" "1"
eq "version 1 row is stamped (commit and checksum)" "$(q "SELECT COUNT(*) FROM SchemaVersion WHERE Version=1 AND Checksum IS NOT NULL")" "1"
IDX="SELECT COUNT(*) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='volunteer_db' AND TABLE_NAME='VolunteerShift' AND INDEX_NAME='ix_vs_checkin_out'"
eq "the version 2 index does not exist yet" "$(q "$IDX")" "0"

echo
echo "== load data (generator, small)"
python3 scripts/generate_data.py --size small > /tmp/mig_gen.out 2>&1
eq "data generator succeeds" "$?" "0"
ROWS_BEFORE="$(q "SELECT COUNT(*) FROM VolunteerShift")"
echo "VolunteerShift rows before: $ROWS_BEFORE"
snapshot > /tmp/mig_snap_before.txt
eq "snapshot covers every data table" "$([ -s /tmp/mig_snap_before.txt ] && echo yes)" "yes"

echo
echo "== apply the migration to the existing database"
./scripts/migrate.sh > /tmp/mig_run.out 2>&1
eq "migrate.sh succeeds" "$?" "0"
sed 's/^/    /' /tmp/mig_run.out
eq "database is at the latest version" "$(q "SELECT MAX(Version) FROM SchemaVersion")" "$LATEST"
eq "the version 2 index exists (2 columns)" "$(q "$IDX")" "2"
eq "every SchemaVersion row has a checksum" "$(q "SELECT COUNT(*) FROM SchemaVersion WHERE Checksum IS NULL")" "0"

echo
echo "== the data survived the migration"
snapshot > /tmp/mig_snap_after.txt
if diff -q /tmp/mig_snap_before.txt /tmp/mig_snap_after.txt >/dev/null; then ok "CHECKSUM TABLE identical for every data table"; else bad "CHECKSUM TABLE identical for every data table" "$(diff /tmp/mig_snap_before.txt /tmp/mig_snap_after.txt | head -3 | tr '\n' ' ')"; fi
eq "VolunteerShift row count unchanged" "$(q "SELECT COUNT(*) FROM VolunteerShift")" "$ROWS_BEFORE"

echo
echo "== running the migration again changes nothing"
./scripts/migrate.sh > /tmp/mig_run2.out 2>&1
eq "second run succeeds" "$?" "0"
eq "second run reports nothing to apply" "$(grep -c 'nothing to apply' /tmp/mig_run2.out)" "1"

SIG_MIGRATED="$(signature)"
VERS_MIGRATED="$(q "SELECT CONCAT(Version,':',Description) FROM SchemaVersion ORDER BY Version")"

echo
echo "== a fresh build of version $LATEST equals the migrated database"
./build.sh --rebuild > /tmp/mig_build2.out 2>&1
eq "fresh build of the latest version succeeds" "$?" "0"
eq "fresh build is at the latest version" "$(q "SELECT MAX(Version) FROM SchemaVersion")" "$LATEST"
eq "structure signature: migrated == freshly built" "$(signature)" "$SIG_MIGRATED"
eq "version register: migrated == freshly built" "$(q "SELECT CONCAT(Version,':',Description) FROM SchemaVersion ORDER BY Version")" "$VERS_MIGRATED"

echo
echo "RESULT: $PASS passed, $FAIL failed"
echo "log:    ${MIG_LOG:-}"
echo "note:   volunteer_db was rebuilt and holds no generated data now."
[ "$FAIL" -eq 0 ]
