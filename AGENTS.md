# openshell-agent-deploy: plan and working rules

Local git repo, created 2026-12-18. Not published anywhere yet. This file is the plan of record: update the
status table and the decision log as work lands. `CLAUDE.md` imports this file.

## Goal

Deploy a real AI agent into OpenShell on the RHOAI MaaS cluster, using models from Models-as-a-Service, a
least-privilege sandbox policy, configurable storage and optional Kata isolation. Make it repeatable for
more than one agent.

This repo is the **workload** layer. It does not install OpenShell. It builds on the **platform** repo:

| Layer | Repo | What it owns |
|---|---|---|
| Platform | `~/workspace/redhat-research/openshell-openshift/repo` (public `dmc5179/openshell-openshift`) | Operators, Keycloak clients, OpenShell gateway and dashboard, NetworkPolicy and EgressFirewall, Kata RuntimeClass, validation, teardown |
| Workload (this repo) | `~/workspace/openshell-agent-deploy` | Agent sandbox images, providers (MaaS), sandbox policy, storage profiles, agent lifecycle scripts, agent-level verification |
| Workbench client | `~/workspace/rhoai-workbench-openshell` | RHOAI workbenches that call OpenShell as an external agent (reuses this repo's images, providers and policies) |

Consume the platform repo as a documented prerequisite, pinned by commit in `config/platform.lock`. Don't vendor
or copy its scripts. If this repo needs a platform change (for example a new allowlisted Helm value), make it in
the platform repo.

## What the official docs support (RHOAI 3.6.0)

Sources: `docs/research/rhoai36-openshell-doc-facts.md` (extracted from docs.redhat.com, RHOAI 3.6, fetched
2026-12-18; OKP had no 3.6 OpenShell content) and the agent-sandbox session's findings
`~/workspace/redhat-research/redhat-agent-sandbox/workbench-openshell-storage-findings.md`.

- OpenShell is **Technology Preview** in RHOAI 3.6 ("About OpenShell for agent workloads"). Gateway chart and CLI
  **0.1.3**; dashboard chart 0.1.5 ("OpenShell installation prerequisites").
- One gateway per namespace. A workspace is a gateway resource (members, providers, templates, sandboxes), not a
  namespace. The gateway uses the Kubernetes compute driver; the Agent Sandbox Operator runs the sandbox pods.
- Kata through a RuntimeClass is **experimental** in 3.6 ("OpenShell deployment topology").
- Workspace storage is a PVC per sandbox; the class is chosen with `server.workspaceStorageClass`. Size isn't stated
  in the docs (upstream default 2Gi, `server.workspaceDefaultStorageSize`).
- Providers hold model and service connections and their credentials. No MaaS-specific procedure is documented.
- CLI sign-in is Authorization Code + PKCE from a workstation browser. No non-interactive flow is documented.
- The documented reference agent is **OpenClaw**: "Run OpenClaw in an OpenShell sandbox" points at the Red Hat Data
  Services starter kit, `github.com/red-hat-data-services/agentic-starter-kits`, `agents/openclaw/deployment/README.md`,
  section "Running in an OpenShell Sandbox" (copy in `docs/research/`). The same repo has `Containerfile.openshell`
  recipes for `claude-code`, `codex` and `opencode` (opencode also has `Containerfile.openshell-mlflow`).
- SPIFFE/SPIRE workload identity for sandbox supervisors is optional and experimental. It provisions the socket only;
  it doesn't give agent code an identity.

Upstream-only facts this plan relies on (label them in docs):
- The starter kit's OpenShell path says it was tested on OpenShell **0.1.11**; RHOAI 3.6 ships 0.1.3, and the
  platform repo's interim build is 0.1.7. Version compatibility is the first thing to test.
- The RHOAI installer accepts only `workspaceStorageClass`, `workspaceDefaultStorageSize`, `defaultRuntimeClassName`
  and `sandboxImagePullSecrets` under `server` (platform repo `installer/install.py:72-90`). `allowDriverConfig`, the
  only way to mount an existing PVC or set per-sandbox runtime class, nodeSelector or resources, is rejected.

## Design decisions (open until marked decided)

| ID | Decision | Recommendation | Status |
|---|---|---|---|
| D1 | First agent | OpenClaw (doc-backed, starter kit exists). Second: opencode or claude-code to prove the layout generalises | open |
| D2 | OpenShell build to target | RHOAI 3.6 GA (0.1.3) as primary; ODH 0.1.7 as secondary; record starter-kit 0.1.11 differences | open |
| D3 | Model access | MaaS through an OpenShell provider, so the key stays in the gateway (platform K4 proved "no key inside the sandbox") | open |
| D4 | Storage profiles | See "Storage profiles" below; profile = gateway setting, so different profiles mean different gateways/namespaces | open |
| D5 | Kata | Gateway-wide `defaultRuntimeClassName` (only knob in 3.6); a separate Kata gateway namespace for the Kata profile | open |
| D6 | Image source | Build from the starter kit's `Containerfile.openshell`, pin the base by digest, push to a cluster-pullable registry; mirror for air-gapped later | open |
| D7 | Repo layout | `agents/<name>/` adapters (Containerfile, policy, provider profile, launch command, verify check) plus shared `scripts/` | open |

## Storage profiles (configurable storage)

The platform decides what's possible. Build the profile switch around what each install path allows:

| Profile | How | Works with RHOAI 3.6 installer | Notes |
|---|---|---|---|
| `workspace-pvc` (default) | Gateway `workspaceStorageClass` + `workspaceDefaultStorageSize` | Yes | One PVC per sandbox at `/sandbox`; stop = Suspended keeps it; delete removes it |
| `workspace-pvc-local` | Same, with an LVM Storage (node-local) class | Yes (untested) | Faster, but binds the sandbox to a node |
| `workspace-pvc-rwx` | Same, with an RWX file class (EFS, ODF CephFS) | Yes (untested) | Each sandbox still gets its own PVC; RWX matters only for sharing (next row) |
| `existing-pvc` | Driver config `volumes[]` mounted at `/sandbox` (replaces the workspace PVC; PVC labelled `openshell.ai/sandbox-attachable=true` and `...-workspace=<ws>`) | **No** (`allowDriverConfig` rejected) | Upstream chart only; mark unsupported |
| `ephemeral` | `emptyDir` or generic ephemeral volume | **No** (OpenShell always injects the PVC) | Only possible with plain Agent Sandbox (no OpenShell policy); document as a non-OpenShell variant |

Persistence semantics to document and test per profile: pod restart, `stop`/`start` (Suspended), delete, gateway
upgrade, warm pool (not used by OpenShell 0.1.x). Watch the EBS attach limit (about 26 volumes per m6i node,
agent-sandbox batch1): one PVC per sandbox caps sandboxes per node.

**What the cluster's Agent Sandbox actually supports** (read-only `oc explain`, 2026-12-18: operator
`agent-sandbox-operator.v0.9.0`, `Sandbox` served and stored at `v1beta1`). It lacks three upstream v1.0.15 fields
that the agent-sandbox findings marked as unverified:
- No `Sandbox.spec.persistentVolumeClaimRetentionPolicy` (`whenDeleted: Retain`). Deleting a Sandbox always removes
  its template PVCs. Data survives only through `shutdownPolicy: Retain` (CR kept after `shutdownTime`), Suspended,
  or a pre-created PVC. For OpenShell this changes nothing: the 0.1.x driver sets no retention policy anyway, so
  `delete` removes the workspace PVC and `stop` keeps it.
