# shellcheck shell=bash
# common.sh: what every maarich command shares: its version, messages and the --root option.
[[ -n ${_MAARICH_COMMON:-} ]] && return 0; _MAARICH_COMMON=1

# shellcheck disable=SC2034 # read by bin/maarich
MAARICH_VERSION=0.1.0

# die <status> <message>: prints "maarich: <message>" on stderr and exits with <status>.
die() { echo "maarich: $2" >&2; exit "$1"; }

# say <message>: a progress line on stderr, so stdout stays the command's result.
say() { echo "maarich: $*" >&2; }

# root_dir <dir>: <dir> as an absolute path; dies with 2 when it isn't a folder.
root_dir() {
  [[ -d $1 ]] || die 2 "no such folder: $1"
  (cd "$1" && pwd)
}
