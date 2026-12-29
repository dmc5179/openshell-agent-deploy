#!/usr/bin/env bash
set -euo pipefail
unset AGENT IMAGE_REGISTRY

TEST_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd -- "$TEST_DIR/.." && pwd)"
TMP_TEST="$(mktemp -d "${TMPDIR:-/tmp}/openshell-dry-run.XXXXXX")"
trap 'rm -rf -- "$TMP_TEST"' EXIT

MARKER='SECRET_MARKER_MUST_NOT_APPEAR'
KEY_FILE="$TMP_TEST/key"
printf '%s\n' "$MARKER" > "$KEY_FILE"
chmod 600 "$KEY_FILE"

# Derive the test configuration from the public example, then override only placeholders.
cp "$REPO_DIR/agent.env.example" "$TMP_TEST/agent.env"
cat >> "$TMP_TEST/agent.env" <<EOF
KUBECONFIG=/not/contacted/kubeconfig
OPENSHELL_BIN=openshell
GATEWAY=test-gateway
KATA_GATEWAY=test-kata-gateway
WORKSPACE=test-workspace
AGENT=openclaw
STORAGE_PROFILE=workspace-pvc
RUNTIME_PROFILE=runc
MAAS_BASE_URL=https://maas.example.invalid
MAAS_MODEL=test-model
MAAS_KEY_FILE=$KEY_FILE
IMAGE_REGISTRY=registry.example.invalid/test
EOF

OUTPUT="$TMP_TEST/output"
: > "$OUTPUT"
for script in "$REPO_DIR"/scripts/[123459]0-*.sh; do
    DRY_RUN=1 ENV_FILE="$TMP_TEST/agent.env" bash "$script" >> "$OUTPUT" 2>&1
done

MIRROR_OUTPUT="$TMP_TEST/mirror-output"
DRY_RUN=1 bash "$REPO_DIR/scripts/15-mirror-image.sh" \
    'quay.io/example/agent@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' \
    'mirror.example.invalid/agents/openclaw-sandbox' > "$MIRROR_OUTPUT"
rg -F 'skopeo copy --all --preserve-digests' "$MIRROR_OUTPUT" >/dev/null || {
    printf 'FAIL: mirror dry-run omitted digest-preserving skopeo copy\n' >&2
    exit 1
}
rg -F 'IMAGE_REFERENCE=mirror.example.invalid/agents/openclaw-sandbox@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' \
    "$MIRROR_OUTPUT" >/dev/null || {
    printf 'FAIL: mirror dry-run omitted the destination digest reference\n' >&2
    exit 1
}
if DRY_RUN=1 bash "$REPO_DIR/scripts/15-mirror-image.sh" \
    'quay.io/example/agent:latest' 'mirror.example.invalid/agents/agent' >/dev/null 2>&1; then
    printf 'FAIL: mirror helper accepted a non-local tag-only source\n' >&2
    exit 1
fi

CLI_STUB="$TMP_TEST/openshell"
printf '#!/usr/bin/env bash\nexit 0\n' > "$CLI_STUB"
chmod 0755 "$CLI_STUB"
CLI_STUB_SHA256="$(sha256sum "$CLI_STUB" | cut -d ' ' -f 1)"
OPENSHELL_BIN="$CLI_STUB" OPENSHELL_BIN_SHA256="$CLI_STUB_SHA256" \
    bash -c '. "$1/scripts/lib/common.sh"; verify_openshell_binary' checksum-test "$REPO_DIR"
if OPENSHELL_BIN="$CLI_STUB" \
    OPENSHELL_BIN_SHA256=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
    bash -c '. "$1/scripts/lib/common.sh"; verify_openshell_binary' \
        checksum-test "$REPO_DIR" >/dev/null 2>&1; then
    printf 'FAIL: OpenShell CLI checksum mismatch was accepted\n' >&2
    exit 1
fi

if rg '^\+ .*openshell ' "$OUTPUT" | rg -v -- ' -g ' >/dev/null; then
    printf 'FAIL: an OpenShell command omitted -g\n' >&2
    exit 1
