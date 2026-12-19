#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/common.sh"

requested_agent="${AGENT:-}"
requested_registry="${IMAGE_REGISTRY:-}"
env_file="${ENV_FILE:-$REPO_DIR/agent.env}"
if [ -r "$env_file" ]; then
    # Build needs only public adapter/image settings; it never reads MAAS_KEY_FILE.
    # shellcheck disable=SC1090
    . "$env_file"
fi
AGENT="${requested_agent:-${AGENT:-openclaw}}"
IMAGE_REGISTRY="${requested_registry:-${IMAGE_REGISTRY:-}}"
agent_file="$REPO_DIR/agents/$AGENT/agent.conf"
[ -r "$agent_file" ] || die "agent adapter is not readable: $agent_file"
# shellcheck disable=SC1090
. "$agent_file"
require_vars AGENT_NAME IMAGE_REPO BASE_IMAGE IMAGE_REGISTRY
[ "$AGENT" = "$AGENT_NAME" ] || die "AGENT does not match adapter AGENT_NAME"

base_digest="${BASE_IMAGE##*@sha256:}"
[ "$base_digest" != "$BASE_IMAGE" ] || die "BASE_IMAGE must be pinned by sha256 digest"
base_short="${base_digest:0:12}"

if git -C "$REPO_DIR" rev-parse --verify HEAD >/dev/null 2>&1; then
    repo_revision="$(git -C "$REPO_DIR" rev-parse --short=12 HEAD)"
else
    repo_revision=unborn
fi
if [ -n "$(git -C "$REPO_DIR" status --porcelain)" ]; then
    repo_state=dirty
else
    repo_state=clean
fi

IMAGE_TAG="${base_short}-${repo_revision}-${repo_state}"
IMAGE_REFERENCE="${IMAGE_REGISTRY%/}/${IMAGE_REPO}:${IMAGE_TAG}"
export IMAGE_TAG IMAGE_REFERENCE

build_command=(
    podman build
    --platform linux/amd64
    -t "$IMAGE_REFERENCE"
    -f "$REPO_DIR/agents/$AGENT/Containerfile"
    "$REPO_DIR/agents/$AGENT"
)

if [ "$DRY_RUN" = 1 ]; then
    printf 'DRY-RUN: image tag %s (base digest + repository state)\n' "$IMAGE_TAG"
    print_command "${build_command[@]}"
    exit 0
fi

run "${build_command[@]}"
printf 'IMAGE_REFERENCE=%s\n' "$IMAGE_REFERENCE"
