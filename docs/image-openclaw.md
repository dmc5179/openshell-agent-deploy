# OpenClaw sandbox image build and scan

This is a local measurement from 2026-12-18. No image was pushed and no
OpenShift cluster was contacted.

## Build

The image is derived from the starter-kit recipe at commit `56605d6`, with the
base pinned to `sha256:6a93fb5d225a44990bbc6a8eb7f05e157550ac4e74496a42e709ec825e085189`.
The tag scheme is `<base-digest-first-12>-<git-commit-first-12|unborn>-<clean|dirty>`.
Because this repository has no first commit, this run produced:

```text
localhost/openshell-agent-deploy/openclaw-sandbox:6a93fb5d225a-unborn-dirty
```

The build was run with:

```sh
timeout 1800 env DRY_RUN=0 \
  IMAGE_REGISTRY=localhost/openshell-agent-deploy \
  scripts/10-build-image.sh
```

The script defaults to `DRY_RUN=1` and prints the complete `podman build`
command. It never pushes.

The image sets `OPENCLAW_DISABLE_CRON_HOST_EXECUTION=1` so command and script
automations cannot run on the gateway host (from SAW `saw_core.py`). SAW also
patches OpenClaw's temp-ancestor check for the group-writable `/sandbox` fsGroup
volume (`images/saw-openclaw/patch-temp-ancestors.mjs`); that patch target does
not exist in the pinned OpenClaw 2026.12.1-beta.4, which instead offers a
`trustedWritableAncestors` option. Not adopted yet; see AGENTS.md.

## Verification

Measured output from the local image:

```text
OPENCLAW_VERSION
OpenClaw 2026.12.1-beta.4 (b5f4e6c)
NODE_RESOLVED
/usr/sbin/node
/usr/bin/node-26
DEFAULT_ID
uid=1000(sandbox) gid=1000(sandbox) groups=1000(sandbox)
POLICY_HASH_IMAGE
1e1e2b45c11957c4e97865643c3a20a367d5026afc55183b5c8eccf72668cdee  /etc/openshell/policy.yaml
POLICY_HASH_SOURCE
1e1e2b45c11957c4e97865643c3a20a367d5026afc55183b5c8eccf72668cdee  agents/openclaw/policy.yaml
IMAGE_INSPECT
Size=941828956 bytes User=sandbox
```

The launcher resolves to `/usr/bin/node-26`, confirming the current
`AGENT_BINARY` and MaaS egress-template binary. The image seeds a new
`/sandbox` workspace with:

```text
-rw-rw-r-- sandbox:root /sandbox/.bash_logout
-rw-rw-r-- sandbox:root /sandbox/.bash_profile
-rw-rw-r-- sandbox:root /sandbox/.bashrc
drwxrwxr-x sandbox:root /sandbox/.agents
drwxrwxr-x sandbox:root /sandbox/.agents/skills
drwxrwxr-x sandbox:root /sandbox/.cache
drwxrwxr-x sandbox:root /sandbox/.config
drwxrwxr-x sandbox:root /sandbox/.local
drwxrwxr-x sandbox:root /sandbox/.local/bin
drwxrwxr-x sandbox:root /sandbox/.venv
```

## Vulnerability scans and SBOM

The scans used Grype 0.122.1 and Trivy 0.77.0. Raw JSON and the CycloneDX 1.7
SBOM are gitignored under `out/scan/`; the SBOM contains 932 components.

| Scanner | Critical | High | Medium | Low |
|---|---:|---:|---:|---:|
| Grype | 3 | 122 | 162 | 18 |
| Trivy | 0 | 70 | 23 | 0 |

Counts are matches, not unique advisories, so one advisory can appear against
multiple binary packages. Trivy reported the base OS as unsupported (`family
"none"`) and scanned one Node package manifest; its count must not be treated as
OS coverage. Grype included both OS and Node packages.

### Grype Critical and High findings

Findings are grouped where package and fixed version are identical. `None
reported` means this scanner did not provide a fixed version.

