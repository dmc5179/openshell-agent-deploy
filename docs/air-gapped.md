# Air-gapped deployment

This runbook covers the workload supplied by this repository. The OpenShell gateway, Agent Sandbox Operator,
RHOAI, Keycloak, storage, and optional Kata platform must already have been installed from mirrored content by
the platform repository pinned in `config/platform.lock`. OpenShell in RHOAI 3.6 is Technology Preview. Except
where an existing live result is cited, this disconnected procedure is **UNVERIFIED**.

Red Hat product basis: *Disconnected environments - OpenShift Container Platform 4.22* says that a disconnected
cluster pulls from a private registry and documents oc-mirror v2. It also says that v2 generates an
ImageDigestMirrorSet (IDMS) for digest pulls and an ImageTagMirrorSet (ITMS) for tag pulls. *Installing and
uninstalling OpenShift AI Self-Managed in a disconnected environment - Red Hat OpenShift AI Self-Managed 2.25*
documents mirroring required RHOAI images to a private registry. These titles were read through the Red Hat
Offline Knowledge Portal; they establish the product pattern, not validation of this repository's P12 backlog.

## Complete image inventory

All runtime inputs known to this repository are pinned below. The two Quay manifests were also confirmed on
2026-12-28 with anonymous `skopeo inspect --no-tags docker://<ref>`; the returned digests matched. The Red Hat
registry rows are repo-read only. The RHOAI repository names are recorded in `docs/saw-comparison.md:78`; their
RHOAI 3.6 image-set digests are pinned in `config/platform.lock`.

| Purpose | Source image pinned for transfer | Pin source |
| --- | --- | --- |
| OpenClaw sandbox base and final-stage base | `quay.io/aipcc/base-images/agentic/openclaw@sha256:6a93fb5d225a44990bbc6a8eb7f05e157550ac4e74496a42e709ec825e085189` | `agents/openclaw/agent.conf:5`; `agents/openclaw/Containerfile:7` |
| Optional, closed UI-proxy build stage | `quay.io/oauth2-proxy/oauth2-proxy@sha256:37c1570c0427e02fc7c947ef2c04e8995b8347b7abc9fcf1dbb4e376a4b221a7` | `agents/openclaw/Containerfile:5` |
| RHOAI 3.6 OpenShell gateway | `registry.redhat.io/rhoai/odh-openshell-gateway-rhel9@sha256:ef3f53511cedb32dda2301f06fa32946eaeda3ce11e1d8ee71be340a5cb1c319` | `docs/saw-comparison.md:78`; `config/platform.lock:19-20` |
| RHOAI 3.6 OpenShell supervisor; also the required `BASE` for the private-CA derivative | `registry.redhat.io/rhoai/odh-openshell-supervisor-rhel9@sha256:be51e8917a95e49aa1869d0b6bbba0e1b2fee5a6e9bfcb65c5693812a51553ca` | `docs/saw-comparison.md:78`; `config/platform.lock:21-22`; variable `FROM` at `images/supervisor-private-ca/Containerfile:14-15` |
| RHOAI 3.6 OpenShell sandbox runtime | `registry.redhat.io/rhoai/odh-openshell-sandbox-rhel9@sha256:748ef537690580ae6356d58db8f6e58dbfa8337e8d91ada5dd29365254088129` | `docs/saw-comparison.md:78`; `config/platform.lock:23-24` |
| RHOAI 3.6 OpenShell dashboard | `registry.redhat.io/rhoai/odh-openshell-dashboard-rhel9@sha256:beef1dec6370950f92fc8673bfe7a4385f1a2a6105ac16689c7d45b387339145` | `docs/saw-comparison.md:78`; `config/platform.lock:28-29` |
| RHOAI 3.6 OpenShell CLI extraction image | `registry.redhat.io/rhoai/odh-openshell-cli-rhel9@sha256:cbf24a7cd3d39445c6ceb831ef15148c6ec7f75a7c5d3301322438939c58c43e` | RHOAI 3.6 release image; verify the extracted binary as described below |

