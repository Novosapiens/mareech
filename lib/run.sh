# shellcheck shell=bash
# run.sh: mareech run: mutates the targets' code lines one line at a time with mutation_test,
# runs the test command against each mutant, and writes the report.
#
# Before any mutant, the test command runs once on the unchanged code (the baseline): if it fails,
# nothing is mutated (exit 4), since a test that already fails can't catch anything. Each
# mutant's test run may take 3 times as long as the baseline (at least 10 seconds), so a mutant
# that makes the code hang counts as caught. Each file is copied before its line is mutated and
# put back after, also when mareech is stopped. A bash mutant that bash can't parse is not run:
# it is invalid, not caught, since its failing says nothing about the tests.
#
# --test may be given more than once. Without --matrix the tests run in order and a mutant's run
# stops at the first that fails. With --matrix every test runs against every mutant, each with its
# own timeout from its own baseline, and the report adds matrix.tsv and tests.tsv: which tests
# catch which mutants.
[[ -n ${_MAREECH_RUN:-} ]] && return 0; _MAREECH_RUN=1
# shellcheck source=lib/common.sh
source "${MAREECH_HOME}/lib/common.sh"
# shellcheck source=lib/languages.sh
source "${MAREECH_HOME}/lib/languages.sh"
# shellcheck source=lib/lines.sh
source "${MAREECH_HOME}/lib/lines.sh"
# shellcheck source=lib/install.sh
source "${MAREECH_HOME}/lib/install.sh"

# xml_text <text>: <text> escaped for an XML element.
xml_text() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' <<<"$1"; }

# within <seconds> <command>...: <command>, stopped with 124 after <seconds> when coreutils
# timeout is there; without it the budget is checked between lines only.
within() {
  if [[ $1 -gt 0 ]] && command -v timeout >/dev/null 2>&1; then timeout "$@"; else shift; "$@"; fi
}

# left_in_budget: seconds left in the budget, or 0 for no limit (BUDGET 0). Never below 1 while
# there is a budget, so a caller can tell "no limit" from "nearly spent".
left_in_budget() {
  [[ ${BUDGET} -gt 0 ]] || { echo 0; return; }
  local left=$((BUDGET - SECONDS))
  [[ ${left} -gt 0 ]] || left=1
  echo "${left}"
}

