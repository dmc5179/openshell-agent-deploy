# Live results, 2026-12-19 and 2026-12-23 (P5)

Shared test cluster: OpenShift with RHOAI **3.5.2** (not 3.6), RHBK 26.6.9, MaaS model `qwen3-8b`. OpenShell
gateway installed from the platform repo (`openshell-openshift/repo` at `a77a184`) with the **RHOAI 3.6 GA image
set** (gateway chart 0.1.3, dashboard chart 0.1.5); the CLI was the 0.1.7 build (no syntax change from 0.1.3,
`docs/version-gap.md`). Dan approved each step; the cluster coordinator session gave a GO, with START/DONE notes.
Host names below are placeholders.

## Results

| Step | Result | Evidence |
|---|---|---|
| A-P5 part 1: gateway install, admin sign-in, workspace | **PASS** (2026-12-19) | Helm releases `openshell` and `openshell-dashboard` Running; only new cluster-scoped objects were the namespace and ClusterRole/ClusterRoleBinding `openshell-node-reader-<ns>` (before/after diff of ClusterRoles, ClusterRoleBindings, SCCs, CRDs, webhooks); browser PKCE sign-in as the realm admin user (role `openshell-admin`); workspace `agent-test` created |
| 0a: MaaS API key by script | **PASS** | `scripts/05-create-maas-key.sh`: subscription found automatically, 30-day key created with the user's own OIDC token, written to `secrets/maas-key.txt` (mode 600, git-ignored); full key found in no log, transcript or shell history |
| Image push for the lifecycle test | **PASS** | Internal registry through `oc port-forward`, 15-minute token from a temporary namespaced ServiceAccount with `registry-editor` (deleted afterwards); ImageStream pinned by digest |
| 1: MaaS provider and chat call from a sandbox | **FAIL** (chat call) | See "Supervisor can't trust the MaaS route CA" |
| 1: credential isolation checks | **PASS** | See "Security checks" |
| 2 (policy), 3 (lifecycle), 4 (workbench gateway) | Not run | Dan stopped the tests after step 1 |

## Supervisor can't trust the MaaS route CA (chart 0.1.3 / RHOAI 3.6 GA)

- The provider registered fine (`providers/configure-maas-provider.sh`; type `maas-openai`), and the probe sandbox
  started with `--provider maas`, `OPENAI_BASE_URL=https://<maas-host>/v1` and a policy allowing only `/usr/bin/curl`
  to `<maas-host>:443`.
- `validate.py maas`: chat completion **failed** (curl exit 52, HTTP 0).
- Sandbox log: `NET:OPEN ALLOWED /usr/bin/curl -> <maas-host>:443 [policy:_provider_maas]`, then `NET:FAIL
  <maas-host>:443` 40 ms later. The policy allowed the request; the upstream connection failed.
- From the supervisor pod: `curl https://<maas-host>/v1/models` → `ssl_verify=19` (self-signed certificate in the
  chain), exit 60. With `-k` → HTTP 401. So the network path works (EgressFirewall allows the MaaS host on 443;
  supervisor NetworkPolicy egress is open). Only TLS trust fails: the MaaS route is signed by the cluster's own ingress
  CA, which the supervisor image doesn't trust.
- Chart 0.1.3 has no `supervisor.network.additionalCaConfigMapName` (it arrives in 0.1.7), and the RHOAI installer's
  custom-CA setting covers only the OIDC issuer. The platform repo's O20 study listed this as "still applies" for
  3.6 GA; this run confirms it live.
- **Consequence:** on a documented RHOAI 3.6 GA install, a sandbox can't reach a MaaS route served with a
  cluster-signed certificate. Ways out (none tried): a publicly trusted certificate on the MaaS route, the 0.1.7
  chart's supervisor CA option (live-tested on 12-10 in the platform repo), or a future chart fix.

## Security checks (all PASS)

- **No service account token in the sandbox:** pod `automountServiceAccountToken: false`, service account
  `openshell-sandbox`, no projected volumes; `/var/run/secrets/kubernetes.io/serviceaccount` doesn't exist in the
  workload container.
- **Even with a token, no Secret access:** `oc auth can-i get secrets --as=system:serviceaccount:<ns>:openshell-sandbox`
  → `no`.
- **Placeholder only:** through `openshell sandbox exec`, `OPENAI_API_KEY` is a 58-character `openshell:resolve:…`
  placeholder. Through a raw `oc exec` it's empty: the supervisor injects it only into processes it starts.
- **No key material:** `validate.py maas` found no real key in the sandbox environment or files; a fixed-string grep
  for the full key over the pod YAML and Sandbox CR YAML found 0 files.
