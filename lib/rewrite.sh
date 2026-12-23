# shellcheck shell=bash
# rewrite.sh: mareech rewrite: rewrites shell files in ways that keep what they do (shfmt, and
# ShellCheck's own fixes), runs the tests on the code as it is and on each rewrite, and reports
# each test that passes on the code as it is and fails on a rewrite. Such a test reads how the
# code is written, not what it does (a change-detector test): it breaks the day someone formats
# the code, while the code still works. It is mareech run the other way round: on a mutant a good
# test fails, on a rewrite a good test passes.
#
# The files: each file given, and in each folder given the shell files shfmt lists that git
# tracks; never tests, fixtures or vendored code (is_test_file). The rewrites: shfmt (shfmt -s -w)
# and shellcheck (each file's shellcheck -f diff, applied with git apply). ShellCheck reads the
# project's own .shellcheckrc, which it finds from each file, and gets no option of mareech's but
# --extended-analysis=false where it takes it (0.10 and later): that analysis can take gigabytes
# on a script that loads many others, and the findings it adds have no fix to apply.
#
# Each rewrite is made once, before any test runs: the rewritten files are kept, with a patch of
# what changed for the report, and the files are put back. A rewrite that changes no file runs no
# test. Then each --test runs once on the code as it is, and once on each rewrite, with the
# rewritten files copied in and the files put back after, also when mareech is stopped. Copies,
# not git checkout, put them back, so an uncommitted change in a file is kept.
#
# Each --test is judged on its own; with --junit, each test case in the JUnit files the command
# leaves. A test (or test case) that fails on the code as it is is left out: it says nothing about
# the rewrites.
[[ -n ${_MAREECH_REWRITE:-} ]] && return 0; _MAREECH_REWRITE=1
# shellcheck source=lib/common.sh
source "${MAREECH_HOME}/lib/common.sh"
# shellcheck source=lib/languages.sh
source "${MAREECH_HOME}/lib/languages.sh"
# shellcheck source=lib/run.sh
source "${MAREECH_HOME}/lib/run.sh"   # put_back, restore_on_exit

# The rewrites, when --rewrite names none.
REWRITES_DEFAULT="shfmt shellcheck"

