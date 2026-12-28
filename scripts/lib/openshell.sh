#!/usr/bin/env bash

# All OpenShell CLI syntax lives here so version-specific fixes remain local.

sandbox_create() {
    local image inference_url command policy_template policy_file rc opencode_config
    local command_words=() ui_env_args=() agent_env_args=() tracing_args=()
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
    if [ "$VERIFY_MODE" = opencode-reply-token ]; then
        opencode_config="$(sed -e "s|\${MAAS_MODEL}|$MAAS_MODEL|g" \
            "$REPO_DIR/agents/$AGENT/opencode-maas.json.tmpl" | jq -c .)"
        if [ "$TRACING" = mlflow ]; then
            opencode_config="$(jq -c '. + {plugin: ["@mlflow/opencode"]}' <<< "$opencode_config")"
        fi
        agent_env_args=(--env "OPENCODE_CONFIG_CONTENT=$opencode_config")
    fi
    read -r -a command_words <<< "$command"
    policy_template="$REPO_DIR/agents/$AGENT/policy-egress-maas.yaml.tmpl"
    if [ "$UI_AUTH" = proxy ]; then
        policy_template="$REPO_DIR/agents/$AGENT/policy-egress-keycloak.yaml.tmpl"
    elif [ "$TRACING" = mlflow ]; then
        policy_template="$REPO_DIR/agents/$AGENT/policy-egress-maas-mlflow.yaml.tmpl"
        tracing_args=(
            --provider mlflow
            --env "TRACING=mlflow"
            --env "MLFLOW_TRACKING_URI=$MLFLOW_TRACKING_URI"
            --env "MLFLOW_EXPERIMENT_NAME=$MLFLOW_EXPERIMENT_NAME"
            --env "MLFLOW_WORKSPACE=$MLFLOW_WORKSPACE"
        )
    fi
    policy_file="$(mktemp "${TMPDIR:-/tmp}/openshell-policy.XXXXXX.yaml")"
    sed -e "s|\${MAAS_HOST}|$MAAS_HOST|g" \
        -e "s|\${AGENT_BINARY}|$AGENT_BINARY|g" \
        -e "s|\${KEYCLOAK_HOST}|${KEYCLOAK_HOST:-}|g" \
        -e "s|\${MLFLOW_HOST}|${MLFLOW_HOST:-}|g" \
        -e "s|\${UI_PROXY_BINARY}|$UI_PROXY_BINARY|g" \
        "$policy_template" > "$policy_file"
    if osh sandbox create --name "$SANDBOX_NAME" --from "$image" \
        --provider maas --policy "$policy_file" \
        --env "OPENAI_BASE_URL=$inference_url" "${agent_env_args[@]}" \
        "${tracing_args[@]}" \
        "${ui_env_args[@]}" \
        --detach --no-tty -- "${command_words[@]}"; then
        rc=0
    else
        rc=$?
    fi
    rm -f -- "$policy_file"
    return "$rc"
}

sandbox_verify_openclaw() {
    local config_file rc
    config_file="$(mktemp "${TMPDIR:-/tmp}/openclaw-local-config.XXXXXX.json")"
    jq -n --arg base_url "$(maas_inference_url)" --arg model "$MAAS_MODEL" '{
        agents: {defaults: {model: {primary: ("maas/" + $model)}}},
        models: {providers: {maas: {
            baseUrl: $base_url,
            apiKey: {source: "env", provider: "default", id: "OPENAI_API_KEY"},
            api: "openai-completions",
            models: [{id: $model, name: $model}]
        }}}
    }' > "$config_file"
    printf '+ '
    printf '%q ' "$OPENSHELL_BIN" -g "$GATEWAY" sandbox exec --name "$SANDBOX_NAME" \
        --no-tty -- openclaw --profile local config patch --stdin
    printf '< %q\n' "$config_file"
    if [ "$DRY_RUN" = 0 ]; then
        if "$OPENSHELL_BIN" -g "$GATEWAY" sandbox exec --name "$SANDBOX_NAME" \
            --no-tty -- openclaw --profile local config patch --stdin < "$config_file"; then
            rc=0
        else
            rc=$?
        fi
    else
        rc=0
    fi
    rm -f -- "$config_file"
    [ "$rc" -eq 0 ] || return "$rc"
    osh sandbox exec --name "$SANDBOX_NAME" --no-tty -- \
        openclaw --profile local agent --local --agent main --message \
        "Reply with exactly ${VERIFY_TOKEN}"
}