- **Cleanup:** probe sandbox deleted; its PVC and pods are gone (only the gateway's own PVC remains).

## Findings for the scripts

- `oc whoami -t` doesn't return tokens from an exec credential plugin (`oc get-token` with external OIDC).
  `05-create-maas-key.sh` now runs the kubeconfig's exec plugin non-interactively and reads `status.token` from the
  ExecCredential. With external OIDC on this cluster the ID token lasts about 5 minutes; the plugin refreshes it
  from the refresh token.
- The MaaS create response has a `keyPrefix` field (the dashboard's display prefix). The script no longer prints it.
- A namespace made with `oc create namespace` still gets `system:image-pullers`, so sandbox pods can pull from an
  ImageStream in the same namespace.

## Left running (until Dan asks for teardown)

- In the gateway namespace: Helm releases `openshell` and `openshell-dashboard`, PVC `openshell-data-openshell-0`,
  workspace `agent-test`, provider `maas`, ImageStream `openclaw-sandbox`, the platform EgressFirewall and
  NetworkPolicies.
- Cluster-scoped: ClusterRole and ClusterRoleBinding `openshell-node-reader-<ns>`.
- Keycloak test realm (owned by the coordinator session).
- Dan's MaaS key (30 days). Revoke with `scripts/05-create-maas-key.sh --revoke <id>` (id in the session notes).

Teardown needs a fresh START: `helm uninstall` both releases, delete the ClusterRole/ClusterRoleBinding, delete the
namespace, revoke the key; the coordinator deletes the realm.

## Resumed with the supervisor CA workaround (2026-12-23, later the same day)

The gateway now runs a derived supervisor image that trusts the cluster ingress CA (Helm revision 4,
`supervisor.image.*` only; see `docs/supervisor-ca-trust.md`). This stays on until teardown. Results below are
"RHOAI 3.6 GA chart 0.1.3 + supervisor CA workaround".

| Step | Result | Evidence |
|---|---|---|
| W (workaround) | PASS | Server dry-run diff: only `supervisor_image` and its config checksum; gateway 1/1; provider and workspace intact |
| 2 (A-P6 policy) | PASS | Policy `maas_api`: MaaS host:443, `rest`, `enforce`, binaries `[/usr/bin/node-26]`. OpenClaw agent turn replied `OPENCLAW_OK` (`NET:OPEN ALLOWED /usr/bin/node-26(0)`, `HTTP:POST ALLOWED .../llm/qwen3-8b/v1/chat/completions`). Negative: `NET:OPEN [MED] DENIED /usr/bin/bash(0) -> <maas>:443 [reason:transparent_tcp_policy_denied]` |
| 2 security | PASS | No service account token; `OPENAI_API_KEY` is the `openshell:resolve:` placeholder; OpenClaw config holds an env SecretRef, not the key; key in 0 files (pods, Sandbox CR, logs, config); sandbox SA can't read secrets |
| 3 (A-P7 lifecycle) | PASS | Create from the image by digest, `OPENCLAW_OK`, stop (PVC kept), start, file in `/sandbox` and OpenClaw config survived, `OPENCLAW_OK` again, delete; no sandbox PVC or supervisor pod left |

Findings:
- MaaS serves the model at `https://maas.<apps>/llm/qwen3-8b/v1`, not `/v1`. Set `OPENAI_BASE_URL` to that.
- OpenClaw's gateway-mode CLI (`openclaw agent`, `openclaw config patch` against the running gateway) fails with
  "device identity required" even with `--auth none`. OpenClaw also warns that `$HOME=/sandbox` is group-writable
  (OpenShift fsGroup and setgid on the workspace volume). The verification used the embedded agent instead:
  `openclaw --profile local config patch --stdin`, then `openclaw --profile local agent --local --agent main --message ...`.
- OpenClaw config for MaaS: provider `maas` with `baseUrl: "${OPENAI_BASE_URL}"`,
  `apiKey: {source: env, provider: default, id: OPENAI_API_KEY}`, `api: openai-completions`, model `qwen3-8b`.
  The supervisor swaps the placeholder on the wire.
- OpenClaw tries to reach `catalog.openclaw.ai` and `clawhub.ai` at start; policy denies them (`policy_dns_ineligible`).
- CLI 0.1.7 syntax that worked against the 0.1.3 gateway: `sandbox create --name --from --provider --policy --env
  --detach --no-tty -- <cmd>`, `sandbox exec --name <n> --no-tty -- <cmd>` (stdin passes through without a flag),
  `sandbox stop|start|delete <n>`.
