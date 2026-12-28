#!/usr/bin/env bash

# All OpenShell CLI syntax lives here so version-specific fixes remain local.

sandbox_create() {
    local image inference_url command command_words=() ui_env_args=()
    image="$(image_reference)"
    inference_url="$(maas_inference_url)"
    command="$MAIN_COMMAND"
    if [ "$UI_AUTH" = proxy ]; then
        command="$UI_PROXY_COMMAND"
        ui_env_args=(
            --env "UI_AUTH=$UI_AUTH"
            --env "UI_PORT=$UI_PORT"
            --env "UI_PROXY_PORT=$UI_PROXY_PORT"
            --env "UI_PROXY_BIND=$UI_PROXY_BIND"
            --env "KEYCLOAK_ISSUER=$KEYCLOAK_ISSUER"
            --env "UI_EXTERNAL_ORIGIN=$UI_EXTERNAL_ORIGIN"
            --env "UI_COOKIE_SECURE=$UI_COOKIE_SECURE"
            --env "UI_CLIENT_ID=$UI_CLIENT_ID"
            --env "UI_ALLOWED_USERS=$UI_ALLOWED_USERS"
            --env "UI_CLIENT_SECRET_FILE=$UI_CLIENT_SECRET_FILE"
            --env "UI_COOKIE_SECRET_FILE=$UI_COOKIE_SECRET_FILE"
            --env "UI_GATEWAY_PASSWORD_FILE=$UI_GATEWAY_PASSWORD_FILE"
            --env "UI_ISSUER_CA_FILE=$UI_ISSUER_CA_FILE"
            --env "UI_SECRET_WAIT_SECONDS=$UI_SECRET_WAIT_SECONDS"
        )
    fi
    read -r -a command_words <<< "$command"
    # VERIFY-0.1.3: confirm --from, --provider, --env, and argument ordering.
    osh sandbox create --name "$SANDBOX_NAME" --detach --from "$image" \
        --provider maas --env "OPENAI_BASE_URL=$inference_url" \
        "${ui_env_args[@]}" \
        -- "${command_words[@]}"
}

sandbox_exec() {
    # VERIFY-0.1.3: confirm sandbox exec and OpenClaw noninteractive prompt flags.
    osh sandbox exec "$SANDBOX_NAME" -- openclaw agent --message \
        "Reply with exactly ${VERIFY_TOKEN}"
}

forward_start() {
    local port
    if [ "$#" -gt 0 ]; then
        port="$1"
    elif [ "$UI_AUTH" = proxy ]; then
        port="$UI_PROXY_PORT"
    else
        port="$UI_PORT"
    fi
    if [ "$UI_AUTH" = proxy ]; then
        [ "$port" != "$UI_PORT" ] ||
            die "refusing to forward raw UI_PORT=$UI_PORT while UI_AUTH=proxy"
        [ "$port" = "$UI_PROXY_PORT" ] ||
            die "UI_AUTH=proxy permits forwarding only UI_PROXY_PORT=$UI_PROXY_PORT"
    else
        printf 'WARNING: OpenClaw UI is unauthenticated apart from OpenShell gateway access; UI_AUTH=proxy is recommended.\n' >&2
    fi
    # VERIFY-0.1.3: confirm forward argument order and --background.
    osh forward start "$port" "$SANDBOX_NAME" --background
}

policy_update() {
    # VERIFY-0.1.3: confirm policy update flags against the RHOAI 3.6 CLI.
    osh policy update "$SANDBOX_NAME" --add-endpoint "${MAAS_HOST}:443" \
        --binary "$AGENT_BINARY" --rule-name maas --wait
    if [ "$UI_AUTH" = proxy ]; then
        osh policy update "$SANDBOX_NAME" --add-endpoint "${KEYCLOAK_HOST}:${KEYCLOAK_PORT}" \
            --binary "$UI_PROXY_BINARY" --rule-name keycloak --wait
    fi
}

