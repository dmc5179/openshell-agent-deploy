# Agent-side MLflow tracing from an OpenShell sandbox

## Scope and default

Agent-side tracing is off by default (`TRACING=none`). `TRACING=mlflow` is a prepared, opt-in path that:

- attaches a separate OpenShell provider named `mlflow`;
- exposes `MLFLOW_TRACKING_TOKEN` as a supervisor-resolved credential placeholder;
- passes only the non-secret tracking URI, experiment name, and workspace to the sandbox;
- selects `policy-egress-maas-mlflow.yaml.tmpl`, whose MLflow rule permits port 443 only for the configured
  MLflow host and the adapter's resolved agent binary;
- adds `@mlflow/opencode` to OpenCode's generated configuration.

The ordinary MaaS policy, provider set, agent configuration, and image behavior are unchanged when tracing is
off. OpenClaw has the same opt-in transport and credential scaffolding, but this change does not add an
OpenClaw tracing plugin or alter its image. A future OpenClaw integration must either export from its existing
Node process (and retain `AGENT_BINARY=/usr/bin/node-26`) or use a dedicated exporter binary and change both
the provider and policy to that exact binary.

The OpenCode plugin/image model was read from the pinned starter-kit neighbour
`agents/opencode/deployment/Containerfile.openshell-mlflow`: it installs MLflow and stages pinned
`@mlflow/core` and `@mlflow/opencode` builds. This repository does not copy that network-building Containerfile;
an air-gapped, digest-pinned derivative remains required before live use.

## Credential model

Do **not** inject the workbench service-account token into a sandbox. It would cross the workbench/sandbox
security boundary, let sandboxed code impersonate the workbench, and grant every capability carried by that
token rather than only trace write access. The OpenShell driver used in the earlier live tests also rejected a
projected service-account token in the sandbox workload pod.

The prepared path instead imports `provider-mlflow.yaml.tmpl` and creates an `mlflow-rhoai` provider from a
token stored in the local, gitignored `MLFLOW_TOKEN_FILE`. The provider supplies a placeholder to the sandbox;
the supervisor is expected to resolve it only on authorized traffic from the listed binary. The token itself is
not placed in the image, policy, Sandbox CR arguments, or dry-run output.

For a live test, the token must represent a **dedicated tracing identity** with access only to the target
project experiment. A short-lived Kubernetes TokenRequest for a dedicated service account plus the appropriate
MLflow RoleBinding is the candidate. This repository does not create or refresh that token. A static provider
credential cannot safely support unattended long-running agents after the token expires; automated refresh is
an open design gap.

Red Hat documents automatic service-account configuration for workbenches: the Notebook annotation causes
injection of `MLFLOW_TRACKING_URI`, `MLFLOW_K8S_INTEGRATION=true`, and
`MLFLOW_TRACKING_AUTH=kubernetes-namespaced`, plus a namespace-scoped RoleBinding. That documented workbench
flow does not document OpenShell sandbox agents or provider placeholders. Source: Red Hat OpenShift AI 3.6,
[Integrate MLflow with workbenches](https://docs.redhat.com/en/documentation/red_hat_openshift_ai/3.6/develop-mlflow_workbench_integration),
sections "How the integration works" and "Environment variables" (read 2026-12-28).

## Local configuration

Set these only in the gitignored `agent.env` and `secrets/` path:

```text
TRACING=mlflow
MLFLOW_TRACKING_URI=https://<mlflow-host>/mlflow
MLFLOW_EXPERIMENT_NAME=<project-experiment>
MLFLOW_WORKSPACE=<project-namespace>
MLFLOW_TOKEN_FILE=secrets/mlflow-tracing-token
```

Then the existing provider and sandbox-create scripts render the extra profile and policy. The URI validator
requires HTTPS, a DNS host on port 443, no embedded credentials, and no query or fragment. The tracing policy
allows the configured MLflow origin, while the provider limits inspected traffic to POST (trace export does not
need GET, and leaving GET out keeps the tracing credential from reading existing runs or artifacts). Because the
exact MLflow trace REST paths are not yet verified, the path remains broad; after packet/audit capture, narrow
it to the observed paths. If the live test shows the exporter needs a GET (for example an experiment lookup),
allow only that exact path.

`TRACING=mlflow` is refused for the OpenClaw adapter: it has no trace exporter, so MLflow egress would only add
reach for a prompt-injected agent. Its MLflow templates stay in the repo for when an exporter exists.

## Unverified items

- OpenShell 0.1.3 profile lint/import acceptance of `mlflow-rhoai` and bearer substitution for this non-inference
  endpoint.
- Whether RHOAI MLflow accepts a dedicated service-account token through the TypeScript plugin and the exact
  RoleBinding required for trace writes.
- The plugin's workspace header behavior and compatibility with the target RHOAI MLflow version.
- The exact trace REST methods and paths needed to replace origin-wide `read-write` access.
- A digest-pinned, disconnected OpenCode tracing image with the plugin already staged.
- Any OpenClaw instrumentation or dedicated exporter. Its opt-in path currently prepares transport only and
  must not be claimed to emit traces.

## Later live test

After approval and image preparation:

1. create a dedicated tracing service account and least-privilege MLflow RoleBinding in the test project;
2. mint a short-lived token into `secrets/mlflow-tracing-token`, create the `mlflow` provider, and create one
   disposable sandbox with `TRACING=mlflow`;
3. verify inside the sandbox that `MLFLOW_TRACKING_TOKEN` is only an OpenShell placeholder and that the
   workbench projected token path is absent;
4. run one OpenCode request and confirm denied egress from an unlisted binary still fails;
5. inspect policy audit logs to derive exact MLflow paths, then tighten the policy;
6. in **Observe & monitor > Agent traces**, verify the project experiment contains the agent trace and expected
   child spans, then delete the sandbox, provider credential, and token file.

The dashboard workflow is documented in Red Hat OpenShift AI 3.6,
[Agent trace inspection with MLflow](https://docs.redhat.com/en/documentation/red_hat_openshift_ai/3.6/develop-agent_trace_inspection_with_mlflow),
sections "GenAI experiments and agent traces" and "Find and inspect agent traces" (read 2026-12-28).

No OpenShift, gateway, MLflow server, registry, or live credential was contacted while preparing this path.
