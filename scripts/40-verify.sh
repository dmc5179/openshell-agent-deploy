#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/common.sh"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/openshell.sh"
load_config
[ "$VERIFY_MODE" = reply-token ] || die "unsupported VERIFY_MODE: $VERIFY_MODE"
sandbox_exec
forward_start
printf 'Expected reply token: %s\n' "$VERIFY_TOKEN"
