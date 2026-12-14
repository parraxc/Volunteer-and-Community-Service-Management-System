#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
PYTHON="${GUI_PYTHON:-.venv/bin/python}"
[ -x "$PYTHON" ] || { echo 'Create .venv and install gui/requirements.txt first. See gui/README.md.' >&2; exit 2; }
exec "$PYTHON" -m gui.app "$@"
