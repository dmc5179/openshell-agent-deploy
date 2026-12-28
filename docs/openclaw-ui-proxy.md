# OpenClaw UI authentication proxy

## Status and evidence

**Closed 2026-12-28: not viable on the pinned OpenClaw version.** The live test (see "Live result
2026-12-28" below) showed that OpenClaw rejects every proxied request because the OpenShell forward
reaches the sandbox from loopback. The UI was dropped; `UI_AUTH=proxy` stays in the repository as
reference only and should not be enabled. Use the embedded agent (`openclaw agent --local`).

This is the local P15 design and implementation. No cluster or Keycloak calls
were made. The image digest and binary path were measured locally with
`skopeo`; the process topology and configuration were code-read from SAW. Live
behavior on RHOAI 3.6 GA OpenShell is **UNVERIFIED**.

The local OpenClaw image could not be queried: both requested `podman run`
commands failed before the container started because rootless Podman tried to
change `/run/user/<uid>/libpod` on a read-only filesystem. Therefore the exact
OpenClaw keys in this image are **UNVERIFIED**. They come from the current SAW
implementation and tests at commit `8706a88f5aa279488626b93f82d0787471f38c84`:

- `gateway.trustedProxies`, `gateway.auth.mode`,
  `gateway.auth.trustedProxy.{userHeader,allowUsers,allowLoopback,deviceAutoApprove}`
  and the requirement to set the mode last are exercised in
  `tests/installer/test_sandbox_ui.py:500-517`.
- SAW records that oauth2-proxy puts Keycloak `preferred_username` in
  `X-Forwarded-Email`, while `X-Forwarded-User` is the Keycloak subject UUID;
  local CLI/TUI clients use `gateway.auth.password`
  (`charts/openshell-saw/files/installer/apply_bom.py:5493-5501`).
- SAW uses PKCE S256, the exact callback path, preferred-username allowlisting,
  user headers and secure cookies in
  `charts/openshell-saw/files/installer/apply_bom.py:5685-5706`.
- SAW trusts only loopback CIDRs and auto-approves UI devices
  (`charts/openshell-saw/values.yaml:288-310`).

The oauth2-proxy v7.9.0 manifest resolved to
`sha256:37c1570c0427e02fc7c947ef2c04e8995b8347b7abc9fcf1dbb4e376a4b221a7`.
Layer inspection found `/bin/oauth2-proxy`, and its local `--help` confirmed
`--client-secret-file`, PKCE, issuer CA, preferred claim, user-header and
allowlist flags. Version 7.9.0 is the SAW version
(`charts/openshell-saw/values.yaml:312-318`).

### Local image check (2026-12-28)

The built image (OpenClaw from the pinned base, oauth2-proxy v7.9.0) was run
locally with `podman run --network none` and dummy secrets:

- `configure-openclaw-trusted-proxy.mjs` followed by `openclaw config validate`
  printed `Config valid`, so the trusted-proxy keys above are accepted by this
  OpenClaw version.
- The gateway serves the static control-UI shell at `/` without identity
  (HTTP 200); authentication is enforced on gateway-authenticated routes and
  the WebSocket upgrade. The live "no identity header" check must therefore
  use the WebSocket or an authenticated route, not `/`.
- **Client attribution is required.** A request from a trusted proxy address
  must carry `X-Forwarded-For` whose resolved client IP is *not* loopback;
  otherwise the gateway answers 403 `proxy_attribution_required`
  ("Proxy client attribution is required", `dist/ingress-attribution-*.mjs`:
  `if(!r||isLoopbackAddress(r))return unattributableProxy(n)`). With
  `X-Forwarded-For: 203.0.113.5` the same request is accepted.
  oauth2-proxy appends the address of the connection it received. If the
  OpenShell forward delivers browser traffic to oauth2-proxy from loopback,
  the gateway rejects every proxied request on this OpenClaw version. If the
  forward arrives from the supervisor pod's address (0.1.3 runs the supervisor
  in a separate pod), attribution works, but oauth2-proxy must then listen on
  the pod interface (`UI_PROXY_BIND=0.0.0.0`). The live test decides which.

The reason for P15 is reproduced in
`docs/live-results-2026-12-23.md:89-94`: gateway-mode CLI calls failed with
`device identity required`, and the fallback used a local embedded agent.

## Design

The proxy is co-located with OpenClaw in the sandbox workload container:

```text
browser -> 127.0.0.1:4180 -> OpenShell forward -> oauth2-proxy:4180
                                                    |
                                                    +-> Keycloak:443
                                                    |
                                                    +-> 127.0.0.1:18789
                                                        OpenClaw gateway
```

