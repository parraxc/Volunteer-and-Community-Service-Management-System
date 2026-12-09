#!/usr/bin/env bash
# One entry point for the warehouse and the reporting database.
#   ./warehouse/warehouse.sh build [--rebuild]   create warehouse.duckdb and run the full load
#   ./warehouse/warehouse.sh load                incremental load from the ODS (run as often as you like)
#   ./warehouse/warehouse.sh report              rebuild reporting.duckdb from the warehouse
#   ./warehouse/warehouse.sh pull                run the "Power BI pull" queries against reporting.duckdb
#   ./warehouse/warehouse.sh sql FILE            run a SQL file against the warehouse (ods attached)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
DB="$HERE/warehouse.duckdb"
REPORT_DB="$HERE/reporting.duckdb"
CNF="${BUILD_CNF:-$HOME/.volunteer_build.cnf}"

command -v duckdb >/dev/null 2>&1 || { echo "duckdb not found (brew install duckdb)" >&2; exit 2; }
[ -f "$CNF" ] || { echo "login file not found: $CNF" >&2; exit 2; }

cmd="${1:-}"
shift || true

get() { awk -F= -v k="$1" '$1==k { sub(/^[^=]*=/, ""); print; exit }' "$CNF"; }
DB_USER="$(get user)"; DB_PASS="$(get password)"
DB_HOST="$(get host)"; DB_HOST="${DB_HOST:-127.0.0.1}"
DB_PORT="$(get port)"; DB_PORT="${DB_PORT:-3306}"

TMP="$(mktemp)"
TMP_REPORT="$(mktemp)"
trap 'rm -f "$TMP" "$TMP_REPORT"' EXIT

cat > "$TMP" <<SQL
SET TimeZone = 'UTC';
INSTALL mysql;
LOAD mysql;
ATTACH 'host=$DB_HOST port=$DB_PORT user=$DB_USER password=$DB_PASS database=volunteer_db' AS ods (TYPE mysql, READ_ONLY);
SQL

cat > "$TMP_REPORT" <<SQL
SET TimeZone = 'UTC';
ATTACH '$DB' AS wh (READ_ONLY);
SQL

mkdir -p "$ROOT/logs"
STAMP="$(date +%Y%m%d_%H%M%S)"
LOG="$ROOT/logs/warehouse_${cmd}_${STAMP}.log"

# run_sql <target-db> <prefix-file> <sql-files...>
run_sql() {
  local target="$1" prefix="$2"
  shift 2
  cat "$prefix" "$@" | duckdb -bail "$target" 2>&1 | tee "$LOG"
  echo "log: $LOG"
}

case "$cmd" in
  build)
    if [ -f "$DB" ]; then
      if [ "${1:-}" = "--rebuild" ]; then
        rm -f "$DB"
      else
        echo "warehouse.duckdb already exists. Use: build --rebuild" >&2
        exit 1
      fi
    fi
    run_sql "$DB" "$TMP" "$HERE/01_schema.sql" "$HERE/02_dim_date.sql" "$HERE/03_initial_load.sql"
    ;;
  load)
    [ -f "$DB" ] || { echo "no warehouse yet: run build first" >&2; exit 1; }
    run_sql "$DB" "$TMP" "$HERE/04_incremental_load.sql"
    ;;
  report)
    [ -f "$DB" ] || { echo "no warehouse yet: run build first" >&2; exit 1; }
    run_sql "$REPORT_DB" "$TMP_REPORT" "$HERE/05_reporting.sql"
    ;;
  pull)
    [ -f "$REPORT_DB" ] || { echo "no reporting database yet: run report first" >&2; exit 1; }
    duckdb -readonly "$REPORT_DB" < "$HERE/queries/powerbi_pull.sql" 2>&1 | tee "$LOG"
    echo "log: $LOG"
    ;;
  sql)
    [ -f "$DB" ] || { echo "no warehouse yet: run build first" >&2; exit 1; }
    [ -n "${1:-}" ] || { echo "usage: warehouse.sh sql FILE" >&2; exit 2; }
    run_sql "$DB" "$TMP" "$1"
    ;;
  *)
    echo "usage: warehouse.sh build [--rebuild] | load | report | pull | sql FILE" >&2
    exit 2
    ;;
esac
