#!/usr/bin/env bats
# What mareech does, run against tests/fixtures/age: a tiny script with one test that runs it and
# one that only reads its text. These tests need mutation_test: `bin/mareech install` once, or
# MAREECH_MUTATION_TEST.

setup() {
  MAREECH="${BATS_TEST_DIRNAME}/../bin/mareech"
  PROJECT="${BATS_TEST_TMPDIR}/age"
  cp -R "${BATS_TEST_DIRNAME}/fixtures/age" "${PROJECT}"
  REPORT="${BATS_TEST_TMPDIR}/report"
}

@test "a test that only reads the script's text lets its mutants survive" {
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --test "bash reads_it.sh" age.sh
  [ "${status}" -eq 0 ]
  survivors=$(awk -F'\t' 'NR > 1 { s += $4 } END { print s + 0 }' "${REPORT}/summary.tsv")
  [ "${survivors}" -gt 0 ]
  grep -q 'Original line:   \[\[ \$1 -ge 18 \]\]' "${REPORT}/survivors.md"
}

@test "a test that runs the script catches every mutant" {
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --test "bash runs_it.sh" --fail-on-survivors age.sh
  [ "${status}" -eq 0 ]
  mutants=$(awk -F'\t' 'NR > 1 { m += $3 } END { print m + 0 }' "${REPORT}/summary.tsv")
  [ "${mutants}" -gt 0 ]
  [ ! -s "${REPORT}/survivors.md" ]
}

@test "--fail-on-survivors exits 1 when a mutant survives" {
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --test "bash reads_it.sh" --fail-on-survivors age.sh
  [ "${status}" -eq 1 ]
}

@test "the script is put back unchanged after mutating it" {
  cp "${PROJECT}/age.sh" "${BATS_TEST_TMPDIR}/before"
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --test "bash runs_it.sh" age.sh
  cmp "${BATS_TEST_TMPDIR}/before" "${PROJECT}/age.sh"
}

@test "a line range mutates only the lines in it" {
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --test "bash runs_it.sh" age.sh:6
  [ "${status}" -eq 0 ]
  run cut -f2 "${REPORT}/summary.tsv"
  [ "${output}" = "$(printf 'line\n6')" ]
}

@test "tests that fail on the unchanged code stop the run with exit 4, mutating nothing" {
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --test "false" age.sh
  [ "${status}" -eq 4 ]
  [ "$(wc -l < "${REPORT}/summary.tsv")" -eq 1 ]
}

@test "a budget spent before any line is mutated exits 3: nothing was tested" {
  command -v timeout >/dev/null || skip "needs coreutils timeout"
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --budget 1 --test "sleep 3" age.sh
  [ "${status}" -eq 3 ]
}

@test "lines skips blank lines and comments" {
  run "${MAREECH}" lines age.sh --root "${PROJECT}"
  [ "${status}" -eq 0 ]
  [ "$(echo "${output}" | tr '\n' ' ')" = "3 5 6 7 9 10 11 12 13 " ]
}

@test "changed lists only the code lines changed since a commit, never a test file" {
  cd "${PROJECT}"
  git init -q && git -c user.email=t@t -c user.name=t commit -qm one --allow-empty
  base=$(git rev-parse HEAD)
  git add . && git -c user.email=t@t -c user.name=t commit -qm two
  printf '  # a comment\n  echo extra\n' >> age.sh
  mkdir -p tests && echo 'echo x' > tests/t.sh
  git add . && git -c user.email=t@t -c user.name=t commit -qm three
  second=$(git rev-parse HEAD~1)
  run "${MAREECH}" changed "${second}" --root "${PROJECT}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(printf 'age.sh\t15')" ]
  run "${MAREECH}" changed "${base}" --root "${PROJECT}"
  [[ ${output} == *$'age.sh\t6'* ]]
}

@test "language names bash for a script with a bash #! line and no extension" {
  printf '#!/usr/bin/env bash\necho hi\n' > "${PROJECT}/tool"
  run "${MAREECH}" language tool --root "${PROJECT}"
  [ "${output}" = "$(printf 'bash\tbash.xml')" ]
}

