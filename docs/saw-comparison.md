# Secure Agent Workspace (SAW) compared with our OpenShell repos

Date: 2026-12-26. SAW at commit `8706a88f` (2026-12-24),
`github.com/validatedpatterns-sandbox/secure-agent-workspace`. Read from source only; SAW was not deployed.

Our repos compared here:

- **Platform:** `dmc5179/openshell-openshift`. Installs an OpenShell gateway with the RHOAI 3.6 GA images,
  plus Keycloak, network, air-gap and Kata runbooks.
- **Agent:** `dmc5179/openshell-agent-deploy`. Deploys agents (OpenClaw) into OpenShell sandboxes with RHOAI MaaS
  models.
- **Workbench:** `dmc5179/rhoai-workbench-openshell`. Lets RHOAI workbenches create and use OpenShell sandboxes.

## Summary

- SAW is a per-user **agent workspace platform** (NVIDIA's Secure Agent Workspace reference design as a Red Hat
  Validated Pattern). It covers the agent use case much more broadly than our agent repo: VM, container and Kata
  backends, governance, Vault, OCSF audit, Developer Hub self-service, more agents and inference providers.
- SAW does **not** cover the **RHOAI workbench** use case. It has no Notebook, workbench image, SDK client or
  workload identity path. It subscribes the OpenShift AI operator but nothing in the repo uses it.
- SAW runs **its own OpenShell builds** (0.1.10-rhaiv.0 from `opendatahub-io/openshell` source plus carry patches,
  on `quay.io/opendatahub` base images) and the **upstream Agent Sandbox** controller. It doesn't use the
  RHOAI 3.6 GA OpenShell images or installer. Our repos stay on the Red Hat delivered components.
- SAW has the **same private-CA limit** for inference endpoints that we hit (keyed custom endpoints need a publicly
  trusted certificate). Our derived supervisor image workaround (RHAIRFE-4150) is verified only on our side.
- SAW installs a large operator set by default. Most can be removed with Validated Patterns overrides, but there's
  no single "minimal" profile, and running without OpenShift Virtualization isn't a documented path.

## Coverage

| Area | SAW | RHOAI workbench | Running agents | Our repos |
|---|---|---|---|---|
| Platform | OpenShift 4.22+, OVN-Kubernetes, cluster-admin; Argo CD from your fork, or a Make quickstart (one VM workspace) | — | ✅ | Helm installer (platform repo) plus a GitOps draft |
| OpenShell source | Own builds: `opendatahub-io/openshell` 0.1.10-rhaiv.0 plus patches (`openshell-*-carry/`) | ❌ | ✅ unsupported builds | RHOAI 3.6 GA images (0.1.3) |
| Agent Sandbox | Upstream controller from `registry.k8s.io` (`charts/agent-sandbox`) | — | ✅ | Red Hat build of Agent Sandbox (RHOAI prerequisite) |
| OpenShift AI | `rhods-operator` subscribed (fast); no DSC, dashboard, Notebook or MaaS use | ❌ | — | Core of both use cases |
| Workbench integration | None | ❌ | — | Notebook manifests, `wb_openshell` library, federated-JWT workload identity; live P6 PASS |
| Backends | VM per user (OpenShift Virtualization, default), container, Kata | — | ✅ | Container; Kata Notebook tested; agent Kata variant planned |
| Agents | OpenClaw, NemoClaw, opencode; harness bundles (skills, MCP, tools) | — | ✅ broader | OpenClaw (live PASS) |
| Identity | RHBK; users from `overrides/saw-users.yaml`; redirect registrar; membership; 24 h tokens | ❌ no workload identity | ✅ | Per-gateway clients; federated JWT for workbenches |
| Inference | NVIDIA Build (default), Gemini, Anthropic, OpenAI, OpenRouter, Ollama, custom OpenAI-compatible | ❌ no MaaS | ✅ no RHOAI MaaS profile | RHOAI MaaS (qwen3-8b), key script; live PASS |
| Private-CA endpoints | Keyed custom endpoints must use a publicly trusted certificate (`docs/custom-inference.md:13-14`) | ❌ | ⚠️ same gap | Derived supervisor image workaround, verified live |
| Credentials | Vault + External Secrets; namespace credential proxy (VM); sandbox sees markers | — | ✅ more complete | Key file, provider placeholder injection; isolation verified live |
| Network | Default-deny NetworkPolicy, EgressFirewall allowlist; fail-closed governance interceptor or NVIDIA APF | — | ✅ stronger | EgressFirewall, NetworkPolicy, per-binary OpenShell policy |
| Audit | OCSF to an OpenTelemetry collector; optional signed tool-call receipts | — | ✅ | OCSF read with `openshell logs` |
| Self-service | Red Hat Developer Hub portal | ❌ | ✅ | RHOAI dashboard plugin only |
| Lifecycle | GitOps add, stop/start, prune; `make e2e-workspace` | — | ✅ | Scripts; live P7 PASS |
| GPU | GPU checks, GPU golden image, `cuda-dev` workspace | — | ✅ | Not tested (GPU node offline) |
| Confidential computing | Optional Trustee, SNP/TDX/Azure supervisor profiles (off by default) | — | ✅ optional | — |
| Disconnected | Only `global.confidential.airgap`; no mirror or IDMS guide found | ❌ | ⚠️ | Platform `mirror/` (oc-mirror v2 + IDMS); air-gapped workbench extension gallery |