- No `SandboxTemplate.spec.volumeClaimTemplatesPolicy`, and no `SandboxClaim.spec.volumeClaimTemplates`. A warm-pool
  claim gets storage only from its template. This matters only for the non-OpenShell `ephemeral` variant above.
- Present in 0.9.0: `Sandbox.spec.{podTemplate, volumeClaimTemplates, operatingMode, shutdownPolicy, shutdownTime,
  service}`; `SandboxTemplate.spec.{networkPolicy, networkPolicyManagement, envVarsInjectionPolicy}`;
  `SandboxClaim.spec.lifecycle.{shutdownPolicy, shutdownTime, ttlSecondsAfterFinished}`.
- P8 adds a check: after `openshell sandbox delete`, confirm the workspace PVC is gone, using label
  `agents.x-k8s.io/sandbox-name-hash`.

## Live-test gotchas (from agent-sandbox, 2026-12-19)

Full list with citations: `~/workspace/redhat-research/redhat-agent-sandbox/live-test-gotchas-for-rhoai-workbench.md`
(sections A-H). Claude spot-checked the child-process rule in upstream `network-rules.mdx` at a later tag; recheck at
0.1.3 before P6. The items that change our phases:
- **P6 (policy):** a rule applies to child processes of a listed binary, so a denied-egress probe started by
  OpenClaw/node will be *allowed*. Run the negative probe with `openshell sandbox exec` using a binary not in the rule
  (e.g. `curl`). List the real path (`readlink -f` on node-26). Executables are hash-pinned at first use, so
  updating node in place breaks egress until the sandbox is recreated.