@test "a wrong call exits 2" {
  run "${MAREECH}" run age.sh
  [ "${status}" -eq 2 ]
  run "${MAREECH}" nonsense
  [ "${status}" -eq 2 ]
}

# only_valid_mutants <fixture>: mutates tests/fixtures/shapes/<fixture>, and fails when a mutant
# isn't valid bash. Such a mutant says nothing about a project's tests, and only makes a run slower.
only_valid_mutants() {
  local shapes="${BATS_TEST_TMPDIR}/shapes"
  cp -R "${BATS_TEST_DIRNAME}/fixtures/shapes" "${shapes}"
  run "${MAREECH}" run --root "${shapes}" --out "${REPORT}" --test true "$1"
  [ "${status}" -eq 0 ]
  echo "lines with a mutant that isn't valid bash (file, line, mutants, survivors, invalid):"
  awk -F'\t' 'NR > 1 { m += $3; if ($5 > 0) { print; bad = 1 } } END { exit bad || m == 0 }' "${REPORT}/summary.tsv"
}

# mutated <text>: whether the report has a survivor whose original line contains <text>.
mutated() { grep '^Original line:' "${REPORT}/survivors.md" | grep -qF -- "$1"; }

@test "case arms with a space before the ) are never removed" {
  only_valid_mutants case_arms.sh
  mutated 'echo two'
  mutated 'echo "three) (still text"'
  mutated 'echo "$(basename "$1")"'
}

@test "a heredoc's opening line is never removed" {
  only_valid_mutants heredocs.sh
  mutated 'read -r first <<<"$x"'
  mutated 'echo after'
}

@test "lines leaves out a heredoc's text, and goes on after it" {
  run "${MAREECH}" lines heredocs.sh --root "${BATS_TEST_DIRNAME}/fixtures/shapes"
  [ "${status}" -eq 0 ]
  [ "$(echo "${output}" | tr '\n' ' ')" = "3 4 9 12 15 18 19 20 21 22 23 " ]
}

@test "lines keeps the code after a << that opens no heredoc" {
  printf 'echo $((1 << n))\necho "<<EOF"\necho last\n' > "${PROJECT}/shift.sh"
  run "${MAREECH}" lines shift.sh --root "${PROJECT}"
  [ "$(echo "${output}" | tr '\n' ' ')" = "1 2 3 " ]
}

@test "the first and last lines of a multi-line string are never removed" {
  only_valid_mutants multiline_strings.sh
  mutated "echo \"it's whole\" 'and \"this\"'"
  mutated "echo plain"
}

@test "a > that compares strings in [[ ]] is not taken for a redirect" {
  only_valid_mutants string_compare.sh
  grep -q 'echo "$1" >> "$3"' "${REPORT}/survivors.md"
}

@test "a mutant that isn't valid bash is reported as invalid, not as caught, and the tests don't run on it" {
  printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<mutations version="1.0"><rules>' \
    '<literal text="echo &quot;may" id="broken"><mutation text="echo (&quot;may"/></literal>' \
    '<literal text="-ge 18" id="ge-gt"><mutation text="-gt 18"/></literal>' \
    '</rules></mutations>' > "${BATS_TEST_TMPDIR}/rules.xml"
  # The test notes which mutant each run sees, then runs the script.
  printf '%s\n' 'grep -qF "echo (" age.sh && echo invalid >> seen' 'grep -qF -- "-gt 18" age.sh && echo valid >> seen' \
    'bash runs_it.sh' > "${PROJECT}/noting.sh"
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --rules "${BATS_TEST_TMPDIR}/rules.xml" \
    --test "bash noting.sh" age.sh
  [ "${status}" -eq 0 ]
  [ "$(awk -F'\t' 'NR > 1 && $3 > 0 { print $2, $3, $4, $5 }' "${REPORT}/summary.tsv" | tr '\n' ' ')" = "6 1 0 0 10 1 0 1 " ]
  grep -qF 'Mutation:          echo ("may vote"' "${REPORT}/invalid.md"
  [ ! -s "${REPORT}/survivors.md" ]
  [ "$(cat "${PROJECT}/seen")" = valid ]
}

