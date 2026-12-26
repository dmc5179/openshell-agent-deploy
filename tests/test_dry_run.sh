#!/usr/bin/env bash
set -euo pipefail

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

printf 'DRY-RUN-OK\n'
