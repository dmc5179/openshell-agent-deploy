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
    verify_openshell_binary

    local agent_file="$REPO_DIR/agents/$AGENT/agent.conf"
    [ -r "$agent_file" ] || die "agent adapter is not readable: $agent_file"
    # shellcheck disable=SC1090
    . "$agent_file"
    require_vars AGENT_NAME SANDBOX_NAME IMAGE_REPO BASE_IMAGE MAIN_COMMAND \
        AGENT_BINARY UI_PORT UI_PROXY_PORT UI_PROXY_BINARY UI_PROXY_COMMAND \
        VERIFY_MODE VERIFY_TOKEN
    [ "$AGENT" = "$AGENT_NAME" ] || die "AGENT does not match adapter AGENT_NAME"
    validate_sandbox_name
    validate_binary_path AGENT_BINARY "$AGENT_BINARY"
    validate_binary_path UI_PROXY_BINARY "$UI_PROXY_BINARY"
    UI_AUTH="${UI_AUTH:-none}"
    UI_PROXY_BIND="${UI_PROXY_BIND:-127.0.0.1}"
    UI_CLIENT_SECRET_FILE="${UI_CLIENT_SECRET_FILE:-/sandbox/.config/openshell-ui/client-secret}"
    UI_COOKIE_SECRET_FILE="${UI_COOKIE_SECRET_FILE:-/sandbox/.config/openshell-ui/cookie-secret}"
    UI_GATEWAY_PASSWORD_FILE="${UI_GATEWAY_PASSWORD_FILE:-/sandbox/.config/openshell-ui/gateway-password}"
    UI_ISSUER_CA_FILE="${UI_ISSUER_CA_FILE:-}"
    UI_SECRET_WAIT_SECONDS="${UI_SECRET_WAIT_SECONDS:-300}"
    TRACING="${TRACING:-none}"
    validate_profiles
    validate_ui_proxy
    parse_maas_host
    validate_maas_model
    validate_tracing
}

verify_openshell_binary() {
    local expected="${OPENSHELL_BIN_SHA256:-}" resolved actual
    [ -n "$expected" ] || return 0
    [[ "$expected" =~ ^[0-9a-f]{64}$ ]] ||
        die "OPENSHELL_BIN_SHA256 must be exactly 64 lowercase hexadecimal characters"
    resolved="$(command -v -- "$OPENSHELL_BIN" 2>/dev/null)" ||
        die "OPENSHELL_BIN is not executable: $OPENSHELL_BIN"
    actual="$(sha256sum -- "$resolved" | cut -d ' ' -f 1)"
    [ "$actual" = "$expected" ] ||
        die "OPENSHELL_BIN sha256 mismatch: expected $expected, got $actual"
}

