# shellcheck shell=bash
# install.sh: finds or installs mutation_test (domohuhn/mutation-test, BSD-3-Clause), the program
# that makes the mutants. The pins are in mutation-test.pins: each row a system, a CPU, the
# release archive's URL and its sha256.
[[ -n ${_MAREECH_INSTALL:-} ]] && return 0; _MAREECH_INSTALL=1
# shellcheck source=lib/common.sh
source "${MAREECH_HOME}/lib/common.sh"

MUTATION_TEST_VERSION=1.8.1

# pin_row: this machine's row in mutation-test.pins ("<url> <sha256>"); fails when none fits.
# An arm64 Mac takes the x86-64 build, which Rosetta runs.
pin_row() {
  local os cpu
  os=$(uname -s | tr '[:upper:]' '[:lower:]')
  cpu=$(uname -m)
  case ${os}:${cpu} in
    linux:x86_64 | linux:amd64) cpu=x86_64 ;;
    darwin:*) cpu=x86_64 ;;
    *) return 1 ;;
  esac
  awk -v o="${os}" -v c="${cpu}" '$1 == o && $2 == c { print $3, $4; found = 1; exit } END { exit !found }' \
    "${MAREECH_HOME}/mutation-test.pins"
}

# sha256_of <file>: its sha256.
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

# install_to <dir>: the pinned mutation_test in <dir>/mutation_test, its archive's sha256
# checked; prints its path. Keeps one already there.
install_to() {
  local dir=$1 row url want got tmp
  if [[ -x "${dir}/mutation_test" ]]; then echo "${dir}/mutation_test"; return 0; fi
  row=$(pin_row) || die 5 "no pinned mutation_test for $(uname -s) $(uname -m): see mutation-test.pins"
  url=${row% *}
  want=${row#* }
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/mareech-install.XXXXXX")
  curl -fsSL -o "${tmp}/mt.tar.gz" "${url}" || { rm -rf "${tmp}"; die 5 "couldn't download ${url}"; }
  got=$(sha256_of "${tmp}/mt.tar.gz")
  if [[ ${got} != "${want}" ]]; then
    rm -rf "${tmp}"
    die 5 "${url} has sha256 ${got}, not the pinned ${want}: not installed"
  fi
  tar -xzf "${tmp}/mt.tar.gz" -C "${tmp}"
  mkdir -p "${dir}"
  mv "${tmp}/bin/mutation_test" "${dir}/mutation_test"
  rm -rf "${tmp}"
  echo "${dir}/mutation_test"
}

# default_dir: where install puts mutation_test when no folder is given.
default_dir() { echo "${XDG_CACHE_HOME:-${HOME}/.cache}/mareech/mutation-test-${MUTATION_TEST_VERSION}"; }

# find_mutation_test: the mutation_test to run: MAREECH_MUTATION_TEST, else one on PATH, else
# the one install put in its default folder. Fails when there is none.
find_mutation_test() {
  local d
  if [[ -n ${MAREECH_MUTATION_TEST:-} ]]; then
    command -v "${MAREECH_MUTATION_TEST}" || return 1
    return 0
  fi
  command -v mutation_test 2>/dev/null && return 0
  d=$(default_dir)
  [[ -x "${d}/mutation_test" ]] || return 1
  echo "${d}/mutation_test"
}

# cmd_install [<dir>]
cmd_install() {
  [[ $# -le 1 ]] || die 2 "usage: mareech install [<dir>]"
  local dir
  dir=${1:-$(default_dir)}
  install_to "${dir}"
}
