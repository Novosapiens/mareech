# neev-woodpecker: written by Neev's woodpecker setup part (plugin/recipes/woodpecker,
# Novosapiens/neev#6484). It is the project's to change: Neev never writes over it.
# The CI steps' image: the system lint and test run in, with the project's tools already in it, so
# no step downloads a tool while it runs. The steps-image workflow builds it and publishes it as
# ghcr.io/<this repo>:steps-<key>, the key being the hash of this file, steps.Dockerfile.dockerignore
# and the files that list lets in: change any of them and the next run builds a new image; change
# none and nothing is built.
# The package on ghcr.io must be public, or CI's engine can't pull it.
#
# What it holds:
#   prek      the hook runner, at PREK_VERSION, checked against its release's sha256s
#   hooks     the hooks .pre-commit-config.yaml names, installed by prek, when the project has one
#   bazel     Bazelisk as bazel, and the Bazel .bazelversion names, when the project has one
#   bazel-diff  the program that tells which tests a PR's change reaches, so a PR's test step runs
#             only those (Novosapiens/neev#6482), at BAZEL_DIFF_VERSION, checked against its
#             release's sha256s, when the project has a .bazelversion; without it every test runs
# Add a tool here and its file to the ignore list's `!` lines.
# Every RUN runs in /bin/sh (podman ignores SHELL): keep them to plain sh.

# The base, pinned by its digest: a tag can move to a new image at any time. Renovate opens one PR
# when a newer image is out (Neev's project settings, templates/renovate-project.json5).
FROM docker.io/library/ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd

ARG PREK_VERSION=0.6.1
ARG PREK_SHA256_AMD64=4b227c3b6c6d0cba663971b1e0ad5a9c10eae0cc40bf5690778201e08be5c9b5
ARG PREK_SHA256_ARM64=482ae200b8da48dc75ce96cc139b70e67e3a0f8e3112c6e242cc0681906497ec
ARG BAZELISK_VERSION=v1.25.0
ARG BAZEL_DIFF_VERSION=v79.0.1
ARG BAZEL_DIFF_SHA256_AMD64=5ecb18345a9aea4dde1cdf98d6ee8ed7f47534b523356460c1fa64d26b426583
ARG BAZEL_DIFF_SHA256_ARM64=d269f1a21b5dec60e0d275554f45e85c7025be814e057fdfa198d66d9d14e34c

# The tools keep what they fetch in the image, not under ~/.cache, where a step may mount a volume.
ENV PREK_HOME=/usr/local/lib/steps/prek \
    BAZELISK_HOME=/usr/local/lib/steps/bazelisk

RUN apt-get update -qq \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
      bash ca-certificates curl git jq xz-utils >/dev/null \
 && rm -rf /var/lib/apt/lists/* \
 && git config --system --add safe.directory '*'

# prek for this machine's processor, checked against its sha256. A download can drop part way, so
# it retries on every error.
RUN a=$(dpkg --print-architecture) \
 && case "$a" in \
      amd64) c=x86_64 s=${PREK_SHA256_AMD64} ;; \
      arm64) c=aarch64 s=${PREK_SHA256_ARM64} ;; \
      *) echo "steps image: no prek for $a" >&2; exit 1 ;; \
    esac \
 && t=$(mktemp -d) && n="prek-$c-unknown-linux-gnu" \
 && curl -fsSL --retry 5 --retry-all-errors -o "$t/$n.tar.gz" \
      "https://github.com/j178/prek/releases/download/v${PREK_VERSION}/$n.tar.gz" \
 && echo "$s  $t/$n.tar.gz" | sha256sum -c - >/dev/null \
 && tar -xzf "$t/$n.tar.gz" -C "$t" \
 && install -m 0755 "$t/$n/prek" /usr/local/bin/prek \
 && rm -rf "$t" \
 && prek --version

# The project's own files the ignore list lets in; each tool below is installed only when its file
# is there.
COPY . /tmp/steps/
RUN cd /tmp/steps \
 && if [ -f .pre-commit-config.yaml ]; then \
      git init -q . && prek install-hooks; \
    fi \
 && if [ -f .bazelversion ]; then \
      a=$(dpkg --print-architecture) \
      && curl -fsSL --retry 5 --retry-all-errors -o /usr/local/bin/bazel \
           "https://github.com/bazelbuild/bazelisk/releases/download/${BAZELISK_VERSION}/bazelisk-linux-$a" \
      && chmod +x /usr/local/bin/bazel \
      && bazel --version; \
    fi \
 && cd / && rm -rf /tmp/steps