- **P5 (MaaS):** reach MaaS by its public hostname through the provider. The in-cluster maas-api Service is blocked by
  its own NetworkPolicies, and the load balancer by IP fails TLS.
- **P7 (lifecycle):** the driver forces `dnsPolicy: None` (nameserver 127.0.0.53), `restartPolicy: Never`, a
  bootstrap scheduling gate, and rejects a projected service account token in the workload pod. After resume the
  Suspended condition stays True; assert on Ready. Treat repeated "conflict" errors in the controller log on create
  as normal.
- **P8 (storage):** the OpenShell workspace PVC is hard-coded ReadWriteOnce, so `-rwx` through the RHOAI installer
  is an RWO claim on an RWX class and shares nothing (real sharing needs `allowDriverConfig`, upstream chart only).
  `-local`: after resume the pod must land on the same node.
- **Isolation:** OpenShell sandboxes get no Agent Sandbox NetworkPolicy; isolation is the OpenShell proxy plus the
  platform repo's `network/` layer.

## Work plan

Status values: todo, doing, done, blocked, dropped. Cluster phases need Dan's typed approval **and** a GO from the
rhoai-maas session (see "Cluster rules").

| Phase | Work | Acceptance check | Cluster | Status |
|---|---|---|---|---|
| P0 | Create the repo, AGENTS.md, CLAUDE.md, research extracts | Files exist; scrub grep clean | no | done |
| P1 | Pin inputs: platform repo commit, `agentic-starter-kits` commit, agent base image digests (`quay.io/aipcc/base-images/agentic/openclaw` pullability and licence) | `config/platform.lock`, `config/agents.lock`; `skopeo inspect` output saved | no | done |
| P2 | Version-gap study: starter kit (0.1.11) vs 0.1.3 and 0.1.7 CLI/gateway: `sandbox create --from`, `forward start`, provider profile import, `policy update --binary`, default policy file `/etc/openshell/policy.yaml` | `docs/version-gap.md` with upstream file:line or changelog citations | no | done |
| P3 | Agent adapter layout (D7) and config: `agent.env.example` (gateway, workspace, agent, storage profile, runtime class, MaaS model) | `bash -n`, yamllint, `--dry-run` prints planned commands | no | done |
| P4 | Image build and scan: OpenClaw sandbox image from the starter kit recipe, pinned base, SBOM, push target documented | `podman build` succeeds; image runs `openclaw --version`; scan report saved | no | done |
| P5 | MaaS provider: OpenAI-compatible provider profile pointing at the MaaS gateway; key delivered from a Secret, never printed | Provider created on a test gateway; `curl` from inside the sandbox reaches the model without a key in env or files | yes | done (with supervisor CA workaround, 2026-12-23) |
| P6 | Least-privilege policy per agent: egress only to the MaaS host by the resolved binary (`/usr/bin/node-26` for OpenClaw), filesystem per the platform's full example, Landlock hard requirement | Platform `validate.py policy` passes; denied egress to another host returns rc 7 | yes | done (live PASS 2026-12-23 with CA workaround; scripts still need the fixes in docs/live-results-2026-12-23.md) |
| P7 | Lifecycle scripts: build, provider, create sandbox (with storage profile), verify (`OPENCLAW_OK` per the 3.6 doc), stop/start, delete, teardown | Live run passes end to end; teardown leaves no PVCs (label `agents.x-k8s.io/sandbox-name-hash`) | yes | done (live PASS 2026-12-23 with CA workaround; scripts still need the fixes in docs/live-results-2026-12-23.md) |
| P8 | Storage profile matrix (`workspace-pvc`, `-local`, `-rwx`); record which are unsupported and why | Results table with data-survives checks for restart, stop/start, delete | yes | todo |
| P9 | Kata variant: dedicated gateway namespace with `defaultRuntimeClassName` (platform `kata/`) | Platform K4-style checks pass for the agent (VM PID isolation, policy, MaaS) | yes (Kata node) | todo |
| P10 | Observability: agent traces to RHOAI MLflow (opencode `Containerfile.openshell-mlflow` as the model); policy rule for the MLflow endpoint | Trace visible under Observe & monitor > Agent traces | yes | todo |
| P11 | Second agent (opencode or claude-code) using the same adapter layout | Same P7 checks pass with only `agents/<name>/` added | yes | todo |
| P12 | Air-gapped variant: mirror agent images and policy, reuse platform `mirror/` patterns | Install from mirror with egress blocked | yes | todo |
| P13 | Docs, tests, security review (opencode adversarial worker for policy and credential handling), publishing decision | Review findings closed; Dan approves publishing | no | todo |
| P14 | From SAW: decide whether to set OpenClaw `trustedWritableAncestors` for the group-writable `/sandbox` fsGroup volume (SAW's temp-ancestor patch target is gone in OpenClaw 2026.12.1-beta.4); then the trusted-proxy gateway (oauth2-proxy, SAW `charts/openshell-saw/values.yaml:307-310`) | Embedded and gateway modes run with no temp-ancestor warning; gateway UI login works through the proxy | yes | todo |
| P15 | S4 from SAW: OpenClaw web UI behind oauth2-proxy (Keycloak) with OpenClaw `trusted-proxy` auth, replacing the device-identity failure in gateway mode. Local: design, image/config, scripts, offline tests | Live: owner login works; lab-dev status recorded and denied; headerless loopback gateway request rejected; raw UI port forward refused; `openclaw agent` works in gateway mode | yes (live) | closed 2026-12-28, not viable: Keycloak sign-in, allowlist deny and raw-port refusal PASS live, but OpenClaw rejects the proxied UI (403 proxy_attribution_required) because the OpenShell forward arrives from loopback; Dan chose to drop the UI. Opt-in code kept for reference; embedded `openclaw agent --local` remains the supported path |

## Out of scope

Installing or upgrading OpenShell, operators or Keycloak (platform repo). Workbench integration (workbench repo).
Production support claims: OpenShell is Technology Preview and Kata with OpenShell is experimental in 3.6.

## Cluster rules (shared RHOAI MaaS cluster)

- Never change cluster power state. Ask the **rhoai-maas** session for a GO before any cluster change; send START
  and DONE notes with verification. Anything outside the approved batch needs a new GO.
- Set `KUBECONFIG` inline on every `oc`/`helm` call; the shell default points at an expired cluster. Every `helm`
  call needs an explicit `-n`.
- Don't touch: other teams' gateways (`openshell-agy` and its namespaces), `secagent`, `stackrox`, `rhacs-operator`,
  the DSCI, the shared Gateway, `OdhDashboardConfig`, the Kata and GPU nodes outside an approved batch.
- Never approve InstallPlans. Pin the OpenShell CLI with `-g <gateway>`; re-select the previous gateway after login.
- Never run commands that open a browser; use `--print-url` style flows and give Dan the URL.

## Secrets and publishing

- Never print secrets, tokens, passwords or API keys, and never read Secret data. Keep secrets in gitignored
  `secrets/` with mode 0600.
- No real hostnames, IPs, cluster IDs, user names or internal Jira keys in tracked files. Scan with grep and
  gitleaks before any push.
- Commit or push only when Dan asks. Nothing goes to GitHub, Jira or customer docs without Dan's typed approval.

## Conventions

- YAML passes `yamllint -d "{extends: default, rules: {line-length: disable}}"`; shell passes `bash -n` and
  shellcheck.
- Red Hat docs: OKP first, then docs.redhat.com with plain `curl` (say which). Cite doc page and section, or
  upstream file:line at a pinned tag. Label claims documented, upstream or inferred.
- Delegated tasks state a machine-runnable acceptance check and ask for file:line citations.

## Decision log

- 2026-12-18: Repo created as a local git repo, separate from the platform repo (Dan). Plan drafted from RHOAI 3.6
  docs, the agentic-starter-kits OpenClaw recipe and the agent-sandbox storage findings.
- 2026-12-18: P1 pinned the platform, starter-kit and OpenShell revisions plus all agent recipe base images. The
  RHOAI 3.6 image-set source has no CLI digest; this is recorded explicitly rather than inferred.
- 2026-12-18: P3 added the D7 OpenClaw adapter skeleton, shared CLI wrappers, validated profiles and offline-first dry-run lifecycle scripts.
- 2026-12-18: P2 done (`docs/version-gap.md`): no OpenShell CLI syntax change between 0.1.3 and 0.1.11 for the
  OpenClaw recipe; MaaS needs its own imported provider profile; `/usr/bin/node-26` must be confirmed in the
  built image. 0.1.3 conclusions are provisional (Red Hat build adds 187 commits).
- 2026-12-18: P4 built and scanned the pinned OpenClaw image locally, confirmed `/usr/bin/node-26`, and recorded
  the SBOM, scanner coverage limits, vulnerability summary, and manual push procedure in `docs/image-openclaw.md`.
- 2026-12-19: Storage profiles updated for the cluster's Agent Sandbox 0.9.0, which lacks
  `persistentVolumeClaimRetentionPolicy`, `volumeClaimTemplatesPolicy` and claim-level `volumeClaimTemplates`
  (read-only `oc explain`, 2026-12-18). No change for the OpenShell profiles; the `ephemeral` (plain Agent Sandbox)
  variant gets storage only from the template. agent-sandbox session told.
- 2026-12-19: Dan: keep the gateways separate. The workbench repo runs its own test gateway; this repo's P5-P11
  test gateway isn't shared with it.
- 2026-12-19: Added `scripts/05-create-maas-key.sh`: creates a MaaS API key with the user's own OIDC token
  (`POST /maas-api/v1/api-keys`, body `name`/`subscription`/`expiresIn`, per the RHOAI 3.5 MaaS guide and KCS 7150297;
  API keys can't mint keys on 3.5.1+). Finds the subscription that covers `MAAS_MODEL` with a group owner, defaults
  to 30 days, writes `secrets/maas-key.txt` (0600) without printing the key, refuses to overwrite without `--force`,
  and has `--revoke <id>`. The cluster uses external OIDC (realm `agents`), so the user token comes from the
  `oc get-token` exec plugin in the user's kubeconfig.
- 2026-12-23: P5 live (`docs/live-results-2026-12-23.md`). Gateway install, admin sign-in, workspace, MaaS key, provider
  registration and all credential-isolation checks PASS. The chat call FAILS on the RHOAI 3.6 GA chart (0.1.3): the
  supervisor can't verify the MaaS route's cluster-signed certificate (`ssl_verify=19`; `-k` gets 401) and 0.1.3 has
  no supervisor CA setting. Dan stopped the tests after step 1; P6/P7 not run; everything left running until he asks
  for teardown.
- 2026-12-28: P15 local implementation done. Added an opt-in, digest-pinned oauth2-proxy beside OpenClaw, loopback-only
  trusted-proxy configuration, Keycloak/client and credential dry-run helpers, policy/forward integration, offline
  tests and a live test plan. No cluster or Keycloak calls were made; live test pending.
- 2026-12-29: P12 local preparation added digest-preserving agent-image mirroring, the pinned RHOAI 3.6 CLI
  extraction/checksum path, and a pre-populated kubeconform cache mode. No cluster or disconnected live test was run.
