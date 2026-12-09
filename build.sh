#!/usr/bin/env bash
# build.sh - the single entry point that builds volunteer_db from manifest.txt.
#
#   ./build.sh             build; refuses if the database already exists
#   ./build.sh --rebuild   drop the existing database first, then build
#
# Connection: set BUILD_CNF to an option file (outside the repo) holding
#   [client]
#   user=root
#   password=...
# or leave it unset to use your normal ~/.my.cnf.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

DB_NAME="volunteer_db"      # fixed: the SQL files refer to volunteer_db by name
MANIFEST="$ROOT/manifest.txt"
REBUILD=0

usage() {
  echo "usage: ./build.sh [--rebuild]"
  echo "  (no flag)   build volunteer_db; stop if it already exists"
  echo "  --rebuild   drop volunteer_db first, then build"
}

for arg in "$@"; do
  case "$arg" in
    --rebuild)  REBUILD=1 ;;
    -h|--help)  usage; exit 0 ;;
    *)          echo "unknown option: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

command -v mysql >/dev/null 2>&1 || {
  echo "mysql client not found on PATH." >&2
  echo "On macOS try: export PATH=\"\$PATH:/usr/local/mysql/bin\"" >&2
  exit 2
}
[ -f "$MANIFEST" ] || { echo "manifest.txt not found" >&2; exit 2; }

sha() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

# --- facts for the log header (read before the log file exists) ---
if git rev-parse --git-dir >/dev/null 2>&1; then
  COMMIT="$(git rev-parse HEAD)"
  TAG="$(git describe --tags --exact-match 2>/dev/null || echo none)"
  if [ -n "$(git status --porcelain)" ]; then TREE="DIRTY (uncommitted changes)"; else TREE="clean"; fi
else
  COMMIT="not a git checkout"; TAG="none"; TREE="unknown"
fi

mkdir -p "$ROOT/logs"
STAMP="$(date +%Y%m%d_%H%M%S)"
LOG="$ROOT/logs/build_$STAMP.log"
: > "$LOG"

log()  { printf '%s  %s\n' "$(date '+%H:%M:%S')" "$*" | tee -a "$LOG"; }
fail() { log "BUILD FAILED: $*"; log "full log: $LOG"; exit 1; }

CNF_ARGS=()
if [ -n "${BUILD_CNF:-}" ]; then
  CNF_ARGS=("--defaults-extra-file=$BUILD_CNF")
fi
export BUILD_CNF="${BUILD_CNF:-}"
mysql_run() {
  mysql ${CNF_ARGS[@]+"${CNF_ARGS[@]}"} --default-character-set=utf8mb4 "$@"
}

log "build started $(date '+%Y-%m-%d %H:%M:%S %z')"
log "commit:   $COMMIT"
log "tag:      $TAG"
log "worktree: $TREE"
log "manifest: $(sha "$MANIFEST")"
if [ "$REBUILD" -eq 1 ]; then log "mode:     --rebuild"; else log "mode:     fresh build (refuses to overwrite)"; fi

# --- phase 1: read the manifest and verify every hash before touching anything ---
KINDS=(); PATHS=(); HASHES=()
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in ''|\#*) continue ;; esac
  read -r kind path hash <<<"$line"
  KINDS+=("$kind"); PATHS+=("$path"); HASHES+=("$hash")
done < "$MANIFEST"

TOTAL=${#PATHS[@]}
log "verifying $TOTAL manifest entries"
bad=0
for i in "${!PATHS[@]}"; do
  case "${KINDS[$i]}" in sql|gen|check|file) ;; *) log "unknown kind '${KINDS[$i]}' for ${PATHS[$i]}"; bad=1 ;; esac
  if [ "${HASHES[$i]}" = "GENERATED" ]; then continue; fi
  if [ ! -f "$ROOT/${PATHS[$i]}" ]; then
    log "MISSING   ${PATHS[$i]}"; bad=1; continue
  fi
  got="$(sha "$ROOT/${PATHS[$i]}")"
  if [ "$got" != "${HASHES[$i]}" ]; then
    log "MISMATCH  ${PATHS[$i]}"
    log "          manifest: ${HASHES[$i]}"
    log "          file:     $got"
    bad=1
  fi
done
[ "$bad" -eq 0 ] || fail "manifest verification failed; the database was not touched (run scripts/update_manifest.sh if the change was intended)"
log "all hashes match"

# --- phase 2: the database ---
EXISTS="$(mysql_run -N -B -e "SELECT COUNT(*) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$DB_NAME'")" \
  || fail "cannot connect to MySQL (check BUILD_CNF / credentials)"
SERVER="$(mysql_run -N -B -e "SELECT VERSION()")"
log "server:   MySQL $SERVER"

if [ "$EXISTS" != "0" ]; then
  if [ "$REBUILD" -eq 1 ]; then
    log "database $DB_NAME exists: dropping it because --rebuild was given"
    mysql_run -e "DROP DATABASE \`$DB_NAME\`" >>"$LOG" 2>&1 || fail "could not drop $DB_NAME"
  else
    fail "database $DB_NAME already exists. Nothing was changed. Re-run with --rebuild to drop and recreate it."
  fi
fi
mysql_run -e "CREATE DATABASE \`$DB_NAME\` CHARACTER SET utf8mb4" >>"$LOG" 2>&1 \
  || fail "could not create $DB_NAME"
log "created database $DB_NAME"

# --- phase 3: run the steps in manifest order, stop at the first error ---
n=0
for i in "${!PATHS[@]}"; do
  n=$((n + 1))
  kind="${KINDS[$i]}"; path="${PATHS[$i]}"
  case "$kind" in
    file)
      log "[$n/$TOTAL] input  $path (hash verified; not executed)"
      ;;
    sql)
      mysql_run --database="$DB_NAME" --init-command="SET SESSION time_zone='+00:00'" \
        < "$ROOT/$path" >>"$LOG" 2>&1 \
        || { tail -n 5 "$LOG"; fail "[$n/$TOTAL] sql $path"; }
      if [ "${HASHES[$i]}" = "GENERATED" ]; then
        log "[$n/$TOTAL] sql    $path  (generated, sha256 $(sha "$ROOT/$path"))"
      else
        log "[$n/$TOTAL] sql    $path"
      fi
      ;;
    gen)
      bash "$ROOT/$path" >>"$LOG" 2>&1 \
        || { tail -n 5 "$LOG"; fail "[$n/$TOTAL] gen $path"; }
      log "[$n/$TOTAL] gen    $path"
      ;;
    check)
      if ! OUT="$(mysql_run --database="$DB_NAME" < "$ROOT/$path" 2>&1)"; then
        printf '%s\n' "$OUT" >> "$LOG"; printf '%s\n' "$OUT" | tail -n 5
        fail "[$n/$TOTAL] check $path could not run"
      fi
      if [ -n "$OUT" ]; then
        printf '%s\n' "$OUT" | tee -a "$LOG"
        fail "[$n/$TOTAL] check $path returned rows: the grants and the data disagree"
      fi
      log "[$n/$TOTAL] check  $path  (no rows)"
      ;;
  esac
done

log "BUILD OK ($TOTAL steps)"
log "log file: $LOG"
