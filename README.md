# maarich

Mutation testing for shell scripts: it checks whether your tests really test your code.

## The name

In the Ramayana, Maarich (मारीच, Mārīca) is the shape-shifter who takes the form of a golden deer to lure Rama away from Sita.
The deer looks real, but it's a trick.

maarich does the same to your code.
It makes many small fake versions of it, called mutants: a `==` turned into `!=`, an `&&` into `||`, a line removed.
Each mutant looks almost like the real code, but behaves differently.
A good test isn't fooled: it fails on the mutant.
A mutant that no test catches (a survivor) points to code that no test really checks.

## Why it exists

Shell scripts have no established mutation testing tool.
Tests written for them often check the script's text, not what it does: they grep a file for a line instead of running it.
Those tests pass on almost any mutant, so maarich shows them up.

maarich started inside [Neev](https://github.com/Novosapiens/neev), which runs mutants of its own bash code every night.
It now lives here as its own tool, so it can grow and be tried on more projects.

## Plans

- Run one mutant at a time against any test command, and report the results as JUnit (a standard test-results file).
- Take the mutation rules from an established source, such as universalmutator's rules, instead of home-made ones.
- Find tests that only read source text rather than run the code.
- Make mutants from the script's structure (its parse tree), not just text patterns.
- Try it on several real shell projects, not only Neev.

## Status

Early: nothing to install yet.