This differs from SAW, where oauth2-proxy runs next to `openshell forward
service` outside the sandbox (`charts/openshell-saw/values.yaml:288-296`). The
Kubernetes-driver topology has no SAW VM-side service manager, so co-location
keeps the only trusted hop on loopback and requires no platform-repository
change.

The mode is opt-in with `UI_AUTH=proxy`. The default remains
`openclaw gateway --bind loopback --auth none --port 18789` and forwards port
18789. Proxy mode starts the image wrapper, which:

1. waits for three mode-0600 files on `/sandbox`;
2. writes the trusted-proxy fragment to
   `/sandbox/.openclaw/openclaw.json` without logging secret values;
3. starts OpenClaw on loopback port 18789;
4. starts oauth2-proxy on loopback port 4180 with upstream
   `http://127.0.0.1:18789/`; and
5. stops the other process if either process exits.

The reference fragment is
`agents/openclaw/openclaw-trusted-proxy.json.tmpl`; the renderer is
`agents/openclaw/configure-trusted-proxy.mjs`. It trusts only
`127.0.0.1/32` and `::1/128`, accepts `x-forwarded-email` only for
`UI_ALLOWED_USERS`, allows local password authentication, and auto-approves
only `operator.read` and `operator.write` scopes.

### User access

The supported initial path is the existing laptop-local OpenShell forward:

```console
openshell -g <gateway-name> forward start 4180 openclaw --background
```

Set `UI_EXTERNAL_ORIGIN=http://127.0.0.1:4180`. The Keycloak callback is then
exactly `http://127.0.0.1:4180/oauth2/callback`; cookie security is off only
because the browser-facing endpoint is loopback HTTP, and the cookie is sent
only to laptop loopback. Do not forward port 18789 in proxy mode; the scripts
refuse it.

oauth2-proxy itself binds `127.0.0.1` inside the sandbox. `UI_PROXY_BIND` is an
override only if the pending live test proves that the OpenShell forward cannot
reach sandbox loopback. That reachability is **UNVERIFIED**; leave the default
unchanged until the live test says otherwise.

An HTTPS Service/Route can instead target sandbox port 4180, with
`UI_EXTERNAL_ORIGIN=https://<openclaw-ui-host>`. The cookie becomes secure.
This exposure is **UNVERIFIED** and is not implemented here: a durable Service
and Route belong to the platform layer, and the RHOAI 3.6 Kubernetes driver
must first prove that the workload port can be targeted safely. SAW's analogous
Route terminates TLS and redirects cleartext
(`charts/openshell-saw/templates/route-sandbox-ui.yaml:1-31`).

### Keycloak client

Use a confidential OpenID Connect client with Authorization Code flow, PKCE
S256, no implicit or direct-access grant, and these exact values:

- client ID: `UI_CLIENT_ID` (`<client-id>` in examples);
- valid redirect URI: `${UI_EXTERNAL_ORIGIN}/oauth2/callback`;
- web origin: `${UI_EXTERNAL_ORIGIN}`; and
- an audience mapper that includes `UI_CLIENT_ID` in ID and access tokens.

`DRY_RUN=1 bash scripts/60-ui-proxy.sh --client-template` prints the proposed
client JSON and a print-only `kcadm.sh` command. It never executes `kcadm.sh`.
The audience mapper and Keycloak acceptance of a loopback callback are
**UNVERIFIED** against the lab realm.

oauth2-proxy authenticates the OIDC user and compares `preferred_username`
against its generated allowlist. `UI_ALLOWED_USERS` entries are Keycloak
usernames, not email addresses; each entry is trimmed and lowercased because
this realm's Keycloak usernames are lowercase. OpenClaw independently compares
the resulting `X-Forwarded-Email` against the same normalized list. Because
`--oidc-email-claim=preferred_username` treats a non-email claim as the email
identity, oauth2-proxy also requires
`--insecure-oidc-allow-unverified-email=true`; this does not disable issuer or
TLS verification. The first entry should be the sandbox owner; support users
can be comma-separated. A user who authenticates successfully but is absent
from the list must be denied by oauth2-proxy.

### Network policy

The normal OpenClaw `/usr/bin/node-26` rule remains limited to the MaaS host.
Proxy mode adds exactly one endpoint rule:

```yaml
host: "${KEYCLOAK_HOST}"
port: 443
binaries:
  - /usr/local/bin/oauth2-proxy
```

The source template is `agents/openclaw/policy-egress-keycloak.yaml.tmpl`;
`scripts/30-sandbox-create.sh` prints/applies the equivalent `policy update`
command. OpenShell executable hash pinning means rebuilding oauth2-proxy
requires recreating or updating the sandbox policy before egress will work.

