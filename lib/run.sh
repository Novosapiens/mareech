# shellcheck shell=bash
# run.sh: mareech run: mutates the targets' code lines with mutation_test, runs the test command
# against each mutant, and writes the report.
#
# First mutation_test's dry run counts each line's mutants, running no test: a line with none is
# done, with 0 mutants. If any line has a mutant, the test command runs once on the unchanged code
# (the baseline): if it fails, nothing is mutated (exit 4), since a test that already fails can't
# catch anything. Each mutant's test run may take 3 times as long as the baseline (at least 10
# seconds), so a mutant that makes the code hang counts as caught.
#
# The lines are mutated in batches, one call of mutation_test each, since every call first runs
# the tests on the unchanged code again. A batch holds lines with the same rules, as many as fit
# in what is left of the budget and in --batch-seconds, counting a baseline's time for each mutant
# and one run on the unchanged code; a batch the budget cuts short is lost whole, its lines going
# to left.tsv. Each file is copied before it is mutated and put back after, also when mareech is
# stopped. A bash mutant that bash can't parse is not run: it is invalid, not caught, since its
# failing says nothing about the tests.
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

# spend <on> <seconds>: adds <seconds> to what the tests' time went on: mutants, unchanged (runs
# on the unchanged code) or cut (batches the budget cut short).
spend() { printf '%s\t%s\n' "$1" "$2" >>"${MAREECH_TMP}/times"; }

# baseline [<script> [<log> [<name>]]]: runs the tests (default TMP/test.sh) once on the unchanged
# code; prints the timeout for each mutant's run of them, and adds the seconds it took to
# TMP/took.
baseline() {
  local script=${1:-${MAREECH_TMP}/test.sh} log=${2:-${OUT}/baseline.log} name=${3:-the tests}
  local before took status=0 left
  left=$(left_in_budget)
  before=${SECONDS}
  within "${left}" bash "${script}" >"${log}" 2>&1 || status=$?
  took=$((SECONDS - before))
  spend unchanged "${took}"
  if [[ ${status} -eq 124 && ${left} -gt 0 ]]; then
    die 3 "the budget (${BUDGET}s) ran out while ${name} ran on the unchanged code, so nothing was tested: give a bigger --budget, or fewer tests in --test"
  fi
  if [[ ${status} -ne 0 ]]; then
    tail -n 20 "${log}" >&2 || true
    die 4 "${name} fail on the unchanged code (exit ${status}), so no mutant can be checked: see ${log}"
  fi
  [[ ${took} -gt 0 ]] || took=1
  echo "${took}" >>"${MAREECH_TMP}/took"
  took=$((3 * took))
  [[ ${took} -ge 10 ]] || took=10
  echo "${took}"
}

# call_tool <rows> <rules> <command> <timeout> [<flag>]: mutation_test (with <flag>) on the lines
# of <rows> ("<file><TAB><line>..." each), with <rules> (a rules file, or builtin), in what is left
# of the budget; its JUnit to TMP/report.xml. 124 when the budget cuts it short; 1, with a
# message, when it writes no report.
call_tool() {
  local left status=0 found rules=() xcmd
  [[ $2 == builtin ]] || rules=(--rules "$2")
  rm -rf "${MAREECH_TMP}/out" "${MAREECH_TMP}/report.xml"
  mkdir -p "${MAREECH_TMP}/out"
  xcmd=$(xml_text "$3")
  # Each file once, with a <lines> range for each of its lines.
  {
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<mutations version="1.0">\n  <files>\n'
    awk -F'\t' '
      function xml(s) { gsub(/&/, "\\&amp;", s); gsub(/</, "\\&lt;", s); gsub(/>/, "\\&gt;", s); return s }
      !($1 in ranges) { file[++n] = $1 }
      { ranges[$1] = ranges[$1] "<lines begin=\"" $2 "\" end=\"" $2 "\"/>" }
      END { for (i = 1; i <= n; i++) print "    <file>" xml(file[i]) ranges[file[i]] "</file>" }' "$1"
    printf '  </files>\n  <commands><command group="test" expected-return="0" working-directory="." timeout="%s">%s</command></commands>\n</mutations>\n' "$4" "${xcmd}"
  } >"${MAREECH_TMP}/tool.xml"
  left=$(left_in_budget)
  (cd "${ROOT}" && within "${left}" "${MT}" ${5:+"$5"} ${rules[@]+"${rules[@]}"} -f junit -o "${MAREECH_TMP}/out" "${MAREECH_TMP}/tool.xml") \
    >"${MAREECH_TMP}/tool.log" 2>&1 || status=$?
  [[ ${status} -ne 124 ]] || return 124
  found=$(find "${MAREECH_TMP}/out" -name '*.junit.xml' | sed -n 1p)
  if [[ -z ${found} ]]; then
    say "mutation_test${5:+ $5} wrote no report for $(cut -f1,2 "$1" | tr '\t' ':' | paste -sd ' ' -) (exit ${status}): $(tail -n 3 "${MAREECH_TMP}/tool.log" | tr '\n' ' ')"
    return 1
  fi
  mv "${found}" "${MAREECH_TMP}/report.xml"
}

