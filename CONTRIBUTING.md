# Contributing

## Development setup

Requires Xcode 27 (Swift 6.4), [`just`](https://github.com/casey/just) and [`pre-commit`](https://pre-commit.com/).

```bash
git clone <repo-url> atelier
cd atelier
swift build
pre-commit install --hook-type commit-msg --hook-type pre-commit
```

## Contributor License Agreement

Contributions are accepted only from people who have signed the Contributor License Agreement in `CLA.md`. It is based on the Apache Software Foundation's Individual Contributor License Agreement. You keep the copyright in your work, and you grant the project's copyright holder a license to it that includes distributing it under other licenses, closed-source builds among them. It also carries a patent license and your statement that the work is yours to contribute.

Signing goes through [CLA Assistant](https://github.com/cla-assistant/cla-assistant): when you open your first pull request, it comments with a link to the agreement and records your signature with your GitHub account. A pull request cannot be merged until its author has signed.

## Privacy checks

The repo is meant to be public, so two `pre-commit` hooks keep private details out of it. They run `$HOME/.local/bin/private-terms-check`, a script from the owner's dotfiles: `private-terms` refuses a commit whose staged added lines contain a term from a private term list, and `private-terms-msg` does the same for the commit message. The list stays outside every repo, one term per line, matched case-insensitively; `PRIVATE_TERMS_FILE` names it, and the default is `$HOME/.config/private-terms/terms.txt`. Without the script the hooks skip, and without a list the script passes with a warning. `HomeFolderPathTests`, run by `just check`, fails when a tracked file names someone's home folder.

## Commit conventions

Conventional commits with gitmoji: write `feat(core): add …` and the `commit-msg` hook prepends the emoji. The types are `feat`, `fix`, `docs`, `style`, `refactor`, `test`, `chore` and `ci`, with an optional scope. Do not type the emoji yourself.

## Running checks

```bash
just lint     # swift format lint --strict
just format   # swift format in place
just test     # swift test
just quick-check <filter>  # before each commit: lint, the schema check and the tests matching the filter
just check    # at the end of each phase of a plan and before a branch is merged
```

Before each commit, run `just lint`, `just schema-check` and the tests for the area touched (`swift test --filter`); run the full `just check` at the end of each phase of a plan and before a branch is merged (decision 470).

Rule reports for the fixture layouts are checked against goldens in `Fixtures/expected/`. When a change to a rule or a fixture is intended, rewrite them and review the diff:

```bash
ATELIER_UPDATE_GOLDENS=1 swift test --filter goldenReportsMatch
```

Plans of every `good` layout and three broken ones are checked against golden SVGs the same way. After an intended renderer change, rewrite them, render the fixtures (`just render-all`) and look at the result before committing:

```bash
ATELIER_UPDATE_GOLDENS=1 swift test --filter goldenSVGsMatch
```

## Pull request process

1. Branch from `main`.
2. Make changes with conventional commits.
3. Run `just check`.
4. Open a pull request against `main`.

## Releases

Never run `cz bump` locally and never edit `CHANGELOG.md` by hand.
