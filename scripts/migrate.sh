#!/usr/bin/env bash
# Apply the pending schema migrations (manifest kind "migration") to the EXISTING volunteer_db.
# It never drops anything and never touches data except what a migration itself changes.
#
#   ./scripts/migrate.sh             apply every pending migration, in order
#   ./scripts/migrate.sh --to N      apply pending migrations up to version N
#   ./scripts/migrate.sh --status    show the current version and what is pending, change nothing
#
# Safety rules it enforces: every migration file must match its hash in manifest.txt; a migration
# that was already applied must not have been edited since (its stored Checksum must still match);
# versions must follow each other without gaps.
# Login file (outside the repository, chmod 600): ~/.volunteer_build.cnf, or set BUILD_CNF.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

BUILD_CNF="${BUILD_CNF:-$HOME/.volunteer_build.cnf}"
TO=""; STATUS=0
usage() { echo "usage: $0 [--to N] [--status]"; }
while [ $# -gt 0 ]; do
  case "$1" in
    --to)      [ $# -ge 2 ] || { usage >&2; exit 2; }; TO="$2"; shift ;;
    --status)  STATUS=1 ;;
    -h|--help) usage; exit 0 ;;
    *)         usage >&2; exit 2 ;;
  esac
  shift
done
[ -f "$BUILD_CNF" ] || { echo "missing login file: $BUILD_CNF" >&2; exit 2; }
[ -f manifest.txt ] || { echo "manifest.txt not found" >&2; exit 2; }

mysql_root() { mysql --defaults-extra-file="$BUILD_CNF" --default-character-set=utf8mb4 \
                     --init-command="SET SESSION time_zone='+00:00'" "$@"; }
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

mkdir -p logs
LOG="logs/migrate_$(date +%Y%m%d_%H%M%S).log"
log()  { printf '%s  %s\n' "$(date '+%H:%M:%S')" "$*" | tee -a "$LOG"; }
fail() { log "MIGRATION FAILED: $*"; log "log file: $LOG"; exit 1; }

if git rev-parse --git-dir >/dev/null 2>&1; then
  COMMIT="$(git rev-parse HEAD)"
  if [ -n "$(git status --porcelain)" ]; then TREE="DIRTY"; else TREE="clean"; fi
else
  COMMIT=""; TREE="not a git checkout"
fi
GIT_SQL="NULL"; if [ "${#COMMIT}" -eq 40 ]; then GIT_SQL="'$COMMIT'"; fi

if ! CUR="$(mysql_root -N -B volunteer_db -e "SELECT COALESCE(MAX(Version),0) FROM SchemaVersion" 2>&1)"; then
  fail "cannot read SchemaVersion: $CUR  (build version 1 first: ./build.sh --rebuild --schema-version 1)"
fi
log "migrate started; commit ${COMMIT:-none}; worktree $TREE; database is at schema version $CUR"

MV=(); MP=(); MH=()
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in ''|\#*) continue ;; esac
  read -r kind path hash <<<"$line"
  [ "$kind" = "migration" ] || continue
  base="$(basename "$path")"; num="${base%%_*}"
  case "$num" in ''|*[!0-9]*) fail "migration file name must start with its version number: $path" ;; esac
  MV+=("$((10#$num))"); MP+=("$path"); MH+=("$hash")
done < manifest.txt

LATEST=1
for i in "${!MV[@]}"; do
  v="${MV[$i]}"; p="${MP[$i]}"
  [ -f "$p" ] || fail "migration file missing: $p"
  got="$(sha "$p")"
  [ "$got" = "${MH[$i]}" ] || fail "$p does not match manifest.txt (run scripts/update_manifest.sh if the edit was intended, but never edit an applied migration)"
  if [ "$v" -le "$CUR" ]; then
    stored="$(mysql_root -N -B volunteer_db -e "SELECT COALESCE(Checksum,'') FROM SchemaVersion WHERE Version=$v")"
    if [ -n "$stored" ] && [ "$stored" != "$got" ]; then
      fail "migration $v ($p) was edited after it was applied (stored checksum differs); add a new migration instead"
    fi
  fi
  [ "$v" -gt "$LATEST" ] && LATEST="$v"
done

if [ "$STATUS" -eq 1 ]; then
  for i in "${!MV[@]}"; do
    if [ "${MV[$i]}" -le "$CUR" ]; then s="applied"; else s="pending"; fi
    log "  version ${MV[$i]}  $s  ${MP[$i]}"
  done
  log "current $CUR, latest $LATEST"
  exit 0
fi

applied=0; expect=$((CUR + 1))
for i in "${!MV[@]}"; do
  v="${MV[$i]}"; p="${MP[$i]}"
  [ "$v" -gt "$CUR" ] || continue
  if [ -n "$TO" ] && [ "$v" -gt "$TO" ]; then continue; fi
  [ "$v" -eq "$expect" ] || fail "versions must be consecutive: database is at $CUR, next migration file is $v"
  log "applying version $v: $p"
  mysql_root --database=volunteer_db < "$p" >>"$LOG" 2>&1 || { tail -n 5 "$LOG"; fail "version $v ($p) failed; the database may be partly changed, check $LOG"; }
  mysql_root -N -B volunteer_db -e "UPDATE SchemaVersion SET GitCommit=$GIT_SQL, Checksum='$(sha "$p")' WHERE Version=$v" >>"$LOG" 2>&1 \
    || fail "version $v was applied but could not be stamped"
  got_v="$(mysql_root -N -B volunteer_db -e "SELECT COALESCE(MAX(Version),0) FROM SchemaVersion")"
  [ "$got_v" -eq "$v" ] || fail "after $p SchemaVersion is at $got_v, expected $v (the migration must insert its own row)"
  expect=$((v + 1)); applied=$((applied + 1))
done

if [ "$applied" -eq 0 ]; then
  log "nothing to apply: the database is at schema version $CUR (latest known: $LATEST)"
else
  log "migrated $applied step(s): now at schema version $(mysql_root -N -B volunteer_db -e 'SELECT MAX(Version) FROM SchemaVersion')"
fi
log "log file: $LOG"
