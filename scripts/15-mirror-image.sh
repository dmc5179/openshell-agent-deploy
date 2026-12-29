#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/common.sh"

source_image="${1:-${SOURCE_IMAGE:-}}"
mirror_repository="${2:-${MIRROR_REPOSITORY:-}}"
require_vars source_image mirror_repository

case "$mirror_repository" in
    *://* | *@*) die "MIRROR_REPOSITORY must be <mirror-registry>/<repo> without a transport, tag, or digest" ;;
esac
case "${mirror_repository##*/}" in
    *:*) die "MIRROR_REPOSITORY must not include a tag" ;;
esac
case "$mirror_repository" in
    */*) ;;
    *) die "MIRROR_REPOSITORY must include a registry and repository" ;;
esac

case "$source_image" in
    containers-storage:*)
        command -v skopeo >/dev/null 2>&1 || die "skopeo is required to inspect a local image"
        digest="$(skopeo inspect --format '{{.Digest}}' "$source_image")"
        source_reference="$source_image"
        ;;
    *@sha256:*)
        digest="sha256:${source_image##*@sha256:}"
        case "$source_image" in
            *://*) source_reference="$source_image" ;;
            *) source_reference="docker://$source_image" ;;
        esac
        ;;
    *)
        die "source must be digest-pinned; only containers-storage: permits a tag-only source"
        ;;
esac

case "$digest" in
    sha256:????????????????????????????????????????????????????????????????) ;;
    *) die "source did not resolve to a sha256 digest" ;;
esac
case "${digest#sha256:}" in
    *[!0-9a-f]*) die "source sha256 digest must use lowercase hexadecimal characters" ;;
esac

image_reference="${mirror_repository}@${digest}"
run skopeo copy --all --preserve-digests \
    "$source_reference" "docker://$image_reference"
printf 'IMAGE_REFERENCE=%s\n' "$image_reference"
