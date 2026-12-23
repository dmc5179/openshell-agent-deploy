# Making the OpenShell supervisor trust a private CA (MaaS and other self-signed or enterprise-PKI endpoints)

Status: research, 2026-12-23. No cluster changes. Live failure in `docs/live-results-2026-12-23.md`.

Labels: **[upstream]** OpenShell source at a tag (local clone of the public repo); **[doc]** Red Hat docs or KCS
(OKP); **[live]** measured on the shared cluster; **[inferred]** reasoning.

## Problem

- **[live]** On the RHOAI 3.6 GA install (chart 0.1.3), the sandbox supervisor rejects the MaaS route certificate
  (`ssl_verify=19`, self-signed CA in chain). The route is signed by the cluster's own ingress CA.
- **[inferred]** Any endpoint signed by a non-public CA hits the same failure: enterprise PKI, disconnected
  clusters, internal model gateways, internal Git, package mirrors. So we need a method that works with the
  cluster's trust configuration, not only a commercial certificate on the route.
- **[doc/Jira, via jira-tracking 2026-12-23]** No Jira issue or KCS article covers OpenShell supervisor CA trust,
  and no 3.6.x or 3.7 fix version adds it. Closest: the strategy issue for disconnected OpenShell installs (image
  mirroring only; CA trust not mentioned) and an in-progress issue to move OpenShell's TLS stack to system OpenSSL
  for FIPS/PQC (could change where trust is read; not stated).

## How the supervisor builds upstream trust

- **[upstream v0.1.3]** `crates/openshell-supervisor-network/src/l7/tls.rs`:
  - The default build feature is `bundled-ca-roots` (`Cargo.toml:61`): Mozilla roots from `webpki-roots` plus the
    first non-empty file among `/etc/ssl/certs/ca-certificates.crt`, `/etc/pki/tls/certs/ca-bundle.crt`,
    `/etc/ssl/ca-bundle.pem`, `/etc/ssl/cert.pem` (`tls.rs:24-29`, `read_system_ca_bundle` `:450-460`,
    `build_upstream_root_store` `:290-320`).
  - `SSL_CERT_FILE` is **not** read in that build (only the non-default native-roots build uses
    `rustls_native_certs`, which honours it).
  - The same bundle is written into the sandbox as the combined CA file for workload processes (`write_ca_files`).
- **[upstream v0.1.3]** The only operator-supplied extra CA is `proxy_ca_bundle` (`driver-kubernetes/src/config.rs:245`),
  appended to the system bundle (`run.rs:352-372`). It is rejected unless an upstream HTTP(S) proxy is configured
  (`config.rs:1404-1410`), so it doesn't help a direct connection.
- **[upstream v0.1.3]** The driver config has no supervisor volume, env or CA field (`config.rs:82-300`). Pod
  volumes through driver config need `allow_driver_config`, which the RHOAI installer rejects, and resource
  admission allows only `emptyDir`, `downwardAPI`, `persistentVolumeClaim` and the gateway's own Secret (no
  ConfigMap).
- **[upstream v0.1.3]** `supervisor_image` **is** configurable (`config.rs:201`), and the RHOAI installer accepts
  a `supervisor` image role.
- **[upstream v0.1.7..v0.1.13]** `supervisor.network.additionalCaConfigMapName` mounts an operator-owned ConfigMap
  into the gateway (`_gateway-workload.tpl:171-176, 273-280` at v0.1.7). The driver copies it into a per-gateway
  ConfigMap `openshell-additional-ca-<gateway>-<digest>` and mounts it into supervisor pods (`driver.rs:136-210`
  at v0.1.7). **The key is fixed to `ca.crt`** (still so at v0.1.13), and there's no CNO integration.
- **[upstream v0.1.3 + observed 2026-12-23]** On the 3.6 GA chart each sandbox is a boundary pair: a workload pod
  (`openshell.ai/boundary-role: workload`, the sandbox image) and a separate supervisor pod (`boundary-role:
  supervisor`) whose container `supervisor` runs the **supervisor image** (`driver-kubernetes/src/sandbox_runtime.rs:418-420`).
  Upstream TLS, and so `read_system_ca_bundle()` (`supervisor-network/src/run.rs:352-379`), runs in the supervisor
  pod; step 1's `ssl_verify=19` was observed there. A CA baked into the sandbox image does **not** reach it (an
  idea briefly considered on 2026-12-23 and dropped before any live test).

## Can CNO trusted-CA injection feed it?

- **[doc]** OpenShift's Cluster Network Operator fills a ConfigMap labelled `config.openshift.io/inject-trusted-cabundle: "true"`
  with key **`ca-bundle.crt`**: the system roots plus the Proxy `trustedCA` bundle (`user-ca-bundle`). RHOAI's
  `odh-trusted-ca-bundle` in each namespace has keys `ca-bundle.crt` and `odh-ca-bundle.crt`.
- **[inferred]** So CNO injection doesn't plug in directly anywhere today:
  - 0.1.3 (3.6 GA) has no way to mount any ConfigMap into the supervisor.
  - 0.1.7+ mounts a ConfigMap but reads key `ca.crt`, not `ca-bundle.crt`.