# Binary paths are substituted into sed templates and YAML; keep them to a
# plain absolute-path charset so they cannot break either.
validate_binary_path() {
    case "$2" in
        /*) ;;
        *) die "$1 must be an absolute path" ;;
    esac
    case "$2" in
        *[!A-Za-z0-9/._-]* | *..*) die "$1 must match ^/[A-Za-z0-9/._-]+$ without '..'" ;;
    esac
}

validate_sandbox_name() {
    [ "${#SANDBOX_NAME}" -le 19 ] ||
        die "SANDBOX_NAME must be at most 19 characters for OpenShell 0.1.3"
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

validate_ui_proxy() {
    case "$UI_AUTH" in
        none) return ;;
        proxy) ;;
        *) die "UI_AUTH must be none or proxy" ;;
    esac

    require_vars KEYCLOAK_ISSUER UI_EXTERNAL_ORIGIN UI_CLIENT_ID UI_ALLOWED_USERS \
        UI_CLIENT_SECRET_FILE UI_COOKIE_SECRET_FILE UI_GATEWAY_PASSWORD_FILE \
        UI_SECRET_WAIT_SECONDS
    [[ "$KEYCLOAK_ISSUER" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[^[:space:][:cntrl:]]*)?$ ]] ||
        die "KEYCLOAK_ISSUER must be an HTTPS URL with a DNS host and no whitespace"
    local issuer_authority="${KEYCLOAK_ISSUER#https://}"
    issuer_authority="${issuer_authority%%/*}"
    KEYCLOAK_HOST="${issuer_authority%%:*}"
    KEYCLOAK_PORT="${issuer_authority#*:}"
    [ "$KEYCLOAK_PORT" != "$issuer_authority" ] || KEYCLOAK_PORT=443
    case "$KEYCLOAK_HOST" in
        '' | *[!A-Za-z0-9.-]*) die "KEYCLOAK_ISSUER must contain a DNS host" ;;
    esac
    case "$UI_EXTERNAL_ORIGIN" in
        http://127.0.0.1:"$UI_PROXY_PORT" | http://localhost:"$UI_PROXY_PORT")
            UI_COOKIE_SECURE=false
            ;;
        https://*)
            local origin_authority="${UI_EXTERNAL_ORIGIN#https://}"
            case "$origin_authority" in
                '' | */* | *:* | *[!A-Za-z0-9.-]*) die "HTTPS UI_EXTERNAL_ORIGIN must be a DNS origin without a path or port" ;;
            esac
            UI_COOKIE_SECURE=true
            ;;
        *)
            die "UI_EXTERNAL_ORIGIN must be HTTPS or loopback HTTP on UI_PROXY_PORT"
            ;;
    esac
    [[ "$UI_ALLOWED_USERS" =~ ^[[:space:]]*[A-Za-z0-9@._+-]+[[:space:]]*(,[[:space:]]*[A-Za-z0-9@._+-]+[[:space:]]*)*$ ]] ||
        die "UI_ALLOWED_USERS must be a comma-separated list of Keycloak user names"
    case "$UI_PROXY_PORT:$UI_SECRET_WAIT_SECONDS" in
        *[!0-9:]*) die "UI_PROXY_PORT and UI_SECRET_WAIT_SECONDS must be integers" ;;
    esac
    [ "$UI_PROXY_PORT" -ge 1 ] && [ "$UI_PROXY_PORT" -le 65535 ] ||
        die "UI_PROXY_PORT must be between 1 and 65535"
    local file
    for file in "$UI_CLIENT_SECRET_FILE" "$UI_COOKIE_SECRET_FILE" "$UI_GATEWAY_PASSWORD_FILE"; do
        case "$file" in
            /sandbox/*) ;;
            *) die "UI credential destinations must be under /sandbox" ;;
        esac
    done
    if [ -n "$UI_ISSUER_CA_FILE" ]; then
        case "$UI_ISSUER_CA_FILE" in
            /sandbox/*) ;;
            *) die "UI_ISSUER_CA_FILE must be under /sandbox" ;;
        esac
    fi
    export KEYCLOAK_HOST KEYCLOAK_PORT UI_COOKIE_SECURE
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

validate_tracing() {
    case "$TRACING" in
        none) return ;;
        mlflow) ;;
        *) die "TRACING must be none or mlflow" ;;
    esac
    [ "$UI_AUTH" != proxy ] || die "TRACING=mlflow cannot be combined with UI_AUTH=proxy yet"
    # OpenClaw has no MLflow exporter yet; MLflow egress without one is only
    # extra reach for a prompt-injected agent.
    [ "$AGENT_NAME" != openclaw ] ||
        die "TRACING=mlflow is not supported for openclaw yet (no trace exporter)"
    require_vars MLFLOW_TRACKING_URI MLFLOW_EXPERIMENT_NAME MLFLOW_WORKSPACE MLFLOW_TOKEN_FILE
    case "$MLFLOW_TRACKING_URI" in
        https://*) ;;
        *) die "MLFLOW_TRACKING_URI must use https://" ;;
    esac
    local authority="${MLFLOW_TRACKING_URI#https://}"
    authority="${authority%%/*}"
    case "$authority" in
        '' | *:* | *@* | *[!A-Za-z0-9.-]*)
            die "MLFLOW_TRACKING_URI must use a DNS host on port 443 without credentials"
            ;;
    esac
    case "$MLFLOW_TRACKING_URI" in
        *\?* | *\#* | *[[:space:]]*)
            die "MLFLOW_TRACKING_URI must not contain query, fragment, or whitespace"
            ;;
    esac
    MLFLOW_HOST="$authority"
    export MLFLOW_HOST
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

run_with_credential_file() {
    local credential_name="$1" credential_file="$2" credential_value
    shift 2
    case "$credential_name" in
        OPENAI_API_KEY | MLFLOW_TRACKING_TOKEN) ;;
        *) die "unsupported credential environment name: $credential_name" ;;
    esac
    printf '+ %s=<redacted>' "$credential_name"
    printf ' %q' "$@"
    printf '\n'
    if [ "$DRY_RUN" = 0 ]; then
        [ -r "$credential_file" ] || die "credential file is not readable: $credential_file"
        credential_value="$(tr -d '\r\n' < "$credential_file")"
        # Assignment prefixes put the value only in the child's environment.
        # Never pass it as an argument (for example via env NAME=value): argv
        # is world-readable in ps and /proc/<pid>/cmdline.
        case "$credential_name" in
            OPENAI_API_KEY) OPENAI_API_KEY="$credential_value" "$@" ;;
            MLFLOW_TRACKING_TOKEN) MLFLOW_TRACKING_TOKEN="$credential_value" "$@" ;;
        esac
    fi
}

run_with_key_file() {
    local key_file="$1"
    shift
    run_with_credential_file OPENAI_API_KEY "$key_file" "$@"
}

osh() {
    run "$OPENSHELL_BIN" -g "$GATEWAY" "$@"
}

osh_with_key_file() {
    run_with_key_file "$MAAS_KEY_FILE" "$OPENSHELL_BIN" -g "$GATEWAY" "$@"
}

image_reference() {
    if [ -n "${IMAGE_REFERENCE:-}" ]; then
        printf '%s\n' "$IMAGE_REFERENCE"
    else
        printf '%s/%s:latest\n' "${IMAGE_REGISTRY%/}" "$IMAGE_REPO"
    fi
}
