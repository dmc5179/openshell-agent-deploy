#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/common.sh"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/openshell.sh"
load_config
printf 'Storage profile %s is configured gateway-wide.\n' "$STORAGE_PROFILE"
sandbox_create
policy_update