The CLI image was identified separately from this repo's RHOAI image set; `config/platform.lock:25-27` still does
not supply its digest. Mirror the exact image above, extract `/usr/local/bin/openshell` for `linux/amd64`, and
verify the extracted file has SHA-256
`d4ca4f01c47b1bd448c45ec39887dd3ddaff0e480c6ec58c35745d55df79d400`. This RHOAI 3.6 binary reports
`openshell 0.0.0` because of public Jira RHAI-156851, so `openshell --version` is not an integrity or release
check. Set `OPENSHELL_BIN` to the approved extracted file and optionally set
`OPENSHELL_BIN_SHA256=d4ca4f01c47b1bd448c45ec39887dd3ddaff0e480c6ec58c35745d55df79d400`; the shared script loader then rejects a
mismatch before running the CLI. Extraction and use in a disconnected live deployment remain **UNVERIFIED live**.

The built agent sandboxes and derived private-CA supervisor are site artifacts, not pre-existing pins. After
each build, mirror to the internal registry, record the registry-reported digest, and deploy only
`<internal-registry>/<repository>@sha256:<recorded-digest>`. Never substitute the base-image digest for a derived
image digest. The optional oauth2-proxy stage remains listed because the Containerfile always resolves it, even
though `UI_AUTH=proxy` was closed as not viable and must not be enabled.

## Connected-side staging

1. Authenticate the connected mirroring host to `registry.redhat.io` with the entitled pull secret. The two Quay
   inputs are public. Preserve the exact digest references above.
2. Mirror the platform prerequisites with repo C first. Its `mirror/imageset-config.yaml`, `mirror/idms.yaml`, and
   chart-copy procedure are the pattern of record. Add this workload's extra images with the snippet below.
3. Carry the oc-mirror workspace/archive and checksums across the boundary under the site's media procedure. Do
   not transfer pull secrets, MaaS keys, Keycloak secrets, kubeconfigs, or private keys.
4. On the disconnected side, publish to the internal registry and use the generated cluster resources only if
   cluster policy permits them. Build the OpenClaw derivative and, when needed, the private-CA supervisor against
   preloaded or internally mirrored bases; push both and record their new digests.

Minimal oc-mirror v2 fragment, following C's `mirror/imageset-config.yaml` `additionalImages` layout:

```yaml
apiVersion: mirror.openshift.io/v2alpha1
kind: ImageSetConfiguration
mirror:
  additionalImages:
    - name: quay.io/aipcc/base-images/agentic/openclaw@sha256:6a93fb5d225a44990bbc6a8eb7f05e157550ac4e74496a42e709ec825e085189
    - name: quay.io/oauth2-proxy/oauth2-proxy@sha256:37c1570c0427e02fc7c947ef2c04e8995b8347b7abc9fcf1dbb4e376a4b221a7
    - name: registry.redhat.io/rhoai/odh-openshell-gateway-rhel9@sha256:ef3f53511cedb32dda2301f06fa32946eaeda3ce11e1d8ee71be340a5cb1c319
    - name: registry.redhat.io/rhoai/odh-openshell-supervisor-rhel9@sha256:be51e8917a95e49aa1869d0b6bbba0e1b2fee5a6e9bfcb65c5693812a51553ca
    - name: registry.redhat.io/rhoai/odh-openshell-sandbox-rhel9@sha256:748ef537690580ae6356d58db8f6e58dbfa8337e8d91ada5dd29365254088129
    - name: registry.redhat.io/rhoai/odh-openshell-dashboard-rhel9@sha256:beef1dec6370950f92fc8673bfe7a4385f1a2a6105ac16689c7d45b387339145
    - name: registry.redhat.io/rhoai/odh-openshell-cli-rhel9@sha256:cbf24a7cd3d39445c6ceb831ef15148c6ec7f75a7c5d3301322438939c58c43e
```

Example transfer workflow (paths and registry are placeholders):

