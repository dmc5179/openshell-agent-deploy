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
