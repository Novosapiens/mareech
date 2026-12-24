#!/usr/bin/env bash
# release.sh: builds a release's tarball and its sha256 in dist/, and checks that the tarball works
# on its own. The release (RuQhsat's semantic-release, .releaserc.json) runs it before it tags,
# so a tarball that doesn't work stops the release with no tag made.
#   scripts/release.sh [--no-try] [<version>]
# <version> is the release's version: the tarball holds HEAD as the release commit will be, with
# scripts/set-version.sh's lines written, and nothing in the checkout changes. With no <version>,
# HEAD's own MAREECH_VERSION. --no-try skips the trial in an empty folder (it downloads
# mutation_test).
# It writes dist/mareech-<version>.tar.gz and dist/mareech-<version>.tar.gz.sha256 (dist/ is
# git-ignored and emptied first), and prints the release notes' line with the sha256 on stdout.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

usage() { echo "usage: scripts/release.sh [--no-try] [<version>]" >&2; exit 2; }
try=1
version=
while [[ $# -gt 0 ]]; do
  case $1 in
    --no-try) try= ;;
    -*) usage ;;
    *) [[ -z ${version} ]] || usage; version=$1 ;;
  esac
  shift
done
if [[ -z ${version} ]]; then
  version=$(git show HEAD:lib/common.sh | sed -n 's/^MAREECH_VERSION=//p')
fi
[[ ${version} =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "release: not a version: ${version}" >&2; exit 2; }
name=mareech-${version}
tarball=${name}.tar.gz

tmp=$(mktemp -d "${TMPDIR:-/tmp}/mareech-release.XXXXXX")
trap 'rm -rf "${tmp}"' EXIT

# The release commit's tree, made in a scratch index: HEAD's tree with the version lines written.
export GIT_INDEX_FILE=${tmp}/index
git read-tree HEAD
for f in lib/common.sh README.md; do
  blob=$(git show "HEAD:${f}" | scripts/set-version.sh "${version}" | git hash-object -w --stdin)
  git update-index --cacheinfo "100644,${blob},${f}"
done
tree=$(git write-tree)
unset GIT_INDEX_FILE
# A commit object no ref names, dated as HEAD, so the tarball's file times are HEAD's, as from
# `git archive HEAD`.
when=$(git log -1 --format=%cI HEAD)
commit=$(GIT_AUTHOR_DATE=${when} GIT_COMMITTER_DATE=${when} \
  GIT_AUTHOR_NAME=release GIT_AUTHOR_EMAIL=release@localhost \
  GIT_COMMITTER_NAME=release GIT_COMMITTER_EMAIL=release@localhost \
  git commit-tree "${tree}" -m "release ${version}")

rm -rf dist
mkdir dist
# git archive packs only committed files.
git archive --format=tar --prefix="${name}/" "${commit}" bin lib rules mutation-test.pins README.md LICENSE \
  | gzip -n > "dist/${tarball}"
if command -v sha256sum >/dev/null; then
  (cd dist && sha256sum "${tarball}" > "${tarball}.sha256")
else
  (cd dist && shasum -a 256 "${tarball}" > "${tarball}.sha256")
fi
sha=$(cut -d' ' -f1 "dist/${tarball}.sha256")

if [[ -n ${try} ]]; then
  # It must install and run from an empty folder, with nothing else from the repo.
  mkdir "${tmp}/try"
  tar -xzf "dist/${tarball}" -C "${tmp}/try"
  cp tests/fixtures/age/{age,runs_it}.sh "${tmp}/try/"
  (
    cd "${tmp}/try"
    export HOME=${PWD}
    unset XDG_CACHE_HOME MAREECH_MUTATION_TEST MAREECH_HOME
    "${name}/bin/mareech" install
    "${name}/bin/mareech" run --test 'bash runs_it.sh' --fail-on-survivors age.sh
  ) >&2
fi
echo "\`${tarball}\` sha256: \`${sha}\`"