fi
[ "$(rg -c '^\+ openshell -g ' "$OUTPUT")" -gt 0 ] || {
    printf 'FAIL: no OpenShell dry-run commands found\n' >&2
    exit 1
}
! rg -F "$MARKER" "$OUTPUT" >/dev/null || {
    printf 'FAIL: secret file content was printed\n' >&2
    exit 1
}
rg -F 'OPENAI_BASE_URL=https://maas.example.invalid/llm/test-model/v1' "$OUTPUT" >/dev/null || {
    printf 'FAIL: MaaS model inference URL missing from dry-run output\n' >&2
    exit 1
}
! rg -F 'OPENAI_BASE_URL=https://maas.example.invalid/v1' "$OUTPUT" >/dev/null || {
    printf 'FAIL: dry-run output contains bare MaaS host /v1 URL\n' >&2
    exit 1
}
rg -F 'forward start 18789 openclaw -d' "$OUTPUT" >/dev/null || {
    printf 'FAIL: default UI forward no longer targets OpenClaw directly\n' >&2
    exit 1
}
CREATE_LINE="$(rg 'sandbox create --name openclaw' "$OUTPUT" | head -n 1)"
for expected in '--policy' '--no-tty' '-- openclaw'; do
    rg -F -- "$expected" <<< "$CREATE_LINE" >/dev/null || {
        printf 'FAIL: sandbox create dry-run omitted %s\n' "$expected" >&2
        exit 1
    }
done
rg -F 'agent --local --agent main' "$OUTPUT" >/dev/null || {
    printf 'FAIL: verify dry-run does not use the embedded local agent\n' >&2
    exit 1
}
rg -F 'sandbox exec --name openclaw --no-tty -- openclaw --profile local config patch --stdin' \
    "$OUTPUT" >/dev/null || {
    printf 'FAIL: verify dry-run does not stream the local profile patch over stdin\n' >&2
    exit 1
}
rg -F 'openclaw gateway --bind loopback --auth none --port 18789 --allow-unconfigured' "$OUTPUT" >/dev/null || {
    printf 'FAIL: default OpenClaw command changed\n' >&2
    exit 1
}
rg -F 'WARNING: OpenClaw UI is unauthenticated apart from OpenShell gateway access' "$OUTPUT" >/dev/null || {
    printf 'FAIL: default unauthenticated UI warning is missing\n' >&2
    exit 1
}

for secret_name in client cookie gateway; do
    printf '%s-%s\n' "$MARKER" "$secret_name" > "$TMP_TEST/$secret_name-secret"
    chmod 600 "$TMP_TEST/$secret_name-secret"
done
cat >> "$TMP_TEST/agent.env" <<EOF
UI_AUTH=proxy
KEYCLOAK_ISSUER=https://keycloak.example.invalid/realms/agents
UI_EXTERNAL_ORIGIN=https://openclaw-ui.example.invalid
UI_CLIENT_ID=openclaw-ui
UI_ALLOWED_USERS=owner.example
UI_CLIENT_SECRET_SOURCE=$TMP_TEST/client-secret
UI_COOKIE_SECRET_SOURCE=$TMP_TEST/cookie-secret
UI_GATEWAY_PASSWORD_SOURCE=$TMP_TEST/gateway-secret
EOF

PROXY_OUTPUT="$TMP_TEST/proxy-output"
: > "$PROXY_OUTPUT"
for script in 30-sandbox-create.sh 40-verify.sh 60-ui-proxy.sh; do
    DRY_RUN=1 ENV_FILE="$TMP_TEST/agent.env" \
        bash "$REPO_DIR/scripts/$script" >> "$PROXY_OUTPUT" 2>&1
done

