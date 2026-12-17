# container image

An OpenCode sandbox workload image for the OpenShell runtime, built on **Red Hat
UBI9** from `registry.access.redhat.com`: a pinned OpenCode binary plus the pinned
OpenTelemetry plugin, at paths that a deny-by-default sandbox policy allows.

Published to `ghcr.io/kpiwko/opencode-sandbox` for `linux/amd64` and
`linux/arm64`. The consumer is the `openshell/opencode` stage in
[kpiwko/dotfiles](https://github.com/kpiwko/dotfiles), which pins one digest of
this image and ships the matching `opencode.json` and egress policy.

## Why a custom image

The published `ghcr.io/anomalyco/opencode` image ships OpenCode 1.x, which drops
the V2 `providers` block with a compatibility warning and then cannot resolve a
model. The OpenShell community base has no OpenCode at all. This image adds
OpenCode 2 to UBI9 and keeps the sandbox contract the consumer relies on: a
`/sandbox` home, an unprivileged default user, and no entrypoint. Note that
OpenShell runs the workload as its own arbitrary uid (`10001` in a live sandbox),
not the image's `USER`, so nothing may depend on the image's uid or ownership.

UBI9 is used for both stages, so the image depends on RHEL content only, pinned by
digest — no Docker Hub, no distribution base image. `opencode --version` is
verified inside the build, which is possible exactly because every architecture is
built natively.

## What is pinned, and why

| Input | Pin | Why |
| --- | --- | --- |
| Runtime base | `ubi9/ubi` digest | A floating tag would move the workload under a policy that pins binary paths |
| Plugin stage | `ubi9/nodejs-24` digest | `npm install` for the plugin, at a pinned interpreter |
| OpenCode | version + per-arch SHA-256 (`OPENCODE_VERSION` 2.5.1) | Downloaded from the release tarball; the checksum is what proves the artifact |
| OTEL plugin | version | Baked in, because the sandbox policy denies `registry.npmjs.org` |
| pytest | version (`PYTEST_VERSION`) | Installed under `/usr` (`/usr/local/bin/pytest`) so it works with `/usr` read-only and as arbitrary uid |
| `gh` | version + per-arch SHA-256 (`GH_VERSION` 2.107.0) | GitHub CLI under `/usr/local/bin/gh` |
| `glab` | version + per-arch SHA-256 (`GLAB_VERSION` 1.138.0) | GitLab CLI under `/usr/local/bin/glab` |
| `zsh` / `git` | distro package | From UBI9 public repos via `dnf install` |
| tig | distro package | From UBI9 via dnf install |
| delta | version + per-arch SHA-256 (DELTA_VERSION 0.23.0) | git-delta under /usr/local/bin/delta, git diff pager |
| `jira` | version + per-arch SHA-256 (`JIRA_CLI_VERSION` 1.7.0) | Jira CLI (`ankitpokhrel/jira-cli`) under `/usr/local/bin/jira` |
| `openshell` UID 10001 | passwd entry | Ensures `id -un` resolves cleanly when OpenShell runs as UID 10001 |
| `make` | distro package | From UBI9 `python3.11` + `make` via `dnf install` |
| `python3.11` / `python3` | distro + symlink | `python3.11` from UBI9; `/usr/local/bin/python3` → `/usr/bin/python3.12` (system `/usr/bin/python3` stays 3.9) |
| `node` / `npm` | distro module | `nodejs:22` module from UBI9 AppStream |
| `uv` / `uvx` | version + per-arch SHA-256 (`UV_VERSION` 0.13.17) | Astral `uv` under `/usr/local/bin/uv` + `uvx` |
| `jq` | version + per-arch SHA-256 (`JQ_VERSION` 1.8.2) | `jqlang/jq` under `/usr/local/bin/jq` |

Two constraints shape the build:

- **The plugin must load without network.** A `plugins` entry naming an npm
  package makes OpenCode run `npm install` at startup. Under a deny-by-default
  policy that fails, and telemetry silently disappears. The plugin is installed in
  a build stage and consumed as a directory.
- **No emulation.** OpenCode is a Bun binary and aborts under QEMU, so CI builds
  each architecture on a native runner (`ubuntu-24.04`, `ubuntu-24.04-arm`) with
  Podman/Buildah, then assembles one manifest with `podman manifest`. That is also
  why the upstream installer cannot be used: it executes the binary to verify it.

## Layout contract

These paths are referenced by the consumer's `opencode.json` and policy. Changing
them is a breaking change for that stage:

| Path / property | Meaning |
| --- | --- |
| `/usr/local/bin/opencode` | Binary, used as the egress policy's `binaries[].path` |
| `/usr/local/share/opencode/plugins/opencode-plugin-otel` | Plugin directory loaded by `plugins` |
| `/usr/local/bin/pytest` | Pytest binary (under `/usr`, world-readable for arbitrary uid) |
| `/sandbox` | Home and workdir; the image declares `USER sandbox` (uid 998) |
| `/usr/local/bin/gh` | GitHub CLI |
| `/usr/local/bin/glab` | GitLab CLI |
| `/usr/local/bin/delta` | git-delta diff pager (DELTA_VERSION 0.23.0) |
| `/usr/local/bin/jira` | Jira CLI (`ankitpokhrel/jira-cli` 1.7.0) |
| `/usr/local/bin/tig` | tig text-mode git UI (distro package) |
| `/usr/local/bin/python3` | `python3` → `python3.12` symlink (UBI9 system `python3` 3.9 untouched) |
| `/usr/bin/python3.11` | Python 3.11 |
| `/usr/bin/make` | GNU make |
| `/usr/bin/node` / `/usr/bin/npm` | Node.js 22 LTS + npm |
| `/usr/local/bin/uv` / `/usr/local/bin/uvx` | Astral uv 0.13.17 |
| `/usr/local/bin/jq` | jq 1.8.2 |
| `/etc/gitconfig` | System gitconfig: `core.pager = delta`, `interactive.diffFilter = delta --color-only` |
| No `ENTRYPOINT` | OpenShell passes the main process as arguments; an inherited entrypoint would turn `sleep infinity` into a script path |

`/usr` is read-only in the sandbox policy; nothing here is written at runtime.

## Build and publish

Pull requests build and smoke-test both architectures natively without publishing. CI publishes only on push to `main`, on a `v*` tag, and on manual dispatch:

```sh
gh workflow run build.yml --repo kpiwko/opencode-sandbox
```

The manifest job prints the digest to pin in its summary. Copy it into the
consumer's `create-sandbox.sh`; a floating tag would change the workload under a
policy that pins binary paths.

Local build of the native architecture:

```sh
podman build -t opencode-sandbox:local .
podman run --rm opencode-sandbox:local opencode --version
```

There is no multi-arch local script: a foreign-architecture build cannot run the
`opencode --version` check the Dockerfile insists on, and Bun aborts under
emulation. Publish through CI, which needs `write:packages` that a developer `gh`
login does not carry.

## Checks

`scripts/check-inputs.py` asserts the invariants that are cheap to get wrong and
expensive to debug at runtime: digests pinned, checksums per architecture, plugin
path, cleared entrypoint, an unconditional version check, pytest pinned and verified, native CI, and that the
OpenCode version in the Dockerfile matches the one the workflow tags. CI runs it
before building, and the build job smoke-tests the resulting image
(`opencode --version`, uid 998, plugin file, `pytest --version` and offline arbitrary-uid run).
