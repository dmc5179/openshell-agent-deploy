# OpenClaw state and log permissions in an OpenShell sandbox

Status: no supported application-level fix exists in the pinned OpenClaw
2026.12.1-beta.4 (`b5f4e6c`). The finding below was reproduced locally on
2026-12-28. A platform fix remains UNVERIFIED.

## Evidence

The OpenShell 0.1.3 sandbox mounts the workspace as `HOME=/sandbox`. Live
evidence supplied for this investigation showed:

```text
drwxrwsr-x root <fsgroup-gid> /sandbox
```

The sandbox UID is not the directory owner, so it cannot remove group write
permission or add the sticky bit. A local container using a root-owned,
group-writable setgid tmpfs reproduced the failure with the current clean
image:

```text
$ podman run --rm --network none --tmpfs /sandbox:mode=2775 \
    --user 1000:0 -e HOME=/sandbox \
    localhost/openclaw-sandbox:6a93fb5d225a-ec1957517c3b-clean ...
[openclaw] log directory unavailable; records dropped ...
Directory $HOME is writable by group or others and has no sticky bit.
...
[terminal-upload] recovery failed; retrying: Error: Directory $HOME is
writable by group or others and has no sticky bit.
...
[gateway] log file: unavailable
```

The requested random UID `1000940000` is outside this rootless Podman's UID
mapping (`crun: setresuid ... Invalid argument`), so UID 1000 with supplemental
group 0 was used. This preserves the relevant condition: the process can write
through the directory group but does not own `/sandbox`.

## Installed-code finding

The image contains OpenClaw 2026.12.1-beta.4 (`b5f4e6c`). The installed
distribution was copied from
`/usr/local/lib/openclaw/node_modules/openclaw/dist` to `/tmp/p14-src` with
`podman create` and `podman cp`.

`tmp-openclaw-dir-Bgdhqnph.mjs` implements the check (formatted here only for
readability; the installed file is minified):

```js
const canonical = fs.realpathSync.native(candidate);
for (let ancestor = path.dirname(canonical); ;
     ancestor = path.dirname(ancestor)) {
  const stat = lstatSync(ancestor);
  if ((stat.mode & 0o022) !== 0 && (stat.mode & 0o1000) === 0) {
    throw new Error(`Directory ... is writable by group or others ...`);
  }
  if (path.dirname(ancestor) === ancestor) return;
}
```

The logger calls that check from
`logging/logger-file.worker-logger-file-io-BubXVrqx.mjs` when resolving the
default log target:

```js
resolvePreferredOpenClawTmpDir({
  preferredDir: path.join(options.stateDir, "logs"),
  tmpdir: () => path.join(options.stateDir, "tmp"),
  stateDir: options.stateDir
})
```

Consequently, making `/sandbox/.openclaw` or another child mode 0700 does not
solve the problem. `realpathSync` canonicalizes the target and the loop still
checks its `/sandbox` ancestor. This was confirmed by setting
`OPENCLAW_HOME=/sandbox/.openclaw-home`: the image wrapper created the private
home as mode 2700 and its profile directories as mode 0700, but OpenClaw still
reported the same unsafe `$HOME` ancestor.

The string `trustedWritableAncestors` occurs in only two installed files:
`package-update-activation-recovery.mjs` and `managed-handoff-runtime.mjs`.
Both copies use it for temporary package-update workspace admission and emit
this warning:

```text
Temp workspace ancestor write protection is bypassed by
trustedWritableAncestors; external isolation must prevent untrusted writers...
```

The key does not occur in `zod-schema-C7sFMh7S.mjs`, the logger worker, or the
general temporary-directory resolver. It is therefore not an OpenClaw user
configuration setting for this failure in the pinned build.

## Decision

No image or wrapper change is made.

- Pointing state at an owner-only child of `/sandbox` still fails because the
  check walks through `/sandbox`.
- `trustedWritableAncestors` cannot configure this checker.
- Pointing state and logs at `/tmp` would avoid the check, but would make agent
  state and logs ephemeral across pod replacement. That is not a fix for the
  persistent OpenShell workspace and was rejected.
- Globally disabling or patching the installed check would weaken OpenClaw's
  protection and is outside the allowed approach.

The narrow fix must be at the platform boundary: mount `/sandbox` with a sticky
bit, make the sandbox UID its owner without making it group/other writable, or
use an OpenClaw release that exposes a narrowly scoped ancestor trust setting
to the logger and temporary-directory resolver. The first two options require
an OpenShell or Agent Sandbox change because the workload UID cannot chmod the
PVC mount root.

## Verification status

Locally VERIFIED:

- The current image reproduces the dropped-log warning and reports its log file
  as unavailable during a 20-second gateway run.
- The gateway otherwise starts, creates its SQLite state under
  `/sandbox/.openclaw`, and exits cleanly when `timeout` sends SIGTERM.
- A mode-2700 private OpenClaw home under `/sandbox` does not bypass the
  ancestor check.
- As a control, changing only the simulated mount mode from 2775 to 3775 makes
  `openclaw --profile local config validate` pass, removes the warning, and
  produces mode-0600 profile and gateway logs. This proves the sticky-bit
  platform option satisfies the installed checker; it does not prove that the
  live OpenShell mount can be configured that way.

UNVERIFIED:

- Whether a future OpenClaw build applies a supported trusted-ancestor setting
  to both logging and general temporary-directory resolution.
- Whether an OpenShell/Agent Sandbox configuration can provide a sticky or
  owner-private `/sandbox` mount while preserving the required PVC and fsGroup
  behavior.
- No live cluster check was performed as part of this local-only work.

