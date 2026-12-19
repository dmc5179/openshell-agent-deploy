# OpenShell 0.1.3–0.1.11 version-gap study for the OpenClaw recipe

This is a source-read comparison of upstream OpenShell tags `v0.1.3`, `v0.1.7`, and
`v0.1.11`; it is not a live compatibility result. The starter-kit procedure says it
was tested with 0.1.11. RHOAI 3.6 GA instead carries Red Hat build
`v0.1.3-rhaiv.1` plus 187 commits that are not identifiable in this upstream clone,
and its CLI reports `0.0.0`. Therefore every 0.1.3 conclusion below is provisional
until tested against the shipped CLI and gateway. [inferred]

The source tags are upstream commits `e1f3c82c` (v0.1.3), `5d25211b` (v0.1.7), and
`2b03ec2d` (v0.1.11). The recipe itself places the OpenShell arguments before `--`
and the OpenClaw arguments after it (`agentic-starter-kits:agents/openclaw/deployment/README.md:137-142`). [upstream]

## Compatibility table

| Feature | v0.1.3 | v0.1.7 | v0.1.11 | Evidence (tag:path:line) | Impact for RHOAI 3.6 |
|---|---|---|---|---|---|
| `sandbox create --name --detach --from IMAGE -- COMMAND` | Present. `--from` accepts either a rootfs tar or an image reference; it does **not** accept a Dockerfile/directory. The trailing vector is the canonical main command, and `--detach` starts it without attaching. [upstream] | Same syntax and source classification. [upstream] | Same syntax and source classification. [upstream] | v0.1.3:`crates/openshell-cli/src/main.rs`:1440-1455,1556-1558,1609-1611; v0.1.3:`crates/openshell-cli/src/run.rs`:1274-1332; v0.1.7:`crates/openshell-cli/src/main.rs`:1457-1464,1569-1571,1635-1638; v0.1.11:`crates/openshell-cli/src/main.rs`:1528-1535,1641-1643,1725-1728 | The recipe's registry image reference and detached main command should parse unchanged. Build and push the image first; do not pass its build directory. [upstream] The Red Hat build must still be tested. [inferred] |
| Meaning of the command after `--` | Stored verbatim in `SandboxSpec.command`; an empty command lets the supervisor select the image's login shell. [upstream] | Same behavior. [upstream] | Same behavior. [upstream] | v0.1.3:`crates/openshell-cli/src/run.rs`:652-685; v0.1.7:`crates/openshell-cli/src/main.rs`:1635-1638; v0.1.11:`crates/openshell-cli/src/main.rs`:1725-1728 | `openclaw gateway ...` is the sandbox main process, not a one-off `exec`. [upstream] |
| `--allow-unconfigured` | Not an OpenShell flag. It occurs after `--` and is passed to `openclaw gateway`; it allows OpenClaw to start before its model configuration exists. [upstream] | Same. [upstream] | Same; this is the version on which the recipe was tested. [upstream] | starter kit:`agents/openclaw/deployment/README.md`:137-142; v0.1.3:`crates/openshell-cli/src/main.rs`:1609-1611; v0.1.11:`crates/openshell-cli/src/main.rs`:1725-1728 | Do not move this flag before `--` or treat it as an OpenShell compatibility requirement. [inferred] |
| `sandbox exec NAME -- ...` and stdin | Present. There is no OpenShell `--stdin` flag. `--stdin` in the recipe belongs to `openclaw config patch`; OpenShell automatically forwards piped stdin, including a compatibility unary path for older gateways. [upstream] | Same CLI shape and piped-stdin behavior. [upstream] | Same CLI shape and piped-stdin behavior. [upstream] | v0.1.3:`crates/openshell-cli/src/main.rs`:1698-1704,1747-1749; v0.1.3:`crates/openshell-cli/src/run.rs`:1852-1863; v0.1.7:`crates/openshell-cli/src/main.rs`:1793-1795; v0.1.7:`crates/openshell-cli/src/run.rs`:1868-1876; v0.1.11:`crates/openshell-cli/src/main.rs`:1883-1885; v0.1.11:`crates/openshell-cli/src/run.rs`:2407-2415 | Feed the OpenClaw configuration on the CLI's stdin, for example `generate-config | openshell sandbox exec openclaw -- openclaw config patch --stdin`; never append an OpenShell `--stdin`. [inferred] |
| `forward start PORT NAME --background` | Present with positional port, optional positional sandbox, and `-d`/`--background`. [upstream] | Same. [upstream] | Same. [upstream] | v0.1.3:`crates/openshell-cli/src/main.rs`:2333-2345; v0.1.7:`crates/openshell-cli/src/main.rs`:2379-2391; v0.1.11:`crates/openshell-cli/src/main.rs`:2477-2489 | Recipe command should work unchanged, subject to the shipped build's SSH/forward implementation and local port availability. [inferred] |
| `policy update NAME --add-endpoint HOST:PORT --binary PATH --rule-name NAME --wait` | Every exact recipe flag is present. `--binary` is valid with `--add-endpoint`; `--rule-name` can name a single endpoint update. [upstream] | Same. [upstream] | Same. [upstream] | v0.1.3:`crates/openshell-cli/src/main.rs`:2140-2151,2173-2179,2194-2200; v0.1.7:`crates/openshell-cli/src/main.rs`:2186-2197,2219-2225,2240-2245; v0.1.11:`crates/openshell-cli/src/main.rs`:2284-2295,2317-2323,2338-2344 | The README's update is syntactically compatible. Keep one endpoint per invocation when supplying `--rule-name`. [upstream] |
| Binary identity for `--binary` | Network rules match the real executable path reported by the kernel, not merely the invoked symlink. [upstream] | Same. [upstream] | Same. [upstream] | v0.1.3:`docs/how-it-works/policies/network-rules.mdx`:57-70; v0.1.7:`docs/how-it-works/policies/network-rules.mdx`:57-70; v0.1.11:`docs/how-it-works/policies/network-rules.mdx`:57-70 | `/usr/bin/node-26` is valid only if `readlink -f` and a denied-connection log in the actual image confirm it. This needs a live/image check. [inferred] |
| Image default policy at `/etc/openshell/policy.yaml` | Supported. If the gateway returns no policy, the supervisor discovers the image policy, otherwise uses a restrictive default, and synchronizes that baseline back to the gateway. A gateway policy takes precedence. [upstream] | Same. [upstream] | Same. [upstream] | v0.1.3:`crates/openshell-policy/src/lib.rs`:952-972; v0.1.3:`crates/openshell-supervisor/src/lib.rs`:2382-2414; v0.1.7:`crates/openshell-supervisor/src/lib.rs`:2952-2984; v0.1.11:`crates/openshell-supervisor/src/lib.rs`:3083-3115 | Baking the recipe policy at that path is compatible. Its first synchronization makes the gateway authoritative, so replacing the image later does not imply that an already saved policy changes. [upstream] |
| `policy get NAME --full` | Present; `--full` includes the effective policy and provider-composed entries. [upstream] | Same. [upstream] | Same. [upstream] | v0.1.3:`crates/openshell-cli/src/main.rs`:2210-2224; v0.1.7:`crates/openshell-cli/src/main.rs`:2256-2270; v0.1.11:`crates/openshell-cli/src/main.rs`:2354-2368 | Use `--full` to verify the endpoint rule and any attached provider policy, rather than only the authored base policy. [upstream] |
| Provider profile management CLI | Both top-level `openshell profile {list,describe,export,import,update,lint,delete}` and alias `openshell provider profile ...` exist. Import accepts `-f/--file`, `--from` directory, or `--url`; provider instances use `provider create --name ... --type PROFILE --credential KEY[=VALUE]`. [upstream] | Same commands. [upstream] | Same commands. [upstream] | v0.1.3:`crates/openshell-cli/src/main.rs`:849-895,933-947,1077-1189; v0.1.7:`crates/openshell-cli/src/main.rs`:1086-1200; v0.1.11:`crates/openshell-cli/src/main.rs`:1157-1271 | For a local profile file, use `openshell profile lint -f FILE`, `openshell profile import -f FILE`, then `openshell provider create --name NAME --type PROFILE --credential KEY` without putting the value on the command line. [inferred] |
| OpenAI-compatible custom base URL plus API key | Supported through a **separate imported profile** declaring the custom endpoint, credential env key and allowed binary. Merely changing `OPENAI_BASE_URL` on the stock OpenAI profile makes it endpointless; it does not carry the stock profile's key to the new host. [upstream] | Same model. [upstream] | Same model. [upstream] | v0.1.3:`docs/how-it-works/inference.mdx`:128-166; v0.1.3:`docs/how-it-works/providers/profiles.mdx`:50-64,350-376; v0.1.11:`docs/how-it-works/providers/profiles.mdx`:405-429 | MaaS needs its own imported profile naming the MaaS host/port and API-key placement, then a provider created from that profile and attached with `sandbox create --provider NAME` (or attached later). A base-URL-only configuration is insufficient. [upstream] |
| `sandbox` user, `/sandbox` home, and workspace seeding | Kubernetes uses a PVC at `/sandbox`; an init container copies the image's original `/sandbox` contents only on first start. This exists in all three tags. [upstream] | Same. [upstream] | Same. [upstream] | v0.1.3:`crates/openshell-driver-kubernetes/README.md`:131-139; v0.1.7:`crates/openshell-driver-kubernetes/README.md`:291-299; v0.1.11:`crates/openshell-driver-kubernetes/README.md`:300-308 | Files supplied under `/sandbox` in the image seed a new workspace, but do not refresh an existing PVC when the image changes. [upstream] Confirm the harness image sets `HOME=/sandbox` under the OpenShift-assigned UID. [inferred] |
| `process.run_as_user` / `run_as_group` and image `USER sandbox` | The fields select identity for Docker/Podman, not Kubernetes. Kubernetes uses OpenShift SCC namespace UID/GID annotations (or 1000 outside OpenShift), optionally overridden by driver configuration. [upstream] | Same. [upstream] | Same. [upstream] | v0.1.3:`docs/how-it-works/sandboxes/runtimes.mdx`:306-316; v0.1.7:`docs/how-it-works/sandboxes/runtimes.mdx`:359-369; v0.1.11:`docs/how-it-works/sandboxes/runtimes.mdx`:380-390 | Keep `USER sandbox` and the policy fields for OCI portability and non-root intent, but do not claim they select the OpenShift UID/GID. The SCC-derived identity must be able to write `/sandbox`. [upstream] |
| Other flags in the recipe | OpenShell consumes `--name`, `--detach`, `--from`, `--background`, `--add-endpoint`, `--binary`, `--rule-name`, `--wait`, and `--full`; all exist at all three tags. `--bind`, `--auth`, `--port`, `--allow-unconfigured`, and the later `--stdin` are OpenClaw flags after `--`. [upstream] | Same. [upstream] | Same. [upstream] | starter kit:`agents/openclaw/deployment/README.md`:137-159,171-182; v0.1.3:`crates/openshell-cli/src/main.rs`:1436-1611,2140-2224,2332-2345 | No additional OpenShell flag rename is required by the upstream 0.1.3 grammar. [upstream] |

