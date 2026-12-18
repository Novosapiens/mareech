# shellcheck shell=bash
# lines.sh: which lines maarich mutates: a file's code lines (not blank, not a comment, not a
# Python docstring), and the code lines changed since a commit.
[[ -n ${_MAARICH_LINES:-} ]] && return 0; _MAARICH_LINES=1
# shellcheck source=lib/common.sh
source "${MAARICH_HOME}/lib/common.sh"
# shellcheck source=lib/languages.sh
source "${MAARICH_HOME}/lib/languages.sh"

# code_lines <path> <language>: the line numbers of <path>'s code lines, one per line.
code_lines() {
  LC_ALL=C awk -v lang="$2" -v q="'" '
    function count(s, d,   n, i) { n = 0; while ((i = index(s, d)) > 0) { n++; s = substr(s, i + 3) } return n }
    BEGIN {
      hash = (lang == "bash" || lang == "python" || lang == "ruby"); top = 1
      quotes = "(\"\"\"|" q q q ")"; starts = "^[[:space:]]*[rRuUbBfF]*" quotes
    }
    open != "" {
      if (count($0, open) % 2) open = ""
      if (!doc) print NR
      next
    }
    /^[[:space:]]*$/ || (hash && /^[[:space:]]*#/) { next }
    lang == "python" {
      doc = 0
      if (match($0, starts)) {
        doc = (top || prev ~ /:[[:space:]]*$/)
        d = substr($0, RSTART + RLENGTH - 3, 3)
      } else if (match($0, quotes)) {
        d = substr($0, RSTART, 3)
      } else d = ""
      if (d != "" && count($0, d) % 2) open = d
      top = 0; prev = $0
      if (doc) next
    }
    { print NR }' "$1" \
    | if [[ $2 == bash ]]; then without_heredocs "$1"; else cat; fi
}

# without_heredocs <path>: the line numbers on stdin, less those of the text inside <path>'s
# heredocs (and the word that ends each): that text is the script's data, not its code. A << whose
# ending word never comes is no heredoc (a shift in arithmetic, or << in a string).
without_heredocs() {
  LC_ALL=C awk -v q="'" '
    BEGIN {
      word = "[A-Za-z_][A-Za-z0-9_.-]*"
      opener = "<<-?[ \t]*(\\\\?" word "|\"[^\"]+\"|" q "[^" q "]+" q ")"
    }
    NR == FNR { text[++n] = $0; next }
    FNR == 1 {
      for (i = 1; i <= n; i++) {
        rest = text[i]
        if (rest ~ /^[ \t]*#/) continue
        gsub(/<<</, "   ", rest)
        at = i
        while (match(rest, opener)) {
          end = substr(rest, RSTART + 2, RLENGTH - 2); rest = substr(rest, RSTART + RLENGTH)
          tabs = sub(/^-/, "", end); gsub(/^[ \t]+/, "", end); gsub("[\\\\\"" q "]", "", end)
          for (j = at + 1; j <= n; j++) {
            line = text[j]
            if (tabs) sub(/^\t+/, "", line)
            if (line == end) break
          }
          if (j > n) continue
          for (k = at + 1; k <= j; k++) data[k] = 1
          at = j
        }
        i = at
      }
    }
    !($1 in data)' "$1" -
}

# mutable <root> <file>: the language of <file> when maarich mutates it (code in a language with
# rules, not a test); fails otherwise.
mutable() {
  local lang
  is_test_file "$2" && return 1
  lang=$(language_of "$2" "$1") || return 1
  [[ ${lang#*$'\t'} != none ]] || return 1
  echo "${lang%%$'\t'*}"
}

# changed_lines <root> <since>: the code lines changed from <since> to HEAD in files maarich
# mutates, as "<file><TAB><line>".
changed_lines() {
  local root=$1 since=$2 f lang files
  files=$(git -C "${root}" diff --name-only --diff-filter=AMR "${since}" HEAD) || die 2 "git can't compare ${since} with HEAD in ${root}"
  while IFS= read -r f; do
    [[ -n ${f} ]] || continue
    lang=$(mutable "${root}" "${f}") || continue
    git -C "${root}" diff -U0 --no-color "${since}" HEAD -- "${f}" \
      | awk 'match($0, /^@@ -[0-9,]+ \+[0-9]+(,[0-9]+)? @@/) {
          split(substr($0, 4, RLENGTH - 6), p, " "); n = split(substr(p[2], 2), q, ",")
          start = q[1] + 0; count = (n > 1 ? q[2] + 0 : 1)
          for (i = 0; i < count; i++) print start + i }' >"${MAARICH_TMP}/hunk"
    code_lines "${root}/${f}" "${lang}" >"${MAARICH_TMP}/code"
    awk -v f="${f}" 'NR == FNR { code[$1] = 1; next } ($1 in code) { printf "%s\t%d\n", f, $1 }' \
      "${MAARICH_TMP}/code" "${MAARICH_TMP}/hunk"
  done <<<"${files}"
}

# cmd_lines <file> [--root <dir>]
cmd_lines() {
  local root=. f="" lang
  while [[ $# -gt 0 ]]; do
    case $1 in
      --root) [[ $# -ge 2 ]] || die 2 "--root needs a folder"; root=$2; shift 2 ;;
      -*) die 2 "unknown option: $1" ;;
      *) [[ -z ${f} ]] || die 2 "one file at a time"; f=$1; shift ;;
    esac
  done
  [[ -n ${f} ]] || die 2 "usage: maarich lines <file> [--root <dir>]"
  [[ -f "${root}/${f}" ]] || die 2 "no such file: ${root}/${f}"
  lang=$(language_of "${f}" "${root}") || die 1 "${f}: not code in a language maarich knows"
  code_lines "${root}/${f}" "${lang%%$'\t'*}"
}

# cmd_changed <since> [--root <dir>]
cmd_changed() {
  local root=. since=""
  while [[ $# -gt 0 ]]; do
    case $1 in
      --root) [[ $# -ge 2 ]] || die 2 "--root needs a folder"; root=$2; shift 2 ;;
      -*) die 2 "unknown option: $1" ;;
      *) [[ -z ${since} ]] || die 2 "one commit at a time"; since=$1; shift ;;
    esac
  done
  [[ -n ${since} ]] || die 2 "usage: maarich changed <since> [--root <dir>]"
  root=$(root_dir "${root}")
  MAARICH_TMP=$(mktemp -d "${TMPDIR:-/tmp}/maarich.XXXXXX")
  trap 'rm -rf "${MAARICH_TMP}"' EXIT
  changed_lines "${root}" "${since}"
}