```console
oc-mirror --v2 --config imageset-config.yaml \
  file:///var/oc-mirror/openshell-workload docker://<internal-registry>
```

The exact oc-mirror invocation and archive split depend on the installed plugin version; follow *Disconnected
environments - OpenShift Container Platform 4.22*. Inspect `working-dir/cluster-resources` after mirroring. Apply
the generated IDMS for digest references; apply an ITMS only if another component still uses tags. Every image in
this runbook is digest-pinned, so this workload should not require an ITMS.

IDMS and ITMS are cluster-scoped and can affect pulls outside this workload. The shared lab cluster forbids IDMS,
so IDMS application and source-registry blocking are **UNVERIFIED** here. Obtain cluster-owner approval, review
every source/mirror mapping, and use `NeverContactSource` where the site's policy requires hard disconnection.
Do not apply any cluster resource as part of this repository's workload scripts.

## Build-time downloads and pre-staging

The OpenClaw Containerfile performs no `curl`, package-manager, npm, or release download. It copies local policy
and wrapper files and copies `/bin/oauth2-proxy` from the pinned stage. OpenClaw, Node.js, and its npm dependency
closure are already inside the pinned OpenClaw base. Therefore the supported disconnected build path is to mirror
that base, not to reconstruct it from npm. Rebuilding the base from source is outside this repo and **UNVERIFIED**;
no npm lock or approved npm tarball closure is supplied here.

The OpenCode Containerfile is different: its fetch stage downloads the pinned `opencode-linux-x64` release from
`registry.npmjs.org`. Build it on a connected, approved host with `scripts/10-build-image.sh`; do not expect that
Containerfile to build inside the air gap. OpenClaw may be built after its digest-pinned bases are mirrored, but
the resulting OpenClaw image is also a new site artifact. In both cases copy the completed image by digest:

```console
DRY_RUN=0 scripts/15-mirror-image.sh \
  containers-storage:localhost/openclaw-sandbox:connected-build \
  <mirror-registry>/agents/openclaw-sandbox
```

The source may instead be a digest-pinned registry reference. Tag-only sources are refused unless they use the
local `containers-storage:` transport. The helper resolves the local image digest, runs `skopeo copy --all
--preserve-digests`, and prints the destination digest reference to copy into `IMAGE_REFERENCE`. Its default is a
dry run. Supply registry credentials only through the standard `REGISTRY_AUTH_FILE` environment variable; the
script does not expand or print that variable. Verify the destination digest from the disconnected registry
before deployment.

Extract the approved CLI from its mirrored image without executing it:

```console
container=$(podman create <mirror-registry>/rhoai/odh-openshell-cli-rhel9@sha256:cbf24a7cd3d39445c6ceb831ef15148c6ec7f75a7c5d3301322438939c58c43e)
podman cp "$container:/usr/local/bin/openshell" ./openshell
podman rm "$container"
printf '%s  %s\n' d4ca4f01c47b1bd448c45ec39887dd3ddaff0e480c6ec58c35745d55df79d400 ./openshell | sha256sum --check --strict
```

`scripts/ci-render-check.sh` downloads kubeconform v0.6.7 and verifies its release checksum only when kubeconform
is absent. Before entering the air gap:

- obtain the v0.6.7 release tarball and `CHECKSUMS`, verify the named asset with the published checksum, approve
  the binary, and install it on the disconnected validation host's `PATH`;
- populate kubeconform's schema cache while connected, transfer it with checksums, and run with networking
  disabled as shown below; alternatively set `KUBECONFORM_SCHEMA_LOCATION` to an approved local kubeconform
  schema-location template;
- transfer the pinned repository checkout itself, including `agents/openclaw/policy.yaml` and wrapper scripts.

No other release tarball or npm download is used by the deploy/build path. MaaS key creation is an API call to the
internal MaaS endpoint at deployment time, not a build artifact.

```console
# Connected staging host; kubeconform may be bootstrapped here.
scripts/ci-populate-schema-cache.sh /var/tmp/openshell-schema-cache

# Disconnected validation host; install the approved kubeconform binary first.
OFFLINE=1 SCHEMA_DIR=/opt/openshell-schema-cache scripts/ci-render-check.sh
```