for expected in \
    '/usr/local/bin/start-openclaw-ui-proxy' \
    'KEYCLOAK_ISSUER=https://keycloak.example.invalid/realms/agents' \
    'UI_COOKIE_SECURE=true' \
    'UI_PROXY_BIND=127.0.0.1' \
    '--policy' \
    'forward start 4180 openclaw -d' \
    'https://openclaw-ui.example.invalid/oauth2/callback' \
    'oauth2-proxy-audience' \
    '(content redacted)'; do
    rg -F -- "$expected" "$PROXY_OUTPUT" >/dev/null || {
        printf 'FAIL: proxy dry-run output omitted %s\n' "$expected" >&2
        exit 1
    }
done

if SANDBOX_NAME=12345678901234567890 \
    bash -c '. "$1/scripts/lib/common.sh"; validate_sandbox_name' \
    sandbox-name-test "$REPO_DIR" > "$TMP_TEST/long-name-output" 2>&1; then
    printf 'FAIL: a 20-character SANDBOX_NAME was accepted\n' >&2
    exit 1
fi
rg -F 'SANDBOX_NAME must be at most 19 characters' "$TMP_TEST/long-name-output" >/dev/null || {
    printf 'FAIL: long sandbox-name rejection did not explain the failure\n' >&2
    exit 1
}

if UI_AUTH=proxy UI_PORT=18789 UI_PROXY_PORT=4180 \
    bash -c '. "$1/scripts/lib/common.sh"; . "$1/scripts/lib/openshell.sh"; forward_start "$UI_PORT"' \
    ui-forward-test "$REPO_DIR" > "$TMP_TEST/raw-forward-output" 2>&1; then
    printf 'FAIL: proxy mode accepted a raw UI_PORT forward\n' >&2
    exit 1
fi
rg -F 'refusing to forward raw UI_PORT=18789 while UI_AUTH=proxy' \
    "$TMP_TEST/raw-forward-output" >/dev/null || {
    printf 'FAIL: raw UI_PORT refusal did not explain the failure\n' >&2
    exit 1
}
! rg -F "$MARKER" "$PROXY_OUTPUT" >/dev/null || {
    printf 'FAIL: UI credential content was printed\n' >&2
    exit 1
}
[ "$(rg -c 'content redacted' "$PROXY_OUTPUT")" -eq 3 ] || {
    printf 'FAIL: proxy plan did not upload exactly three credential files\n' >&2
    exit 1
}

sed 's|^UI_EXTERNAL_ORIGIN=.*|UI_EXTERNAL_ORIGIN=http://127.0.0.1:4180|' \
    "$TMP_TEST/agent.env" > "$TMP_TEST/loopback.env"
DRY_RUN=1 ENV_FILE="$TMP_TEST/loopback.env" \
    bash "$REPO_DIR/scripts/30-sandbox-create.sh" > "$TMP_TEST/loopback-output" 2>&1
for expected in \
    'UI_EXTERNAL_ORIGIN=http://127.0.0.1:4180' \
    'UI_COOKIE_SECURE=false'; do
    rg -F "$expected" "$TMP_TEST/loopback-output" >/dev/null || {
        printf 'FAIL: loopback proxy output omitted %s\n' "$expected" >&2
        exit 1
    }
done

CONFIG_HOME="$TMP_TEST/config-home"
mkdir -p "$CONFIG_HOME/.openclaw"
cat > "$CONFIG_HOME/.openclaw/openclaw.json" <<'EOF'
{
  "gateway": {
    "auth": {"mode": "token", "token": "stale", "staleKey": true}
  }
}
EOF
HOME="$CONFIG_HOME" \
UI_ALLOWED_USERS=' Owner.Example , SUPPORT ' \
UI_EXTERNAL_ORIGIN=https://openclaw-ui.example.invalid \
UI_GATEWAY_PASSWORD_FILE="$TMP_TEST/gateway-secret" \
    node "$REPO_DIR/agents/openclaw/configure-trusted-proxy.mjs"
jq -e '
    .gateway.auth.mode == "trusted-proxy" and
    .gateway.auth.trustedProxy.userHeader == "x-forwarded-email" and
    .gateway.auth.trustedProxy.allowUsers == ["owner.example", "support"] and
    .gateway.auth.trustedProxy.deviceAutoApprove.scopes == ["operator.read", "operator.write"] and
    .gateway.trustedProxies == ["127.0.0.1/32", "::1/128"] and
    .gateway.controlUi.allowedOrigins == ["https://openclaw-ui.example.invalid"] and
    (.gateway.auth | keys | sort) == ["mode", "password", "trustedProxy"]