| Severity | Advisory or advisories | Package(s) | Fixed in |
|---|---|---|---|
| Critical | CVE-2026-143945 | nodejs26, nodejs26-bin, nodejs26-libs | None reported |
| High | CVE-2026-106069, CVE-2026-141997 | nodejs26 family | 26.14.0-0.1.hum1 |
| High | CVE-2026-137987, CVE-2026-139829, CVE-2026-139849 | nodejs26, nodejs26-bin, nodejs26-libs | 26.14.0-0.2.hum1 |
| High | CVE-2026-143941, CVE-2026-143942, CVE-2026-143943, CVE-2026-143948 | nodejs26 family | 26.15.0-0.1.hum1 |
| High | CVE-2026-129891, CVE-2026-129892 | perl-IO-Socket-SSL | 2.099-2.3.hum1 |
| High | CVE-2026-136270 | glibc, glibc-common | 2.43-9.6.hum1 |
| High | CVE-2026-146838 | glibc, glibc-common | 2.43-9.8.hum1 |
| High | CVE-2026-137898 | pam-libs | 1.7.2-4.2.hum1 |
| High | CVE-2026-150246 | shadow-utils | 4.20.5-1.hum1 |
| High | CVE-2026-107161 | cyrus-sasl-lib | None reported |
| High | CVE-2026-137717, CVE-2026-144713, CVE-2026-144715 | krb5-libs | None reported |
| High | CVE-2026-139841, CVE-2026-139842 | perl-File-Path | None reported |
| High | CVE-2026-146837 | glibc, glibc-common | None reported |
| High | CVE-2026-154165 | expat | None reported |
| High | CVE-2026-154739, CVE-2026-154740 | sqlite-libs | None reported |
| High | GHSA-2m5v-pch6-74hx, GHSA-qrxm-fqhp-jwvm, GHSA-xjj6-f33q-929c | undici | 6.29.1 |
| High | GHSA-37g9-w4hg-h9qr | ws | 8.23.0 |
| High | GHSA-ph3c-p786-j4rp | tar | 7.5.24 |
| High | GHSA-7c32-79xj-j3jp | tar | 8.0.2 |
| High | GHSA-25mm-r35j-6hgm, GHSA-343g-5v7x-x325, GHSA-3wwj-8j6r-q339, GHSA-4pf9-5fpx-xmr6, GHSA-5qxq-cgm8-6j7r, GHSA-6wwr-g865-f46r, GHSA-72fp-85cc-g945, GHSA-9239-v992-p74f, GHSA-98v3-7xjr-fg83, GHSA-9hmx-4f52-v64x, GHSA-ffhw-4r4q-5cwv, GHSA-gvrf-jx37-rjv5, GHSA-hqgx-p3r3-2cfg, GHSA-jmj2-9c5q-vw73, GHSA-mhqm-9wj8-w7r4, GHSA-mpg7-vg3p-wc3m, GHSA-qv2w-fc3h-pm27, GHSA-rgjp-p5j7-w36x, GHSA-wpwg-r92p-fjjh, GHSA-xm6h-2993-3ch9 | tar | 8.0.0 |

### Trivy Critical and High findings

Trivy reported no Critical findings. Its High findings, all from Node packages,
were:

| Advisory or advisories | Package | Fixed in |
|---|---|---|
| CVE-2026-109383, CVE-2026-109869, CVE-2026-87018 | undici | 6.29.1, 7.30.1, 8.12.2 |
| CVE-2026-140009 | ws | 5.2.8, 6.2.7, 7.5.14, 8.23.0 |
| CVE-2026-140242 | tar | 7.5.24 |
| CVE-2026-140240 | tar | 8.0.2 |
| CVE-2026-140118, CVE-2026-140119, CVE-2026-140229, CVE-2026-140230, CVE-2026-140231, CVE-2026-140234, CVE-2026-140235, CVE-2026-140236, CVE-2026-140238, CVE-2026-140239, CVE-2026-140241, CVE-2026-140244, CVE-2026-140245, CVE-2026-140246, CVE-2026-140247, CVE-2026-140248, CVE-2026-140249, CVE-2026-140250, CVE-2026-140251, CVE-2026-140252 | tar | 8.0.0 |

The no-fix Grype Critical finding and all High findings require review before
this image is used beyond local phase testing. Updating them requires a newer
pinned upstream base or an explicitly maintained derivative; P4 intentionally
keeps the pinned starter-kit base unchanged.

## Upstream deviations

The runtime recipe remains the same: digest-pinned base, policy copied to
`/etc/openshell/policy.yaml`, and final `USER sandbox`. This adapter adds only
OCI source and adapter labels. The source label pins the starter-kit commit and
path.

## Manual push procedure

Pushing is deliberately separate from the build script. After selecting an
approved cluster-pullable registry and reviewing the scan findings:

```sh
local_image='localhost/openshell-agent-deploy/openclaw-sandbox:<local-tag>'
remote_image='<registry>/<namespace>/openclaw-sandbox:<release-tag>'
podman login '<registry>'
podman tag "$local_image" "$remote_image"
podman push "$remote_image"
```

For a disconnected deployment, mirror the reviewed image through the approved
air-gap workflow rather than pulling it directly from the connected registry.
