#!/usr/bin/env bash

# All OpenShell CLI syntax lives here so version-specific fixes remain local.

sandbox_create() {
    local image inference_url command_words=()
    image="$(image_reference)"
    inference_url="$(maas_inference_url)"
    read -r -a command_words <<< "$MAIN_COMMAND"
    # VERIFY-0.1.3: confirm --from, --provider, --env, and argument ordering.
    osh sandbox create --name "$SANDBOX_NAME" --detach --from "$image" \
        --provider maas --env "OPENAI_BASE_URL=$inference_url" \
        -- "${command_words[@]}"
}

sandbox_exec() {
    # VERIFY-0.1.3: confirm sandbox exec and OpenClaw noninteractive prompt flags.
    osh sandbox exec "$SANDBOX_NAME" -- openclaw agent --message \
        "Reply with exactly ${VERIFY_TOKEN}"
}

forward_start() {
    # VERIFY-0.1.3: confirm forward argument order and --background.
    osh forward start "$UI_PORT" "$SANDBOX_NAME" --background
}

policy_update() {
    # VERIFY-0.1.3: confirm policy update flags against the RHOAI 3.6 CLI.
    osh policy update "$SANDBOX_NAME" --add-endpoint "${MAAS_HOST}:443" \
        --binary "$AGENT_BINARY" --rule-name maas --wait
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