' "$CONFIG_HOME/.openclaw/openclaw.json" >/dev/null || {
    printf 'FAIL: trusted-proxy config renderer produced unexpected JSON\n' >&2
    exit 1
}
[ "$(stat -c '%a' "$CONFIG_HOME/.openclaw/openclaw.json")" = 600 ] || {
    printf 'FAIL: trusted-proxy config is not mode 0600\n' >&2
    exit 1
}
! rg '^export OAUTH2_PROXY_COOKIE_SECRET=' \
    "$REPO_DIR/agents/openclaw/start-ui-proxy.sh" >/dev/null || {
    printf 'FAIL: cookie secret would leak into the OpenClaw environment\n' >&2
    exit 1
}
rg 'OAUTH2_PROXY_COOKIE_SECRET=.*oauth2-proxy' \
    "$REPO_DIR/agents/openclaw/start-ui-proxy.sh" >/dev/null || {
    printf 'FAIL: cookie secret is not scoped to the oauth2-proxy child\n' >&2
    exit 1
}
rg -F 'mktemp "${TMPDIR:-/tmp}/openclaw-ui-allowed-users.XXXXXX"' \
    "$REPO_DIR/agents/openclaw/start-ui-proxy.sh" >/dev/null || {
    printf 'FAIL: allowed-users file is not created with mktemp\n' >&2
    exit 1
}
rg -F -- '--http-address="${UI_PROXY_BIND:-127.0.0.1}:${UI_PROXY_PORT}"' \
    "$REPO_DIR/agents/openclaw/start-ui-proxy.sh" >/dev/null || {
    printf 'FAIL: oauth2-proxy does not default to sandbox loopback\n' >&2
    exit 1
}

for unsupported in ephemeral existing-pvc; do
    sed "s/^STORAGE_PROFILE=.*/STORAGE_PROFILE=$unsupported/" \
        "$TMP_TEST/agent.env" > "$TMP_TEST/unsupported.env"
    if DRY_RUN=1 ENV_FILE="$TMP_TEST/unsupported.env" \
        bash "$REPO_DIR/scripts/30-sandbox-create.sh" >/dev/null 2>&1; then
        printf 'FAIL: unsupported storage profile accepted: %s\n' "$unsupported" >&2
        exit 1
    fi
done

sed 's|^MAAS_BASE_URL=.*|MAAS_BASE_URL=https://maas.example.invalid/v1|' \
    "$TMP_TEST/agent.env" > "$TMP_TEST/bad-url.env"
if DRY_RUN=1 ENV_FILE="$TMP_TEST/bad-url.env" \
    bash "$REPO_DIR/scripts/30-sandbox-create.sh" >/dev/null 2>&1; then
    printf 'FAIL: MAAS_BASE_URL containing a path was accepted\n' >&2
    exit 1
fi

sed 's/^MAAS_MODEL=.*/MAAS_MODEL=bad\/model/' \
    "$TMP_TEST/agent.env" > "$TMP_TEST/bad-model.env"
if DRY_RUN=1 ENV_FILE="$TMP_TEST/bad-model.env" \
    bash "$REPO_DIR/scripts/30-sandbox-create.sh" >/dev/null 2>&1; then
    printf 'FAIL: invalid MAAS_MODEL was accepted\n' >&2
    exit 1
fi

sed "s|^KEYCLOAK_ISSUER=.*|KEYCLOAK_ISSUER='https://keycloak.example.invalid/bad path'|" \
    "$TMP_TEST/agent.env" > "$TMP_TEST/bad-issuer.env"
if DRY_RUN=1 ENV_FILE="$TMP_TEST/bad-issuer.env" \
    bash "$REPO_DIR/scripts/30-sandbox-create.sh" > "$TMP_TEST/bad-issuer-output" 2>&1; then
    printf 'FAIL: KEYCLOAK_ISSUER containing whitespace was accepted\n' >&2
    exit 1
