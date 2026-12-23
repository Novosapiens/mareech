#!/usr/bin/env bash
# check.sh: the checks to run before a merge or a release, on this machine: shellcheck and the tests
# (which need bats, shellcheck and shfmt).
#   scripts/check.sh           here
#   scripts/check.sh --linux   in an x86-64 Ubuntu container (needs Docker)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [[ ${1:-} == --linux ]]; then
  # The tracked files go in through a pipe, so the container can't change this checkout.
  git archive HEAD | docker run --rm -i --platform linux/amd64 ubuntu:24.04 bash -euc '
    mkdir /src && tar -x -C /src && cd /src
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq bats shellcheck shfmt curl ca-certificates git python3 ruby >/dev/null
    scripts/check.sh'
  exit
fi
[[ $# -eq 0 ]] || { echo "usage: scripts/check.sh [--linux]" >&2; exit 2; }

shellcheck -x bin/mareech lib/*.sh scripts/*.sh
MAREECH_MUTATION_TEST=$(bin/mareech install)
export MAREECH_MUTATION_TEST
if command -v bats >/dev/null; then bats tests/; else npx --yes bats@1.11.0 tests/; fi