ui_upload_file() {
    local source_file="$1" destination_file="$2"
    shift 2
    printf '+ '
    # shellcheck disable=SC2016 # $1 expands in the remote shell, not here.
    printf '%q ' "$OPENSHELL_BIN" -g "$GATEWAY" sandbox exec --name "$SANDBOX_NAME" \
        --no-tty -- sh -c 'umask 077; mkdir -p -- "$(dirname -- "$1")"; cat > "$1"; chmod 600 "$1"' \
        ui-secret "$destination_file"
    printf '< %q (content redacted)\n' "$source_file"
    if [ "$DRY_RUN" = 0 ]; then
        [ -r "$source_file" ] || die "UI credential source is not readable: $source_file"
        # shellcheck disable=SC2016 # $1 expands in the remote shell, not here.
        "$OPENSHELL_BIN" -g "$GATEWAY" sandbox exec --name "$SANDBOX_NAME" \
            --no-tty -- sh -c 'umask 077; mkdir -p -- "$(dirname -- "$1")"; cat > "$1"; chmod 600 "$1"' \
            ui-secret "$destination_file" < "$source_file"
    fi
}

ui_upload_credentials() {
    require_vars UI_CLIENT_SECRET_SOURCE UI_COOKIE_SECRET_SOURCE UI_GATEWAY_PASSWORD_SOURCE
    ui_upload_file "$UI_CLIENT_SECRET_SOURCE" "$UI_CLIENT_SECRET_FILE"
    ui_upload_file "$UI_COOKIE_SECRET_SOURCE" "$UI_COOKIE_SECRET_FILE"
    ui_upload_file "$UI_GATEWAY_PASSWORD_SOURCE" "$UI_GATEWAY_PASSWORD_FILE"
    if [ -n "${UI_ISSUER_CA_FILE:-}" ]; then
        require_vars UI_ISSUER_CA_SOURCE
        ui_upload_file "$UI_ISSUER_CA_SOURCE" "$UI_ISSUER_CA_FILE"
    fi
}

ui_print_keycloak_client() {
    local realm="${KEYCLOAK_ISSUER##*/}"
    jq -n --arg client_id "$UI_CLIENT_ID" \
        --arg redirect_uri "${UI_EXTERNAL_ORIGIN}/oauth2/callback" \
        --arg origin "$UI_EXTERNAL_ORIGIN" '{
            clientId: $client_id,
            enabled: true,
            protocol: "openid-connect",
            publicClient: false,
            clientAuthenticatorType: "client-secret",
            standardFlowEnabled: true,
            implicitFlowEnabled: false,
            directAccessGrantsEnabled: false,
            redirectUris: [$redirect_uri],
            webOrigins: [$origin],
            attributes: {"pkce.code.challenge.method": "S256"},
            protocolMappers: [{
                name: "oauth2-proxy-audience",
                protocol: "openid-connect",
                protocolMapper: "oidc-audience-mapper",
                consentRequired: false,
                config: {
                    "included.client.audience": $client_id,
                    "id.token.claim": "true",
                    "access.token.claim": "true"
                }
            }]
        }'
    printf 'PRINT-ONLY: '
    print_command kcadm.sh create clients -r "$realm" -f '<rendered-client-json>'
}

provider_create() {
    # VERIFY-0.1.3: profile import/create flow is pending the P2 compatibility study.
    osh profile import -f "$REPO_DIR/agents/$AGENT/provider-maas.yaml.tmpl"
    osh_with_key_file provider create --name maas --type maas-openai \
        --credential OPENAI_API_KEY
}

sandbox_stop() {
    # VERIFY-0.1.3: confirm stop command name and positional sandbox.
    osh sandbox stop "$SANDBOX_NAME"
}

sandbox_start() {
    # VERIFY-0.1.3: confirm start versus resume.
    osh sandbox start "$SANDBOX_NAME"
}

sandbox_delete() {
    # VERIFY-0.1.3: confirm workspace scope and positional sandbox ordering.
    osh sandbox delete "$SANDBOX_NAME" --workspace "$WORKSPACE"
}
