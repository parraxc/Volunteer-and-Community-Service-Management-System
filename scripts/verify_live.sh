#!/usr/bin/env bash
# Live verification suite: audit history, workflow errors, error preservation, permissions.
# Runs against a clean rebuild and writes an evidence log tied to the commit.
#
#   ./scripts/verify_live.sh                 rebuild volunteer_db, then run every check
#   ./scripts/verify_live.sh --no-build      run against the current database (must be freshly built)
#   ./scripts/verify_live.sh --with-schema   also run the schema-change tests (ends with another rebuild)
#
# WARNING: without --no-build this runs ./build.sh --rebuild, which drops volunteer_db.
#
# Login files (all outside the repository, chmod 600):
#   ~/.volunteer_build.cnf         build/admin account
#   ~/.volunteer_test_mgr.cnf      mgr_test
#   ~/.volunteer_test_coord1.cnf   coord_test1
#   ~/.volunteer_test_staff.cnf    staff_test
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

BUILD=1
SCHEMA=0
for a in "$@"; do
  case "$a" in
    --no-build)    BUILD=0 ;;
    --with-schema) SCHEMA=1 ;;
    *) echo "usage: $0 [--no-build] [--with-schema]" >&2; exit 2 ;;
  esac
done

BUILD_CNF="${BUILD_CNF:-$HOME/.volunteer_build.cnf}"
CNF_MGR="${TEST_CNF_MGR:-$HOME/.volunteer_test_mgr.cnf}"
CNF_COORD="${TEST_CNF_COORD1:-$HOME/.volunteer_test_coord1.cnf}"
CNF_STAFF="${TEST_CNF_STAFF:-$HOME/.volunteer_test_staff.cnf}"
export BUILD_CNF

for f in "$BUILD_CNF" "$CNF_MGR" "$CNF_COORD" "$CNF_STAFF"; do
  [ -f "$f" ] || { echo "missing login file: $f" >&2; exit 2; }
done
command -v mysql >/dev/null 2>&1 || { echo "mysql client not found" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "python3 not found" >&2; exit 2; }

# Re-run ourselves once so everything is written to the evidence log
# and the real exit status is kept.
if [ -z "${VERIFY_LOGGING:-}" ]; then
  mkdir -p logs
  export VERIFY_LOGGING=1
  export VERIFY_LOG="logs/verify_$(date +%Y%m%d_%H%M%S).log"
  "$0" "$@" 2>&1 | tee "$VERIFY_LOG"
  exit "${PIPESTATUS[0]}"
fi

PASS=0
FAIL=0
ok()  { printf 'PASS  %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf 'FAIL  %s   (%s)\n' "$1" "${2:-}"; FAIL=$((FAIL + 1)); }
eq()  { if [ "${2:-}" = "$3" ]; then ok "$1"; else bad "$1" "expected [$3], got [${2:-}]"; fi; }
has() { case "${2:-}" in *"$3"*) ok "$1" ;; *) bad "$1" "expected to contain [$3], got [${2:-}]" ;; esac; }

root_q()   { mysql --defaults-extra-file="$BUILD_CNF" -N -B volunteer_db -e "$1" 2>&1; }
as_q()     { mysql --defaults-extra-file="$1" -N -B volunteer_db -e "${2:-}" 2>&1; }
sqlstate() { printf '%s\n' "$1" | sed -n 's/^ERROR [0-9]* (\([0-9A-Za-z]*\)).*/\1/p' | head -1; }
mgr_st()   { sqlstate "$(as_q "$CNF_MGR" "$1")"; }
works()    { local o; o="$(as_q "${2:-}" "$3")"; case "$o" in *ERROR*) bad "$1" "$o" ;; *) ok "$1" ;; esac; }
denied()   { eq "$1" "$(sqlstate "$(as_q "${2:-}" "$3")")" "42000"; }