## Can unneeded operators be turned off?

There are explicit switches for some optional pieces, and Validated Patterns overrides for the rest. There's no
single switch for OpenShift Virtualization or Developer Hub.

| Component | Default | How to turn it off | Notes |
|---|---|---|---|
| Kata runtime (KataConfig) | Off | `global.kata.enabled: false` (`values-global.yaml`) | The sandboxed containers **operator** is still subscribed; the values comment says to keep it installed for Kata users |
| Trustee (confidential) | Off | `global.confidential.enabled: false` | |
| Web search | On | `global.webSearch.enabled: false` or `WEB_SEARCH_ENABLED=false` | |
| Developer Hub (RHDH) + portal | On | Null overrides for `namespaces.rhdh`, `rhdh-operator`, `saw-portal`, `subscriptions.rhdh`, `applications.openshell-rhdh` | Shown in `values-ci.yaml`; self-service creation goes away |
| OpenShift Pipelines | On | `subscriptions.openshift-pipelines: null` | Used by the portal's pipelines; drop it together with RHDH (`values-ci.yaml`) |
| OpenShift AI | On | `namespaces.redhat-ods-operator: null`, `subscriptions.openshift-ai: null` | Shown in `values-ci.yaml`; no code depends on it |
| OpenShift Virtualization | On | `namespaces.openshift-cnv: {disabled: true}`, `subscriptions.openshift-virtualization: null`, `applications.openshift-cnv: null` | Documented for a **platform-owned** CNV (`docs/gpu-passthrough.md:70-87`); use `disabled: true`, since a null namespace still creates an OperatorGroup in clustergroup 0.9.58. Container-only without CNV is not documented: VM is the default backend, `make saw-init` mirrors the VM image, and the quickstart prerequisite check fails without CNV (`scripts/prereqs-check.sh:60-72`) |
| Agent Sandbox (upstream) | On | `applications.agent-sandbox: null` | The values comment says to remove it if the platform already provides Agent Sandbox (for example the Red Hat build) |
| OpenTelemetry + OCSF collector | On | `subscriptions.opentelemetry: null`, `applications.saw-telemetry: null` | Audit export goes away |
| Vault + External Secrets | On | Not optional | Provider keys flow through them |
| RHBK (Keycloak) | On | Not optional for the pattern | An external issuer is supported through `oidc.issuerUrl` |

Render the clustergroup chart before installing and check that no namespace, OperatorGroup, Subscription or
Application for a removed component remains.

## Red Hat supported components compared with upstream

