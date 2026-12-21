#!/usr/bin/env bash
# release.sh: builds the release tarball from HEAD, checks that it works on its own, and, with
# --publish, tags HEAD and makes the GitHub release. The version is the one in lib/common.sh.
#   scripts/release.sh             build and check only; prints the tarball's path and sha256
#   scripts/release.sh --publish   also run every check, push the tag and make the release
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

publish=
case ${1:-} in
  '') ;;
  --publish) publish=1 ;;
  *) echo "usage: scripts/release.sh [--publish]" >&2; exit 2 ;;
esac

version=$(sed -n 's/^MAREECH_VERSION=//p' lib/common.sh)
tag=v${version}
name=mareech-${version}
tarball=${name}.tar.gz

if [[ -n ${publish} ]]; then
  [[ -z $(git status --porcelain) ]] || { echo "release: uncommitted changes" >&2; exit 1; }
  git fetch -q origin main
  [[ $(git rev-parse HEAD) == "$(git rev-parse origin/main)" ]] \
    || { echo "release: HEAD is not origin/main" >&2; exit 1; }
  [[ -z $(git ls-remote --tags origin "refs/tags/${tag}") ]] \
    || { echo "release: ${tag} already exists; raise MAREECH_VERSION" >&2; exit 1; }
  scripts/check.sh
  scripts/check.sh --linux
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/mareech-release.XXXXXX")
# git archive packs only committed files, with the commit's time.
git archive --format=tar --prefix="${name}/" HEAD bin lib rules mutation-test.pins README.md LICENSE LICENSE \
  | gzip -n > "${tmp}/${tarball}"
(cd "${tmp}" && shasum -a 256 "${tarball}" > "${tarball}.sha256")
sha=$(cut -d' ' -f1 "${tmp}/${tarball}.sha256")

# It must install and run from an empty folder, with nothing else from the repo.
mkdir "${tmp}/try"
tar -xzf "${tmp}/${tarball}" -C "${tmp}/try"
cp tests/fixtures/age/{age,runs_it}.sh "${tmp}/try/"
(
  cd "${tmp}/try"
  export HOME=${PWD}
  unset XDG_CACHE_HOME MAREECH_MUTATION_TEST MAREECH_HOME
  "${name}/bin/mareech" install
  "${name}/bin/mareech" run --test 'bash runs_it.sh' --fail-on-survivors age.sh
) >&2

if [[ -n ${publish} ]]; then
  git tag "${tag}"
  git push -q origin "refs/tags/${tag}"
  gh release create "${tag}" "${tmp}/${tarball}" "${tmp}/${tarball}.sha256" --verify-tag \
    --title "${tag}" --notes "\`${tarball}\` sha256: \`${sha}\`"
fi
echo "${tmp}/${tarball} ${sha}"