# per_line <junit>: "<file><TAB><line><TAB><mutants><TAB><survivors>" for each line with a mutant
# in <junit> (each mutant is a testcase named Line<line>_..., whose classname is its file).
per_line() {
  awk '
    function unxml(s) { gsub(/&lt;/, "<", s); gsub(/&gt;/, ">", s); gsub(/&quot;/, "\"", s); gsub(/&apos;/, "\047", s); gsub(/&amp;/, "\\&", s); return s }
    /<testcase / {
      match($0, /name="Line[0-9]+_/); line = substr($0, RSTART + 10, RLENGTH - 11) + 0
      match($0, /classname="[^"]*"/); file = unxml(substr($0, RSTART + 11, RLENGTH - 12))
      key = file "\t" line
      if (!(key in m)) order[++n] = key
      m[key]++
    }
    /type="undetected"/ { s[key]++ }
    END { for (i = 1; i <= n; i++) printf "%s\t%d\t%d\n", order[i], m[order[i]], s[order[i]] + 0 }' "$1"
}

# survivors <junit> <file> <line>: each survivor of <file>'s <line>, as markdown.
survivors() {
  awk -v f="$2" -v l="$3" '
    /type="undetected"/ { on = 1; text = ""; next }
    on && /<\/failure>/ { on = 0; if (file == f && line == l) printf "---\n%s", text; next }
    on { text = text $0 "\n" }
    on && /^File: / { file = substr($0, 7) }
    on && /^Line: / { line = substr($0, 7) }' "$1" \
    | sed -e 's/&lt;/</g' -e 's/&gt;/>/g' -e 's/&quot;/"/g' -e "s/&apos;/'/g" -e 's/&amp;/\&/g'
}

# count_mutants: TMP/queue, a row for each of TMP/lines' lines, in order:
# "<file><TAB><line><TAB><its mutants><TAB><rules><TAB><language>", counted by mutation_test's dry
# run (-d), which runs no test. A file whose mutants it can't count goes to TMP/uncounted. 124
# when the budget runs out.
count_mutants() {
  local f rules lang status
  : >"${MAREECH_TMP}/counted"
  : >"${MAREECH_TMP}/uncounted"
  awk -F'\t' '!seen[$1 FS $3 FS $4]++ { print $1 "\t" $3 "\t" $4 }' "${MAREECH_TMP}/lines" >"${MAREECH_TMP}/groups"
  while IFS=$'\t' read -r f rules lang; do
    awk -F'\t' -v f="${f}" -v r="${rules}" '$1 == f && $3 == r' "${MAREECH_TMP}/lines" >"${MAREECH_TMP}/asked"
    status=0
    call_tool "${MAREECH_TMP}/asked" "${rules}" true 60 -d </dev/null || status=$?
    [[ ${status} -ne 124 ]] || return 124
    if [[ ${status} -ne 0 ]]; then cut -f1,2 "${MAREECH_TMP}/asked" >>"${MAREECH_TMP}/uncounted"; continue; fi
    per_line "${MAREECH_TMP}/report.xml" | awk -F'\t' -v r="${rules}" '{ print $1 "\t" $2 "\t" $3 "\t" r }' >>"${MAREECH_TMP}/counted"
  done <"${MAREECH_TMP}/groups"
  awk -F'\t' -v counted="${MAREECH_TMP}/counted" -v uncounted="${MAREECH_TMP}/uncounted" '
    BEGIN {
      while ((getline r < counted) > 0) { split(r, p, "\t"); n[p[1] "\t" p[2] "\t" p[4]] = p[3] }
      while ((getline r < uncounted) > 0) skip[r] = 1
    }
    ($1 "\t" $2) in skip { next }
    { printf "%s\t%s\t%d\t%s\t%s\n", $1, $2, n[$1 "\t" $2 "\t" $3] + 0, $3, $4 }' "${MAREECH_TMP}/lines" >"${MAREECH_TMP}/queue"
}

# next_batch <seconds> <limit>: moves the next batch from TMP/queue to TMP/batch: the first rows
# with one rules file and language whose mutants, at <seconds> each, and one run on the unchanged
# code fit in <limit> seconds (0: no limit); always at least one row with mutants. A row with no
# mutant costs no run, so it always fits.
next_batch() {
  : >"${MAREECH_TMP}/rest"
  awk -F'\t' -v each="$1" -v limit="$2" -v rest="${MAREECH_TMP}/rest" '
    !full && $3 == 0 { print; next }
    !full && (kind == "" || $4 FS $5 == kind) {
      if (n == 0 || limit == 0 || (n + $3 + 1) * each <= limit) { kind = $4 FS $5; n += $3; print; next }
      full = 1
    }
    { print > rest }' "${MAREECH_TMP}/queue" >"${MAREECH_TMP}/batch"
  mv "${MAREECH_TMP}/rest" "${MAREECH_TMP}/queue"
}

# check_script <language>: writes TMP/check.sh, what mutation_test runs for each mutant of the
# batch whose files TMP/files lists ("<file><TAB><path><TAB><copy of the original>"). It finds the
# file and line the mutant changed; none, on the run mutation_test makes on the unchanged code,
# which only runs the tests. For bash, a mutant bash can't parse adds
# "<file><TAB><line><TAB><mutant>" to TMP/invalid and fails without running the tests. Then the
# tests; with --matrix, every test, each within its own timeout, each adding a row
# "<file><TAB><line><TAB><n><TAB><mutant><TAB><test number><TAB>killed|survived" to TMP/matrix,
# where <n> counts the line's mutants and <mutant> is the mutated line.
check_script() {
  {
    printf 'tmp=%q lang=%q matrix=%q\n' "${MAREECH_TMP}" "$1" "${MATRIX}"
    cat <<'EOS'
changed=""
while IFS=$'\t' read -r f path orig; do
  if ! cmp -s "${path}" "${orig}"; then changed=1; break; fi
done <"${tmp}/files"
[[ -n ${changed} ]] || exec bash "${tmp}/test.sh"
line=$(awk 'NR == FNR { a[FNR] = $0; n = FNR; next } FNR > n || a[FNR] != $0 { print FNR; found = 1; exit } END { if (!found) print n }' "${orig}" "${path}")
mutant=$(sed -n "${line}p" "${path}" | tr '\t' ' ' | sed -e 's/^ *//' -e 's/ *$//')
if [[ ${lang} == bash ]] && ! bash -n "${path}" 2>/dev/null; then
  printf '%s\t%s\t%s\n' "${f}" "${line}" "$(sed -n "${line}p" "${path}")" >>"${tmp}/invalid"
  exit 1
fi
[[ ${matrix} == true ]] || exec bash "${tmp}/test.sh"
printf '%s\t%s\n' "${f}" "${line}" >>"${tmp}/count"
n=$(awk -F'\t' -v f="${f}" -v l="${line}" '$1 == f && $2 == l { n++ } END { print n + 0 }' "${tmp}/count")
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
EOS
  } >"${MAREECH_TMP}/check.sh"
}

# invalid <file> <line>: each mutant of TMP/invalid on <file>'s <line> as markdown, as survivors
# prints them; the original line from TMP/files' copy.
invalid() {
  local orig before mutation
  orig=$(awk -F'\t' -v f="$1" '$1 == f { print $3; exit }' "${MAREECH_TMP}/files")
  before=$(sed -n "$2p" "${orig}")
  awk -F'\t' -v f="$1" -v l="$2" '$1 == f && $2 == l { sub(/^[^\t]*\t[^\t]*\t/, ""); print }' "${MAREECH_TMP}/invalid" \
    | while IFS= read -r mutation; do
        printf -- '---\nFile: %s\nLine: %s\nOriginal line:   %s\nMutation:        %s\n' "$1" "$2" "${before}" "${mutation}"
      done
}

# put_back: copies each file of the batch back from its copy.
put_back() {
  local f path orig
  [[ -s "${MAREECH_TMP}/files" ]] || return 0
  while IFS=$'\t' read -r f path orig; do cp -p "${orig}" "${path}"; done <"${MAREECH_TMP}/files"
  : >"${MAREECH_TMP}/files"
}

# mutate <timeout> <k>: the mutants of TMP/batch's lines, in one call of mutation_test, which runs
# the tests on the unchanged code once and then on each mutant; its JUnit to OUT/junit/<k>.junit.xml.
# Fails as call_tool does. Every file is put back after.
mutate() {
  local rules lang status=0 before took on=0 f i=0
  awk -F'\t' '$3 > 0' "${MAREECH_TMP}/batch" >"${MAREECH_TMP}/asked"
  IFS=$'\t' read -r _ _ _ rules lang <"${MAREECH_TMP}/asked"
  : >"${MAREECH_TMP}/invalid"
  : >"${MAREECH_TMP}/files"
  mkdir -p "${MAREECH_TMP}/originals"
  cut -f1 "${MAREECH_TMP}/asked" | awk '!seen[$0]++' >"${MAREECH_TMP}/batch_files"
  while IFS= read -r f; do
    i=$((i + 1))
    cp -p "${ROOT}/${f}" "${MAREECH_TMP}/originals/${i}"
    printf '%s\t%s\t%s\n' "${f}" "${ROOT}/${f}" "${MAREECH_TMP}/originals/${i}" >>"${MAREECH_TMP}/files"
  done <"${MAREECH_TMP}/batch_files"
  check_script "${lang}"
  before=${SECONDS}
  call_tool "${MAREECH_TMP}/asked" "${rules}" "bash ${MAREECH_TMP}/check.sh" "$1" </dev/null || status=$?
  took=$((SECONDS - before))
  cp "${MAREECH_TMP}/files" "${MAREECH_TMP}/batch_copies"
  put_back
  if [[ ${status} -eq 124 ]]; then spend cut "${took}"; return 124; fi
  if [[ ${status} -eq 0 ]]; then
    # Each mutant's own time is in the JUnit; the rest of the call is the run on the unchanged code.
    on=$(awk -v most="${took}" '
      /<testcase / && match($0, / time="[0-9.eE+-]+"/) { s += substr($0, RSTART + 7, RLENGTH - 8) }
      END { s = int(s + 0.5); print (s > most + 0 ? most : s) }' "${MAREECH_TMP}/report.xml")
    mv "${MAREECH_TMP}/report.xml" "${OUT}/junit/$2.junit.xml"
  fi
  spend mutants "${on}"
  spend unchanged "$((took - on))"
  return "${status}"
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

# times_report: OUT/times.tsv, the seconds the tests' runs took, by what they ran on.
times_report() {
  awk -F'\t' -v OFS='\t' '
    { t[$1] += $2 }
    END { print "on", "seconds"; print "mutants", t["mutants"] + 0; print "unchanged", t["unchanged"] + 0; print "cut", t["cut"] + 0 }' \
    "${MAREECH_TMP}/times" >"${OUT}/times.tsv"
}

# restore_on_exit: puts back the files being mutated when mareech stops partway.
restore_on_exit() {
  if [[ -n ${MAREECH_TMP:-} && -d ${MAREECH_TMP} ]]; then put_back || true; fi
  rm -rf "${MAREECH_TMP}"
}

# cmd_run --test <command> [--test <command>]... [--matrix] [--root <dir>] [--out <dir>]
#         [--budget <seconds>] [--batch-seconds <seconds>] [--rules <file>] [--fail-on-survivors]
#         <target>...
cmd_run() {
  local tests=() root=. out=mareech-report forced="" fail_on=false targets=() t total=0 tried=0 failed=0
  local cut=0 mutants=0 survived=0 broken=0 k=0 timeout=10 each=0 f line m s i limit name status
  local most=0 left n lines_n
  BUDGET=0 MATRIX=false
  while [[ $# -gt 0 ]]; do
    case $1 in
      --test) [[ $# -ge 2 && -n $2 ]] || die 2 "--test needs a command"; tests+=("$2"); shift 2 ;;
      --matrix) MATRIX=true; shift ;;
      --root) [[ $# -ge 2 ]] || die 2 "--root needs a folder"; root=$2; shift 2 ;;
      --out) [[ $# -ge 2 ]] || die 2 "--out needs a folder"; out=$2; shift 2 ;;
      --budget) [[ $# -ge 2 && $2 =~ ^[0-9]+$ ]] || die 2 "--budget needs a number of seconds"; BUDGET=$2; shift 2 ;;
      --batch-seconds) [[ $# -ge 2 && $2 =~ ^[0-9]+$ ]] || die 2 "--batch-seconds needs a number of seconds"; most=$2; shift 2 ;;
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
  : >"${MAREECH_TMP}/files"
  trap restore_on_exit EXIT
  trap 'exit 130' INT TERM
  MT=$(find_mutation_test) || die 5 "no mutation_test: run \`mareech install\`, put it on PATH, or set MAREECH_MUTATION_TEST"

  : >"${MAREECH_TMP}/lines"
  for t in "${targets[@]}"; do
    if [[ ${t} == - ]]; then add_rows "${ROOT}" "${forced}"; else add_target "${ROOT}" "${t}" "${forced}"; fi
  done
  # A line given twice is mutated once.
  awk -F'\t' '!seen[$1 FS $2]++' "${MAREECH_TMP}/lines" >"${MAREECH_TMP}/unique" && mv "${MAREECH_TMP}/unique" "${MAREECH_TMP}/lines"
  total=$(wc -l <"${MAREECH_TMP}/lines" | tr -d ' ')
  printf 'file\tline\tmutants\tsurvivors\tinvalid\n' >"${OUT}/summary.tsv"
  : >"${OUT}/survivors.md"
  : >"${OUT}/invalid.md"
  : >"${OUT}/left.tsv"
  : >"${MAREECH_TMP}/times"
  : >"${MAREECH_TMP}/took"
  : >"${MAREECH_TMP}/matrix"
  : >"${MAREECH_TMP}/count"
  if [[ ${total} -eq 0 ]]; then say "no code line to mutate in the targets"; times_report; return 0; fi

  say "counting the mutants of ${total} line(s)"
  status=0
  count_mutants || status=$?
  if [[ ${status} -eq 124 ]]; then
    cut -f1,2 "${MAREECH_TMP}/lines" >>"${OUT}/left.tsv"
    times_report
    die 3 "the budget (${BUDGET}s) ran out while counting the mutants, so nothing was tested: give a bigger --budget"
  fi
  failed=$(wc -l <"${MAREECH_TMP}/uncounted" | tr -d ' ')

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
  n=$(awk -F'\t' '{ n += $3 } END { print n + 0 }' "${MAREECH_TMP}/queue")
  if [[ ${n} -gt 0 ]]; then
    if [[ ${MATRIX} == true ]]; then
      : >"${MAREECH_TMP}/limits"
      for i in "${!tests[@]}"; do
        say "running test $((i + 1)) of ${#tests[@]} once on the unchanged code: ${tests[i]}"
        limit=$(baseline "${MAREECH_TMP}/test.$((i + 1)).sh" "${OUT}/baseline.$((i + 1)).log" "the tests of --test $((i + 1)) (${tests[i]})")
        printf '%s\t%s\n' "$((i + 1))" "${limit}" >>"${MAREECH_TMP}/limits"
        timeout=$((timeout + limit))
      done
      say "the tests pass; each mutant runs every test (--matrix), up to ${timeout}s in all; ${n} mutant(s) on ${total} line(s)"
    else
      say "running the tests once on the unchanged code"
      timeout=$(baseline)
      say "the tests pass; each mutant's run may take up to ${timeout}s; ${n} mutant(s) on ${total} line(s)"
    fi
    each=$(awk '{ s += $1 } END { print s + 0 }' "${MAREECH_TMP}/took")
  fi

  while [[ -s "${MAREECH_TMP}/queue" ]]; do
    if [[ ${BUDGET} -gt 0 && ${SECONDS} -ge ${BUDGET} ]]; then
      cut -f1,2 "${MAREECH_TMP}/queue" >>"${OUT}/left.tsv"
      cut=$((cut + $(wc -l <"${MAREECH_TMP}/queue")))
      break
    fi
    limit=${most}
    if [[ ${BUDGET} -gt 0 ]]; then
      left=$((BUDGET - SECONDS))
      [[ ${limit} -gt 0 && ${limit} -lt ${left} ]] || limit=${left}
    fi
    next_batch "${each}" "${limit}"
    n=$(awk -F'\t' '{ n += $3 } END { print n + 0 }' "${MAREECH_TMP}/batch")
    lines_n=$(wc -l <"${MAREECH_TMP}/batch" | tr -d ' ')
    status=0
    if [[ ${n} -gt 0 ]]; then
      k=$((k + 1))
      mutate "${timeout}" "${k}" || status=$?
    fi
    if [[ ${status} -eq 124 ]]; then
      cut -f1,2 "${MAREECH_TMP}/batch" "${MAREECH_TMP}/queue" >>"${OUT}/left.tsv"
      cut=$((cut + lines_n + $(wc -l <"${MAREECH_TMP}/queue")))
      : >"${MAREECH_TMP}/queue"
      break
    fi
    if [[ ${status} -ne 0 ]]; then
      failed=$((failed + $(awk -F'\t' '$3 > 0' "${MAREECH_TMP}/batch" | wc -l)))
      awk -F'\t' '$3 == 0' "${MAREECH_TMP}/batch" >"${MAREECH_TMP}/done"
    else
      cp "${MAREECH_TMP}/batch" "${MAREECH_TMP}/done"
    fi
    [[ ${n} -eq 0 ]] || per_line "${OUT}/junit/${k}.junit.xml" >"${MAREECH_TMP}/results" 2>/dev/null || : >"${MAREECH_TMP}/results"
    [[ ${n} -gt 0 ]] || : >"${MAREECH_TMP}/results"
    while IFS=$'\t' read -r f line _; do
      tried=$((tried + 1))
      read -r m s < <(awk -F'\t' -v f="${f}" -v l="${line}" '$1 == f && $2 == l { print $3, $4; found = 1 } END { if (!found) print 0, 0 }' "${MAREECH_TMP}/results")
      i=$(awk -F'\t' -v f="${f}" -v l="${line}" '$1 == f && $2 == l { n++ } END { print n + 0 }' "${MAREECH_TMP}/invalid" 2>/dev/null || echo 0)
      mutants=$((mutants + m))
      survived=$((survived + s))
      broken=$((broken + i))
      printf '%s\t%s\t%s\t%s\t%s\n' "${f}" "${line}" "${m}" "${s}" "${i}" >>"${OUT}/summary.tsv"
      [[ ${s} -eq 0 ]] || survivors "${OUT}/junit/${k}.junit.xml" "${f}" "${line}" >>"${OUT}/survivors.md"
      if [[ ${i} -gt 0 ]]; then
        cp "${MAREECH_TMP}/batch_copies" "${MAREECH_TMP}/files"
        invalid "${f}" "${line}" >>"${OUT}/invalid.md"
        : >"${MAREECH_TMP}/files"
      fi
    done <"${MAREECH_TMP}/done"
  done

  times_report
  say "${tried} of ${total} line(s) mutated, ${mutants} mutant(s), ${survived} survived$( [[ ${broken} -eq 0 ]] || echo ", ${broken} invalid (not valid bash, so not run: ${OUT}/invalid.md)")$( [[ ${cut} -eq 0 ]] || echo "; the budget ran out with ${cut} line(s) left (${OUT}/left.tsv)")$( [[ ${failed} -eq 0 ]] || echo "; mutation_test failed on ${failed} line(s)")"
  if [[ ${MATRIX} == true ]]; then
    matrix_reports
    say "report: ${OUT}/summary.tsv, ${OUT}/survivors.md, ${OUT}/times.tsv, ${OUT}/matrix.tsv, ${OUT}/tests.tsv"
  else
    say "report: ${OUT}/summary.tsv, ${OUT}/survivors.md, ${OUT}/times.tsv"
  fi
  if [[ ${tried} -eq 0 ]]; then
    die 3 "there were ${total} line(s) to mutate, but none was: nothing was tested"
  fi
  if [[ ${fail_on} == true && ${survived} -gt 0 ]]; then return 1; fi
  return 0
}
