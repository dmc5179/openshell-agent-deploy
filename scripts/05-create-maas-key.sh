#!/usr/bin/env bash
# 05-create-maas-key.sh: create a Models-as-a-Service (MaaS) API key for a model
# and save it to a 0600 file. The key is never printed.
#
# Method (RHOAI 3.5 docs "Govern LLM access with Models-as-a-Service", KCS 7150297):
#   POST https://<maas-host>/maas-api/v1/api-keys
#   Authorization: Bearer <OpenShift USER token>   (an API key cannot create keys on 3.5.1+)
#   {"name": ..., "subscription": ..., "expiresIn": "30d"}
# The response field "key" holds the plaintext key, shown once
# (upstream opendatahub-io/models-as-a-service maas-api/internal/api_keys/service.go).
#
# Two kubeconfigs:
#   USER_KUBECONFIG  your own login (OIDC exec plugin). Its token creates the key, so
#                    the key belongs to you and your groups must be in the subscription.
#                    If its login has expired, sign in first in your own terminal:
#                      oc --kubeconfig "$USER_KUBECONFIG" whoami
#   KUBECONFIG       read access to MaaSSubscription CRs, used only to find a subscription
#                    that covers the model (skip with MAAS_SUBSCRIPTION=<name>).
#
# Usage: 05-create-maas-key.sh [--dry-run] [--force] [--revoke <key-id>]
# Environment (defaults in brackets):
#   USER_KUBECONFIG     [$KUBECONFIG, else ~/.kube/config]
#   MAAS_MODEL          [qwen3-8b]
#   MAAS_SUBSCRIPTION   [auto: the one subscription covering MAAS_MODEL with a group owner]
#   MAAS_KEY_EXPIRES    [30d]
#   MAAS_KEY_NAME       [openshell-agent-<UTC date>]
#   MAAS_HOST           [maas.<cluster apps domain>]
#   MAAS_CA_FILE        [system trust] CA bundle for the MaaS route
#   MAAS_KEY_FILE       [<repo>/secrets/maas-key.txt]
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"

USER_KUBECONFIG=${USER_KUBECONFIG:-${KUBECONFIG:-$HOME/.kube/config}}
MAAS_MODEL=${MAAS_MODEL:-qwen3-8b}
MAAS_SUBSCRIPTION=${MAAS_SUBSCRIPTION:-}
MAAS_KEY_EXPIRES=${MAAS_KEY_EXPIRES:-30d}
MAAS_KEY_NAME=${MAAS_KEY_NAME:-openshell-agent-$(date -u +%Y%m%d)}
MAAS_HOST=${MAAS_HOST:-}
MAAS_CA_FILE=${MAAS_CA_FILE:-}
MAAS_KEY_FILE=${MAAS_KEY_FILE:-$REPO_DIR/secrets/maas-key.txt}

DRY_RUN=0 FORCE=0 REVOKE_ID=""
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf '==> %s\n' "$*"; }

while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY_RUN=1 ;;
        --force) FORCE=1 ;;
        --revoke) [ $# -ge 2 ] || die "--revoke needs a key id"; REVOKE_ID=$2; shift ;;
        -h|--help) sed -n '2,32p' "$0"; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
    shift
done

for tool in oc jq curl; do command -v "$tool" >/dev/null || die "$tool not found"; done
[[ $MAAS_KEY_EXPIRES =~ ^[0-9]+[dh]$ ]] || die "MAAS_KEY_EXPIRES must look like 30d or 12h"
[[ $MAAS_KEY_NAME =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$ ]] || die "MAAS_KEY_NAME has unsupported characters"
[ -r "$USER_KUBECONFIG" ] || die "USER_KUBECONFIG not readable: $USER_KUBECONFIG"

# --- MaaS host ---------------------------------------------------------------
if [ -z "$MAAS_HOST" ]; then
    domain=$(oc get ingresses.config.openshift.io cluster -o jsonpath='{.spec.domain}' 2>/dev/null) ||
        die "cannot read the apps domain; set MAAS_HOST"
    MAAS_HOST="maas.$domain"
fi
API="https://$MAAS_HOST/maas-api/v1"
curl_tls=()
if [ -n "$MAAS_CA_FILE" ]; then
    [ -r "$MAAS_CA_FILE" ] || die "MAAS_CA_FILE not readable: $MAAS_CA_FILE"
    curl_tls=(--cacert "$MAAS_CA_FILE")
fi

