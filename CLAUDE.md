# {{PROJECT_NAME}}

{{ONE_PARAGRAPH_SUMMARY: what this is, who it's for. Filled in by /neev:setup.}}

This project uses the Neev plugin: its workflow rules, the active issue and the doc paths load at the start of each session.

## Commands

```bash
{{INSTALL_COMMAND}}
{{TEST_COMMAND}}
{{LINT_COMMAND}}
{{RUN_COMMAND}}
```

## Where things live

- Goal, phases, scope: `docs/PLAN.md`
- How the system is built now (its architecture): `docs/ARCHITECTURE.md` (read when a task touches structure, how data moves or what the project depends on)
- Decisions: `docs/adr/`, one file per issue, `<issue>-<slug>.md` (`neev-adr new <issue> "<title>"`; each file is an ADR, a decision record, so read the one that covers a thing before changing it)
- Work: GitHub Issues + the Projects board (`gh-board overview`)
- Guides, sorted by Diátaxis type (Diátaxis is a way to sort docs into four types by what the reader needs), each opening with a sentence that names its type (`**Explanation:** …`): explanation in `docs/ARCHITECTURE.md`; how-to in `docs/DEVELOPING.md`, reference in `docs/REFERENCE.md` and tutorial in `README.md`'s Quick start, each made when its first text is written. The plan and ADRs are their own formats.

## Conventions

{{PROJECT_CONVENTIONS: code style, folder layout, naming. Keep short; link to docs for detail.}}