## Changes between the tags relevant to this recipe

There is no repository `CHANGELOG` or per-version release-note file in these tags;
the comparison used tagged source plus `git log --oneline v0.1.3..v0.1.11` for the
CLI, policy, supervisor, and Kubernetes-driver paths. [upstream]

- No commit in that range removes or renames any recipe command or flag. The core
  command grammar shown above remains stable. [upstream]
- v0.1.11 adds offline `policy lint` (`v0.1.11:crates/openshell-cli/src/main.rs:2247-2253`)
  and `sandbox create --timeout` (`v0.1.11:crates/openshell-cli/src/main.rs:1653-1656`).
  Neither is required by the recipe. [upstream]
- Commit `9996a59e9` is marked breaking and adds sandbox SSH host-key
  verification. Because `exec` and `forward` use the sandbox transport, a CLI
  first-connection or changed-host-key interaction can differ by version even
  though their command syntax is stable. [inferred]
- The range also changes Kubernetes supervisor architecture, provisioning
  timeouts, storage-preserving sandbox updates, policy/network internals, and
  credential hardening. Those are reasons to run behavior tests, but the tagged
  source does not show a recipe-level syntax break. [upstream]

## Required changes to the recipe for 0.1.3

- No upstream command-line rewrite is required for create, exec, forward, policy
  update, or policy get. Treat that conclusion as provisional for the Red Hat
  build with 187 additional commits. [inferred]
