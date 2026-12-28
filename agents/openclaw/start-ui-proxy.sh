#!/usr/bin/env bash
set -euo pipefail

if [ "${UI_AUTH:-none}" != proxy ]; then
    exec openclaw gateway --bind loopback --auth none --port "${UI_PORT:-18789}" --allow-unconfigured
fi

required=(
    KEYCLOAK_ISSUER UI_EXTERNAL_ORIGIN UI_COOKIE_SECURE UI_CLIENT_ID UI_ALLOWED_USERS
    UI_CLIENT_SECRET_FILE UI_COOKIE_SECRET_FILE UI_GATEWAY_PASSWORD_FILE
    UI_PORT UI_PROXY_PORT UI_SECRET_WAIT_SECONDS
)
for name in "${required[@]}"; do
    [ -n "${!name:-}" ] || {
        printf 'ERROR: required environment variable is empty: %s\n' "$name" >&2
        exit 1
    }
done

case "$UI_SECRET_WAIT_SECONDS" in
    '' | *[!0-9]*) printf 'ERROR: UI_SECRET_WAIT_SECONDS must be an integer\n' >&2; exit 1 ;;
esac

deadline=$((SECONDS + UI_SECRET_WAIT_SECONDS))
secret_files=("$UI_CLIENT_SECRET_FILE" "$UI_COOKIE_SECRET_FILE" "$UI_GATEWAY_PASSWORD_FILE")
if [ -n "${UI_ISSUER_CA_FILE:-}" ]; then
    secret_files+=("$UI_ISSUER_CA_FILE")
fi
while :; do
    missing=0
    for secret_file in "${secret_files[@]}"; do
        [ -s "$secret_file" ] || missing=1
    done
    [ "$missing" = 0 ] && break
    if [ "$SECONDS" -ge "$deadline" ]; then
        printf 'ERROR: timed out waiting for UI credential files\n' >&2
        exit 1
    fi
    sleep 2
done

umask 077
allowed_users_file="$(mktemp "${TMPDIR:-/tmp}/openclaw-ui-allowed-users.XXXXXX")"
printf '%s\n' "$UI_ALLOWED_USERS" | tr ',' '\n' |
    sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | tr '[:upper:]' '[:lower:]' > "$allowed_users_file"

gateway_pid=
proxy_pid=
stop_children() {
    trap - EXIT INT TERM
    [ -z "$gateway_pid" ] || kill "$gateway_pid" 2>/dev/null || true
    [ -z "$proxy_pid" ] || kill "$proxy_pid" 2>/dev/null || true
    [ -z "$gateway_pid" ] || wait "$gateway_pid" 2>/dev/null || true
    [ -z "$proxy_pid" ] || wait "$proxy_pid" 2>/dev/null || true
    rm -f -- "$allowed_users_file"
}
trap stop_children EXIT INT TERM

node /usr/local/libexec/configure-openclaw-trusted-proxy.mjs

cookie_secret="$(tr -d '\r\n' < "$UI_COOKIE_SECRET_FILE")"
[ -n "$cookie_secret" ] || {
    printf 'ERROR: UI_COOKIE_SECRET_FILE is empty\n' >&2
    exit 1
}
openclaw gateway --bind loopback --port "$UI_PORT" --allow-unconfigured &
gateway_pid=$!

proxy_args=(
    --http-address="${UI_PROXY_BIND:-127.0.0.1}:${UI_PROXY_PORT}"
    --upstream="http://127.0.0.1:${UI_PORT}/"
    --provider=oidc
    --oidc-issuer-url="$KEYCLOAK_ISSUER"
    --client-id="$UI_CLIENT_ID"
    --client-secret-file="$UI_CLIENT_SECRET_FILE"
    --code-challenge-method=S256
    --redirect-url="${UI_EXTERNAL_ORIGIN}/oauth2/callback"
    --cookie-name=_openshell_openclaw_ui
    --cookie-secure="$UI_COOKIE_SECURE"
    --cookie-samesite=lax
    --cookie-refresh=60s
    --scope="openid email profile"
    --oidc-email-claim=preferred_username
    --authenticated-emails-file="$allowed_users_file"
    --insecure-oidc-allow-unverified-email=true
    --pass-user-headers=true
    --skip-provider-button=true
    --reverse-proxy=true
)
if [ -n "${UI_ISSUER_CA_FILE:-}" ]; then
    proxy_args+=(--provider-ca-file="$UI_ISSUER_CA_FILE" --use-system-trust-store=true)
fi
OAUTH2_PROXY_COOKIE_SECRET="$cookie_secret" /usr/local/bin/oauth2-proxy "${proxy_args[@]}" &
proxy_pid=$!
unset cookie_secret

set +e
wait -n "$gateway_pid" "$proxy_pid"
status=$?
set -e
stop_children
exit "$status"