# add_target <root> <target> <rules>: appends the target's code lines to TMP/lines as
# "<file><TAB><line><TAB><rules><TAB><language>". <rules> is the --rules file, or empty for the
# file's language's.
add_target() {
  local root=$1 t=$2 forced=$3 f range from to lang rules
  f=${t%%:*}
  range=""
  [[ ${t} == *:* ]] && range=${t#*:}
  [[ -f "${root}/${f}" ]] || die 2 "no such file: ${f} (under ${root})"
  if lang=$(language_of "${f}" "${root}"); then
    rules=${lang#*$'\t'}
    lang=${lang%%$'\t'*}
  elif [[ -n ${forced} ]]; then
    lang=other rules=none
  else
    say "${f}: not code in a language mareech knows; left out"; return 0
  fi
  [[ -z ${forced} ]] || rules=${forced}
  if [[ ${rules} == none ]]; then say "${f}: ${lang} has no mutation rules; left out"; return 0; fi
  [[ ${rules} == builtin || ${rules} == /* ]] || rules="${MAREECH_HOME}/rules/${rules}"
  from=1 to=999999999
  if [[ -n ${range} ]]; then
    [[ ${range} =~ ^([0-9]+)(-([0-9]+))?$ ]] || die 2 "not a line or a range: ${t}"
    from=${BASH_REMATCH[1]}
    to=${BASH_REMATCH[3]:-${from}}
  fi
  code_lines "${root}/${f}" "${lang}" \
    | awk -v f="${f}" -v r="${rules}" -v a="${from}" -v b="${to}" -v l="${lang}" '$1 >= a && $1 <= b { printf "%s\t%d\t%s\t%s\n", f, $1, r, l }' \
    >>"${MAREECH_TMP}/lines"
}

# add_rows <root> <rules>: the "<file><TAB><line>" rows on stdin, each as a target of its own.
add_rows() {
  local f line
  while IFS=$'\t' read -r f line; do
    [[ -n ${f} ]] || continue
    add_target "$1" "${f}:${line}" "$2"
  done
}

# baseline [<script> [<log> [<name>]]]: runs the tests (default TMP/test.sh) once on the unchanged
# code; prints the timeout for each mutant's run of them.
baseline() {
  local script=${1:-${MAREECH_TMP}/test.sh} log=${2:-${OUT}/baseline.log} name=${3:-the tests}
  local before took status=0 left
  left=$(left_in_budget)
  before=${SECONDS}
  within "${left}" bash "${script}" >"${log}" 2>&1 || status=$?
  if [[ ${status} -eq 124 && ${left} -gt 0 ]]; then
    die 3 "the budget (${BUDGET}s) ran out while ${name} ran on the unchanged code, so nothing was tested: give a bigger --budget, or fewer tests in --test"
  fi
  if [[ ${status} -ne 0 ]]; then
    tail -n 20 "${log}" >&2 || true
    die 4 "${name} fail on the unchanged code (exit ${status}), so no mutant can be checked: see ${log}"
  fi
  took=$((SECONDS - before))
  took=$((3 * took))
  [[ ${took} -ge 10 ]] || took=10
  echo "${took}"
}

# check_script <file> <line> <language>: writes TMP/check.sh, what mutation_test runs for each
# mutant: for bash, a mutant bash can't parse has its line added to TMP/invalid and fails without
# running the tests; then the tests. With --matrix, every test runs, each within its own timeout,
# and each adds a row "<file><TAB><line><TAB><n><TAB><mutant><TAB><test number><TAB>killed|survived"
# to TMP/matrix, where <n> counts the line's mutants and <mutant> is the mutated line. A run on the
# unchanged line (mutation_test makes one) runs the tests as without --matrix and adds no row.
check_script() {
  : >"${MAREECH_TMP}/invalid"
  : >"${MAREECH_TMP}/count"
  {
    if [[ $3 == bash ]]; then
      printf 'if ! bash -n %q 2>/dev/null; then sed -n %q %q >>%q; exit 1; fi\n' \
        "${ROOT}/$1" "$2p" "${ROOT}/$1" "${MAREECH_TMP}/invalid"
    fi
    if [[ ${MATRIX} != true ]]; then
      printf 'exec bash %q\n' "${MAREECH_TMP}/test.sh"
    else
      printf 'f=%q line=%q file=%q tmp=%q\n' "$1" "$2" "${ROOT}/$1" "${MAREECH_TMP}"
      cat <<'EOF'
# mutation_test also runs this on the unchanged line: that run is no mutant, and adds no row.
if [[ "$(sed -n "${line}p" "${file}")" == "$(sed -n "${line}p" "${tmp}/original")" ]]; then
  exec bash "${tmp}/test.sh"
fi
echo >>"${tmp}/count"
n=$(wc -l <"${tmp}/count" | tr -d ' ')
mutant=$(sed -n "${line}p" "${file}" | tr '\t' ' ' | sed -e 's/^ *//' -e 's/ *$//')
caught=0
while IFS=$'\t' read -r i limit; do
  s=0
  if command -v timeout >/dev/null 2>&1; then
    timeout "${limit}" bash "${tmp}/test.${i}.sh" >/dev/null 2>&1 </dev/null || s=$?
  else
    bash "${tmp}/test.${i}.sh" >/dev/null 2>&1 </dev/null || s=$?
  fi
  result=survived
  if [[ ${s} -ne 0 ]]; then result=killed caught=1; fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "${f}" "${line}" "${n}" "${mutant}" "${i}" "${result}" >>"${tmp}/matrix"
done <"${tmp}/limits"
exit "${caught}"
EOF
    fi
  } >"${MAREECH_TMP}/check.sh"
}

# invalid <file> <line>: each mutant of TMP/invalid as markdown, as survivors prints them.
invalid() {
  local before mutation
  before=$(sed -n "$2p" "${MAREECH_TMP}/original")
  while IFS= read -r mutation; do
    printf -- '---\nFile: %s\nLine: %s\nOriginal line:   %s\nMutation:        %s\n' "$1" "$2" "${before}" "${mutation}"
  done <"${MAREECH_TMP}/invalid"
}

# mutate <file> <line> <rules> <timeout> <k> <language>: mutation_test on <file>'s <line>, its
# JUnit to OUT/junit/<k>.junit.xml. Fails when it wrote no report; 124 when the budget cut it short.
mutate() {
  local f=$1 line=$2 rules=() status=0 report left xf
  [[ $3 == builtin ]] || rules=(--rules "$3")
  rm -rf "${MAREECH_TMP}/out"
  mkdir -p "${MAREECH_TMP}/out"
  check_script "${f}" "${line}" "$6"
  xf=$(xml_text "${f}")
  cat >"${MAREECH_TMP}/line.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<mutations version="1.0">
  <files><file>${xf}<lines begin="${line}" end="${line}"/></file></files>
  <commands><command group="test" expected-return="0" working-directory="." timeout="$4">bash ${MAREECH_TMP}/check.sh</command></commands>
</mutations>
EOF
  cp -p "${ROOT}/${f}" "${MAREECH_TMP}/original"
  RESTORE="${ROOT}/${f}"
  left=$(left_in_budget)
  (cd "${ROOT}" && within "${left}" "${MT}" ${rules[@]+"${rules[@]}"} -f junit -o "${MAREECH_TMP}/out" "${MAREECH_TMP}/line.xml") \
    >"${MAREECH_TMP}/mutate.log" 2>&1 || status=$?
  cp -p "${MAREECH_TMP}/original" "${ROOT}/${f}"
  RESTORE=""
  [[ ${status} -ne 124 ]] || return 124
  report=$(find "${MAREECH_TMP}/out" -name '*.junit.xml' | sed -n 1p)
  if [[ -z ${report} ]]; then
    say "mutation_test wrote no report for ${f}:${line} (exit ${status}): $(tail -n 3 "${MAREECH_TMP}/mutate.log" | tr '\n' ' ')"
    return 1
  fi
  mv "${report}" "${OUT}/junit/$5.junit.xml"
}

# count <junit> <what>: the report's mutants (testcases), or its survivors (undetected failures).
count() {
  local pattern='<testcase '
  [[ $2 == mutants ]] || pattern='type="undetected"'
  local n
  n=$(grep -o "${pattern}" "$1" | wc -l) || true
  echo $((n + 0))
}

# survivors <junit>: each survivor's File, Line, Original line and Mutation, as markdown.
survivors() {
  awk '/type="undetected"/ { on = 1; print "---"; next } on && /<\/failure>/ { on = 0; next } on' "$1" \
    | sed -e 's/&lt;/</g' -e 's/&gt;/>/g' -e 's/&quot;/"/g' -e "s/&apos;/'/g" -e 's/&amp;/\&/g'
}

# matrix_reports: OUT/matrix.tsv from TMP/matrix, with each test's command in place of its number,
# and OUT/tests.tsv: for each test, how many mutants it caught, and how many only it caught.
matrix_reports() {
  awk -F'\t' -v OFS='\t' -v names="${MAREECH_TMP}/names" '
    BEGIN { while ((getline name < names) > 0) test[++k] = name
            print "file", "line", "mutant", "test", "result" }
    { print $1, $2, $4, test[$5], $6 }' "${MAREECH_TMP}/matrix" >"${OUT}/matrix.tsv"
  awk -F'\t' -v OFS='\t' -v names="${MAREECH_TMP}/names" '
    BEGIN { while ((getline name < names) > 0) test[++k] = name }
    $6 == "killed" { id = $1 SUBSEP $2 SUBSEP $3; caught[$5]++; by[id]++; who[id] = $5 }
    END {
      for (id in by) if (by[id] == 1) only[who[id]]++
      print "test", "caught", "only_caught_by_it"
      for (i = 1; i <= k; i++) print test[i], caught[i] + 0, only[i] + 0
    }' "${MAREECH_TMP}/matrix" >"${OUT}/tests.tsv"
}

# restore_on_exit: puts back a file being mutated when mareech stops partway.
restore_on_exit() {
  if [[ -n ${RESTORE:-} && -f "${MAREECH_TMP}/original" ]]; then cp -p "${MAREECH_TMP}/original" "${RESTORE}"; fi
  rm -rf "${MAREECH_TMP}"
}

# cmd_run --test <command> [--test <command>]... [--matrix] [--root <dir>] [--out <dir>] [--budget <seconds>] [--rules <file>]
#         [--fail-on-survivors] <target>...
cmd_run() {
  local tests=() root=. out=mareech-report forced="" fail_on=false targets=() t total=0 tried=0 failed=0
  local cut=0 mutants=0 survived=0 broken=0 k=0 timeout f line rules lang status m s i limit name
  BUDGET=0 MATRIX=false
  while [[ $# -gt 0 ]]; do
    case $1 in
      --test) [[ $# -ge 2 && -n $2 ]] || die 2 "--test needs a command"; tests+=("$2"); shift 2 ;;
      --matrix) MATRIX=true; shift ;;
      --root) [[ $# -ge 2 ]] || die 2 "--root needs a folder"; root=$2; shift 2 ;;
      --out) [[ $# -ge 2 ]] || die 2 "--out needs a folder"; out=$2; shift 2 ;;
      --budget) [[ $# -ge 2 && $2 =~ ^[0-9]+$ ]] || die 2 "--budget needs a number of seconds"; BUDGET=$2; shift 2 ;;
      --rules) [[ $# -ge 2 && -f $2 ]] || die 2 "--rules needs a rules file"; forced=$(cd "$(dirname "$2")" && pwd)/${2##*/}; shift 2 ;;
      --fail-on-survivors) fail_on=true; shift ;;
      -) targets+=(-); shift ;;
      -*) die 2 "unknown option: $1" ;;
      *) targets+=("$1"); shift ;;
    esac
  done
  [[ ${#tests[@]} -gt 0 ]] || die 2 "mareech run needs --test <command>"
  [[ ${#targets[@]} -gt 0 ]] || die 2 "mareech run needs a target: a file, <file>:<line>, <file>:<from>-<to>, or - for stdin"
  ROOT=$(root_dir "${root}")
  mkdir -p "${out}"
  OUT=$(cd "${out}" && pwd)
  rm -rf "${OUT}/junit" "${OUT}/matrix.tsv" "${OUT}/tests.tsv" "${OUT}"/baseline.*.log
  mkdir -p "${OUT}/junit"
  MAREECH_TMP=$(mktemp -d "${TMPDIR:-/tmp}/mareech.XXXXXX")
  RESTORE=""
  trap restore_on_exit EXIT
  trap 'exit 130' INT TERM
  MT=$(find_mutation_test) || die 5 "no mutation_test: run \`mareech install\`, put it on PATH, or set MAREECH_MUTATION_TEST"

  : >"${MAREECH_TMP}/lines"
  for t in "${targets[@]}"; do
    if [[ ${t} == - ]]; then add_rows "${ROOT}" "${forced}"; else add_target "${ROOT}" "${t}" "${forced}"; fi
  done
  total=$(wc -l <"${MAREECH_TMP}/lines" | tr -d ' ')
  printf 'file\tline\tmutants\tsurvivors\tinvalid\n' >"${OUT}/summary.tsv"
  : >"${OUT}/survivors.md"
  : >"${OUT}/invalid.md"
  : >"${OUT}/left.tsv"
  if [[ ${total} -eq 0 ]]; then say "no code line to mutate in the targets"; return 0; fi

  : >"${MAREECH_TMP}/names"
  for i in "${!tests[@]}"; do
    printf 'cd %q || exit 1\n%s\n' "${ROOT}" "${tests[i]}" >"${MAREECH_TMP}/test.$((i + 1)).sh"
    name=${tests[i]//$'\t'/ }
    printf '%s\n' "${name//$'\n'/ }" >>"${MAREECH_TMP}/names"
  done
  if [[ ${#tests[@]} -eq 1 ]]; then
    cp "${MAREECH_TMP}/test.1.sh" "${MAREECH_TMP}/test.sh"
  else
    for i in "${!tests[@]}"; do printf 'bash %q || exit\n' "${MAREECH_TMP}/test.$((i + 1)).sh"; done >"${MAREECH_TMP}/test.sh"
  fi
  if [[ ${MATRIX} == true ]]; then
    : >"${MAREECH_TMP}/matrix"
    : >"${MAREECH_TMP}/limits"
    timeout=10
    for i in "${!tests[@]}"; do
      say "running test $((i + 1)) of ${#tests[@]} once on the unchanged code: ${tests[i]}"
      limit=$(baseline "${MAREECH_TMP}/test.$((i + 1)).sh" "${OUT}/baseline.$((i + 1)).log" "the tests of --test $((i + 1)) (${tests[i]})")
      printf '%s\t%s\n' "$((i + 1))" "${limit}" >>"${MAREECH_TMP}/limits"
      timeout=$((timeout + limit))
    done
    say "the tests pass; each mutant runs every test (--matrix), up to ${timeout}s in all; ${total} line(s) to mutate"
  else
    say "running the tests once on the unchanged code"
    timeout=$(baseline)
    say "the tests pass; each mutant's run may take up to ${timeout}s; ${total} line(s) to mutate"
  fi

  while IFS=$'\t' read -r f line rules lang; do
    if [[ ${BUDGET} -gt 0 && ${SECONDS} -ge ${BUDGET} ]]; then
      printf '%s\t%s\n' "${f}" "${line}" >>"${OUT}/left.tsv"; cut=$((cut + 1)); continue
    fi
    k=$((k + 1))
    status=0
    mutate "${f}" "${line}" "${rules}" "${timeout}" "${k}" "${lang}" </dev/null || status=$?
    if [[ ${status} -eq 124 ]]; then
      printf '%s\t%s\n' "${f}" "${line}" >>"${OUT}/left.tsv"; cut=$((cut + 1)); continue
    fi
    if [[ ${status} -ne 0 ]]; then failed=$((failed + 1)); continue; fi
    tried=$((tried + 1))
    m=$(count "${OUT}/junit/${k}.junit.xml" mutants)
    s=$(count "${OUT}/junit/${k}.junit.xml" survivors)
    i=$(wc -l <"${MAREECH_TMP}/invalid" | tr -d ' ')
    mutants=$((mutants + m))
    survived=$((survived + s))
    broken=$((broken + i))
    printf '%s\t%s\t%s\t%s\t%s\n' "${f}" "${line}" "${m}" "${s}" "${i}" >>"${OUT}/summary.tsv"
    [[ ${s} -eq 0 ]] || survivors "${OUT}/junit/${k}.junit.xml" >>"${OUT}/survivors.md"
    [[ ${i} -eq 0 ]] || invalid "${f}" "${line}" >>"${OUT}/invalid.md"
  done <"${MAREECH_TMP}/lines"

  say "${tried} of ${total} line(s) mutated, ${mutants} mutant(s), ${survived} survived$( [[ ${broken} -eq 0 ]] || echo ", ${broken} invalid (not valid bash, so not run: ${OUT}/invalid.md)")$( [[ ${cut} -eq 0 ]] || echo "; the budget ran out with ${cut} line(s) left (${OUT}/left.tsv)")$( [[ ${failed} -eq 0 ]] || echo "; mutation_test failed on ${failed} line(s)")"
  if [[ ${MATRIX} == true ]]; then
    matrix_reports
    say "report: ${OUT}/summary.tsv, ${OUT}/survivors.md, ${OUT}/matrix.tsv, ${OUT}/tests.tsv"
  else
    say "report: ${OUT}/summary.tsv, ${OUT}/survivors.md"
  fi
  if [[ ${tried} -eq 0 ]]; then
    die 3 "there were ${total} line(s) to mutate, but none was: nothing was tested"
  fi
  if [[ ${fail_on} == true && ${survived} -gt 0 ]]; then return 1; fi
  return 0
}
