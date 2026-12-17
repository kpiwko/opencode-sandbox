#!/usr/bin/env python3
"""Assert the image inputs that are cheap to break and costly to debug.

Each failure below is silent at build time and only shows up inside a sandbox: a
binary that cannot exec, a plugin that cannot be installed without network, a path
the egress policy then denies, or a main process that dies on startup.
"""

from __future__ import annotations

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CONTAINERFILE = (ROOT / "Containerfile").read_text()
WORKFLOW = (ROOT / ".github" / "workflows" / "build.yml").read_text()

UBI = "registry.access.redhat.com/ubi9/ubi@sha256:"
NODE = "registry.access.redhat.com/ubi9/nodejs-24@sha256:"
PLUGIN_DIR = "/usr/local/share/opencode/plugins/opencode-plugin-otel"

failures: list[str] = []


def check(condition: bool, message: str) -> None:
    if not condition:
        failures.append(message)


# Both stages are RHEL content pinned by digest: a floating tag would move the
# workload under a consumer policy that pins binary paths.
check(UBI in CONTAINERFILE, "runtime base must be ubi9/ubi pinned by digest")
check(NODE in CONTAINERFILE, "plugin stage must be ubi9/nodejs-24 pinned by digest")
check(
    "registry.access.redhat.com/ubi9/ubi:" not in CONTAINERFILE,
    "runtime base must not use a floating tag",
)
check(
    "registry.access.redhat.com/ubi9/nodejs-24:" not in CONTAINERFILE,
    "plugin stage must not use a floating tag",
)

# OpenCode comes from the release tarball, so the checksum is the only proof of
# the artifact and must exist for every architecture we publish.
check("ARG OPENCODE_VERSION=" in CONTAINERFILE, "OpenCode version must be an explicit ARG")
check("ARG OPENCODE_SHA256_AMD64=" in CONTAINERFILE, "missing amd64 checksum")
check("ARG OPENCODE_SHA256_ARM64=" in CONTAINERFILE, "missing arm64 checksum")
check("sha256sum -c -" in CONTAINERFILE, "the downloaded tarball must be checksum-verified")
check("registry.npmjs.org/@opencode/cli-" in CONTAINERFILE, "OpenCode must come from the release tarball")
# The upstream installer executes the binary, which cannot run under emulation.
check("opencode.ai/v2/install" not in CONTAINERFILE, "must not use the install script")

# The plugin is consumed as a directory; the consumer config points at this path.
check("ARG OTEL_PLUGIN_VERSION=" in CONTAINERFILE, "plugin version must be pinned")
check("npm pack \"@devtheops/opencode-plugin-otel" in CONTAINERFILE, "plugin must be fetched and pinned")
check(f"COPY --from=plugin /out/otel {PLUGIN_DIR}" in CONTAINERFILE, "plugin copy target changed")

# OpenShell passes the main process as arguments, so an inherited entrypoint turns
# `sleep infinity` into a script path.
check("\nENTRYPOINT []\n" in CONTAINERFILE, "the entrypoint must be cleared")

# The image ships an unprivileged identity for native runs. OpenShell runs the
# workload as its own uid, so the real contract is only /sandbox as the home.
check("--uid 998" in CONTAINERFILE, "image must declare an unprivileged uid")
check("--home-dir /sandbox" in CONTAINERFILE, "home must be /sandbox")
check("USER sandbox" in CONTAINERFILE, "image must run as the unprivileged sandbox user")
check("WORKDIR /sandbox" in CONTAINERFILE, "workdir must match the sandbox home")

# Every architecture is built natively, so the binary must prove itself during the
# build; there is no knob to skip that.
check("VERIFY_BINARY" not in CONTAINERFILE, "no opt-out from the version check")
check("installed=\"$(/usr/local/bin/opencode --version)\"" in CONTAINERFILE,
      "the build must verify the installed opencode version")

# The version is declared twice: in the Containerfile (what gets installed) and in
# the workflow (what gets tagged). They must not drift.
def _arg(name: str) -> str | None:
    for line in CONTAINERFILE.splitlines():
        if line.startswith(f"ARG {name}="):
            return line.split("=", 1)[1].strip()
    return None


