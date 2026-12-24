#!/usr/bin/env bats
# How a release is built (scripts/release.sh, scripts/set-version.sh), in a scratch git repo made
# from this one's files. Issue: Novosapiens/mareech#15. They need git, and nothing from the network:
# every release.sh run here is --no-try.

setup() {
  SRC="${BATS_TEST_DIRNAME}/.."
  REPO="${BATS_TEST_TMPDIR}/repo"
  mkdir -p "${REPO}/tests/fixtures"
  cp -R "${SRC}/bin" "${SRC}/lib" "${SRC}/rules" "${SRC}/scripts" "${REPO}/"
  cp "${SRC}/mutation-test.pins" "${SRC}/README.md" "${SRC}/LICENSE" "${SRC}/.gitignore" "${REPO}/"
  cp -R "${SRC}/tests/fixtures/age" "${REPO}/tests/fixtures/"
  export HOME="${BATS_TEST_TMPDIR}/home"
  mkdir -p "${HOME}"
  export GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@localhost GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@localhost
  git -C "${REPO}" init -q
  git -C "${REPO}" add -A
  git -C "${REPO}" commit -qm "feat: start"
}

@test "set-version writes the version into common.sh and the README's v= and Status lines" {
  cd "${REPO}"
  run scripts/set-version.sh 9.8.7 lib/common.sh README.md
  [ "${status}" -eq 0 ]
  grep -qx 'MAREECH_VERSION=9.8.7' lib/common.sh
  grep -qx 'v=9.8.7' README.md
  grep -qx '9.8.7: early.' README.md
  # Nothing else changed: three lines out, three in.
  [ "$(git diff --numstat | awk '{ a += $1; d += $2 } END { print a "/" d }')" = "3/3" ]
}

@test "set-version refuses what isn't a version" {
  cd "${REPO}"
  run scripts/set-version.sh v1.2 lib/common.sh
  [ "${status}" -eq 2 ]
  git diff --quiet
}

@test "release.sh builds the tarball and a sha256 that matches it, in dist/" {
  cd "${REPO}"
  run scripts/release.sh --no-try 9.8.7
  [ "${status}" -eq 0 ]
  [ -f dist/mareech-9.8.7.tar.gz ]
  (cd dist && shasum -a 256 -c mareech-9.8.7.tar.gz.sha256)
  sha=$(cut -d' ' -f1 dist/mareech-9.8.7.tar.gz.sha256)
  [ "${output}" = "\`mareech-9.8.7.tar.gz\` sha256: \`${sha}\`" ]
}

@test "the tarball holds what a release holds, with the new version, and the checkout is unchanged" {
  cd "${REPO}"
  scripts/release.sh --no-try 9.8.7
  git diff --quiet
  [ -z "$(git status --porcelain)" ]
  tar -tzf dist/mareech-9.8.7.tar.gz | cut -d/ -f2 | sort -u | grep . > "${BATS_TEST_TMPDIR}/top"
  [ "$(paste -sd' ' "${BATS_TEST_TMPDIR}/top")" = "LICENSE README.md bin lib mutation-test.pins rules" ]
  tar -xzOf dist/mareech-9.8.7.tar.gz mareech-9.8.7/lib/common.sh | grep -qx 'MAREECH_VERSION=9.8.7'
}

@test "the tarball is the release commit's: the same as git archive after set-version is committed" {
  cd "${REPO}"
  scripts/release.sh --no-try 9.8.7
  scripts/set-version.sh 9.8.7 lib/common.sh README.md
  git commit -qam "chore(release): 9.8.7 [skip ci]"
  git archive --format=tar --prefix=mareech-9.8.7/ HEAD bin lib rules mutation-test.pins README.md LICENSE \
    | tar -t > "${BATS_TEST_TMPDIR}/want"
  for f in lib/common.sh README.md bin/mareech; do
    cmp <(git show "HEAD:${f}") <(tar -xzOf dist/mareech-9.8.7.tar.gz "mareech-9.8.7/${f}")
  done
  tar -tzf dist/mareech-9.8.7.tar.gz | cmp - "${BATS_TEST_TMPDIR}/want"
}

@test "release.sh with no version builds HEAD's own MAREECH_VERSION" {
  cd "${REPO}"
  own=$(sed -n 's/^MAREECH_VERSION=//p' lib/common.sh)
  run scripts/release.sh --no-try
  [ "${status}" -eq 0 ]
  [ -f "dist/mareech-${own}.tar.gz" ]
}

@test "dist/ is emptied first and git ignores it" {
  cd "${REPO}"
  scripts/release.sh --no-try 9.8.7
  scripts/release.sh --no-try 9.8.8
  [ ! -e dist/mareech-9.8.7.tar.gz ]
  [ -f dist/mareech-9.8.8.tar.gz ]
  [ -z "$(git status --porcelain)" ]
}
