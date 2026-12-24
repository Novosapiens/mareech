# mareech

Mutation testing for shell scripts: it checks whether your tests really test your code.

## The name

In the Ramayana, Mareech (मारीच, Mārīca) is the shape-shifter who takes the form of a golden deer to lure Rama away from Sita.
The deer looks real, but it's a trick.

mareech does the same to your code.
It makes many small fake versions of it, called mutants: a `==` turned into `!=`, an `&&` into `||`, a line removed.
Each mutant looks almost like the real code, but behaves differently.
A good test isn't fooled: it fails on the mutant.
A mutant that no test catches (a survivor) points to code that no test really checks.

## Why it exists

Shell scripts have no established mutation testing tool.
Tests written for them often check the script's text, not what it does: they grep a file for a line instead of running it.
Those tests pass on almost any mutant, so mareech shows them up.

mareech started inside Neev, a Novosapiens project that runs mutants of its own bash code every night.
It now lives here as its own tool, so it can grow and be tried on more projects.

## Try it

You need bash, `curl`, and on macOS `shasum` (it ships with macOS).
The examples run their tests with [bats](https://github.com/bats-core/bats-core), but `--test` takes any command.

```bash
git clone https://github.com/Novosapiens/mareech.git && cd mareech
bin/mareech install                       # the pinned mutation_test, checked by its sha256
bin/mareech run --test "bats tests/" lib/deploy.sh
bin/mareech changed main | bin/mareech run --test "bats tests/" -    # only the lines changed since main
```

`run` first counts each line's mutants without running any test: a line with none is done.
Then it runs your tests once on the unchanged code, and mutates the lines in batches: in each, it makes each mutant, runs your tests, and puts the file back.
A batch holds as many lines as fit in what is left of `--budget` (and in `--batch-seconds`, if given), so the tests run on the unchanged code once a batch, not once a line; a batch the budget cuts short is lost whole, and its lines go to `left.tsv`.
The report goes to `mareech-report/`:

- `summary.tsv`: for each line, how many mutants were made, how many survived, and how many were invalid.
- `survivors.md`: each survivor, with its line before and after the change.
- `invalid.md`: each mutant of a bash file that bash can't parse, with its line before and after.
  mareech doesn't run the tests on these: one that fails says nothing about them, so it isn't counted as caught.
- `times.tsv`: how many seconds the tests ran on mutants, on the unchanged code, and in batches the budget cut short.
- `left.tsv`: the lines the budget left untested.
- `junit/`: the full results as JUnit (a standard test-results file), one file per batch.

### Which tests catch which mutants

By default a mutant's run stops at the first test that catches it, so the report says only whether it was caught.
Give each test its own `--test` and add `--matrix` to run every test against every mutant:

```bash
bin/mareech run --matrix --test "bats tests/a.bats" --test "bats tests/b.bats" lib/deploy.sh
```

This adds two files to the report:

- `matrix.tsv`: one row per mutant and test: the file, the line, the mutant (the changed line), the test, and `killed` or `survived`.
- `tests.tsv`: for each test, how many mutants it caught (`caught`), and how many no other test caught (`only_caught_by_it`).
  A test with 0 caught catches no bug; one with 0 only caught by it catches only bugs other tests catch too.

Each test first runs once on its own on the unchanged code, and its run on each mutant may take 3 times as long (at least 10 seconds).
The full matrix costs a run of every test for every mutant, so it is slower than the default.

### Which tests read the code's text

Some tests check how a script is written, not what it does: they grep it for a line, or compare it with a stored copy.
They pass until someone formats the code, and then they fail while the code still works.
Such a test is called a change-detector test.
`rewrite` finds them: it rewrites your shell files in ways that keep what they do, and runs your tests on each rewrite.
A test that passes on the code as it is and fails on a rewrite is reading the code's text.
It is `run` the other way round: on a mutant a good test fails, on a rewrite a good test passes.

```bash
bin/mareech rewrite --test "bats tests/" lib/            # every rewrite, on the shell files under lib/
bin/mareech rewrite --test "bats tests/a.bats" --test "bats tests/b.bats" --rewrite shfmt lib/deploy.sh
```

You need [shfmt](https://github.com/mvdan/sh), which also lists the shell files, and for its rewrite [ShellCheck](https://www.shellcheck.net/).
`mareech install` installs neither: pin the versions you want.

- **The files:** the files or folders given, or `-` for one a line on stdin (`mareech changed` rows work too).
  In a folder, the shell files that `shfmt -f` lists and git tracks.
  Tests, fixtures and vendored code are never rewritten.
- **The rewrites:** `shfmt` and `shellcheck`, or the ones `--rewrite` names.
  - `shfmt`: `shfmt -s -w` on each file.
  - `shellcheck`: each file's `shellcheck -f diff`, applied with `git apply`.
    ShellCheck reads your project's own `.shellcheckrc`, which it finds from each file, so the fixes are the ones your options turn on.
    mareech adds only `--extended-analysis=false` (on ShellCheck 0.10 and later): that analysis can take gigabytes on a script that loads many others, and its findings have no fix to apply.
  - A rewrite whose tool isn't installed is a note, and the others still run.
    A rewrite that changes no file runs no test.
- **The runs:** each `--test` runs once on the code as it is, then once on each rewrite, and every file is put back after (uncommitted changes too).
  Each `--test` is judged on its own.
  With `--junit <glob>`, mareech reads the JUnit files the command leaves and judges each test case, so one command can hold many tests.
  bats writes them with `--report-formatter junit`, and Bazel writes `test.xml`; the files the glob matches are removed before each run.
  A test (or test case) that already fails on the code as it is is left out.

The report goes to `mareech-report/rewrite/`:

- `findings.tsv`: each test that fails on a rewrite: the test, the rewrite, its command and version, where it failed and the failing assertion (with `--junit`; else the last line it printed).
- `runs.tsv`: each run (on the code as it is, then each rewrite), with its exit status and seconds.
- `patches/<rewrite>.patch`: what each rewrite changed, to see a finding by hand.
- `logs/`: each run's output, and with `--junit`, `junit/`: the JUnit files read, by run.

Its exit codes: 0, no test fails on a rewrite; 1, one does; 2, a wrong call; 3, nothing was tested (no rewrite changed a file, or no tool could run, as without shfmt); 4, the tests already fail on the code as it is.

Run `bin/mareech help` for every option.

### Platforms

`install` downloads a pinned `mutation_test` for Linux on x86-64 and for macOS.
On an Apple silicon Mac it takes the x86-64 build, which Rosetta runs.
mutation_test publishes no other builds, so on any other machine, build it yourself and point `MAREECH_MUTATION_TEST` at it.

### Pin a release

Each release has one tarball, `mareech-<version>.tar.gz`, holding `bin/`, `lib/`, `rules/`, `mutation-test.pins`, `README.md` and `LICENSE`, and nothing else is needed to run it.
Its sha256 is in the release notes and in `mareech-<version>.tar.gz.sha256`, so another project can pin one version and check it:

```bash
v=0.4.0
curl -fsSLO "https://github.com/Novosapiens/mareech/releases/download/v${v}/mareech-${v}.tar.gz"
echo "<sha256 from the release>  mareech-${v}.tar.gz" | sha256sum -c -
tar -xzf "mareech-${v}.tar.gz" && "mareech-${v}/bin/mareech" install
```

### How a release is made

A push to `main` makes a release by itself: Neev's project CI runs RuQhsat (semantic-release) with mareech's `.releaserc.json`.
The version comes from the Conventional Commits titles since the last tag: `fix:` makes a patch, `feat:` a minor, a `!` (as in `feat!:`) a major, and other types (`docs:`, `chore:`, `test:` …) no release.
So PR titles and commit titles follow Conventional Commits; merge commits are skipped and the commits inside them count.

The release:

1. `scripts/release.sh <version>` builds `dist/mareech-<version>.tar.gz` and its `.sha256` from `HEAD` with the new version written, and tries the tarball in an empty folder. Its sha256 goes in the release notes. If the trial fails, there is no tag and no release.
2. `scripts/set-version.sh <version> lib/common.sh README.md` writes `MAREECH_VERSION` and this README's version lines, and the release commits them as `chore(release): <version> [skip ci]`.
3. It tags that commit `v<version>` and uploads both files to the GitHub release.

Nobody raises `MAREECH_VERSION` by hand.
`scripts/release.sh` alone builds and tries the tarball of `HEAD` as it is (`--no-try` skips the trial), and prints its sha256.
Before a merge, run `scripts/check.sh` and `scripts/check.sh --linux`.

### Exit codes

`run`'s:

- 0: done.
- 1: a mutant survived, with `--fail-on-survivors`.
- 2: a wrong call.
- 3: there were lines to mutate, but none was, so nothing was tested (for example, the time budget ran out first).
  A run that tests nothing never passes.
- 4: the tests already fail on the unchanged code.
- 5: no mutation_test.

## How it works

mareech runs [domohuhn/mutation-test](https://github.com/domohuhn/mutation-test) (`mutation_test`, BSD-3-Clause), which changes the code with text rules.
mareech adds what it lacks for shell code: rules for bash, picking the code lines to change, a time budget, and a report of survivors.

The rules in `rules/` come from published tools, and each rule names its source:

- bash: the operators of [bashrs](https://paiml.github.io/bashrs/) `mutate` and of [nickromney/platform#209](https://github.com/nickromney/platform/pull/209).
- Python: [mutmut](https://github.com/boxed/mutmut) 3.8.0.
- Ruby: [mutant](https://github.com/mbj/mutant) v0.17.1.

C-style languages (JavaScript, TypeScript, Go, Java, C and others) use mutation_test's built-in rules.

## Who uses it

Neev runs mutants of its own bash code each night through mareech, and files an issue for each file whose mutants survive.
Its check for tests that fail on a formatter's rewrite came here as `mareech rewrite`.
Neev keeps its own scheduling, test picking and issue filing; mareech is the part any project can use.

## Plans

- Make mutants from the script's structure (its parse tree), not just text patterns.
- Compare the rules with universalmutator's.
- Try it on several real shell projects, not only Neev.

## Status

0.4.0: early.
Its tests pass on macOS and Linux.
Releases are made by RuQhsat on Neev's project CI from each push to `main` (see How a release is made).

## License

[MIT](LICENSE), © 2026 Novosapiens.
mutation_test, which mareech downloads and runs, has its own BSD-3-Clause license.
