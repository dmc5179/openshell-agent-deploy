#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/common.sh"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/openshell.sh"
load_config
[ "$UI_AUTH" = proxy ] || die "scripts/60-ui-proxy.sh requires UI_AUTH=proxy"

action="${1:---plan}"
case "$action" in
    --client-template)
        ui_print_keycloak_client
        ;;
    --provision-credentials)
        ui_upload_credentials
        ;;
    --forward)
        forward_start
        ;;
    --plan)
        ui_print_keycloak_client
        ui_upload_credentials
        forward_start
        ;;
    *)
        die "usage: $0 [--plan|--client-template|--provision-credentials|--forward]"
        ;;
esac
