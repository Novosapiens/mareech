#!/usr/bin/env bash
# set-version.sh: writes a release's version where mareech says it: MAREECH_VERSION in
# lib/common.sh, and the README's `v=` line and Status line. The release runs it (.releaserc.json);
# nobody raises the version by hand.
#   scripts/set-version.sh <version> <file>...   rewrites each file in place
#   scripts/set-version.sh <version>             rewrites stdin to stdout
set -euo pipefail

usage() { echo "usage: scripts/set-version.sh <version> [<file>...]" >&2; exit 2; }
[[ $# -ge 1 ]] || usage
version=$1
shift
[[ ${version} =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "set-version: not a version: ${version}" >&2; exit 2; }

rewrite() {
  sed -E \
    -e "s/^MAREECH_VERSION=[0-9.]+\$/MAREECH_VERSION=${version}/" \
    -e "s/^v=[0-9.]+\$/v=${version}/" \
    -e "s/^[0-9]+\.[0-9]+\.[0-9]+: /${version}: /"
}

if [[ $# -eq 0 ]]; then
  rewrite
  exit
fi
for f in "$@"; do
  tmp=$(mktemp)
  rewrite < "${f}" > "${tmp}"
  # Written back through the file, not moved over it, so the file keeps its mode.
  cat "${tmp}" > "${f}"
  rm -f "${tmp}"
done
