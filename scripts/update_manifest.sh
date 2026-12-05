#!/usr/bin/env bash
# Rewrites the hash column of manifest.txt. Run it after editing any listed file.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="$ROOT/manifest.txt"

sha() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

tmp="$(mktemp)"
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    ''|\#*)
      printf '%s\n' "$line" >> "$tmp"
      ;;
    *)
      read -r kind path hash <<<"$line"
      if [ "$hash" = "GENERATED" ]; then
        printf '%s\n' "$line" >> "$tmp"
      else
        if [ ! -f "$ROOT/$path" ]; then
          echo "manifest error: missing file $path" >&2
          rm -f "$tmp"
          exit 1
        fi
        h="$(sha "$ROOT/$path")"
        printf '%-8s %-60s %s\n' "$kind" "$path" "$h" >> "$tmp"
      fi
      ;;
  esac
done < "$MANIFEST"
mv "$tmp" "$MANIFEST"