fi
rg -F 'KEYCLOAK_ISSUER must be an HTTPS URL with a DNS host and no whitespace' \
    "$TMP_TEST/bad-issuer-output" >/dev/null || {
    printf 'FAIL: bad issuer rejection did not explain the failure\n' >&2
    exit 1
}

# The second adapter must use the same create/provider interface while
# selecting its own policy binary and non-interactive verification command.
sed -e 's/^AGENT=.*/AGENT=opencode/' \
    -e '/^UI_AUTH=/d' \
    "$TMP_TEST/agent.env" > "$TMP_TEST/opencode.env"
OPENCODE_OUTPUT="$TMP_TEST/opencode-output"
for script in 30-sandbox-create.sh 40-verify.sh; do
    DRY_RUN=1 ENV_FILE="$TMP_TEST/opencode.env" \
        bash "$REPO_DIR/scripts/$script" >> "$OPENCODE_OUTPUT" 2>&1
done
OPENCODE_CREATE_LINE="$(rg 'sandbox create --name opencode' "$OPENCODE_OUTPUT" | head -n 1)"
for expected in \
    '--provider maas' \
    'OPENAI_BASE_URL=https://maas.example.invalid/llm/test-model/v1' \
    'OPENCODE_CONFIG_CONTENT=' \
    '-- opencode serve --hostname 127.0.0.1 --port 4096'; do
    rg -F -- "$expected" <<< "$OPENCODE_CREATE_LINE" >/dev/null || {
        printf 'FAIL: OpenCode create dry-run omitted %s\n' "$expected" >&2
        exit 1
    }
done
jq -e '
    .provider.openai.options.baseURL == "{env:OPENAI_BASE_URL}" and
    .provider.openai.options.apiKey == "{env:OPENAI_API_KEY}" and
    .provider.openai.models."${MAAS_MODEL}".name == "${MAAS_MODEL}" and
    .enabled_providers == ["openai"]
' "$REPO_DIR/agents/opencode/opencode-maas.json.tmpl" >/dev/null || {
    printf 'FAIL: OpenCode MaaS config does not use environment references\n' >&2
    exit 1
}
OPENCODE_VERIFY_LINE="$(rg 'sandbox exec --name opencode' "$OPENCODE_OUTPUT" | head -n 1)"
for expected in \
    '--no-tty -- /usr/local/bin/opencode run' \
    '--model openai/test-model' \
    'OPENCODE_OK'; do
    rg -F -- "$expected" <<< "$OPENCODE_VERIFY_LINE" >/dev/null || {
        printf 'FAIL: OpenCode verify dry-run omitted %s\n' "$expected" >&2
        exit 1
    }
done
sed -e 's|${MAAS_HOST}|maas.example.invalid|g' \
    -e 's|${AGENT_BINARY}|/usr/local/bin/opencode|g' \
    "$REPO_DIR/agents/opencode/policy-egress-maas.yaml.tmpl" > "$TMP_TEST/opencode-policy.yaml"
rg -F 'path: "/usr/local/bin/opencode"' "$TMP_TEST/opencode-policy.yaml" >/dev/null || {
    printf 'FAIL: rendered OpenCode policy omitted its native binary\n' >&2
    exit 1
}

# Agent-side tracing is opt-in: it adds one provider, bounded host egress, and
# non-secret configuration. The token remains a provider-resolved placeholder.
cat >> "$TMP_TEST/opencode.env" <<EOF
TRACING=mlflow
MLFLOW_TRACKING_URI=https://mlflow.example.invalid/mlflow
MLFLOW_EXPERIMENT_NAME=test-agent-traces
MLFLOW_WORKSPACE=test-workspace
MLFLOW_TOKEN_FILE=$TMP_TEST/mlflow-token
EOF
printf '%s-mlflow\n' "$MARKER" > "$TMP_TEST/mlflow-token"
chmod 600 "$TMP_TEST/mlflow-token"
TRACING_OUTPUT="$TMP_TEST/tracing-output"
for script in 20-provider.sh 30-sandbox-create.sh; do
    DRY_RUN=1 ENV_FILE="$TMP_TEST/opencode.env" \
        bash "$REPO_DIR/scripts/$script" >> "$TRACING_OUTPUT" 2>&1