def _workflow_env(name: str) -> str | None:
    for line in WORKFLOW.splitlines():
        if line.strip().startswith(f"{name}:"):
            return line.split(":", 1)[1].strip()
    return None


container_version = _arg("OPENCODE_VERSION")
check(container_version is not None, "Containerfile must declare OPENCODE_VERSION")
check(
    container_version == _workflow_env("OPENCODE_VERSION"),
    f"workflow OPENCODE_VERSION ({_workflow_env('OPENCODE_VERSION')}) must match the image ({container_version})",
)

check("ARG PYTEST_VERSION=" in CONTAINERFILE, "pytest version must be pinned")
check('installed="$(/usr/local/bin/pytest --version)"' in CONTAINERFILE, "Containerfile must verify /usr/local/bin/pytest version at build time")
check("python3.12 -m venv /usr/local/lib/pytest-venv" in CONTAINERFILE, "pytest must be installed in a venv")
check("/usr/local/lib/pytest-venv/bin/pip install --no-cache-dir" in CONTAINERFILE, "pytest venv pip install missing")
check("a+rX /usr/local/lib/pytest-venv" in CONTAINERFILE, "pytest venv must be world-readable")
check("--no-cache-dir" in CONTAINERFILE, "pip installs must use --no-cache-dir")
check("dnf clean all" in CONTAINERFILE, "dnf caches must be cleaned")
check("command -v pytest" in WORKFLOW, "CI must smoke-test pytest location")
check("pytest --version" in WORKFLOW, "CI must smoke-test pytest version")
check("10001" in WORKFLOW, "CI must test pytest as arbitrary uid 10001")

gh_version = _arg("GH_VERSION")
check(gh_version is not None, "Containerfile must declare GH_VERSION")
check(gh_version == _workflow_env("GH_VERSION"), f"workflow GH_VERSION ({_workflow_env('GH_VERSION')}) must match image ({gh_version})")

glab_version = _arg("GLAB_VERSION")
check(glab_version is not None, "Containerfile must declare GLAB_VERSION")
check(glab_version == _workflow_env("GLAB_VERSION"), f"workflow GLAB_VERSION ({_workflow_env('GLAB_VERSION')}) must match image ({glab_version})")

pytest_version = _arg("PYTEST_VERSION")
check(pytest_version is not None, "Containerfile must declare PYTEST_VERSION")
check(
    pytest_version == _workflow_env("PYTEST_VERSION"),
    f"workflow PYTEST_VERSION ({_workflow_env('PYTEST_VERSION')}) must match the image ({pytest_version})",
)

check("ubuntu-24.04-arm" in WORKFLOW, "CI must build arm64 natively")
check("redhat-actions/buildah-build" in WORKFLOW, "CI must build with buildah")
check("podman manifest push --all" in WORKFLOW, "CI must publish one multi-arch manifest")
check("--digestfile" in WORKFLOW, "CI must surface the digest to pin")
check("packages: write" in WORKFLOW, "CI needs packages: write to push")
check("setup-qemu" not in WORKFLOW, "no emulation: both architectures build natively")
check("pull_request:" in WORKFLOW, "CI must build on pull_request")
check("github.event_name != 'pull_request'" in WORKFLOW, "CI must gate publishing on pull_request")
check("--system" in CONTAINERFILE, "useradd/groupadd must use --system for uid 998")
check("zsh" in CONTAINERFILE, "image must install zsh")
check(" git" in CONTAINERFILE or " git;" in CONTAINERFILE, "image must install git")
check("GH_VERSION" in CONTAINERFILE, "gh version must be pinned")
check("GLAB_VERSION" in CONTAINERFILE, "glab version must be pinned")
check("GH_SHA256_AMD64" in CONTAINERFILE, "gh amd64 checksum missing")
check("GH_SHA256_ARM64" in CONTAINERFILE, "gh arm64 checksum missing")
check("GLAB_SHA256_AMD64" in CONTAINERFILE, "glab amd64 checksum missing")
check("GLAB_SHA256_ARM64" in CONTAINERFILE, "glab arm64 checksum missing")
check("/usr/local/bin/gh --version" in CONTAINERFILE, "gh version must be verified in Containerfile")
check("/usr/local/bin/glab --version" in CONTAINERFILE, "glab version must be verified in Containerfile")
check("10001" in CONTAINERFILE, "image must declare uid 10001 for OpenShell")
check("/bin/zsh" in CONTAINERFILE, "sandbox shell must be /bin/zsh")
check("DELTA_VERSION" in CONTAINERFILE, "delta version must be pinned")
check("DELTA_SHA256_AMD64" in CONTAINERFILE, "delta amd64 checksum missing")
check("DELTA_SHA256_ARM64" in CONTAINERFILE, "delta arm64 checksum missing")
check("/usr/local/bin/delta" in CONTAINERFILE, "delta must be installed under /usr/local/bin/delta")
check("/etc/gitconfig" in CONTAINERFILE, "system gitconfig must configure delta pager")
check("tig" in CONTAINERFILE, "image must install tig")

