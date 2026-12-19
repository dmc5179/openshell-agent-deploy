# Agent adapter contract

Each `agents/<name>/` adapter supplies the agent-specific inputs consumed by
the shared lifecycle scripts:

- `agent.conf`: shell-sourceable metadata: names, image inputs, main command,
  resolved policy binary, UI port, and verification mode/token.
- `policy.yaml`: default deny policy installed in the agent image.
- `policy-egress-maas.yaml.tmpl`: MaaS-only egress rule template. Placeholders
  are rendered in a later policy phase; they must remain quoted valid YAML.
- `provider-maas.yaml.tmpl`: OpenAI-compatible MaaS provider profile for the
  adapter's resolved binary.
- `README.md`: adapter provenance, build status, and agent-specific notes.
- `Containerfile`: image recipe. It is deliberately absent until that agent's
  image-build phase is complete.

An adapter must define every key used by `scripts/lib/common.sh`; shared
scripts must not contain agent-specific executable paths or launch commands.
