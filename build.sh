#!/usr/bin/env bash
# build.sh - the single entry point that builds volunteer_db from manifest.txt.
#
#   ./build.sh                     build; refuses if the database already exists
#   ./build.sh --rebuild           drop the existing database first, then build
#   ./build.sh --tag v1.0 --rebuild
#                                  RELEASE BUILD: check out exactly the commit the tag
#                                  points to (into a throwaway clean worktree, your own
#                                  working tree is ignored), build from it, then run that
#                                  checkout's scripts/verify_live.sh against the result.
#                                  Logs are copied into ./logs/ and name the tag and SHA.
#   --no-verify                    with --tag: build only, skip the verification suite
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
TAG_REQ=""
DO_VERIFY=1
SCHEMA_TARGET=""

usage() {
  echo "usage: ./build.sh [--rebuild] [--tag NAME [--no-verify]]"
  echo "  (no flag)    build volunteer_db; stop if it already exists"
  echo "  --rebuild    drop volunteer_db first, then build"
  echo "  --tag NAME   release build: build and verify exactly the commit tag NAME points to"
  echo "  --no-verify  with --tag: skip the verification suite"
  echo "  --schema-version N   build only up to schema version N (skip later migrations)"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --rebuild)   REBUILD=1 ;;
    --tag)       [ $# -ge 2 ] || { echo "--tag needs a tag name" >&2; usage >&2; exit 2; }
                 TAG_REQ="$2"; shift ;;
    --no-verify) DO_VERIFY=0 ;;
    --schema-version) [ $# -ge 2 ] || { echo "--schema-version needs a number" >&2; usage >&2; exit 2; }
                 case "$2" in ''|*[!0-9]*) echo "--schema-version needs a number" >&2; exit 2 ;; esac
                 SCHEMA_TARGET="$2"; shift ;;
    -h|--help)   usage; exit 0 ;;
    *)           echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

command -v mysql >/dev/null 2>&1 || {
  echo "mysql client not found on PATH." >&2
  echo "On macOS try: export PATH=\"\$PATH:/usr/local/mysql/bin\"" >&2
  exit 2
}