summary() {
  echo
# NFR-04: warehouse diagram matches its schema file
if wer_out="$(python3 docs/er/generate_warehouse_er.py --check 2>&1)"; then
  ok "warehouse ER diagram matches the schema file"
else
  bad "warehouse ER diagram matches the schema file" "$wer_out"
fi
# NFR-06: traceability matrix against this run's own log
echo "== traceability =="
sleep 1
if tr_out="$(python3 scripts/trace_check.py --log "$VERIFY_LOG" --cnf "$BUILD_CNF" --in-progress --self "traceability matrix is complete and consistent" 2>&1)"; then
  ok "traceability matrix is complete and consistent"
else
  bad "traceability matrix is complete and consistent" "$(printf '%s\n' "$tr_out" | grep -E 'FAIL|PROBLEM|^ +- ' | head -6 | tr '\n' ' ')"
fi

  echo "RESULT: $PASS passed, $FAIL failed"
  echo "log:    ${VERIFY_LOG:-}"
  [ "$FAIL" -eq 0 ]
}

# Make sure a leftover test trigger can never survive this script.
trap 'mysql --defaults-extra-file="$BUILD_CNF" volunteer_db -e "DROP TRIGGER IF EXISTS zz_test_fail" >/dev/null 2>&1' EXIT

echo "verify_live started $(date '+%Y-%m-%d %H:%M:%S %z')"
echo "commit:   $(git rev-parse HEAD)"
if [ -n "$(git status --porcelain)" ]; then
  echo "worktree: DIRTY (this evidence is not tied to a clean commit)"
else
  echo "worktree: clean"
fi
echo "mode:     build=$BUILD schema-tests=$SCHEMA"

# ---------------------------------------------------------------- build
if [ "$BUILD" -eq 1 ]; then
  echo
  echo "== build"
  # stale acceptance accounts from an interrupted run would fail the build's consistency check
  if [ -n "${BUILD_CNF:-}" ] && [ -f "$BUILD_CNF" ]; then
    mysql --defaults-extra-file="$BUILD_CNF" -N -e "SELECT CONCAT('DROP USER IF EXISTS ''',user,'''@''',host,''';') FROM mysql.user WHERE user LIKE 'vt\\_%'" 2>/dev/null | mysql --defaults-extra-file="$BUILD_CNF" 2>/dev/null || true
  fi
  if ./build.sh --rebuild > /tmp/verify_build.out 2>&1; then
    tail -3 /tmp/verify_build.out
    ok "clean rebuild"
  else
    cat /tmp/verify_build.out
    bad "clean rebuild" "build.sh failed"
    summary
    exit 1
  fi
fi
echo "server:   $(root_q 'SELECT VERSION()')"

echo
echo "== logins"
has "login mgr_test"    "$(as_q "$CNF_MGR"   'SELECT USER()')" "mgr_test"
has "login coord_test1" "$(as_q "$CNF_COORD" 'SELECT USER()')" "coord_test1"
has "login staff_test"  "$(as_q "$CNF_STAFF" 'SELECT USER()')" "staff_test"

# ------------------------------------------------------------ structure
echo
echo "== structure: history exists for every table"
tables="$(root_q "SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA='volunteer_db' AND TABLE_TYPE='BASE TABLE' AND TABLE_NAME NOT LIKE '%History' AND TABLE_NAME NOT IN ('AuditRejectedAttempt','SchemaVersion') ORDER BY TABLE_NAME")"
n="$(printf '%s\n' "$tables" | grep -c .)"
eq "a history table for every audited base table" \
   "$(root_q "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA='volunteer_db' AND TABLE_TYPE='BASE TABLE' AND TABLE_NAME LIKE '%History'")" "$n"
eq "5 audit triggers per table" \
   "$(root_q "SELECT COUNT(*) FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA='volunteer_db' AND TRIGGER_NAME LIKE 'ah\\_%'")" "$((n * 5))"