- Make the omitted provider setup explicit: author a MaaS-specific profile that
  declares the actual endpoint, API-key credential placement, and
  `/usr/bin/node-26`; lint/import it, create the provider, and attach it to the
  sandbox. Do not only repoint the stock OpenAI base URL. [upstream]
- Show configuration input as a pipe into `sandbox exec`; `--stdin` is an
  OpenClaw argument after `--`, not an OpenShell option. [upstream]
- Keep the image policy, but describe `run_as_user` and `run_as_group` as
  Docker/Podman controls. On RHOAI's Kubernetes/OpenShift path, verify the
  SCC-selected UID/GID and `/sandbox` write access instead. [upstream]
- Verify `/usr/bin/node-26` in the built image with `readlink -f` and with an
  observed allow/deny test before retaining it in policy. [inferred]
- Pin a matching RHOAI CLI and gateway for the live run; the CLI's reported
  `0.0.0` cannot establish compatibility by itself. [inferred]

## Unknowns to test live

- Whether the 187 Red Hat commits preserve upstream v0.1.3 parsing and behavior
  for image-reference `--from`, detached canonical commands, stdin forwarding,
  background forwards, incremental policy updates, image-policy discovery, and
  provider profile import. [inferred]
- Whether the RHOAI Kubernetes driver can pull the chosen registry image and
  seed its `/sandbox` contents into the workspace PVC under the namespace's SCC
  UID/GID. [inferred]
- Whether the harness image's `openclaw` launcher resolves to
  `/usr/bin/node-26`, and whether that exact path is reported in a denied-egress
  event. [inferred]
- Whether the custom MaaS profile schema accepted by the shipped gateway can
  bind the key to the MaaS host and rewrite it for the OpenAI-compatible client
  without exposing the real key in sandbox environment or files. [inferred]
- Whether `policy get openclaw --full` shows the baked base policy plus the
  incremental/provider-composed endpoint exactly once, and whether `--wait`
  observes the loaded revision. [inferred]
- Whether `forward start 18789 openclaw --background` requires a first-use SSH
  host-key acceptance step in the shipped CLI or behaves non-interactively.
  [inferred]
- Whether OpenClaw 2026.12.1-beta.4 accepts the documented
  `--allow-unconfigured` and `config patch --stdin` flow independently of
  OpenShell. The OpenShell source can only verify argument pass-through.
  [inferred]