# --- Subscription that covers the model (skipped for --revoke) ---------------
if [ -z "$REVOKE_ID" ] && [ -z "$MAAS_SUBSCRIPTION" ]; then
    mapfile -t subs < <(oc get maassubscriptions.maas.opendatahub.io -A -o json 2>/dev/null | jq -r \
        --arg m "$MAAS_MODEL" '.items[]
          | select(any(.spec.modelRefs[]?; .name == $m))
          | select((.spec.owner.groups // []) | length > 0)
          | .metadata.name')
    case ${#subs[@]} in
        1) MAAS_SUBSCRIPTION=${subs[0]} ;;
        0) die "no MaaSSubscription with a group owner covers $MAAS_MODEL; set MAAS_SUBSCRIPTION" ;;
        *) die "several subscriptions cover $MAAS_MODEL (${subs[*]}); set MAAS_SUBSCRIPTION" ;;
    esac
fi

if [ -z "$REVOKE_ID" ]; then
    say "MaaS API     : $API"
    say "model        : $MAAS_MODEL"
    say "subscription : $MAAS_SUBSCRIPTION"
    say "key name     : $MAAS_KEY_NAME (expires in $MAAS_KEY_EXPIRES)"
    say "key file     : $MAAS_KEY_FILE"
    if [ -e "$MAAS_KEY_FILE" ] && [ -s "$MAAS_KEY_FILE" ] && [ "$FORCE" -ne 1 ]; then
        die "$MAAS_KEY_FILE already has content; pass --force to replace it (the old key stays valid until revoked)"
    fi
fi
if [ "$DRY_RUN" -eq 1 ]; then
    say "dry run: would get a user token from $USER_KUBECONFIG and call ${REVOKE_ID:+DELETE $API/api-keys/$REVOKE_ID}${REVOKE_ID:-POST $API/api-keys}"
    exit 0
fi

# --- User token: kept in a 0600 header file, never on argv or stdout ---------
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
chmod 700 "$work"
token=$(timeout 30 oc --kubeconfig "$USER_KUBECONFIG" whoami -t </dev/null 2>/dev/null) || token=""
if [ -z "$token" ]; then
    # `oc whoami -t` doesn't return tokens from an exec credential plugin (for example
    # `oc get-token` with external OIDC). Run the kubeconfig's exec plugin directly and read
    # status.token from its ExecCredential. With a valid refresh token it needs no browser.
    exec_json=$(oc --kubeconfig "$USER_KUBECONFIG" config view --raw --minify -o json 2>/dev/null |
        jq -c '.users[0].user.exec // empty')
    if [ -n "$exec_json" ]; then
        mapfile -t exec_cmd < <(jq -r '.command, (.args // [])[]' <<<"$exec_json")
        mapfile -t exec_env < <(jq -r '(.env // [])[] | "\(.name)=\(.value)"' <<<"$exec_json")
        token=$(env "${exec_env[@]}" \
            KUBERNETES_EXEC_INFO='{"apiVersion":"client.authentication.k8s.io/v1","kind":"ExecCredential","spec":{"interactive":false}}' \
            timeout 30 "${exec_cmd[@]}" </dev/null 2>/dev/null | jq -r '.status.token // empty') || token=""
    fi
fi
if [ -z "$token" ]; then
    die "no usable token from $USER_KUBECONFIG (login expired?). Sign in in your own terminal first:
  oc --kubeconfig $USER_KUBECONFIG whoami"
fi
( umask 077; printf 'Authorization: Bearer %s\n' "$token" >"$work/auth.hdr" )
unset token

if [ -n "$REVOKE_ID" ]; then
    [[ $REVOKE_ID =~ ^[A-Za-z0-9._-]+$ ]] || die "unexpected key id: $REVOKE_ID"
    code=$(curl -sS "${curl_tls[@]}" -o "$work/resp.json" -w '%{http_code}' -X DELETE \
        -H @"$work/auth.hdr" "$API/api-keys/$REVOKE_ID") || die "revoke request failed"
    [[ $code == 2* ]] || die "revoke returned HTTP $code: $(jq -c '{error,message,code}' "$work/resp.json" 2>/dev/null)"
    say "revoked key $REVOKE_ID (HTTP $code)"
    exit 0
fi

jq -n --arg n "$MAAS_KEY_NAME" --arg s "$MAAS_SUBSCRIPTION" --arg e "$MAAS_KEY_EXPIRES" \
    '{name:$n, description:"OpenShell agent deployment (openshell-agent-deploy)", subscription:$s, expiresIn:$e}' \
    >"$work/body.json"
code=$(curl -sS "${curl_tls[@]}" -o "$work/resp.json" -w '%{http_code}' -X POST \
    -H @"$work/auth.hdr" -H 'Content-Type: application/json' \
    --data-binary @"$work/body.json" "$API/api-keys") || die "create request failed"
if [[ $code != 2* ]]; then
    die "create returned HTTP $code: $(jq -c 'del(.key) | {error,message,code}' "$work/resp.json" 2>/dev/null)"
fi

key=$(jq -r '.key // empty' "$work/resp.json")
[[ $key == sk-oai-* ]] || die "response has no sk-oai- key (fields: $(jq -c 'del(.key) | keys' "$work/resp.json"))"
mkdir -p "$(dirname "$MAAS_KEY_FILE")"
( umask 077; printf '%s' "$key" >"$MAAS_KEY_FILE.tmp" && mv -f "$MAAS_KEY_FILE.tmp" "$MAAS_KEY_FILE" )
chmod 600 "$MAAS_KEY_FILE"
unset key
say "created key: $(jq -c '{id, name, subscription, expiresAt}' "$work/resp.json")"
say "saved to $MAAS_KEY_FILE (mode 600). Revoke later with: $0 --revoke $(jq -r .id "$work/resp.json")"