check("JIRA_CLI_VERSION" in CONTAINERFILE, "jira-cli version must be pinned")
check("JIRA_CLI_SHA256_AMD64" in CONTAINERFILE, "jira-cli amd64 checksum missing")
check("JIRA_CLI_SHA256_ARM64" in CONTAINERFILE, "jira-cli arm64 checksum missing")
check("/usr/local/bin/jira" in CONTAINERFILE, "jira must be installed under /usr/local/bin/jira")
check("/usr/local/bin/jira version" in CONTAINERFILE, "jira version must be verified in Containerfile")

check("ARG UV_VERSION=" in CONTAINERFILE, "uv version must be pinned")
check("ARG UV_SHA256_AMD64=" in CONTAINERFILE, "uv amd64 checksum missing")
check("ARG UV_SHA256_ARM64=" in CONTAINERFILE, "uv arm64 checksum missing")
check("/usr/local/bin/uv" in CONTAINERFILE, "uv must be installed under /usr/local/bin/uv")
check("/usr/local/bin/uvx" in CONTAINERFILE, "uvx must be installed under /usr/local/bin/uvx")
check("ARG JQ_VERSION=" in CONTAINERFILE, "jq version must be pinned")
check("ARG JQ_SHA256_AMD64=" in CONTAINERFILE, "jq amd64 checksum missing")
check("ARG JQ_SHA256_ARM64=" in CONTAINERFILE, "jq arm64 checksum missing")
check("/usr/local/bin/jq" in CONTAINERFILE, "jq must be installed under /usr/local/bin/jq")
check(" make" in CONTAINERFILE or " make;" in CONTAINERFILE, "image must install make")
check("python3.11" in CONTAINERFILE, "image must install python3.11")
check("ln -sf /usr/bin/python3.12 /usr/local/bin/python3" in CONTAINERFILE, "python3 symlink must point to python3.12")
check("COPY --from=plugin /usr/bin/node" not in CONTAINERFILE, "must not partially copy node from plugin stage")
check("node --version" in CONTAINERFILE, "build must verify node version")
check("npm --version" in CONTAINERFILE, "build must verify npm version")
check("/usr/local/bin/jq --version" in CONTAINERFILE, "jq version must be verified in Containerfile")

jira_version = _arg("JIRA_CLI_VERSION")
check(jira_version is not None, "Containerfile must declare JIRA_CLI_VERSION")

uv_version = _arg("UV_VERSION")
check(uv_version is not None, "Containerfile must declare UV_VERSION")
check(uv_version == _workflow_env("UV_VERSION"), f"workflow UV_VERSION ({_workflow_env('UV_VERSION')}) must match image ({uv_version})")
jq_version = _arg("JQ_VERSION")
check(jq_version is not None, "Containerfile must declare JQ_VERSION")
check(jq_version == _workflow_env("JQ_VERSION"), f"workflow JQ_VERSION ({_workflow_env('JQ_VERSION')}) must match image ({jq_version})")

if failures:
    for failure in failures:
        print(f"FAIL: {failure}", file=sys.stderr)
    raise SystemExit(1)

print("ok: image inputs match the documented contract")