for t in $tables; do
  base="$(root_q "SELECT COUNT(*) FROM \`$t\`")"
  hist="$(root_q "SELECT COUNT(DISTINCT AuditRecordKey) FROM \`${t}History\`")"
  eq "coverage $t: audited records = rows" "$hist" "$base"
done

# ------------------------------------------------------ T1, T2, T4a
echo
echo "== T1 success path: a change is captured"
h0="$(root_q "SELECT COUNT(*) FROM SkillHistory")"
root_q "UPDATE Skill SET SkillName = CONCAT(SkillName,'*') WHERE SkillCode = 1" > /dev/null
h1="$(root_q "SELECT COUNT(*) FROM SkillHistory")"
eq "T1 one update adds exactly one history row" "$((h1 - h0))" "1"
has "T1 audit trail shows the new value" \
    "$(root_q "SELECT CONCAT(OldValue,' > ',NewValue) FROM v_AuditTrail WHERE EntityName='Skill' AND Operation='UPDATE' AND AttributeName='SkillName' ORDER BY ChangedAt DESC, VersionId DESC LIMIT 1")" "First Aid*"
root_q "UPDATE Skill SET SkillName = 'First Aid' WHERE SkillCode = 1" > /dev/null

echo
echo "== T2 rollback removes the change and its history together"
out="$(root_q "SELECT COUNT(*) INTO @h FROM SkillHistory; START TRANSACTION; UPDATE Skill SET SkillName = CONCAT(SkillName,'!') WHERE SkillCode = 1; SELECT COUNT(*) - @h FROM SkillHistory; ROLLBACK; SELECT COUNT(*) - @h FROM SkillHistory; SELECT SkillName FROM Skill WHERE SkillCode = 1;")"
eq "T2 history row inside transaction / after rollback / name unchanged" "$(printf '%s' "$out" | tr '\n' ' ')" "1 0 First Aid"

echo
echo "== T4a history rows cannot be changed (even by the admin account)"
eq "T4a UPDATE on a history row refused" "$(sqlstate "$(root_q "UPDATE SkillHistory SET SkillName='x' WHERE AuditVersionId = 1")")" "45900"
eq "T4a DELETE on a history row refused" "$(sqlstate "$(root_q "DELETE FROM SkillHistory WHERE AuditVersionId = 1")")" "45900"

# ------------------------------------------------- procedure errors
echo
echo "== procedure errors (what the caller receives)"
J0="$(root_q "SELECT COUNT(*) FROM AuditRejectedAttempt")"
eq "E1 unknown volunteer -> not_found 45300"   "$(mgr_st "CALL SaveAssignment(99999,1,'Scheduled',NULL,NULL)")" "45300"
eq "E2 unknown shift -> not_found 45300"       "$(mgr_st "CALL SaveAssignment(1,99999,'Scheduled',NULL,NULL)")" "45300"
eq "E3 unknown status -> invalid 45100"        "$(mgr_st "CALL SaveAssignment(1,1,'Nonsense',NULL,NULL)")" "45100"
out="$(as_q "$CNF_MGR" "SELECT StartDateTime, EndDateTime INTO @s, @e FROM Shift WHERE ShiftID = 9; CALL SaveAssignment(1,9,'Completed',@s,@e);")"
has "setup: manager completes assignment 1/9" "$out" "Completed"
eq "E4 backward transition -> conflict 45200"  "$(mgr_st "CALL SaveAssignment(1,9,'Scheduled',NULL,NULL)")" "45200"
eq "E5 approving a Scheduled assignment -> conflict 45200" "$(mgr_st "CALL ApproveHours(2,3)")" "45200"
out="$(as_q "$CNF_MGR" "SELECT StartDateTime, EndDateTime INTO @s, @e FROM Shift WHERE ShiftID = 9; CALL SaveAssignment(2,9,'Completed',@s,@e);")"
has "setup: manager completes assignment 2/9" "$out" "Completed"
eq "E6 coordinator of another event -> forbidden 45400" "$(sqlstate "$(as_q "$CNF_COORD" "CALL ApproveHours(2,9)")")" "45400"

echo
echo "== rejection journal"
J1="$(root_q "SELECT COUNT(*) FROM AuditRejectedAttempt")"
eq "every refused procedure call was journaled (E1-E6)" "$((J1 - J0))" "6"
eq "journal names the acting person for a forbidden call" \
   "$(root_q "SELECT HumanActor FROM AuditRejectedAttempt WHERE ReturnedSQLState='45400' ORDER BY AttemptID DESC LIMIT 1")" "coord_test1"
eq "T4b journal UPDATE refused" "$(sqlstate "$(root_q "UPDATE AuditRejectedAttempt SET ErrorMessage='x' WHERE AttemptID = 1")")" "45900"
eq "T4b journal DELETE refused" "$(sqlstate "$(root_q "DELETE FROM AuditRejectedAttempt WHERE AttemptID = 1")")" "45900"

# ----------------------------------------- late failure, catch-all
echo
echo "== late failure and unexpected error"
counts() { root_q "SELECT CONCAT((SELECT COUNT(*) FROM VolunteerShiftHistory),'/',(SELECT COUNT(*) FROM VolunteerHoursHistory))"; }
inject() {
  root_q "DROP TRIGGER IF EXISTS zz_test_fail" > /dev/null
  root_q "CREATE TRIGGER zz_test_fail BEFORE INSERT ON VolunteerHours FOR EACH ROW SIGNAL SQLSTATE '$1' SET MYSQL_ERRNO = $2, MESSAGE_TEXT = '$3'"
}

before="$(counts)"
R0="$(root_q "SELECT COUNT(*) FROM AuditRejectedAttempt")"
inject 45900 1644 "injected test failure" > /dev/null
out="$(as_q "$CNF_MGR" "CALL ApproveHours(1,9)")"
eq "T-late failure after rows changed -> critical 45900" "$(sqlstate "$out")" "45900"
root_q "DROP TRIGGER zz_test_fail" > /dev/null
eq "T-late approval columns rolled back" \
   "$(root_q "SELECT CONCAT(IFNULL(ApprovedBy,'null'),'/',IFNULL(ApprovedAt,'null')) FROM VolunteerShift WHERE VolunteerID=1 AND ShiftID=9")" "null/null"
eq "T-late no partial history rows (shift/hours)" "$(counts)" "$before"
eq "T-late the rejection survived the rollback" "$(($(root_q "SELECT COUNT(*) FROM AuditRejectedAttempt") - R0))" "1"

inject HY000 1999 boom > /dev/null
out="$(as_q "$CNF_MGR" "CALL ApproveHours(1,9)")"
eq  "E7 unexpected error -> caller gets critical 45900" "$(sqlstate "$out")" "45900"
has "E7 caller message carries the original errno" "$out" "Unexpected error 1999"
root_q "DROP TRIGGER zz_test_fail" > /dev/null
eq "E7 journal keeps the original diagnostics" \
   "$(root_q "SELECT CONCAT(ReturnedSQLState,'/',MysqlErrno,'/',ErrorMessage) FROM AuditRejectedAttempt ORDER BY AttemptID DESC LIMIT 1")" "HY000/1999/boom"

out="$(as_q "$CNF_MGR" "CALL ApproveHours(1,9)")"
has "control: approval succeeds once the fault is removed" "$out" "2.00"
if [ "$(counts)" != "$before" ]; then ok "control: approval wrote its history rows"; else bad "control: approval wrote its history rows" "counts unchanged: $(counts)"; fi

# ------------------------------------------------------- permissions
echo
echo "== permissions"
works  "P1 manager reads v_AuditTrail"                "$CNF_MGR"   "SELECT COUNT(*) FROM v_AuditTrail"
works  "P2 manager reads the rejection journal"       "$CNF_MGR"   "SELECT COUNT(*) FROM AuditRejectedAttempt"
denied "P3 manager cannot read history tables directly" "$CNF_MGR" "SELECT COUNT(*) FROM SkillHistory"
denied "P4 manager cannot call the journal helper"    "$CNF_MGR"   "CALL RecordRejectedAttempt(UUID(),'a','b','c','45000',1,'m',JSON_OBJECT())"
denied "P5 coordinator cannot read the audit trail"   "$CNF_COORD" "SELECT COUNT(*) FROM v_AuditTrail"
denied "P6 coordinator cannot read the journal"       "$CNF_COORD" "SELECT COUNT(*) FROM AuditRejectedAttempt"
denied "P7 staff cannot read the audit trail"         "$CNF_STAFF" "SELECT COUNT(*) FROM v_AuditTrail"
denied "P8 staff cannot read the journal"             "$CNF_STAFF" "SELECT COUNT(*) FROM AuditRejectedAttempt"

echo
echo "== ER diagram matches the schema"
python3 docs/er/generate_er.py --check > /tmp/er_check.out 2>&1
eq "ER diagram matches the live schema" "$?" "0"

# ----------------------------------------------------- schema changes
echo
echo "== schema version (Principle 8)"
want_ver="$(( $(grep -c '^migration ' manifest.txt) + 1 ))"
eq "SchemaVersion is at the latest version in the manifest" "$(root_q "SELECT MAX(Version) FROM SchemaVersion")" "$want_ver"
eq "every SchemaVersion row has a checksum" "$(root_q "SELECT COUNT(*) FROM SchemaVersion WHERE Checksum IS NULL")" "0"
eq "every routine carries a schema_version stamp (unstamped listed)" "$(root_q "SELECT COALESCE(GROUP_CONCAT(ROUTINE_NAME),'') FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA='volunteer_db' AND ROUTINE_COMMENT NOT LIKE 'schema_version=%'")" ""
eq "migration 2 index ix_vs_checkin_out exists" "$(root_q "SELECT COUNT(*) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='volunteer_db' AND TABLE_NAME='VolunteerShift' AND INDEX_NAME='ix_vs_checkin_out'")" "2"

echo
echo "== acceptance tests (volunteer_DB/06_tests/run_tests.py)"
rt_out="$(python3 volunteer_DB/06_tests/run_tests.py --admin-cnf "$BUILD_CNF" --allow-test-writes --results "logs/acceptance_$(date +%Y%m%d_%H%M%S).json" 2>&1)"
rt_status=$?
while IFS= read -r rt_line; do
  case "$rt_line" in
    "PASS "*) ok "${rt_line#PASS }" ;;
    "FAIL "*) bad "${rt_line#FAIL }" "see the acceptance run above" ;;
  esac
done <<< "$rt_out"
[ "$rt_status" -eq 0 ] || bad "acceptance suite exit status" "run_tests.py exited $rt_status"

# FR-25: warehouse load reconciles with the operational database
echo "== warehouse =="
if ! command -v duckdb >/dev/null 2>&1; then
  bad "duckdb is installed"
else
  if BUILD_CNF="$BUILD_CNF" ./warehouse/warehouse.sh build --rebuild >/dev/null 2>&1; then
    ok "warehouse builds from the operational database"
  else
    bad "warehouse builds from the operational database"
  fi
  wh_sql="$(mktemp)"
  cat > "$wh_sql" <<'WHSQL'
.mode csv
.headers off
SELECT 'dim_volunteer', (SELECT COUNT(*) FROM dim_volunteer), (SELECT COUNT(*) FROM ods.Volunteer);
SELECT 'dim_event', (SELECT COUNT(*) FROM dim_event), (SELECT COUNT(*) FROM ods.Event);
SELECT 'dim_shift', (SELECT COUNT(*) FROM dim_shift), (SELECT COUNT(*) FROM ods.Shift);
SELECT 'fact_assignment', (SELECT COUNT(*) FROM fact_assignment), (SELECT COUNT(*) FROM ods.VolunteerShift);
SELECT 'fact_assignment_approved', (SELECT COUNT(*) FROM fact_assignment WHERE approved_at IS NOT NULL), (SELECT COUNT(*) FROM ods.VolunteerShift WHERE ApprovedAt IS NOT NULL);
WHSQL
  wh_out="$(BUILD_CNF="$BUILD_CNF" ./warehouse/warehouse.sh sql "$wh_sql" 2>&1 | tr -d '"\r' || true)"
  rm -f "$wh_sql"
  for t in dim_volunteer dim_event dim_shift fact_assignment fact_assignment_approved; do
    line="$(printf '%s\n' "$wh_out" | grep -E "^$t," | head -1 || true)"
    wh_n="$(printf '%s' "$line" | cut -d, -f2)"
    wh_o="$(printf '%s' "$line" | cut -d, -f3)"
    if [ -n "$line" ] && [ "$wh_n" = "$wh_o" ]; then
      ok "warehouse $t matches the operational database"
    else
      bad "warehouse $t matches the operational database ($line)"
    fi
  done
  if BUILD_CNF="$BUILD_CNF" ./warehouse/warehouse.sh report >/dev/null 2>&1; then
    ok "reporting database builds from the warehouse"
  else
    bad "reporting database builds from the warehouse"
  fi
  if BUILD_CNF="$BUILD_CNF" ./warehouse/warehouse.sh pull >/dev/null 2>&1; then
    ok "Power BI pull queries run"
  else
    bad "Power BI pull queries run"
  fi

  # FR-25: the incremental load is idempotent and carries a new approval across
  wh_fp() {
    local f out
    f="$(mktemp)"
    cat > "$f" <<'FPSQL'
.mode csv
.headers off
SELECT COUNT(*), COALESCE(SUM(approved_hours),0), SUM(hash(volunteer_id, shift_id, status, holds_seat, check_in, check_out, approved_hours, approved_at, event_id, date_key)::HUGEINT) FROM fact_assignment;
FPSQL
    out="$(BUILD_CNF="$BUILD_CNF" ./warehouse/warehouse.sh sql "$f" 2>&1 | tr -d '"\r' || true)"
    rm -f "$f"
    printf '%s\n' "$out" | grep -E '^[0-9]+,[0-9.]+,[0-9]+$' | head -1
  }
  fp1="$(wh_fp)"
  if BUILD_CNF="$BUILD_CNF" ./warehouse/warehouse.sh load >/dev/null 2>&1; then
    ok "FR-25 incremental load runs"
  else
    bad "FR-25 incremental load runs"
  fi
  fp2="$(wh_fp)"
  if [ -n "$fp1" ] && [ "$fp1" = "$fp2" ]; then
    ok "FR-25 repeat incremental load leaves the warehouse unchanged"
  else
    bad "FR-25 repeat incremental load leaves the warehouse unchanged" "before=$fp1 after=$fp2"
  fi
  cand="$(root_q "SELECT CONCAT(VolunteerID,' ',ShiftID) FROM VolunteerShift WHERE StatusName='Completed' AND CheckOutTime IS NOT NULL AND ApprovedAt IS NULL ORDER BY VolunteerID, ShiftID LIMIT 1")"
  if [ -z "$cand" ]; then
    bad "FR-25 approval is recorded for the test assignment" "no pending completed assignment found"
    bad "FR-25 incremental load carries an approval into the warehouse" "no pending completed assignment found"
  else
    cv="${cand% *}"; cs="${cand#* }"
    as_q "$CNF_MGR" "CALL ApproveHours($cv,$cs)" >/dev/null
    want="$(root_q "SELECT HoursWorked FROM VolunteerHours WHERE VolunteerID=$cv AND ShiftID=$cs")"
    if [ -n "$want" ]; then
      ok "FR-25 approval is recorded for the test assignment"
    else
      bad "FR-25 approval is recorded for the test assignment" "no VolunteerHours row for $cv,$cs"
    fi
    BUILD_CNF="$BUILD_CNF" ./warehouse/warehouse.sh load >/dev/null 2>&1 || true
    wh_row="$(mktemp)"
    cat > "$wh_row" <<WHROW
.mode csv
.headers off
SELECT 'row', approved_hours FROM fact_assignment WHERE volunteer_id=$cv AND shift_id=$cs;
WHROW
    got="$(BUILD_CNF="$BUILD_CNF" ./warehouse/warehouse.sh sql "$wh_row" 2>&1 | tr -d '"\r' | grep -E '^row,' | head -1 | cut -d, -f2 || true)"
    rm -f "$wh_row"
    eq "FR-25 incremental load carries an approval into the warehouse" "$got" "$want"
  fi
fi

# NFR-07: credentials stay out of the repository
echo "== credentials =="
cred_files="$(git ls-files | grep -E '\.(cnf|pem|env)$|^\.env' || true)"
if [ -z "$cred_files" ]; then
  ok "no credential files tracked"
else
  bad "no credential files tracked: $cred_files"
fi
cred_lines="$(git grep -n -I -E "(password|passwd) *= *(['\"][A-Za-z0-9]{6,}|[A-Za-z0-9]{6,}([[:space:]]|\$))|IDENTIFIED BY '[^'{$]{6,}'" -- . ':!*.md' ':!*.example' | grep -v 'secrets\.' || true)"
if [ -z "$cred_lines" ]; then
  ok "no literal passwords tracked"
else
  bad "no literal passwords tracked: $cred_lines"
fi

if [ "$SCHEMA" -eq 1 ]; then
  echo
  echo "== schema changes (ends with a rebuild)"
  rm -f /tmp/verify_add.sql /tmp/verify_widen.sql /tmp/verify_narrow.sql
  H0="$(shasum -a 256 audit/history.generated.sql | cut -d' ' -f1)"
  RB="$(root_q "SELECT COUNT(*) FROM RoleHistory WHERE AuditOperation='BASELINE'")"
  SV="$(root_q "SELECT COUNT(*) FROM SkillHistory")"

  root_q "ALTER TABLE Skill ADD COLUMN TestNote VARCHAR(20) NULL" > /dev/null
  python3 audit/generate_history.py --output /tmp/verify_add.sql > /dev/null 2>&1
  eq  "S1 generator accepts a new base column (exit code)" "$?" "0"
  has "S1 generator plans ADD COLUMN on the history table" "$(grep 'ALTER TABLE `SkillHistory`' /tmp/verify_add.sql 2>/dev/null)" 'ADD COLUMN `TestNote`'
  mysql --defaults-extra-file="$BUILD_CNF" volunteer_db < /tmp/verify_add.sql
  root_q "UPDATE Skill SET TestNote = 'hello' WHERE SkillCode = 1" > /dev/null
  has "S1 the new column is captured in the audit trail" \
      "$(root_q "SELECT CONCAT(OldValue,' > ',NewValue) FROM v_AuditTrail WHERE EntityName='Skill' AND AttributeName='TestNote' ORDER BY ChangedAt DESC LIMIT 1")" "hello"
  eq "S2 regeneration does not duplicate baseline rows" "$(root_q "SELECT COUNT(*) FROM RoleHistory WHERE AuditOperation='BASELINE'")" "$RB"
  eq "S2 old versions are retained (only the new update added)" "$(($(root_q "SELECT COUNT(*) FROM SkillHistory") - SV))" "1"

  root_q "ALTER TABLE Skill MODIFY COLUMN TestNote VARCHAR(40) NULL" > /dev/null
  python3 audit/generate_history.py --output /tmp/verify_widen.sql > /dev/null 2>&1
  eq "S3 widening is accepted (exit code)" "$?" "0"
  mysql --defaults-extra-file="$BUILD_CNF" volunteer_db < /tmp/verify_widen.sql
  eq "S3 history column widened to match" \
     "$(root_q "SELECT COLUMN_TYPE FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='volunteer_db' AND TABLE_NAME='SkillHistory' AND COLUMN_NAME='TestNote'")" "varchar(40)"

  root_q "ALTER TABLE Skill MODIFY COLUMN TestNote VARCHAR(10) NULL" > /dev/null
  python3 audit/generate_history.py --output /tmp/verify_narrow.sql > /dev/null 2>&1
  eq "S4 narrowing is refused (non-zero exit code)" "$?" "1"
  if [ ! -e /tmp/verify_narrow.sql ]; then ok "S4 no SQL was generated for the narrowing"; else bad "S4 no SQL was generated for the narrowing" "file exists"; fi

  ./build.sh --rebuild > /tmp/verify_rebuild.out 2>&1
  eq "S5 rebuild succeeds" "$?" "0"
  eq "S5 rebuild regenerates the identical audit file" "$(shasum -a 256 audit/history.generated.sql | cut -d' ' -f1)" "$H0"
  echo "note: the warehouse is now out of date; run ./warehouse/warehouse.sh build --rebuild"
fi

summary
exit $((FAIL > 0))