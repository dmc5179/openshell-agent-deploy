#!/usr/bin/env bash

set -euo pipefail

COMMON_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd -- "$COMMON_DIR/../.." && pwd)"
DRY_RUN="${DRY_RUN:-1}"

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

require_vars() {
    local name
    for name in "$@"; do
        [ -n "${!name:-}" ] || die "required variable is empty: $name"
    done
}

load_config() {
    local env_file="${ENV_FILE:-$REPO_DIR/agent.env}"
    [ -r "$env_file" ] || die "environment file is not readable: $env_file"
    # shellcheck disable=SC1090
    . "$env_file"
    require_vars KUBECONFIG OPENSHELL_BIN GATEWAY WORKSPACE AGENT STORAGE_PROFILE \
        RUNTIME_PROFILE MAAS_BASE_URL MAAS_MODEL MAAS_KEY_FILE IMAGE_REGISTRY

    local agent_file="$REPO_DIR/agents/$AGENT/agent.conf"
    [ -r "$agent_file" ] || die "agent adapter is not readable: $agent_file"
    # shellcheck disable=SC1090
    . "$agent_file"
    require_vars AGENT_NAME SANDBOX_NAME IMAGE_REPO BASE_IMAGE MAIN_COMMAND \
        AGENT_BINARY UI_PORT VERIFY_MODE VERIFY_TOKEN
    [ "$AGENT" = "$AGENT_NAME" ] || die "AGENT does not match adapter AGENT_NAME"
    validate_profiles
    parse_maas_host
    validate_maas_model
}

validate_profiles() {
    case "$STORAGE_PROFILE" in
        workspace-pvc | workspace-pvc-local | workspace-pvc-rwx) ;;
        existing-pvc)
            die "STORAGE_PROFILE=existing-pvc is unsupported: RHOAI 3.6 rejects allowDriverConfig"
            ;;
        ephemeral)
            die "STORAGE_PROFILE=ephemeral is unsupported: OpenShell always injects the workspace PVC"
            ;;
        *) die "unknown STORAGE_PROFILE: $STORAGE_PROFILE" ;;
    esac

    case "$RUNTIME_PROFILE" in
        runc) ;;
        kata)
            require_vars KATA_GATEWAY
            [ "$GATEWAY" = "$KATA_GATEWAY" ] ||
                die "RUNTIME_PROFILE=kata requires GATEWAY=KATA_GATEWAY and a gateway installed with defaultRuntimeClassName (platform repo kata/)"
            ;;
        *) die "RUNTIME_PROFILE must be runc or kata" ;;
    esac
}

parse_maas_host() {
    case "$MAAS_BASE_URL" in
        https://*) MAAS_BASE_URL="${MAAS_BASE_URL%/}"; MAAS_HOST="${MAAS_BASE_URL#https://}" ;;
        *) die "MAAS_BASE_URL must use https://" ;;
    esac
    case "$MAAS_HOST" in
        */*) die "MAAS_BASE_URL must contain the host only (for example, https://maas.example); do not include /v1 or /llm/.../v1" ;;
    esac
    case "$MAAS_HOST" in
        '' | *:* | *[!A-Za-z0-9.-]*) die "MAAS_BASE_URL must contain a DNS host on port 443" ;;
    esac
    export MAAS_HOST
}

validate_maas_model() {
    case "$MAAS_MODEL" in
        '' | *[!A-Za-z0-9._-]* | [!A-Za-z0-9]*)
            die "MAAS_MODEL must be non-empty and match ^[A-Za-z0-9][A-Za-z0-9._-]*$"
            ;;
    esac
}

maas_inference_url() {
    printf '%s/llm/%s/v1\n' "$MAAS_BASE_URL" "$MAAS_MODEL"
}

print_command() {
    printf '+'
    printf ' %q' "$@"
    printf '\n'
}

run() {
    print_command "$@"
    if [ "$DRY_RUN" = 0 ]; then
        "$@"
    fi
}

run_with_key_file() {
    local key_file="$1"
    shift
    printf '+ OPENAI_API_KEY=<redacted>'
    printf ' %q' "$@"
    printf '\n'
    if [ "$DRY_RUN" = 0 ]; then
        [ -r "$key_file" ] || die "MAAS_KEY_FILE is not readable: $key_file"
        OPENAI_API_KEY="$(tr -d '\r\n' < "$key_file")" "$@"
    fi
}

osh() {
    run "$OPENSHELL_BIN" -g "$GATEWAY" "$@"
}

osh_with_key_file() {
    run_with_key_file "$MAAS_KEY_FILE" "$OPENSHELL_BIN" -g "$GATEWAY" "$@"
}

image_reference() {
    printf '%s/%s:latest\n' "${IMAGE_REGISTRY%/}" "$IMAGE_REPO"
}