# matrix_row <test> <column>: <test>'s value in <column> (2 caught, 3 only caught by it) of tests.tsv.
matrix_row() { awk -F'\t' -v t="$1" -v c="$2" '$1 == t { print $c }' "${REPORT}/tests.tsv"; }

@test "--matrix runs every test against every mutant and writes matrix.tsv and tests.tsv" {
  # Issue: #3
  printf '[[ $(bash age.sh 30) == "may vote" ]]\n' > "${PROJECT}/adult.sh"
  run "${MAREECH}" run --matrix --root "${PROJECT}" --out "${REPORT}" \
    --test "bash runs_it.sh" --test "bash reads_it.sh" --test "bash adult.sh" age.sh
  [ "${status}" -eq 0 ]
  [ "$(sed -n 1p "${REPORT}/matrix.tsv")" = "$(printf 'file\tline\tmutant\ttest\tresult')" ]
  mutants=$(awk -F'\t' 'NR > 1 { m += $3 } END { print m + 0 }' "${REPORT}/summary.tsv")
  [ "$(awk 'NR > 1' "${REPORT}/matrix.tsv" | wc -l)" -eq $((3 * mutants)) ]
  grep -qF "$(printf 'age.sh\t6\t[[ $1 -gt 18 ]]\tbash runs_it.sh\tkilled')" "${REPORT}/matrix.tsv"
  grep -qF "$(printf 'age.sh\t6\t[[ $1 -gt 18 ]]\tbash reads_it.sh\tsurvived')" "${REPORT}/matrix.tsv"
  [ "$(matrix_row "bash runs_it.sh" 2)" -eq "${mutants}" ]
}

@test "in tests.tsv a test that catches nothing has 0 caught, and one whose catches are all shared has 0 only caught by it" {
  # Issue: #3
  printf '[[ $(bash age.sh 30) == "may vote" ]]\n' > "${PROJECT}/adult.sh"
  run "${MAREECH}" run --matrix --root "${PROJECT}" --out "${REPORT}" \
    --test "bash runs_it.sh" --test "bash reads_it.sh" --test "bash adult.sh" age.sh
  [ "${status}" -eq 0 ]
  [ "$(matrix_row "bash reads_it.sh" 2)" -eq 0 ]
  [ "$(matrix_row "bash reads_it.sh" 3)" -eq 0 ]
  [ "$(matrix_row "bash adult.sh" 2)" -gt 0 ]
  [ "$(matrix_row "bash adult.sh" 3)" -eq 0 ]
  [ "$(matrix_row "bash runs_it.sh" 3)" -gt 0 ]
}

@test "--matrix still counts a mutant no test catches as a survivor, and exits 1 with --fail-on-survivors" {
  # Issue: #3
  run "${MAREECH}" run --matrix --fail-on-survivors --root "${PROJECT}" --out "${REPORT}" --test "bash reads_it.sh" age.sh
  [ "${status}" -eq 1 ]
  [ -s "${REPORT}/survivors.md" ]
  ! grep -q killed "${REPORT}/matrix.tsv"
}

@test "without --matrix there is no matrix.tsv or tests.tsv, and several tests stop at the first that fails" {
  # Issue: #3
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --test "bash runs_it.sh" --test "bash reads_it.sh" age.sh
  [ "${status}" -eq 0 ]
  [ ! -e "${REPORT}/matrix.tsv" ]
  [ ! -e "${REPORT}/tests.tsv" ]
  [ ! -s "${REPORT}/survivors.md" ]
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --test "bash runs_it.sh" --test "false" age.sh
  [ "${status}" -eq 4 ]
}

@test "--matrix names the test that fails on the unchanged code" {
  # Issue: #3
  run "${MAREECH}" run --matrix --root "${PROJECT}" --out "${REPORT}" --test "bash runs_it.sh" --test "false" age.sh
  [ "${status}" -eq 4 ]
  [[ ${output} == *"--test 2 (false)"* ]]
}