### Secrets and local CLI/TUI

Nothing secret is in the image, tracked configuration, command arguments or
dry-run output. Keep these local source files under gitignored `secrets/` with
mode 0600. Their destination files on the sandbox PVC must also remain mode
0600:

- Keycloak client secret;
- a random oauth2-proxy cookie secret; and
- a separate random OpenClaw gateway password.

`scripts/60-ui-proxy.sh --provision-credentials` streams each source file over
stdin to a mode-0600 destination below `/sandbox/.config/openshell-ui/`. The
wrapper waits up to `UI_SECRET_WAIT_SECONDS` for those files. oauth2-proxy
v7.9.0 has `--client-secret-file` but no `--cookie-secret-file`: the tagged
source declares the former at
[legacy_options.go line 570](https://github.com/oauth2-proxy/oauth2-proxy/blob/v7.9.0/pkg/apis/options/legacy_options.go#L570)
and declares only the value-taking `--cookie-secret` at
[cookie.go line 28](https://github.com/oauth2-proxy/oauth2-proxy/blob/v7.9.0/pkg/apis/options/cookie.go#L28).
Therefore the wrapper must read the cookie secret from its mode-0600 file into
only the proxy process's environment. The shell variable is unset immediately
after launch, and the value is never printed.

The OpenClaw password is written into its mode-0600 config. Based on SAW,
`openclaw agent`, the TUI and other local clients should read that password
from the shared config and connect without device pairing
(`charts/openshell-saw/values.yaml:301-305` and
`charts/openshell-saw/files/installer/apply_bom.py:5499-5501`). This behavior is
**UNVERIFIED** with the pinned OpenClaw 2026.12.1-beta.4 image and is a live-test
acceptance criterion.

If the issuer uses a private CA, set `UI_ISSUER_CA_SOURCE` and
`UI_ISSUER_CA_FILE`; the same stdin path provisions the public CA file and
oauth2-proxy receives `--provider-ca-file`. TLS verification is never disabled.

## Threat notes

- The gateway trusts identity headers from any loopback peer in the sandbox.
  Code running inside the sandbox, including the agent itself, can therefore
  act as the owner. This is accepted because that code already runs as the same
  uid and can read `openclaw.json`; the protected boundary is laptop to
  sandbox, not code within the sandbox.
- Forwarding 18789 directly would bypass oauth2-proxy. Operators must expose
  only 4180 in proxy mode. OpenClaw still rejects a non-loopback proxy source,
  but that is defense in depth, not a substitute for the exposure rule.
- `UI_ALLOWED_USERS` is enforced at both oauth2-proxy and OpenClaw. Header
  trust is limited to loopback, and oauth2-proxy overwrites the authenticated
  headers; browser-supplied identity headers must not be trusted directly.
- Device auto-approval is intentionally limited to read/write operator scopes.
  Any scope expansion needs a security review.
- The client, cookie and gateway secrets persist with the workspace PVC across
  stop/start and disappear when the sandbox PVC is deleted. Every workload in
  the sandbox can read them. Rotation requires replacing the files and
  restarting the sandbox.
- The existing group-writable `$HOME=/sandbox` warning remains P14 work. This
  implementation does not claim that `trustedWritableAncestors` is resolved.
- `UI_AUTH=none` remains intentionally unchanged for compatibility. It is not
  suitable for an externally exposed browser UI.

## Live test plan

All commands below are future operator steps. They were not run for this task.

1. Build and push the image, then confirm inside it that
   `/usr/local/bin/oauth2-proxy --version` reports 7.9.0 and that
   `/usr/local/bin/start-openclaw-ui-proxy` exists. Pass: both checks succeed
   and the final image user is still `sandbox`/the OpenShift-assigned UID.
2. Copy `agent.env.example`, set `UI_AUTH=proxy`, the placeholder issuer and
   client ID, `UI_ALLOWED_USERS` to the owner, and the three source files. Run
   `DRY_RUN=1 bash scripts/60-ui-proxy.sh --client-template`. Have a Keycloak
   administrator create exactly that client and save its secret to the named
   mode-0600 file. Pass: no secret appears in terminal history or output.
3. Run `scripts/30-sandbox-create.sh`. While the wrapper is waiting, run
   `scripts/60-ui-proxy.sh --provision-credentials`; then run
   `scripts/60-ui-proxy.sh --forward`. Pass: the policy contains only MaaS for
   `/usr/bin/node-26` and Keycloak:443 for
   `/usr/local/bin/oauth2-proxy`, and both processes remain running.
4. Open `http://127.0.0.1:4180` manually. Pass: an unauthenticated request
   redirects to the configured Keycloak issuer, the owner returns through the
   exact callback and sees the OpenClaw UI, and no gateway token/pairing prompt
   appears.
5. Sign in as `lab-dev`, which is absent from `UI_ALLOWED_USERS`. Pass:
   oauth2-proxy denies the sign-in; record the exact HTTP status rather than
   assuming it is 403, and OpenClaw receives no accepted session.
6. From sandbox loopback, request gateway port 18789 with no identity headers.
   Pass: OpenClaw rejects the request. Attempt `forward_start "$UI_PORT"` (or
   its operator-facing equivalent) in proxy mode. Pass: the script refuses to
   forward the raw header-trusting gateway port. Also confirm oauth2-proxy
   overwrites a browser-supplied identity header.
7. From `openshell sandbox exec`, run `openclaw agent --message 'Reply with
   exactly UI_PROXY_OK'` and launch the TUI without supplying a token. Pass:
   both use `gateway.auth.password`, avoid `device identity required`, and the
   agent returns `UI_PROXY_OK`.
8. Inspect environment, process arguments, OpenClaw logs, proxy logs and files
   outside the three expected credential/config paths. Pass: no client,
   cookie, gateway or MaaS secret is printed or duplicated; all expected files
   are mode 0600.
9. Stop/start the sandbox. Pass: UI login and the local CLI still work with the
   retained PVC. Delete it. Pass: the workspace PVC and all three credential
   files are gone.
10. Repeat with one denied network target and with Keycloak unavailable. Pass:
    oauth2-proxy can reach only the configured issuer host on 443, fails closed,
    and never disables issuer TLS verification.

## Live result 2026-12-28 (sign-in only, no MaaS turn)

Run on the lab cluster (RHOAI 3.6 GA OpenShell, chart 0.1.3, CLI 0.1.7) with the image built from commit
`ec19575`. oauth2-proxy was bound to `127.0.0.1:4180`; policy egress was Keycloak:443 only, for
`/usr/local/bin/oauth2-proxy`.

| Check | Result |
|---|---|
| Image push by digest, temporary push SA/rolebinding/authfile removed | PASS |
| OCSF shows `ALLOWED /usr/local/bin/oauth2-proxy -> <keycloak>:443 [policy:keycloak]` | PASS |
| `openshell forward start 127.0.0.1:4180` reaches a loopback-bound oauth2-proxy | PASS (the forward arrives from `127.0.0.1` inside the sandbox) |
| Unauthenticated request | PASS: 302 to the issuer, exact callback, PKCE S256 |
| Owner sign-in (`lab-admin`) | Keycloak and oauth2-proxy PASS: `[AuthSuccess] ... email:lab-admin ... PreferredUsername:lab-admin ... id_token:true` |
| Owner reaches the OpenClaw UI | **FAIL**: OpenClaw 403 `proxy_attribution_required` |
| Non-allowlisted user (`lab-dev`) | PASS: `[AuthFailure] Invalid authentication via OAuth2: unauthorized`, HTTP 403 on `/oauth2/callback`; nothing reaches OpenClaw |
| Proxy mode refuses forwarding the raw gateway port | PASS: `ERROR: refusing to forward raw UI_PORT=18789 while UI_AUTH=proxy` |
| `openclaw agent` through the gateway password | not run (blocked by the 403) |

### Blocker: OpenClaw client attribution

OpenClaw (pinned image) accepts trusted-proxy identity only when the proxy connects from loopback
(a pod-interface source is rejected as `trusted_proxy_local_interface_source`) **and** the client IP
resolved from `X-Forwarded-For` is not loopback (`ingress-attribution-*.mjs`). The OpenShell forward
always delivers the browser connection to the sandbox from `127.0.0.1`, so oauth2-proxy forwards
`X-Forwarded-For: 127.0.0.1` and every proxied request is rejected. The design therefore does not work
end to end on this OpenClaw version with OpenShell port forwarding. Options are a design decision and
are tracked in `AGENTS.md` P15.

### Open security question: direct loopback access to the gateway

From inside the sandbox, a WebSocket upgrade to `127.0.0.1:18789` with **no identity headers** was
accepted (HTTP 101). OpenClaw classifies such a connection as `direct-local`, which in trusted-proxy
mode is expected to authenticate with `gateway.auth.password` inside the gateway protocol. So any
process in the sandbox can reach the gateway without passing oauth2-proxy, and protection depends
entirely on OpenClaw's in-protocol password check. Whether an unauthenticated `direct-local` client is
actually refused after the upgrade is **UNVERIFIED**; it was not probed further and needs its own
approved live test. The threat notes above already accept that same-UID code can read the password;
this question is about any other in-sandbox process or binary that does not.
