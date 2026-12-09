# Contributing

## Development setup

Requires Xcode 27 (Swift 6.4), [`just`](https://github.com/casey/just) and [`pre-commit`](https://pre-commit.com/).

```bash
git clone <repo-url> atelier
cd atelier
swift build
pre-commit install --hook-type commit-msg --hook-type pre-commit
```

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