# ---------------------------------------------------------------------------
# Release build: the tag is the input. Check out that exact commit somewhere
# clean, build with the tag's own files, verify with the tag's own suite.
# ---------------------------------------------------------------------------
if [ -n "$TAG_REQ" ]; then
  git rev-parse --git-dir >/dev/null 2>&1 || { echo "--tag needs a git checkout" >&2; exit 2; }
  TAG_COMMIT="$(git rev-parse -q --verify "refs/tags/$TAG_REQ^{commit}")" \
    || { echo "tag '$TAG_REQ' does not exist (git tag -a $TAG_REQ -m '...')" >&2; exit 2; }
  TAG_TYPE="$(git cat-file -t "refs/tags/$TAG_REQ")"      # "tag" = annotated, "commit" = lightweight
  HEAD_COMMIT="$(git rev-parse HEAD)"

  mkdir -p "$ROOT/logs"
  RSTAMP="$(date +%Y%m%d_%H%M%S)"
  RLOG="$ROOT/logs/release_${TAG_REQ}_${RSTAMP}.log"
  WT_PARENT="$(mktemp -d "${TMPDIR:-/tmp}/volunteer_release.XXXXXX")"
  WT="$WT_PARENT/src"
  cleanup_release() {
    git -C "$ROOT" worktree remove --force "$WT" >/dev/null 2>&1 || true
    git -C "$ROOT" worktree prune >/dev/null 2>&1 || true
    rm -rf "$WT_PARENT"
  }
  trap cleanup_release EXIT

  release() {
    echo "RELEASE BUILD"
    echo "tag:       $TAG_REQ ($([ "$TAG_TYPE" = tag ] && echo annotated || echo lightweight))"
    echo "commit:    $TAG_COMMIT"
    if [ "$HEAD_COMMIT" = "$TAG_COMMIT" ]; then
      echo "HEAD:      same commit as the tag"
    else
      echo "HEAD:      $HEAD_COMMIT (not the tag; this run ignores your working tree and builds the tag)"
    fi

    git worktree add --detach "$WT" "$TAG_COMMIT" >/dev/null 2>&1 \
      || { echo "could not check out the tag"; return 1; }
    echo "checkout:  clean worktree of the tag (removed afterwards)"
    [ -f "$WT/build.sh" ] || { echo "the tag has no build.sh"; return 1; }

    local bargs=() brc=0 vrc=0
    [ "$REBUILD" -eq 1 ] && bargs+=(--rebuild)
    [ -n "$SCHEMA_TARGET" ] && bargs+=(--schema-version "$SCHEMA_TARGET")

    echo
    echo "== build (the tag's own build.sh and manifest)"
    ( cd "$WT" && bash ./build.sh ${bargs[@]+"${bargs[@]}"} ) || brc=$?

    local vlog=""
    if [ "$brc" -eq 0 ] && [ "$DO_VERIFY" -eq 1 ]; then
      echo
      echo "== verify (the tag's own scripts/verify_live.sh)"
      if [ -f "$WT/scripts/verify_live.sh" ]; then
        ( cd "$WT" && bash scripts/verify_live.sh --no-build ) || vrc=$?
      else
        echo "the tag has no scripts/verify_live.sh"; vrc=3
      fi
    fi

    # keep the logs: the worktree is about to be deleted
    local f
    for f in "$WT"/logs/*.log; do
      [ -f "$f" ] && cp "$f" "$ROOT/logs/" && vlog="$vlog $(basename "$f")"
    done

    echo
    echo "== release evidence"
    echo "tag:        $TAG_REQ"
    echo "commit:     $TAG_COMMIT"
    echo "logs:      $vlog"
    local res clean
    res="$(grep -h '^RESULT:' "$WT"/logs/verify_*.log 2>/dev/null | tail -1 || true)"
    clean="$(grep -h '^worktree:' "$WT"/logs/verify_*.log 2>/dev/null | tail -1 || true)"
    [ -n "$res" ]   && echo "verify:     ${res#RESULT: }"
    [ -n "$clean" ] && echo "checkout:   ${clean#worktree: }"
    if [ "$brc" -ne 0 ]; then echo "STATUS:     BUILD FAILED"; return 1; fi
    if [ "$DO_VERIFY" -eq 0 ]; then echo "STATUS:     built (verification skipped)"; return 0; fi
    if [ "$vrc" -ne 0 ]; then echo "STATUS:     VERIFICATION FAILED"; return 1; fi
    echo "STATUS:     RELEASE OK"
    return 0
  }

  set +e
  release 2>&1 | tee "$RLOG"
  rc="${PIPESTATUS[0]}"
  set -e
  echo "release log: $RLOG"
  exit "$rc"
fi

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
  case "${KINDS[$i]}" in sql|gen|check|file|migration) ;; *) log "unknown kind '${KINDS[$i]}' for ${PATHS[$i]}"; bad=1 ;; esac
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
# A schema version row is stamped with the commit and a checksum once its SQL has run.
GIT_SQL="NULL"
if [ "${#COMMIT}" -eq 40 ]; then GIT_SQL="'$COMMIT'"; fi
stamp_version() {   # $1 = version, $2 = checksum
  mysql_run --database="$DB_NAME" -N -B \
    -e "UPDATE SchemaVersion SET GitCommit=$GIT_SQL, Checksum='$2' WHERE Version=$1" >>"$LOG" 2>&1 \
    || fail "could not stamp schema version $1"
}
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
    migration)
      mbase="$(basename "$path")"; mnum="${mbase%%_*}"
      case "$mnum" in ''|*[!0-9]*) fail "[$n/$TOTAL] migration file name must start with its version: $path" ;; esac
      mver=$((10#$mnum))
      if [ -n "$SCHEMA_TARGET" ] && [ "$mver" -gt "$SCHEMA_TARGET" ]; then
        log "[$n/$TOTAL] skip   $path  (version $mver is above --schema-version $SCHEMA_TARGET)"
        continue
      fi
      mysql_run --database="$DB_NAME" --init-command="SET SESSION time_zone='+00:00'" \
        < "$ROOT/$path" >>"$LOG" 2>&1 \
        || { tail -n 5 "$LOG"; fail "[$n/$TOTAL] migration $path"; }
      stamp_version "$mver" "$(sha "$ROOT/$path")"
      log "[$n/$TOTAL] migrate $path  (schema version $mver)"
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

stamp_version 1 "$(sha "$MANIFEST")"
log "schema version: $(mysql_run --database="$DB_NAME" -N -B -e "SELECT MAX(Version) FROM SchemaVersion")"
log "BUILD OK ($TOTAL steps)"
log "log file: $LOG"