done
for expected in \
    'provider create --name mlflow --type mlflow-rhoai --credential MLFLOW_TRACKING_TOKEN' \
    'MLFLOW_TRACKING_TOKEN=<redacted>' \
    '--provider mlflow' \
    'TRACING=mlflow' \
    'MLFLOW_TRACKING_URI=https://mlflow.example.invalid/mlflow' \
    'MLFLOW_EXPERIMENT_NAME=test-agent-traces' \
    'MLFLOW_WORKSPACE=test-workspace' \
    '@mlflow/opencode'; do
    rg -F -- "$expected" "$TRACING_OUTPUT" >/dev/null || {
        printf 'FAIL: MLflow tracing dry-run omitted %s\n' "$expected" >&2
        exit 1
    }
done
! rg -F "$MARKER-mlflow" "$TRACING_OUTPUT" >/dev/null || {
    printf 'FAIL: MLflow token content was printed\n' >&2
    exit 1
}
# OpenClaw has no trace exporter, so TRACING=mlflow must be refused for it.
cp "$TMP_TEST/agent.env" "$TMP_TEST/openclaw-tracing.env"
rg '^(TRACING|MLFLOW_)' "$TMP_TEST/opencode.env" >> "$TMP_TEST/openclaw-tracing.env"
printf "UI_AUTH=none\n" >> "$TMP_TEST/openclaw-tracing.env"
if DRY_RUN=1 ENV_FILE="$TMP_TEST/openclaw-tracing.env" \
    bash "$REPO_DIR/scripts/30-sandbox-create.sh" > "$TMP_TEST/openclaw-tracing.out" 2>&1; then
    printf 'FAIL: TRACING=mlflow accepted for openclaw\n' >&2
    exit 1
fi
rg -F 'not supported for openclaw' "$TMP_TEST/openclaw-tracing.out" >/dev/null || {
    cat "$TMP_TEST/openclaw-tracing.out" >&2
    printf 'FAIL: openclaw tracing refusal had the wrong reason\n' >&2
    exit 1
}
# The tracing provider is POST-only: no GET/OPTIONS for the tracing credential.
for tmpl in "$REPO_DIR"/agents/*/provider-mlflow.yaml.tmpl; do
    ! rg 'method: (GET|OPTIONS)' "$tmpl" >/dev/null || {
        printf 'FAIL: %s allows more than POST\n' "$tmpl" >&2
        exit 1
    }
done
TRACING_POLICY="$TMP_TEST/tracing-policy.yaml"
sed -e 's|${MAAS_HOST}|maas.example.invalid|g' \
    -e 's|${MLFLOW_HOST}|mlflow.example.invalid|g' \
    -e 's|${AGENT_BINARY}|/usr/local/bin/opencode|g' \
    "$REPO_DIR/agents/opencode/policy-egress-maas-mlflow.yaml.tmpl" > "$TRACING_POLICY"
jq -n --rawfile policy "$TRACING_POLICY" '$policy' >/dev/null
rg -F 'host: "mlflow.example.invalid"' "$TRACING_POLICY" >/dev/null || {
    printf 'FAIL: tracing policy omitted the MLflow host\n' >&2
    exit 1
}
[ "$(rg -c 'path: "/usr/local/bin/opencode"' "$TRACING_POLICY")" -eq 2 ] || {
    printf 'FAIL: tracing policy is not restricted to the OpenCode binary\n' >&2
    exit 1
}
! rg -F -- '--provider mlflow' "$OUTPUT" >/dev/null || {
    printf 'FAIL: default tracing-off path attached the MLflow provider\n' >&2
    exit 1
}

printf 'DRY-RUN-OK\n'