| Component | Our repos | SAW |
|---|---|---|
| OpenShell gateway, supervisor, sandbox images | **Red Hat:** `registry.redhat.io/rhoai/odh-openshell-*-rhel9` v3.6.0 (Technology Preview in RHOAI 3.6) | **Own builds:** 0.1.10-rhaiv.0 compiled from `opendatahub-io/openshell` plus carry patches, on `quay.io/opendatahub` base images (community, unsupported) |
| OpenShell install method | RHOAI documented Helm path; upstream chart 0.1.3 from `ghcr.io/nvidia` with Red Hat image digests | SAW charts (`openshell-saw`, `saw-container-workspace`) and a golden Fedora VM image |
| Private-CA workaround | Derived image **of the Red Hat supervisor image** (custom, rebuilt per CA rotation) | None for inference; requires a public certificate |
| OpenShell CLI | Upstream 0.1.7 CLI (the RHOAI `odh-openshell-cli-rhel9` exists but wasn't used for tests) | Upstream 0.1.x CLI |
| OpenShell Python SDK | Upstream `openshell==0.1.3` built from `ai-openshell/openshell` v0.1.3 | Not used |
| Agent Sandbox | **Red Hat build of Agent Sandbox** (RHOAI 3.6 prerequisite) | **Upstream** `registry.k8s.io/agent-sandbox` controller |
| OpenShift AI | **Red Hat:** RHOAI 3.5.2/3.6 (workbenches, MaaS, dashboard) | Operator subscribed, unused |
| Model serving | **Red Hat:** RHOAI MaaS on KServe/llm-d | External SaaS providers (NVIDIA Build default) or any OpenAI-compatible endpoint |
| Identity | **Red Hat:** RHBK 26.6 | **Red Hat:** RHBK (`stable-v26`) |
| Secrets | Files plus OpenShell providers (no secret store) | HashiCorp Vault (community chart through Validated Patterns) plus **Red Hat** External Secrets Operator |
| Isolation | **Red Hat:** OpenShift sandboxed containers (Kata), tested with a Notebook | **Red Hat:** OpenShift Virtualization (default), sandboxed containers (Kata) |
| GitOps | Draft only | **Red Hat:** OpenShift GitOps (Validated Patterns) |
| Self-service | **Red Hat:** RHOAI dashboard OpenShell plugin | **Red Hat:** Developer Hub plus OpenShift Pipelines |
| Audit | OpenShell OCSF logs | **Red Hat** build of OpenTelemetry collector |
| Governance | OpenShell policy only | SAW governance interceptor (project code) or NVIDIA APF (public project builds) |
| Confidential | — | **Red Hat** build of Trustee (optional) |
| Agent images | OpenClaw from `quay.io/aipcc` (Red Hat AI agentic harness) | OpenClaw from `quay.io/aipcc` (same family); opencode on UBI; NemoClaw |
| Workbench images | **Red Hat** RHOAI `jupyter-minimal` base plus our SDK layer | — |

## What each side could take from the other

**From SAW into our agent repo:**

- Its governance profile model (`charts/governance-policy`): per-provider endpoint profiles reused across agents.
- The OCSF collector chart (`charts/saw-telemetry`) to ship sandbox audit events to a SIEM.
- The Vault plus External Secrets flow for provider keys, instead of local key files.
- `make e2e-workspace`-style checks: one real agent turn, a denied tool action, and a fresh OCSF event.
- Kata workspace and GPU notes for the agent Kata variant (P9) and GPU testing.

**From our repos into SAW:**

- RHOAI MaaS as an inference provider (model path `/llm/<model>/v1`, key creation by API, subscription lookup).
- The private-CA workaround for the supervisor (RHAIRFE-4150), or the product fix once it ships.
- Running on the Red Hat delivered OpenShell images and the Red Hat build of Agent Sandbox.
- A workbench path: federated-JWT workload identity, the `wb_openshell` client and Notebook manifests.
- Disconnected install guidance (oc-mirror v2, IDMS, mirrored charts and images).

## Recommendation

- **Workbench use case:** keep our workbench repo. SAW has nothing to replace it.
- **Agent use case:** treat SAW as the reference for a full multi-user agent platform, and keep our agent repo as the
  minimal, Red Hat supported path on RHOAI. Before adopting SAW for a customer, check:
  - whether its own OpenShell builds and the upstream Agent Sandbox are acceptable compared with the RHOAI 3.6
    images (support statement);
  - whether a container-only install without OpenShift Virtualization works (not documented);
  - how it would reach RHOAI MaaS behind a private CA.