@test "a line that gives no mutant runs no test, not even on the unchanged code" {
  # Issue: #7
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --test "echo run >> runs; bash runs_it.sh" age.sh:3
  [ "${status}" -eq 0 ]
  [ "$(sed -n 2p "${REPORT}/summary.tsv")" = "$(printf 'age.sh\t3\t0\t0\t0')" ]
  [ ! -e "${PROJECT}/runs" ]
}

@test "lines that fit in one batch run the tests on the unchanged code once for the batch" {
  # Issue: #7
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --test "echo run >> runs; bash runs_it.sh" age.sh
  [ "${status}" -eq 0 ]
  mutants=$(awk -F'\t' 'NR > 1 { m += $3 } END { print m + 0 }' "${REPORT}/summary.tsv")
  [ "$(awk -F'\t' 'NR > 1 && $3 > 0' "${REPORT}/summary.tsv" | wc -l)" -gt 1 ]
  # mareech's baseline, mutation_test's one run on the unchanged code, and one run per mutant.
  [ "$(wc -l < "${PROJECT}/runs")" -eq $((mutants + 2)) ]
  [ "$(find "${REPORT}/junit" -name '*.junit.xml' | wc -l)" -eq 1 ]
  [ "$(awk 'NR > 1' "${REPORT}/summary.tsv" | wc -l)" -eq 9 ]
}

@test "a batch the budget cuts short loses only that batch" {
  # Issue: #7
  command -v timeout >/dev/null || skip "needs coreutils timeout"
  # A mutant of line 12 hangs the tests; --batch-seconds 1 puts each line with mutants in its own batch.
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --budget 8 --batch-seconds 1 \
    --test 'grep -q "echo \"too young\"" age.sh || sleep 30; bash runs_it.sh' age.sh
  [ "${status}" -eq 0 ]
  grep -q "$(printf '^age.sh\t6\t2\t0')" "${REPORT}/summary.tsv"
  grep -q "$(printf '^age.sh\t10\t1\t0')" "${REPORT}/summary.tsv"
  ! grep -q "$(printf '^age.sh\t12\t')" "${REPORT}/summary.tsv"
  grep -qx "$(printf 'age.sh\t12')" "${REPORT}/left.tsv"
  cmp "${BATS_TEST_DIRNAME}/fixtures/age/age.sh" "${PROJECT}/age.sh"
}

@test "a mutant bash can't parse is reported on its own line when its batch has several lines" {
  # Issue: #7
  printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<mutations version="1.0"><rules>' \
    '<literal text="echo &quot;too" id="broken"><mutation text="echo (&quot;too"/></literal>' \
    '<literal text="-ge 18" id="ge-gt"><mutation text="-gt 18"/></literal>' \
    '</rules></mutations>' > "${BATS_TEST_TMPDIR}/rules.xml"
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --rules "${BATS_TEST_TMPDIR}/rules.xml" \
    --test "bash runs_it.sh" age.sh
  [ "${status}" -eq 0 ]
  [ "$(find "${REPORT}/junit" -name '*.junit.xml' | wc -l)" -eq 1 ]
  [ "$(awk -F'\t' 'NR > 1 && $3 > 0 { print $2, $5 }' "${REPORT}/summary.tsv" | tr '\n' ' ')" = "6 0 12 1 " ]
  grep -qx 'Line: 12' "${REPORT}/invalid.md"
  grep -qF 'Original line:     echo "too young"' "${REPORT}/invalid.md"
}

@test "times.tsv says how many seconds went on mutants and on the unchanged code" {
  # Issue: #7
  run "${MAREECH}" run --root "${PROJECT}" --out "${REPORT}" --test "sleep 1; bash runs_it.sh" age.sh
  [ "${status}" -eq 0 ]
  [ "$(cut -f1 "${REPORT}/times.tsv" | tr '\n' ' ')" = "on mutants unchanged cut " ]
  [ "$(awk -F'\t' '$1 == "mutants" { print $2 }' "${REPORT}/times.tsv")" -ge 4 ]
  [ "$(awk -F'\t' '$1 == "unchanged" { print $2 }' "${REPORT}/times.tsv")" -ge 2 ]
}