- **[doc/inferred]** The default self-signed ingress CA isn't in the CNO bundle unless an administrator adds it to
  `user-ca-bundle` and the Proxy `trustedCA`. That is a cluster-wide change, and KCS 7122392 reports nodes going
  briefly NotReady after a trusted CA bundle update. KCS 7135353 warns not to put the injection label on the same
  ConfigMap that the Proxy `trustedCA` references (it grows until the Network operator degrades). An enterprise
  cluster with a corporate PKI usually already has its CA in `user-ca-bundle`; then the CNO bundle already holds
  the right CA and only the delivery into the supervisor is missing.

## Options

| # | Method | Works on 3.6 GA (0.1.3)? | Follows cluster trust automatically? | Cost / risk |
|---|---|---|---|---|
| 1 | **Chart 0.1.7+ `additionalCaConfigMapName`, fed from a CNO-injected ConfigMap.** Create ConfigMap `cluster-trust` with the injection label in the gateway namespace; copy its `ca-bundle.crt` into ConfigMap `openshell-supervisor-ca` key `ca.crt` (a small CronJob or controller, or a one-off copy); set `supervisor.network.additionalCaConfigMapName: openshell-supervisor-ca` | No (needs the 0.1.7+ chart, not the RHOAI 3.6 installer path) | Yes, with the copy job | Off the documented 3.6 install; CA trust part live-tested on 0.1.7 in the platform repo (12-10) |
| 2 | **Upstream/product fix: let the chart take the CNO bundle directly**, e.g. `additionalCaConfigMapKey` (default `ca.crt`, set to `ca-bundle.crt`) or a `trustClusterCABundle: true` switch that creates the labelled ConfigMap itself; RHOAI installer exposes it | Needs a 3.6.z/3.7 change | Yes | Product request (RFE/bug); best long-term answer |
| 3 | **Derived supervisor image**: `FROM` the GA supervisor image, add the CA to the first bundle in the search list (`/etc/ssl/certs/ca-certificates.crt`, else `/etc/pki/tls/certs/ca-bundle.crt`), for example with `update-ca-trust` if the image has it; set the installer's `supervisor` image role to it (a gateway Helm upgrade) | **Yes** (only lever in 0.1.3; live PASS 2026-12-23) | No: rebuild when the CA changes | Custom image of a Red Hat component (support impact); fits a slowly rotating enterprise CA |
| 4 | Public/commercial certificate on the MaaS route | Yes | n/a | Doesn't solve non-commercial endpoints (the stated requirement) |
| 5 | In-cluster MaaS Service instead of the route | n/a | n/a | Blocked by MaaS's own NetworkPolicies (agent-sandbox c3); still TLS with a service CA the supervisor doesn't trust |

## Recommendation

- **Short term (3.6 GA):** option 3 (derived supervisor image) is the only lever. Built locally on 2026-12-23 from
  `images/supervisor-private-ca/Containerfile`. The GA supervisor image is RHEL 9.8 with `update-ca-trust`, and its
  bundle went from 118 to 119 certificates with the lab ingress CA added as an anchor. Proving it live needs a Helm
  upgrade of the test gateway's supervisor image, a new approval and a GO. Option 1 applies only if we accept the
  0.1.7 chart.
- **Product:** option 2. Ask for the supervisor to trust the cluster CA bundle (CNO `inject-trusted-cabundle` or
  RHOAI `odh-trusted-ca-bundle`) through the installer, building on upstream `additionalCaConfigMapName` with a
  configurable key. Relate it to the disconnected-install strategy issue, since disconnected clusters almost always
  use a private CA. Draft and filing stay with Dan.
- Check first whether the TLS-stack move to system OpenSSL changes where trust is read (it could make option 3's
  file path the only one that matters, or add `/etc/pki/ca-trust` directly).

## Live proof, 2026-12-23 (option 3 on the 3.6 GA chart): PASS

- Image: `images/supervisor-private-ca/Containerfile` on the GA supervisor image, plus the lab ingress CA (public
  certificates only). Pushed by digest to an ImageStream in the test gateway namespace.
- `helm upgrade --reuse-values` setting only `supervisor.image.*`. The server dry-run diff showed just the
  gateway config `supervisor_image` line and its `checksum/gateway-config` annotation. The gateway pod restarted
  1/1; provider and workspace were intact.
- New sandbox with the `maas` provider: its supervisor pod ran the derived image. One chat call to
  `/llm/qwen3-8b/v1/chat/completions` returned **HTTP 200** (model `qwen3-8b`). The supervisor logged
  `HTTP:POST ALLOWED ... [policy:_provider_maas engine:l7]` with no TLS failure, where step 1 had `ssl_verify=19`.
  The first call used `/v1/chat/completions` by mistake and got 404 from MaaS, which already showed TLS working.
- Credential isolation unchanged: no service account token, the sandbox sees only the `openshell:resolve:`
  placeholder, the key appears in 0 files across the pod, supervisor pod and Sandbox CR YAML and the logs, and the
  sandbox service account can't read secrets. Injection is shown by the 200 (MaaS returns 401 without a valid key);
  0.1.3 logs no explicit injection line at INFO.
- Cleanup: sandbox deleted; `helm rollback` to revision 1; the running gateway config shows the GA supervisor digest
  again. The ImageStream was kept for now.
- Logs: `out/live/supca/` (not tracked).

- Product request filed by Dan on 2026-12-23: RHAIRFE-4150 (public).
