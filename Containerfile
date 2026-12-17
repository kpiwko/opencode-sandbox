# OpenCode sandbox workload image, on Red Hat UBI9.
#
# Consumed by the `openshell/opencode` stage in kpiwko/dotfiles, which pins one
# digest of this image and ships the matching opencode.json and egress policy.
# The paths below are a contract with that stage; see README.md.
#
# Why a custom image at all: the published `ghcr.io/anomalyco/opencode` image
# ships OpenCode 1.x, which silently drops V2 configuration (`providers`), and the
# OpenShell community base ships no OpenCode at all.
#
# Both stages use RHEL content from registry.access.redhat.com, pinned by digest,
# so the image does not depend on Docker Hub.

# Build stage: only to install the OTEL plugin with its dependency tree.
FROM registry.access.redhat.com/ubi9/nodejs-24@sha256:0067c15398ece743e462637c8581b1b31027a7a2d3112e610ad700bde3b03f1b AS plugin

ARG OTEL_PLUGIN_VERSION=2.1.0

USER 0
WORKDIR /plugin

# The plugin is baked in rather than installed at runtime: the sandbox policy is
# deny-by-default and does not permit registry.npmjs.org, so a `plugins` entry
# naming an npm package fails to install and telemetry silently vanishes.
RUN set -eu; \
    npm pack "@devtheops/opencode-plugin-otel@${OTEL_PLUGIN_VERSION}" >/dev/null; \
    mkdir -p /out/otel; \
    tar -xzf ./*.tgz -C /out/otel --strip-components=1; \
    cd /out/otel; \
    npm install --omit=dev --no-audit --no-fund --ignore-scripts; \
    test -f /out/otel/dist/index.js

FROM registry.access.redhat.com/ubi9/ubi@sha256:6636b79fba9e5044360366f189333c30b5ce528efd92c40c68b074592b971fcd

ARG TARGETARCH
ARG OPENCODE_VERSION=2.5.1
ARG OPENCODE_SHA256_AMD64=1619d2272a1431b2fe3404a630d916b358979af24de908b1edf01048f849e308
ARG OPENCODE_SHA256_ARM64=c9d41425539eb25d55270ef97ab8ea24275f533d34d2eb08ce7101fb41207b14
ARG PYTEST_VERSION=9.2.0
ARG GH_VERSION=2.107.0
ARG GLAB_VERSION=1.138.0
ARG GH_SHA256_AMD64=3ff57ee1d323cf8ccb836f8fa4e59b9490aec0ebf596478e90f2ddd796bbb270
ARG GH_SHA256_ARM64=2aa49071b5cc4665ae6f3af7d513f874fa9a648daf0aa4107f0630444ffbca1f
ARG GLAB_SHA256_AMD64=e05114f037d4d93a80003c410473c271421808c2939163d490fc30d4107d9971
ARG GLAB_SHA256_ARM64=568c4b073c3d5c3740e03652e54fdd879424108571c5d4b91313ad1ca2143f93

ARG UV_VERSION=0.13.17
ARG UV_SHA256_AMD64=aed32e5d7f83da8d91dc5cd266791282eb2c4d0393ae825d26786d1cf72ac55c
ARG UV_SHA256_ARM64=2eefc2d3869caf3d37b709ac7c06b5edf41fedae286a0c0d98f62ee20f8980b4
ARG JQ_VERSION=1.8.2
ARG JQ_SHA256_AMD64=b1c22172dd303f3be49e935aa56aa48a8b7a46e0bc838b4997d3bb451495870f
ARG JQ_SHA256_ARM64=8b85c817833814ddca00a144c33705546355afccf0cf39b188f3cdb48b852309

# OpenCode comes from the release tarball rather than the upstream installer, so
# we can pin a checksum per architecture and never execute a foreign-arch binary
# during the build. The version check below runs unconditionally: CI builds each
# architecture natively, so it always can.

USER 0

# Python / pytest live under /usr so they remain available when the sandbox
# policy mounts /usr read-only and runs as an arbitrary uid. Only the public
# UBI repos (ubi-9-baseos-rpms / ubi-9-appstream-rpms) are used, so the build
# works without RHEL entitlements on unsubscribed runners.

ARG JIRA_CLI_VERSION=1.7.0
ARG JIRA_CLI_SHA256_AMD64=b5e0ba4804f3f11f92c483d9a6ea9ebccec1c735cd2e12b0440cab9d7afd626a
ARG JIRA_CLI_SHA256_ARM64=80aa3cc02790892b29e1580a8e49eb49a6550815b362c5ef8c05aea1dee73a95

ARG DELTA_VERSION=0.23.0
ARG DELTA_SHA256_AMD64=1472cad04c27ef25e986a04bdec77f8eb0c2ba3b1a8c9c0a5ac5440e2a10c17a
ARG DELTA_SHA256_ARM64=372f3247b8a53201f254a914afebf168e56428d2bb4a2066c6cdf917c6a2ba21
RUN set -eu; \
    dnf install -y https://dl.fedoraproject.org/pub/epel/epel-release-latest-9.noarch.rpm; \
    dnf install -y --setopt=install_weak_deps=False python3.12 python3.11 make zsh git tig; \
    dnf clean all; rm -rf /var/cache/dnf /var/cache/yum

RUN dnf module enable -y nodejs:24 && dnf install -y --setopt=install_weak_deps=0 nodejs npm && dnf clean all; rm -rf /var/cache/dnf /var/cache/yum

RUN ln -sf /usr/bin/python3.12 /usr/local/bin/python3

RUN set -eu; \
    case "${TARGETARCH:-$(uname -m)}" in amd64|x86_64) uv_arch=x86_64; uv_sum="$UV_SHA256_AMD64" ;; arm64|aarch64) uv_arch=aarch64; uv_sum="$UV_SHA256_ARM64" ;; *) echo "unsupported arch" >&2; exit 1 ;; esac; \
    curl -fsSL "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-${uv_arch}-unknown-linux-gnu.tar.gz" -o /tmp/uv.tar.gz; \
    echo "${uv_sum}  /tmp/uv.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/uv.tar.gz -C /tmp; \
    install -m 0755 /tmp/uv-${uv_arch}-unknown-linux-gnu/uv /usr/local/bin/uv; \
    install -m 0755 /tmp/uv-${uv_arch}-unknown-linux-gnu/uvx /usr/local/bin/uvx; \
    chmod a+rX /usr/local/bin/uv /usr/local/bin/uvx; \
    rm -rf /tmp/uv-${uv_arch}-unknown-linux-gnu /tmp/uv.tar.gz; \
    /usr/local/bin/uv --version; /usr/local/bin/uvx --version

RUN set -eu; \
    case "${TARGETARCH:-$(uname -m)}" in amd64|x86_64) jq_arch=amd64; jq_sum="$JQ_SHA256_AMD64" ;; arm64|aarch64) jq_arch=arm64; jq_sum="$JQ_SHA256_ARM64" ;; *) echo "unsupported arch" >&2; exit 1 ;; esac; \
    curl -fsSL "https://github.com/jqlang/jq/releases/download/jq-${JQ_VERSION}/jq-linux-${jq_arch}" -o /tmp/jq; \
    echo "${jq_sum}  /tmp/jq" | sha256sum -c -; \
    install -m 0755 /tmp/jq /usr/local/bin/jq; \
    chmod a+rX /usr/local/bin/jq; \
    rm -f /tmp/jq; \
    /usr/local/bin/jq --version | grep -F "jq-${JQ_VERSION}"

RUN set -eu; \
    case "${TARGETARCH:-$(uname -m)}" in amd64|x86_64) delta_arch=x86_64; delta_suffix=unknown-linux-musl; delta_sum="$DELTA_SHA256_AMD64" ;; arm64|aarch64) delta_arch=aarch64; delta_suffix=unknown-linux-gnu; delta_sum="$DELTA_SHA256_ARM64" ;; *) echo "unsupported arch" >&2; exit 1 ;; esac; \
    curl -fsSL "https://github.com/dandavison/delta/releases/download/${DELTA_VERSION}/delta-${DELTA_VERSION}-${delta_arch}-${delta_suffix}.tar.gz" -o /tmp/delta.tar.gz; \
    echo "${delta_sum}  /tmp/delta.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/delta.tar.gz -C /tmp; \
    install -m 0755 "/tmp/delta-${DELTA_VERSION}-${delta_arch}-${delta_suffix}/delta" /usr/local/bin/delta; \
    chmod a+rX /usr/local/bin/delta; \
    rm -rf "/tmp/delta-${DELTA_VERSION}-${delta_arch}-${delta_suffix}" /tmp/delta.tar.gz; \
    /usr/local/bin/delta --version

RUN printf '%s\n' '[core]' '	pager = delta' '[interactive]' '	diffFilter = delta --color-only' '[delta]' '	navigate = true' '	light = true' > /etc/gitconfig && chmod a+r /etc/gitconfig

RUN set -eu; \
    python3.12 -m venv /usr/local/lib/pytest-venv; \
    /usr/local/lib/pytest-venv/bin/pip install --no-cache-dir "pytest==${PYTEST_VERSION}"; \
    ln -sf /usr/local/lib/pytest-venv/bin/pytest /usr/local/bin/pytest; \
    chmod -R a+rX /usr/local/lib/pytest-venv; \
    installed="$(/usr/local/bin/pytest --version)"; \
    case "$installed" in \
        *"pytest ${PYTEST_VERSION}"*|*"pytest-${PYTEST_VERSION}"*|*" ${PYTEST_VERSION}"*) : ;; \
        *) echo "unexpected pytest version: $installed (expected ${PYTEST_VERSION})" >&2; exit 1 ;; \
    esac

# Unprivileged default identity for native runs. OpenShell runs the workload as
# its own uid, so only the home path is a contract.
RUN set -eu; \
    groupadd --system --gid 998 sandbox; \
    useradd --system --uid 998 --gid 998 --home-dir /sandbox --shell /bin/zsh --no-create-home sandbox; \
    install -d -o 998 -g 998 -m 0755 /sandbox; \
    groupadd --system --gid 10001 openshell; \
    useradd --system --uid 10001 --gid 10001 --home-dir /sandbox --shell /bin/zsh --no-create-home openshell; \
    chmod 0777 /sandbox

RUN set -eu; \
    case "${TARGETARCH:-$(uname -m)}" in \
        amd64|x86_64) target=linux-x64; sum="$OPENCODE_SHA256_AMD64" ;; \
        arm64|aarch64) target=linux-arm64; sum="$OPENCODE_SHA256_ARM64" ;; \
        *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    tarball="/tmp/cli-${target}-${OPENCODE_VERSION}.tgz"; \
    curl -fsSL "https://registry.npmjs.org/@opencode/cli-${target}/-/cli-${target}-${OPENCODE_VERSION}.tgz" -o "$tarball"; \
    echo "${sum}  ${tarball}" | sha256sum -c -; \
    tar -xzf "$tarball" -C /tmp package/bin/opencode; \
    install -m 0755 /tmp/package/bin/opencode /usr/local/bin/opencode; \
    rm -rf /tmp/package "$tarball"; \
    installed="$(/usr/local/bin/opencode --version)"; \
    case "$installed" in \
        *"${OPENCODE_VERSION}"*) : ;; \
        *) echo "unexpected opencode version: $installed" >&2; exit 1 ;; \
    esac

# Read-only under /usr, which the filesystem policy allows. opencode.json points
# its `plugins` entry at this directory; a directory is loaded in place, unlike a
# package name, which triggers an npm install.
RUN set -eu; \
    case "${TARGETARCH:-$(uname -m)}" in amd64|x86_64) gh_arch=amd64; gh_sum="$GH_SHA256_AMD64"; glab_arch=amd64; glab_sum="$GLAB_SHA256_AMD64" ;; arm64|aarch64) gh_arch=arm64; gh_sum="$GH_SHA256_ARM64"; glab_arch=arm64; glab_sum="$GLAB_SHA256_ARM64" ;; *) echo "unsupported arch" >&2; exit 1 ;; esac; \
    curl -fsSL "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_${gh_arch}.tar.gz" -o /tmp/gh.tar.gz; \
    echo "${gh_sum}  /tmp/gh.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/gh.tar.gz -C /tmp; \
    install -m 0755 "/tmp/gh_${GH_VERSION}_linux_${gh_arch}/bin/gh" /usr/local/bin/gh; \
    chmod a+rX /usr/local/bin/gh; \
    rm -rf "/tmp/gh_${GH_VERSION}_linux_${gh_arch}" /tmp/gh.tar.gz; \
    /usr/local/bin/gh --version; \
    curl -fsSL "https://gitlab.com/api/v4/projects/gitlab-org%2Fcli/packages/generic/glab/${GLAB_VERSION}/glab_${GLAB_VERSION}_linux_${glab_arch}.tar.gz" -o /tmp/glab.tar.gz; \
    echo "${glab_sum}  /tmp/glab.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/glab.tar.gz -C /tmp; \
    install -m 0755 /tmp/bin/glab /usr/local/bin/glab; \
    chmod a+rX /usr/local/bin/glab; \
    rm -rf /tmp/bin /tmp/glab.tar.gz; rm -f /tmp/CHANGELOG.md /tmp/LICENSE /tmp/README.md; \
    /usr/local/bin/glab --version

RUN set -eu; \
    case "${TARGETARCH:-$(uname -m)}" in amd64|x86_64) jira_arch=x86_64; jira_sum="$JIRA_CLI_SHA256_AMD64" ;; arm64|aarch64) jira_arch=arm64; jira_sum="$JIRA_CLI_SHA256_ARM64" ;; *) echo "unsupported arch" >&2; exit 1 ;; esac; \
    curl -fsSL "https://github.com/ankitpokhrel/jira-cli/releases/download/v${JIRA_CLI_VERSION}/jira_${JIRA_CLI_VERSION}_linux_${jira_arch}.tar.gz" -o /tmp/jira.tar.gz; \
    echo "${jira_sum}  /tmp/jira.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/jira.tar.gz -C /tmp; \
    install -m 0755 "/tmp/jira_${JIRA_CLI_VERSION}_linux_${jira_arch}/bin/jira" /usr/local/bin/jira; \
    chmod a+rX /usr/local/bin/jira; \
    rm -rf "/tmp/jira_${JIRA_CLI_VERSION}_linux_${jira_arch}" /tmp/jira.tar.gz; \
    /usr/local/bin/jira version

COPY --from=plugin /out/otel /usr/local/share/opencode/plugins/opencode-plugin-otel

RUN set -eu; \
    test "$(command -v python3)" = "/usr/local/bin/python3"; \
    /usr/local/bin/python3 --version | grep -F "Python 3.12."; \
    /usr/bin/python3.12 --version | grep -F "Python 3.12."; \
    /usr/bin/python3.11 --version | grep -F "Python 3.11."; \
    /usr/bin/python3 --version | grep -F "Python 3.9."; \
    make --version; \
    node --version | grep -q '^v24\.'; npm --version; \
    /usr/local/bin/uv --version | grep -F "${UV_VERSION}"; /usr/local/bin/uvx --version; \
    /usr/local/bin/jq --version | grep -F "jq-${JQ_VERSION}"; \
    /usr/local/lib/pytest-venv/bin/pytest --version; /usr/local/bin/pytest --version; \
    /usr/local/bin/opencode --version; git --version; /usr/local/bin/gh --version; /usr/local/bin/glab --version; /usr/local/bin/jira version

USER sandbox
WORKDIR /sandbox

# UBI9 ships `/bin/bash` as the default shell but no ENTRYPOINT; clear it anyway so
# an inherited entrypoint can never turn the wrapper's `-- sleep infinity` into a
# script path.
ENTRYPOINT []
