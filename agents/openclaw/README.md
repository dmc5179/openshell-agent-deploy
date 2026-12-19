# OpenClaw adapter

This adapter follows the pinned starter-kit recipe at commit `56605d6`, in
`agents/openclaw/deployment/`. The upstream README lines 119-182 define the
image-reference create flow, main command, port 18789, resolved
`/usr/bin/node-26` policy binary, and persistent `/sandbox` configuration.

The digest-pinned `Containerfile` preserves the upstream base, policy path, and
`sandbox` user. `scripts/10-build-image.sh` builds it locally and defaults to a
dry run; P4 build evidence and scan results are in `docs/image-openclaw.md`.
