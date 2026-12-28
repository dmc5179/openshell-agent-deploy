# OpenClaw adapter

This adapter follows the pinned starter-kit recipe at commit `56605d6`, in
`agents/openclaw/deployment/`. The upstream README lines 119-182 define the
image-reference create flow, main command, port 18789, resolved
`/usr/bin/node-26` policy binary, and persistent `/sandbox` configuration.

The digest-pinned `Containerfile` preserves the upstream base, policy path, and
`sandbox` user. `scripts/10-build-image.sh` builds it locally and defaults to a
dry run; P4 build evidence and scan results are in `docs/image-openclaw.md`.

The image sets `OPENCLAW_DISABLE_CRON_HOST_EXECUTION=1` so command and script
automations cannot run on the gateway host (from SAW `saw_core.py`). SAW also
patches an older OpenClaw temp-ancestor check for the group-writable `/sandbox`
fsGroup volume (`images/saw-openclaw/patch-temp-ancestors.mjs`). That patch
target does not exist in the pinned OpenClaw 2026.12.1-beta.4. This build's
`trustedWritableAncestors` is limited to package-update temporary workspaces
and cannot configure the log/general temp checker. See
`docs/openclaw-sandbox-permissions.md`.

P15 added an opt-in `UI_AUTH=proxy` image path. **It was closed as not viable on 2026-12-28** (OpenClaw rejects the proxied UI through the OpenShell forward); do not enable it. It runs digest-pinned
oauth2-proxy on port 4180 in front of loopback-only OpenClaw port 18789,
configures OpenClaw trusted-proxy authentication, and preserves the existing
command when proxy mode is off. The allowlist contains lowercased Keycloak
`preferred_username` values, not email addresses. See
`docs/openclaw-ui-proxy.md` for the security model, placeholders and live test
plan.
