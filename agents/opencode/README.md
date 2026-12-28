# OpenCode adapter

This adapter packages `opencode-ai` 1.17.1 from the native
`opencode-linux-x64` npm artifact on a digest-pinned Red Hat UBI 9 minimal
base. The published SHA-512 integrity value is checked during the build. The
native executable is installed at `/usr/local/bin/opencode`, which is also the
binary named in the OpenShell MaaS network policy.

The MaaS provider is OpenAI-compatible. OpenShell supplies
`OPENAI_BASE_URL=https://<maas-host>/llm/<model>/v1` and injects an
`OPENAI_API_KEY` placeholder for supervisor-side resolution. The adapter does
not write the key or an OpenCode credential file. A non-secret
`OPENCODE_CONFIG_CONTENT` selects the OpenAI provider, references both values
through OpenCode's `{env:...}` substitution, and registers the selected model.
Verification runs:

```text
opencode run --model openai/<model> "Reply with exactly OPENCODE_OK"
```

## Verification status

Locally verified: the image builds, its release checksum passes, the native
binary runs as an arbitrary non-root UID with `HOME=/sandbox`, and dry-run
create/policy/verification rendering selects the adapter binary and command.

UNVERIFIED live: sandbox creation on RHOAI 3.6 OpenShell, supervisor
placeholder resolution for OpenCode, MaaS inference, policy allow/deny audit
events, UI forwarding, lifecycle persistence, and cleanup. OpenShell remains a
Technology Preview in RHOAI 3.6; the OpenCode starter-kit recipe was tested
against a later upstream OpenShell release.

## Image hygiene

The Containerfile has two stages: `curl-minimal`, `gzip` and `tar` are
installed only in the fetch stage, and the runtime stage copies in just the
verified binary. (The UBI 9 minimal base itself ships `curl-minimal`; the
sandbox policy grants network access only to `/usr/local/bin/opencode`.)

Re-pin the base digest in both `Containerfile` and `agent.conf` when Red Hat
publishes a new UBI 9 minimal image, then rebuild and re-scan. On 2026-12-28 the
re-pin to the 9.9 base fixed the stale `ca-certificates` (CVE-2026-114406) and
cut Grype's results from 1 Critical / 57 High to 0 Critical / 3 High; the three
remaining are krb5-libs CVEs with no fix available yet.

Grype and similar scanners cannot inventory the opencode native executable (it
carries no package metadata), so image scans give no CVE coverage for the
agent itself. When bumping `OPENCODE_VERSION`, check the upstream
[sst/opencode security advisories](https://github.com/sst/opencode/security/advisories)
and release notes for that version, and update the SHA-512 build argument.
