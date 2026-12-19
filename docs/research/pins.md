# Pinned inputs

These pins were measured from the named local Git clones on 2026-12-18. Image
metadata was measured with anonymous `skopeo inspect --no-tags`; the unmodified
JSON responses are in `docs/research/image-inspect/`.

## Source repositories

| Input | Revision | Notes |
|---|---|---|
| Platform | `a77a184e53b12928317246223fe45c509efa5936` | Commit date `2026-12-17T20:44:39-05:00` |
| Agentic starter kits | `56605d6735d3e6ab9598e808fa2494b408b177e1` | Source of all agent recipes below |
| OpenShell `v0.1.3` | `e1f3c82caa3ed3b65de22889ae7ef32a774878ef` | Upstream tag commit |
| OpenShell `v0.1.7` | `5d25211b25a8fc887e8d5c606d57d6ab22f1d76c` | Upstream tag commit |
| OpenShell `v0.1.11` | `2b03ec2d43c574ebe8df85426ddb7ceb98fc50c2` | Upstream tag commit |
| RHOAI 3.6 OpenShell | `480b6c7d` | `rhoai-3.6`; `v0.1.3-rhaiv.1` plus 187 commits |

RHOAI 3.6 uses gateway chart `0.1.3` and dashboard chart `0.1.5`. The mandated
platform image set contains gateway, supervisor, sandbox, and dashboard image
digests. It has no CLI image or digest, so `config/platform.lock` records that
field as unavailable rather than inferring a value.

## Agent base images

| Agent recipe | `FROM` source | Anonymous inspect | Digest observed | Created | Architecture |
|---|---|---|---|---|---|
| OpenClaw | `agents/openclaw/deployment/Containerfile.openshell:20` | yes | `sha256:6a93fb5d225a44990bbc6a8eb7f05e157550ac4e74496a42e709ec825e085189` | 2026-12-09 | amd64 |
| opencode | `agents/opencode/deployment/Containerfile.openshell:9` | yes | `sha256:2d191ead0a115e6719a7d294e899ab9df8363d214b863bb132ec53ab1c7ed282` | 2026-07-21 | amd64 |
| opencode MLflow | `agents/opencode/deployment/Containerfile.openshell-mlflow:9` | yes | `sha256:2d191ead0a115e6719a7d294e899ab9df8363d214b863bb132ec53ab1c7ed282` | 2026-07-21 | amd64 |
| Claude Code | `agents/claude-code/deployment/Containerfile.openshell:12` | yes | `sha256:663ff53941b7442c26f31af2922553d7a80896583517db69740a7bed76625f42` | 2026-06-11 | amd64 |
| Codex | `agents/codex/deployment/Containerfile.openshell:25` | yes | `sha256:d6b3531266855c8bceba2d49118b8f64cab7a5c042e16a6eb1dad3677aa3ed89` | 2026-12-14 | amd64 |

All four unique images advertise Red Hat UBI license terms and Red Hat vendor
labels. OpenClaw and Codex are already digest-pinned. Both opencode recipes use
the mutable tag `0.3.27`, while Claude Code uses the especially mutable
`latest`; their observed digests are pinned in `config/agents.lock` for later
recipe hardening. OpenClaw is the only recipe here with a default policy file:
`agents/openclaw/deployment/policy.yaml`, installed as
`/etc/openshell/policy.yaml`.