`SCHEMA_DIR` uses kubeconform's content-addressed HTTP cache. `OFFLINE=1` prevents the script from downloading the
kubeconform executable and requires a schema source. A complete cache permits the unchanged schema URLs to be
resolved without a network connection; a missing schema fails when the host has no route. The current repository
has no Kubernetes kustomization or local Helm chart, so its populated cache is empty and only its YAML templates
are linted. The cache path is nevertheless ready for future rendered resources. This path was tested locally with
network isolation, but a disconnected deployment remains **UNVERIFIED live**.

## Private CAs

The internal registry CA must be trusted by the mirror host, build host, and OpenShift nodes according to
*Disconnected environments - OpenShift Container Platform 4.22*. RHOAI workbench trust does not automatically
solve OpenShell supervisor trust.

For a MaaS Route or other provider endpoint signed by a private CA, follow
[Making the OpenShell supervisor trust a private CA](supervisor-ca-trust.md). RHOAI 3.6 chart 0.1.3 cannot mount an
additional supervisor CA. The live-tested workaround builds `images/supervisor-private-ca/Containerfile` from the
exact GA supervisor digest, adds public CA certificates, and points the gateway at the pushed derivative. It must
be rebuilt after either CA rotation or supervisor-image change. Never place a private key in the build context.

## Required internal reachability and policy

The runtime can remain disconnected from the public Internet, but these destinations must exist and be reachable
inside the disconnected network:

| Flow | Required destination | Policy evidence and notes |
| --- | --- | --- |
| OpenClaw inference through the supervisor | `<maas-host>:443` | `agents/openclaw/provider-maas.yaml.tmpl:13-23` and `agents/openclaw/policy-egress-maas.yaml.tmpl:10-14`; use the public-style MaaS hostname backed by internal DNS/routing, not an Internet MaaS service. |
| MaaS administration from the approved operator host | `https://<maas-host>/maas-api/v1` | `scripts/05-create-maas-key.sh:64-70`; this is outside the sandbox policy but still must be internally reachable. |
| Optional UI proxy, retained only for reference | `<keycloak-host>:443` | `agents/openclaw/policy-egress-keycloak.yaml.tmpl:20-23`; the feature is closed and should remain disabled. If disabled, do not add this egress rule. |
| Image pulls | `<internal-registry>:443` | Nodes, and the disconnected build host when building directly from the registry, need registry DNS, TLS trust, and pull credentials. |
| Gateway and OIDC access from the CLI/operator host | Internal OpenShell and Keycloak Route hosts on 443 | These are control-plane client flows, not sandbox egress. Keep them in internal DNS and the operator host's CA trust. |

Keep the sandbox's `/usr/bin/node-26` rule limited to the exact MaaS host on 443. Do not allow public DNS names as
a shortcut. The OpenShell provider retains the MaaS key; do not bake it into either image or transfer bundle.

## Disconnected acceptance checks

All checks below remain **UNVERIFIED** until P12 runs in a network-isolated environment:

1. Confirm every rendered workload and OpenShell image contains `@sha256:` and resolves only through the internal
   registry; prove source registries are unreachable from nodes and workloads.
2. Build the OpenClaw image with no Internet route, push it, deploy by its new digest, and verify
   `openclaw --version` plus `OPENCLAW_OK`.
3. Verify a MaaS model call succeeds through the provider while no MaaS key appears in sandbox environment,
   files, CRs, or logs.
4. Run the policy negative probe from `openshell sandbox exec` with an unlisted binary and confirm another host is
   denied with rc 7; confirm only `<maas-host>:443` is allowed for `/usr/bin/node-26`.
5. Verify private-CA trust with certificate verification enabled; never use `-k` or disable TLS verification.
6. Exercise create, stop/start, persistence, delete, and PVC cleanup. Record the mirrored and derived digests in
   the test result.
