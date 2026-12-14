#!/usr/bin/env bash
# Additive extension for an existing main/v2.0 ODS; no DROP DATABASE or seed reset.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export GUI_MYSQL_CLIENT="${MYSQL:-mysql}"
command -v "$GUI_MYSQL_CLIENT" >/dev/null || { echo 'Put the mysql client on PATH.' >&2; exit 2; }
if [ -z "${BUILD_CNF:-}" ] && [ -z "${GUI_ADMIN_LOGIN_PATH:-}" ]; then
  if [ -f "$HOME/.volunteer_build.cnf" ]; then export BUILD_CNF="$HOME/.volunteer_build.cnf";
  else echo 'Set BUILD_CNF to a private MySQL client file or GUI_ADMIN_LOGIN_PATH to a configured login path.' >&2; exit 2; fi
fi
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
cat > "$TEMP_DIR/mysql-client" <<'CLIENT'
#!/usr/bin/env bash
set -euo pipefail
if [ -n "${BUILD_CNF:-}" ]; then exec "$GUI_MYSQL_CLIENT" "--defaults-extra-file=$BUILD_CNF" "$@";
else exec "$GUI_MYSQL_CLIENT" "--login-path=$GUI_ADMIN_LOGIN_PATH" "$@"; fi
CLIENT
chmod 700 "$TEMP_DIR/mysql-client"
CLIENT="$TEMP_DIR/mysql-client"
# Fail before applying changes if the target is not the expected core schema.
"$CLIENT" --database=volunteer_db --batch --skip-column-names -e 'SELECT Version FROM SchemaVersion LIMIT 1' >/dev/null
for f in gui/sql/01_metadata.sql gui/sql/02_procedures.sql gui/sql/03_access.sql; do
  echo "Installing $f"
  "$CLIENT" --database=volunteer_db --init-command="SET SESSION group_concat_max_len=65535" < "$f"
done
# Recreate generated views/triggers without deleting existing history versions.
python3 audit/generate_history.py --cnf= --mysql "$CLIENT" --output "$TEMP_DIR/history.sql"
"$CLIENT" --database=volunteer_db < "$TEMP_DIR/history.sql"
echo 'GUI extension installed. Start with: python -m gui.app'
