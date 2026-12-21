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

Run `bin/mareech help` for every option.

### Platforms

`install` downloads a pinned `mutation_test` for Linux on x86-64 and for macOS.
On an Apple silicon Mac it takes the x86-64 build, which Rosetta runs.
mutation_test publishes no other builds, so on any other machine, build it yourself and point `MAREECH_MUTATION_TEST` at it.

### Pin a release

Each release has one tarball, `mareech-<version>.tar.gz`, holding `bin/`, `lib/`, `rules/`, `mutation-test.pins`, `README.md` and `LICENSE`, and nothing else is needed to run it.
Its sha256 is in the release notes and in `mareech-<version>.tar.gz.sha256`, so another project can pin one version and check it:

```bash
v=0.3.0
curl -fsSLO "https://github.com/Novosapiens/mareech/releases/download/v${v}/mareech-${v}.tar.gz"
echo "<sha256 from the release>  mareech-${v}.tar.gz" | sha256sum -c -
tar -xzf "mareech-${v}.tar.gz" && "mareech-${v}/bin/mareech" install
```

`scripts/release.sh --publish` makes the release from an up-to-date `main`: it runs the checks here and on Linux (in Docker), tries the tarball in an empty folder, then pushes the tag and publishes.
The version is `MAREECH_VERSION` in `lib/common.sh`.
Before a merge, run `scripts/check.sh` and `scripts/check.sh --linux`.

### Exit codes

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
Neev keeps its own scheduling, test picking and issue filing; mareech is the part any project can use.

## Plans

- Find tests that only read source text rather than run the code, and name them.
- Make mutants from the script's structure (its parse tree), not just text patterns.
- Compare the rules with universalmutator's.
- Try it on several real shell projects, not only Neev.

## Status

0.3.0: early.
Its tests pass on macOS and Linux.

## License

[MIT](LICENSE), © 2026 Novosapiens.
mutation_test, which mareech downloads and runs, has its own BSD-3-Clause license.
