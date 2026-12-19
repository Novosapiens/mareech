# shellcheck shell=bash
# languages.sh: which language a file is in, the rules it is mutated with, and whether it is a
# test, fixture or vendored file, which mareech never mutates.
#
# bash, Python and Ruby take the rules files in rules/, each citing the published operators it
# takes; the C-style languages take mutation_test's built-in rules; the others listed have none,
# and their files are left out.
[[ -n ${_MAREECH_LANGUAGES:-} ]] && return 0; _MAREECH_LANGUAGES=1
# shellcheck source=lib/common.sh
source "${MAREECH_HOME}/lib/common.sh"

# Each row: a language, its rules (a file in rules/, builtin or none), then its files' extensions.
LANGUAGES='bash bash.xml sh bash
python python.xml py
ruby ruby.xml rb
java builtin java
javascript builtin js jsx mjs cjs
typescript builtin ts tsx mts cts
c builtin c h
cpp builtin cc cpp cxx hh hpp hxx
csharp builtin cs
kotlin builtin kt kts
go builtin go
dart builtin dart
rust none rs
swift none swift
php none php
lua none lua
perl none pl pm'

# language_of <file> [root]: "<language><TAB><rules>" for <file>, read under <root> (default .).
# A file with no extension is bash when its #! line names bash or sh. Fails for a file that isn't
# code in a language listed above.
language_of() {
  local f=$1 root=${2:-.} name=${1##*/} row first shebang='^#!.*[/ ](ba)?sh([[:space:]]|$)'
  if [[ ${name} == *.* ]]; then
    row=$(awk -v e="${name##*.}" '{ for (i = 3; i <= NF; i++) if ($i == e) { printf "%s\t%s\n", $1, $2; exit } }' <<<"${LANGUAGES}")
    [[ -n ${row} ]] || return 1
    echo "${row}"
  elif [[ -f "${root}/${f}" ]]; then
    first=$(sed -n 1p "${root}/${f}") || true
    [[ ${first} =~ ${shebang} ]] || return 1
    printf 'bash\tbash.xml\n'
  else
    return 1
  fi
}

# is_test_file <file>: whether <file> is a test, a fixture or vendored code.
is_test_file() {
  case /$1 in
    */tests/* | */test/* | */spec/* | */__tests__/* | */vendor/* | */node_modules/* | */third_party/* \
      | */fixtures/* | */__fixtures__/* | */testdata/*) return 0 ;;
    *) ;;
  esac
  case ${1##*/} in
    *.bats | *_test.* | test_*.py | conftest.py | *_spec.rb | *.test.* | *.spec.* | *Test.java \
      | *Tests.java | *Test.kt | *Tests.kt | *Test.cs | *Tests.cs) return 0 ;;
    *) ;;
  esac
  return 1
}

# cmd_language <file> [--root <dir>]
cmd_language() {
  local root=. f=""
  while [[ $# -gt 0 ]]; do
    case $1 in
      --root) [[ $# -ge 2 ]] || die 2 "--root needs a folder"; root=$2; shift 2 ;;
      -*) die 2 "unknown option: $1" ;;
      *) [[ -z ${f} ]] || die 2 "one file at a time"; f=$1; shift ;;
    esac
  done
  [[ -n ${f} ]] || die 2 "usage: mareech language <file> [--root <dir>]"
  language_of "${f}" "${root}" || die 1 "${f}: not code in a language mareech knows"
}
