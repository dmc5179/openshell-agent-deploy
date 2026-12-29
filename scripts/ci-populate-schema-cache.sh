#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCHEMA_DIR="${1:-${SCHEMA_DIR:-}}"
if [[ -z $SCHEMA_DIR ]]; then
  echo "usage: $0 SCHEMA_DIR" >&2
  exit 2
fi
mkdir -p -- "$SCHEMA_DIR"
SCHEMA_DIR="$(cd -- "$SCHEMA_DIR" && pwd)"

SCHEMA_DIR="$SCHEMA_DIR" OFFLINE=0 bash "$ROOT/scripts/ci-render-check.sh"
printf 'Schema cache populated at %s\n' "$SCHEMA_DIR"