# Each test case in the JUnit files given as arguments, read one <testcase> a record, as TSV: its
# file (the suite's name, else the case's classname, without its folder), its name, pass or fail
# (a <failure> or an <error>), where it failed (the "in test file <path>, line <n>" bats writes)
# and the failing assertion (the first "`…' failed" line, else the failure's first line). Fails
# when a file has no <testsuite>: not JUnit. From Neev's REWRITES_JUNIT_AWK
# (plugin/lib/graph/rewrite-reports.sh).
# shellcheck disable=SC2016 # awk's variables, not the shell's
JUNIT_CASES_AWK='
function attr(s, a) { return match(s, "[ \t]" a "=\"[^\"]*\"") ? substr(s, RSTART + length(a) + 3, RLENGTH - length(a) - 4) : "" }
function text(s) {
  gsub(/&lt;/, "<", s); gsub(/&gt;/, ">", s); gsub(/&quot;/, "\"", s); gsub(/&apos;|&#39;/, "'"'"'", s); gsub(/&amp;/, "\\&", s)
  gsub(/[\t\r]/, " ", s); return s
}
function base(s) { sub(/.*\//, "", s); return s }
FNR == 1 { if (NR > 1 && !suites) bad = 1; suites = 0; suite = "" }
{
  if (FNR > 1) {
    head = $0; sub(/>.*/, "", head)
    file = base(text(attr(" " head, "classname"))); if (suite != "") file = suite
    name = text(attr(" " head, "name"))
    body = $0; st = "pass"; at = ""; what = ""
    if (body ~ /<(failure|error)[ >]/) {
      st = "fail"
      sub(/.*<(failure|error)[^>]*>/, "", body); sub(/<\/(failure|error)>.*/, "", body)
      n = split(text(body), l, "\n")
      for (i = 1; i <= n; i++) {
        if (at == "" && match(l[i], /in test file [^,]+, line [0-9]+/)) at = substr(l[i], RSTART + 13, RLENGTH - 13)
        if (what == "" && l[i] ~ /` *.*'"'"' failed/) { what = l[i]; sub(/^[ ]+/, "", what) }
      }
      if (what == "") for (i = 1; i <= n; i++) if (l[i] ~ /[^ ]/ && l[i] !~ /^ *\((in|from) /) { what = l[i]; sub(/^[ ]+/, "", what); break }
    }
    if (name != "") print file "\t" name "\t" st "\t" at "\t" what
  }
  if (match($0, /<testsuite[ \t][^>]*>/)) { s = substr($0, RSTART, RLENGTH); suites = 1; suite = base(text(attr(s, "name"))) }
}
END { if (NR > 0 && !suites) bad = 1; exit bad }
'

# junit_cases <file>...: JUNIT_CASES_AWK over the files.
junit_cases() {
  [[ $# -gt 0 ]] || return 1
  LC_ALL=C awk -v RS='<testcase' "${JUNIT_CASES_AWK}" "$@"
}

# tsv_field <text>: <text> on one line with no tab, for a TSV field.
tsv_field() { tr '\t\n\r' '   ' <<<"$1" | sed 's/ *$//'; }

# rewrite_command <rewrite>: the rewrite's command, as a finding names it. False for a rewrite
# mareech doesn't know.
rewrite_command() {
  case $1 in
    shfmt) echo "shfmt -s -w" ;;
    shellcheck) echo "shellcheck${SC_LIGHT:+ ${SC_LIGHT}} -f diff, applied with git apply" ;;
    *) return 1 ;;
  esac
}

# rewrite_version <rewrite>: the rewrite's tool and its version.
rewrite_version() {
  local v=""
  case $1 in
    shfmt) v=$(shfmt --version 2>/dev/null) || true; echo "shfmt ${v}" ;;
    shellcheck) v=$(shellcheck --version 2>/dev/null | sed -n 's/^version: //p') || true; echo "ShellCheck ${v}" ;;
    *) ;;
  esac
}

# shell_files_in <folder>: the shell files under <folder> (relative to ROOT) that shfmt lists and
# git tracks, less tests, fixtures and vendored code, one a line, sorted.
shell_files_in() {
  local d=$1 f
  (cd "${ROOT}" && git rev-parse --is-inside-work-tree >/dev/null 2>&1) \
    || die 2 "${d}: a folder needs git, to list the files it tracks (give the files instead)"
  (cd "${ROOT}" && shfmt -f "${d}") | sed 's|^\./||' | LC_ALL=C sort -u >"${MAREECH_TMP}/listed"
  (cd "${ROOT}" && git -c core.quotePath=false ls-files -- "${d}") | sed 's|^\./||' | LC_ALL=C sort -u >"${MAREECH_TMP}/tracked"
  LC_ALL=C comm -12 "${MAREECH_TMP}/listed" "${MAREECH_TMP}/tracked" | while IFS= read -r f; do
    [[ -n ${f} ]] || continue
    is_test_file "${f}" || echo "${f}"
  done
}

# add_rewrite_target <target>: <target>'s shell files to TMP/targets. A folder gives its shell
# files (shell_files_in); a file is left out, with a note, when it is a test, a fixture or vendored
# code, or not a shell file. A row of `mareech changed` (<file><TAB><line>) is its file.
add_rewrite_target() {
  local t=${1%%$'\t'*}
  [[ -n ${t} ]] || return 0
  [[ ${t} == / ]] || t=${t%/}
  [[ -n ${t} ]] || t=.
  if [[ -d "${ROOT}/${t}" ]]; then
    shell_files_in "${t}" >>"${MAREECH_TMP}/targets"
  elif [[ -f "${ROOT}/${t}" ]]; then
    t=${t#./}
    if is_test_file "${t}"; then say "${t}: a test, fixture or vendored file, which mareech never rewrites; left out"; return 0; fi
    if [[ $(language_of "${t}" "${ROOT}" || true) != bash$'\t'* ]]; then say "${t}: not a shell file; left out"; return 0; fi
    echo "${t}" >>"${MAREECH_TMP}/targets"
  else
    die 2 "no such file or folder: ${t} (under ${ROOT})"
  fi
}

# make_rewrite <rewrite>: makes the rewrite of every file in TMP/sources, keeps each file it
# changes under TMP/rw/<rewrite>/ (listed, as TMP/sources lists them, in its list), writes what it
# changed to OUT/patches/<rewrite>.patch, and puts the files back. A file the tool can't rewrite
# is a warning, and the other files still go. False when it changes no file.
make_rewrite() {
  local rw=$1 f path orig i=0 d=${MAREECH_TMP}/rw/$1 last
  mkdir -p "${d}"
  : >"${d}/list"
  cp "${MAREECH_TMP}/sources" "${MAREECH_TMP}/files"   # what put_back puts back, also if stopped
  while IFS=$'\t' read -r f path orig; do
    i=$((i + 1))
    case ${rw} in
      shfmt)
        if ! (cd "${ROOT}" && shfmt -s -w "${f}") >"${d}/log" 2>&1; then
          last=$(tail -n 1 "${d}/log") || true
          say "warning: ${f}: shfmt can't rewrite it, so it is left as it is: ${last}"
          cp -p "${orig}" "${path}"
        fi ;;
      shellcheck)
        (cd "${ROOT}" && shellcheck ${SC_LIGHT:+"${SC_LIGHT}"} -f diff "${f}") >"${d}/diff" 2>/dev/null || true
        [[ -s "${d}/diff" ]] || continue
        if ! (cd "${ROOT}" && git apply "${d}/diff") >/dev/null 2>&1; then
          say "warning: ${f}: ShellCheck's diff doesn't apply, so it is left as it is"
          cp -p "${orig}" "${path}"
        fi ;;
      *) ;;
    esac
    cmp -s "${orig}" "${path}" && continue
    cp -p "${path}" "${d}/${i}"
    printf '%s\t%s\t%s\n' "${f}" "${path}" "${d}/${i}" >>"${d}/list"
    diff -u --label "a/${f}" --label "b/${f}" "${orig}" "${path}" >>"${OUT}/patches/${rw}.patch" || true
  done <"${MAREECH_TMP}/sources"
  put_back
  [[ -s "${d}/list" ]]
}

# junit_files: the files --junit's glob matches, under ROOT, as absolute paths, one a line.
junit_files() {
  (
    cd "${ROOT}" || exit 1
    shopt -s nullglob
    shopt -s globstar 2>/dev/null || true
    local IFS= f
    # shellcheck disable=SC2066,SC2231 # the glob is meant to expand, and not to split
    for f in ${JUNIT}; do
      [[ -f ${f} ]] || continue
      [[ ${f} == /* ]] || f=${PWD}/${f}
      echo "${f}"
    done
  )
}

# run_test <run> <i>: --test <i> once, on the code as the files stand: its output to
# OUT/logs/<run>.<i>.log, its exit status to TMP/status.<run>.<i>, and a row to OUT/runs.tsv.
# With --junit, the files its glob matches are removed first, so one left by an earlier run isn't
# read, and those the run leaves are copied to OUT/junit/<run>/ and read to TMP/cases.<run>.<i>
# (junit_cases' TSV); no such file, or none that is JUnit, leaves that file out.
run_test() {
  local run=$1 i=$2 before status=0 took f k=0 copies=()
  if [[ -n ${JUNIT} ]]; then
    junit_files | while IFS= read -r f; do rm -f "${f}"; done
  fi
  before=${SECONDS}
  bash "${MAREECH_TMP}/test.${i}.sh" >"${OUT}/logs/${run}.${i}.log" 2>&1 </dev/null || status=$?
  took=$((SECONDS - before))
  echo "${status}" >"${MAREECH_TMP}/status.${run}.${i}"
  printf '%s\t%s\t%s\t%s\n' "${run}" "$(sed -n "${i}p" "${MAREECH_TMP}/names")" "${status}" "${took}" >>"${OUT}/runs.tsv"
  [[ -n ${JUNIT} ]] || return 0
  rm -f "${MAREECH_TMP}/cases.${run}.${i}"
  mkdir -p "${OUT}/junit/${run}"
  while IFS= read -r f; do
    k=$((k + 1))
    cp "${f}" "${OUT}/junit/${run}/${i}.${k}.xml"
    copies+=("${OUT}/junit/${run}/${i}.${k}.xml")
  done < <(junit_files)
  [[ ${#copies[@]} -gt 0 ]] || return 0
  junit_cases "${copies[@]}" >"${MAREECH_TMP}/cases.${run}.${i}" 2>/dev/null || rm -f "${MAREECH_TMP}/cases.${run}.${i}"
}

# last_line <log>: the log's last line that isn't blank, on one line.
last_line() { tsv_field "$(grep -v '^[[:space:]]*$' "$1" | tail -n 1 || true)"; }

# finding <test> <rewrite> <where> <assertion>: a row of OUT/findings.tsv, and a line on stderr.
finding() {
  local cmd ver
  cmd=$(rewrite_command "$2"); ver=$(rewrite_version "$2")
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(tsv_field "$1")" "$2" "${cmd}" "${ver}" "$(tsv_field "$3")" "$(tsv_field "$4")" >>"${OUT}/findings.tsv"
  say "rewrite: ${1} fails after ${cmd} (${ver}), a rewrite that keeps what the code does, and passes on the code as it is${4:+: ${4}}${3:+ (${3})}"
  FOUND=$((FOUND + 1))
}

# judge <rewrite> <i>: the findings of --test <i>'s run on <rewrite>. Without --junit, the run's
# failing is one. With it, each test case that passed on the code as it is and fails on the
# rewrite is one; a run that leaves no JUnit and fails is one, for the command.
judge() {
  local rw=$1 i=$2 name status file tc at what
  name=$(sed -n "${i}p" "${MAREECH_TMP}/names")
  status=$(cat "${MAREECH_TMP}/status.${rw}.${i}")
  if [[ -z ${JUNIT} ]]; then
    [[ ${status} -eq 0 ]] || finding "${name}" "${rw}" "" "$(last_line "${OUT}/logs/${rw}.${i}.log")"
    return 0
  fi
  if [[ ! -f "${MAREECH_TMP}/cases.${rw}.${i}" ]]; then
    if [[ ${status} -ne 0 ]]; then
      finding "${name}" "${rw}" "" "it left no JUnit report matching ${JUNIT} (exit ${status}): $(last_line "${OUT}/logs/${rw}.${i}.log")"
    else
      say "warning: test ${i} (${name}) left no JUnit report matching ${JUNIT} after the ${rw} rewrite, though it passed"
    fi
    return 0
  fi
  while IFS=$'\t' read -r file tc _ at what; do
    finding "${file}: ${tc}" "${rw}" "${at}" "${what}"
  done < <(awk -F'\t' 'NR == FNR { if ($3 == "pass") ok[$1 FS $2] = 1; next }
                     $3 == "fail" && (($1 FS $2) in ok) && !seen[$1 FS $2]++' \
             "${MAREECH_TMP}/cases.plain.${i}" "${MAREECH_TMP}/cases.${rw}.${i}")
}

# cmd_rewrite --test <command> [--test <command>]... [--rewrite <name>]... [--junit <glob>]
#             [--root <dir>] [--out <dir>] <target>...
cmd_rewrite() {
  local tests=() rewrites=() root=. out=mareech-report/rewrite targets=() t rw i f n=0 made=() kept=()
  local name
  JUNIT="" FOUND=0 SC_LIGHT=""
  while [[ $# -gt 0 ]]; do
    case $1 in
      --test) [[ $# -ge 2 && -n $2 ]] || die 2 "--test needs a command"; tests+=("$2"); shift 2 ;;
      --rewrite)
        [[ $# -ge 2 ]] || die 2 "--rewrite needs a rewrite: shfmt or shellcheck"
        rewrite_command "$2" >/dev/null || die 2 "no rewrite named $2: shfmt or shellcheck"
        rewrites+=("$2"); shift 2 ;;
      --junit) [[ $# -ge 2 && -n $2 ]] || die 2 "--junit needs a glob of JUnit files"; JUNIT=$2; shift 2 ;;
      --root) [[ $# -ge 2 ]] || die 2 "--root needs a folder"; root=$2; shift 2 ;;
      --out) [[ $# -ge 2 ]] || die 2 "--out needs a folder"; out=$2; shift 2 ;;
      -) targets+=(-); shift ;;
      -*) die 2 "unknown option: $1" ;;
      *) targets+=("$1"); shift ;;
    esac
  done
  [[ ${#tests[@]} -gt 0 ]] || die 2 "mareech rewrite needs --test <command>"
  [[ ${#targets[@]} -gt 0 ]] || die 2 "mareech rewrite needs a target: a file, a folder, or - for one a line on stdin"
  [[ ${#rewrites[@]} -gt 0 ]] || read -ra rewrites <<<"${REWRITES_DEFAULT}"
  ROOT=$(root_dir "${root}")
  mkdir -p "${out}"
  OUT=$(cd "${out}" && pwd)
  rm -rf "${OUT}/patches" "${OUT}/junit" "${OUT}/logs"
  mkdir -p "${OUT}/patches" "${OUT}/logs"
  printf 'test\trewrite\tcommand\tversion\twhere\tassertion\n' >"${OUT}/findings.tsv"
  printf 'run\ttest\tstatus\tseconds\n' >"${OUT}/runs.tsv"
  MAREECH_TMP=$(mktemp -d "${TMPDIR:-/tmp}/mareech.XXXXXX")
  : >"${MAREECH_TMP}/files"
  trap restore_on_exit EXIT
  trap 'exit 130' INT TERM

  command -v shfmt >/dev/null 2>&1 \
    || die 3 "shfmt isn't installed, and it lists the shell files the rewrites change: nothing was tested"

  : >"${MAREECH_TMP}/targets"
  for t in "${targets[@]}"; do
    if [[ ${t} == - ]]; then
      while IFS= read -r f; do add_rewrite_target "${f}"; done
    else
      add_rewrite_target "${t}"
    fi
  done
  awk '!seen[$0]++' "${MAREECH_TMP}/targets" >"${MAREECH_TMP}/unique"
  mkdir -p "${MAREECH_TMP}/originals"
  : >"${MAREECH_TMP}/sources"
  while IFS= read -r f; do
    n=$((n + 1))
    cp -p "${ROOT}/${f}" "${MAREECH_TMP}/originals/${n}"
    printf '%s\t%s\t%s\n' "${f}" "${ROOT}/${f}" "${MAREECH_TMP}/originals/${n}" >>"${MAREECH_TMP}/sources"
  done <"${MAREECH_TMP}/unique"
  [[ ${n} -gt 0 ]] || die 3 "no shell file to rewrite in the targets: nothing was tested"

  # An older ShellCheck refuses the option, and then would make no diff at all.
  if shellcheck --extended-analysis=false --version >/dev/null 2>&1; then SC_LIGHT=--extended-analysis=false; fi
  for rw in "${rewrites[@]}"; do
    [[ " ${made[*]} " != *" ${rw} "* ]] || continue
    if ! command -v "${rw}" >/dev/null 2>&1; then say "${rw} isn't installed: the ${rw} rewrite doesn't run"; continue; fi
    if make_rewrite "${rw}"; then
      made+=("${rw}")
      say "the ${rw} rewrite ($(rewrite_version "${rw}")) changes $(wc -l <"${MAREECH_TMP}/rw/${rw}/list" | tr -d ' ') of ${n} shell file(s): ${OUT}/patches/${rw}.patch"
    else
      say "the ${rw} rewrite changes none of the ${n} shell file(s): nothing to run on it"
    fi
  done
  [[ ${#made[@]} -gt 0 ]] || die 3 "no rewrite changed a file, so nothing was tested"

  : >"${MAREECH_TMP}/names"
  for i in "${!tests[@]}"; do
    printf 'cd %q || exit 1\n%s\n' "${ROOT}" "${tests[i]}" >"${MAREECH_TMP}/test.$((i + 1)).sh"
    name=${tests[i]//$'\t'/ }
    printf '%s\n' "${name//$'\n'/ }" >>"${MAREECH_TMP}/names"
  done

  # The code as it is: what fails here is left out.
  for i in "${!tests[@]}"; do
    i=$((i + 1))
    say "running test ${i} of ${#tests[@]} on the code as it is: ${tests[i - 1]}"
    run_test plain "${i}"
    if [[ -n ${JUNIT} ]]; then
      if [[ ! -f "${MAREECH_TMP}/cases.plain.${i}" ]]; then
        say "test ${i} (${tests[i - 1]}) left no JUnit report matching ${JUNIT} (exit $(cat "${MAREECH_TMP}/status.plain.${i}")); left out"
        continue
      fi
      f=$(awk -F'\t' '$3 == "fail"' "${MAREECH_TMP}/cases.plain.${i}" | wc -l | tr -d ' ')
      [[ ${f} -eq 0 ]] || say "${f} test case(s) of test ${i} fail on the code as it is; left out"
      awk -F'\t' '$3 == "pass"' "${MAREECH_TMP}/cases.plain.${i}" | grep -q . || continue
    elif [[ $(cat "${MAREECH_TMP}/status.plain.${i}") -ne 0 ]]; then
      say "test ${i} (${tests[i - 1]}) fails on the code as it is (exit $(cat "${MAREECH_TMP}/status.plain.${i}")); left out: see ${OUT}/logs/plain.${i}.log"
      continue
    fi
    kept+=("${i}")
  done
  if [[ ${#kept[@]} -eq 0 ]]; then
    if [[ -n ${JUNIT} ]] && ! ls "${MAREECH_TMP}"/cases.plain.* >/dev/null 2>&1; then
      die 2 "--junit ${JUNIT} matched no JUnit file after the run on the code as it is"
    fi
    die 4 "the tests already fail on the code as it is, so no rewrite can be checked: see ${OUT}/logs/"
  fi

  # Each rewrite: its files copied in, each test that passed above, the files put back.
  for rw in "${made[@]}"; do
    cp "${MAREECH_TMP}/sources" "${MAREECH_TMP}/files"
    while IFS=$'\t' read -r _ t f; do cp -p "${f}" "${t}"; done <"${MAREECH_TMP}/rw/${rw}/list"
    for i in "${kept[@]}"; do
      say "running test ${i} of ${#tests[@]} on the ${rw} rewrite"
      run_test "${rw}" "${i}"
    done
    put_back
    for i in "${kept[@]}"; do judge "${rw}" "${i}"; done
  done

  say "report: ${OUT}/findings.tsv, ${OUT}/runs.tsv, ${OUT}/patches/"
  if [[ ${FOUND} -gt 0 ]]; then
    say "${FOUND} test(s) fail on a rewrite that keeps what the code does: assert on what it does (its output, exit status or the files it writes), not how it's written"
    return 1
  fi
  say "every test passes on each rewrite (${made[*]})"
  return 0
}