sandbox_verify_opencode() {
    osh sandbox exec --name "$SANDBOX_NAME" --no-tty -- \
        "$AGENT_BINARY" run --model "openai/$MAAS_MODEL" \
        "Reply with exactly ${VERIFY_TOKEN}"
}

sandbox_exec() {
    case "$VERIFY_MODE" in
        reply-token) sandbox_verify_openclaw ;;
        opencode-reply-token) sandbox_verify_opencode ;;
        *) die "unsupported VERIFY_MODE: $VERIFY_MODE" ;;
    esac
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
        if [ "$AGENT_NAME" = openclaw ]; then
            printf 'WARNING: OpenClaw UI is unauthenticated apart from OpenShell gateway access; keep the forward on 127.0.0.1 and stop it when done (UI_AUTH=proxy was closed as not viable).\n' >&2
        else
            printf 'WARNING: %s UI/API is unauthenticated apart from OpenShell gateway access; keep the forward on 127.0.0.1 and stop it when done.\n' "$AGENT_NAME" >&2
        fi
    fi
    osh forward start "$port" "$SANDBOX_NAME" -d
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
    # Same CLI flow as the live-verified platform script
    # (openshell-openshift providers/configure-maas-provider.sh): render, lint,
    # import the profile, then create the provider with the key from the env.
    local profile_file rc
    profile_file="$(mktemp "${TMPDIR:-/tmp}/openshell-profile.XXXXXX.yaml")"
    sed -e "s|\${MAAS_HOST}|$MAAS_HOST|g" \
        -e "s|\${MAAS_MODEL}|$MAAS_MODEL|g" \
        -e "s|\${AGENT_BINARY}|$AGENT_BINARY|g" \
        "$REPO_DIR/agents/$AGENT/provider-maas.yaml.tmpl" > "$profile_file"
    if osh profile lint -f "$profile_file" && osh profile import -f "$profile_file" &&
        osh_with_key_file provider create --name maas --type maas-openai \
            --credential OPENAI_API_KEY; then
        rc=0
    else
        rc=$?
    fi
    rm -f -- "$profile_file"
    [ "$rc" -eq 0 ] || return "$rc"
    if [ "$TRACING" = mlflow ]; then
        mlflow_provider_create
    fi
}

mlflow_provider_create() {
    local profile_file rc
    profile_file="$(mktemp "${TMPDIR:-/tmp}/openshell-mlflow-profile.XXXXXX.yaml")"
    sed -e "s|\${MLFLOW_HOST}|$MLFLOW_HOST|g" \
        -e "s|\${AGENT_BINARY}|$AGENT_BINARY|g" \
        "$REPO_DIR/agents/$AGENT/provider-mlflow.yaml.tmpl" > "$profile_file"
    if osh profile lint -f "$profile_file" && osh profile import -f "$profile_file" &&
        run_with_credential_file MLFLOW_TRACKING_TOKEN "$MLFLOW_TOKEN_FILE" \
            "$OPENSHELL_BIN" -g "$GATEWAY" provider create --name mlflow \
            --type mlflow-rhoai --credential MLFLOW_TRACKING_TOKEN; then
        rc=0
    else
        rc=$?
    fi
    rm -f -- "$profile_file"
    return "$rc"
}

sandbox_stop() {
    osh sandbox stop "$SANDBOX_NAME"
}

sandbox_start() {
    osh sandbox start "$SANDBOX_NAME"
}

sandbox_delete() {
    osh sandbox delete "$SANDBOX_NAME"
}
