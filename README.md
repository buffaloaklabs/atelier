# Drawing Room

Drawing Room (codename Atelier) is a personal tool for designing room layouts that are checked by deterministic design rules.

This repo holds the Swift package: `AtelierCore`, a Foundation-only library for plan geometry, room contracts, the design rules, the plan renderer and project files; `AtelierDesigner`, which asks a language model for a layout under the design playbook and an optional design profile, and has a critic model choose among layouts; `AtelierDevModels`, which runs the `claude`, `codex` and `agy` CLIs as models billed to their subscriptions; `AtelierEvals`, the eval harness; and the `atelier` command-line tool built on them.

## Installation

Requires Xcode 27 (Swift 6.4) on macOS 27.

```bash
git clone <repo-url> atelier
cd atelier
swift build
```

## Quick start

```bash
swift run atelier --help
swift run atelier schema --output schemas   # write the contracts' JSON Schemas
swift run atelier check living-rect good     # evaluate the design rules on a fixture layout
swift run atelier render living-rect chair-in-door-swing --report --output plan.svg   # draw the plan
swift run atelier fixtures                   # load, validate and evaluate every fixture
swift run atelier rules                      # list the design rules
swift run atelier profiles fit living-rect good --profiles all   # how far a layout sits from each design profile
swift run atelier playbook check             # load and lint the design playbook
swift run atelier capture --help            # extract rooms from captures and compare them with ground truth
swift run atelier models list                # the models the design and eval commands can name
just eval run --models codex:gpt-6-astra,pcc --cases 'living-rect--*'   # run eval cases through the signed CLI
```

## Commands

| Command | Does |
|---|---|
| `atelier check <room> <layout> [--json] [--verbose] [--profile <id>] [--no-ignores]` | Evaluates every design rule and prints the report: `VALID` or `INVALID` with the soft score, hard failures first, then soft rules by score lost, with measurements in feet and inches and in meters. Exits 0 when valid, 1 when a hard rule fails, 2 on a usage or load error. `--json` prints the `RuleReport`. `--profile` evaluates under a design profile, which defers a few soft findings to the profile's targets and prints them with the score without deferrals; without it, a layout made under a profile is checked under that profile. |
| `atelier profiles list` / `profiles fit <room> <layout> [--profile <id>]… [--profiles all] [--json]` | Lists the design profiles with their targets and warnings, or prints a layout's tendency readings and how far it sits from each profile's targets. Exits 2 on an unknown profile or a load error. |
| `atelier playbook check` / `playbook select <room-type> [--profile <id>] [--budget <tokens>]` | Loads the design playbook with the owner's override and prints every warning and lint finding (exits 0 when clean, 1 on a finding, 2 when it cannot load), or prints the playbook selection a prompt would carry for a room type and profile, with its estimated tokens. |
| `atelier render <room> [<layout>] --output <file.svg\|file.png> [--report] [--no-ignores] [--all-clearances] [--no-dimensions] [--no-ticks] [--scale <n>] [--look <classic\|blueprint>] [--theme <light\|dark>]` | Draws the top-down plan. `--report` adds violations in red, the clearance zones and walkways of findings that did not pass (every one with `--all-clearances`), and a legend; with `--no-ignores`, as if no finding were ignored. PNG is drawn at `--scale` (default 2) times 100 pixels per meter. |
| `atelier fixtures [--root <dir>] [--evals <dir>]` | Loads every fixture room and layout, checks it against its JSON Schema, validates it and evaluates it, one line each, then checks that every eval case loads and its reference layout passes it. Exits 1 if anything fails to load or validate, or if the directory is missing or empty. |
| `atelier solve <room> --intent <file\|fixture> [--keep <layout.json>] [--seed <n>] [--count <n>] [--workers <n>] [--budget <n>] [--output <dir>] [--plans] [--profile <id>]… [--profiles all]` | Places a design intent's items by search and prints each layout returned with its soft score, preferences met, dropped items and repair, then the evaluations and the time. `--profile` solves once within each design profile named, and `--profiles all` within every loaded profile and then none, writing each profile's layouts to its own directory. Run it from a release build. Exits 0 when a layout is returned, 1 when none is, 2 on a usage or load error. |
| `atelier repair <room> <layout> [--output <file>] [--plan <file.svg>] [--no-snap]` | Clears a layout's hard failures by the nearest moves and squares items turned a few degrees off the room's directions, printing what moved, each soft finding it lowered and the soft score before and after, or why it rejects the layout. Exits 0 when the result is valid, 1 when repair rejects it, 2 on a usage or load error. |
| `atelier export usdz <room> [<layout>] --output <file.usdz> [--ceiling] [--wall-opacity <0–1>] [--pieces <dir>] [--images <dir>]` | Writes the room and layout as USDZ for Quick Look at true scale, in meters, Y up, in the room's own frame. Exits 2 on a usage or load error. |
| `atelier bench <room> <layout> [--runs <n>] [--warm-up <n>] [--mode <full\|hard-only\|first-hard-failure\|scores>] [--prepared] [--drag <item-id> [--scene [--look <classic\|blueprint>]]]` | Times rule evaluation and prints the mean, minimum and maximum milliseconds of one evaluation. Run it from a release build. Exits 2 on a usage or load error. |
| `atelier models list` / `models probe <name>` | Lists model names with their billing, or makes one tiny counted call and prints the answer, latency and tokens. |
| `atelier design <room> --brief <file\|text> --model <name> [--path <direct\|intent>] [--budget <n>] [--profile <id>]… [--profiles all] [--playbook <on\|off>] [--output <layout.json\|dir>] [--plan <file.svg\|dir>] [--no-image] [--appearance [--images <dir>]] [--finishes] [--coverings] [--cap <n>]` | Asks one model for one layout, or one per design profile, and prints its rule report. The prompt carries the design playbook unless `--playbook off`. |
| `atelier critique <room> --brief <file\|text> --model <name> [--profile-of <layout.json>=<id>]… [--rounds <n>] [--output <layout.json>] [--no-image] [--critic-adds] [--appearance [--images <dir>]] [--cap <n>] <layout.json>…` | Has a critic model review candidate layouts, revise them through the validator (moves, turns and removals, and with `--critic-adds` added items) for up to three rounds, and choose one, printing each round and the comparison table. Every call is counted in the ledger. Exits 0 with a choice, 1 without one, 2 on a usage or load error, 3 when the budget is spent, 130 when interrupted. |
| `atelier edit <room> <layout> --request <text> [--model <name>] [--fallback-model <name>]… [--no-fallback] [--selected <item-id>] [--pieces <dir>] [--choose <n>] [--output <layout.json>] [--cap <n>]` | Reads one request in words, such as "swap this for something narrower", with a model, and prints the edits it read and Core's proposals: each one's operations, score before and after and the findings it changes, or a question or a refusal. `--output` writes the proposal `--choose` names (the first by default). Each call is counted in the ledger. The default model, `pcc`, runs only through the signed CLI, `just edit`. Exits 0 with a proposal, 1 without one, 2 on a usage or load error, 3 when the budget is spent, 130 when interrupted. |
| `atelier eval run --models <a,b> [--cases <glob,glob>] [--name <name>] [--cap <n>] [--no-image] [--path <direct\|intent>] [--playbook <on\|off>] [--profile <id>]… [--profiles all] [--resume <run-dir>] [--allow-prompt-change] [--appearance] [--finishes] [--coverings]` | Runs eval cases against models into a run directory under `ATELIER_DATA_DIR/evals/`, recording the prompt it used, and writes an HTML report. `--path intent` has each model state a design intent that the solver places; run it from a release build, `just eval-release run …`. Exits 0 when complete, 3 when stopped at the budget, 4 when some calls failed, 5 when a model's usage limit stopped its part of the run, 130 when interrupted. `--resume` refuses a changed prompt unless `--allow-prompt-change` is given. Every prompt carries the design playbook unless `--playbook off`; `--profile <id>` (repeatable) and `--profiles all` run each case once per design profile, scored under it. |
| `atelier eval repair <run-dir> [--name <name>]` | Makes a new run from a run's recorded layouts with no model call: each rescored by this build and repaired by the repairer, side by side. |
| `atelier eval critique <run-dir> --model <name> [--cases <glob,glob>] [--rounds <n>] [--name <name>] [--no-image] [--critic-adds] [--cap <n>]` | Has a critic model review each case's layouts made under the different design profiles, revise them through the validator and choose one, into a new run. Every call is counted in the ledger. Exits as `eval run` does, and 2 on a usage or load error. |
| `atelier eval edits --model <name> [--cases <file>] [--cap <n>]` | Asks one model to read the made-up edit requests in `Evals/edit-requests/cases.json`, one counted call each and no fallback, and prints which it read as expected. Exits 0 when every request has a result, 2 on a usage or load error, 3 when the budget stops it, 4 when a call failed, 5 at the model's usage limit, 130 when interrupted. |
| `atelier eval looks --model <name> [--cases <file>] [--cap <n>]` | Asks one model which made-up products suit each of the 20 made-up requests in `Evals/look-requests/cases.json`, one counted call each, and prints which it chose as expected. Exits as `eval edits` does; a model that cannot see photos is a usage error. |
| `atelier eval judge <run-dir> --model <name> [--seed <n>] [--cases <glob,glob>] [--profiles <a,b,none>]… [--profiles-file <file>] [--no-image] [--resume] [--cap <n>]` | Asks a blind judge model which design profile each of a profile run's layouts was made under, one call per case, with the layouts renamed and in a seeded order. Writes `<run-dir>/steering/judge-<model>-<seed>.json`, and with `--resume` keeps its judged cases and asks only the rest. Every call is counted in the ledger. Exits as `eval run` does, and 2 on a usage or load error. |
| `atelier eval steering <run-dir> [--noise <run-dir>] [--judge <file>]… [--output <file.md>]` | Measures whether a profile run's profiles steer its layouts, with no model call: each profile's fit to itself against the no-profile layouts, how far the layouts differ against the noise between two no-profile runs, and each judge result against the exact chance level, as Markdown tables. |
| `atelier eval solve [--cases <glob,glob>] [--seed <n>] [--name <name>] [--profile <id>]… [--profiles all]` | Solves each eval case's hand-written intent into a new run (model `none`, path `solver-hand-intent`), with no model call: the control for the intent path. A profile flag makes one run per profile. Run it from a release build, `just eval-release solve …`. |
| `atelier eval resolve <run-dir> [--name <name>] [--seed <n>]` | Converts and solves an intent run's recorded answers again with this build into a new run (path `intent-resolved`), with no model call: the intent path measured again after a change to the conversion or the solver. Run it from a release build. |
| `atelier eval report\|compare\|summary\|import-ratings\|ledger\|record-manual` | Rewrites a run's report, compares two runs, writes a Markdown summary, imports ratings, prints the call ledger, or counts a call made by hand. |
| `atelier taste import-eval-ratings <run-dir>` / `taste agreement [--house <dir>] [--json]` / `taste proposals [--json]` | Reads the log of the layouts you rated, kept and deleted under `ATELIER_DATA_DIR/taste/`: adds an eval run's ratings to it, prints how far the soft score agrees with your stars, or prints the targets it proposes for your personal profile. No model call. |
| `atelier rules [--markdown] [--json]` | Lists the design rules in catalog order. |
| `atelier schema --output <dir>` / `--check <dir>` | Writes the contracts' JSON Schemas, or checks that a directory holds the current ones. |

`atelier capture`, `catalog`, `listing`, `pieces`, `plugins`, `suggestions` and `export coverings` are described by `atelier <command> --help`.

A room or layout argument is a fixture name (`living-rect`, `good`) or a path to a JSON file.

## Fixtures

Made-up rooms under `Fixtures/rooms/` and layouts under `Fixtures/layouts/<room>/`. A `good` layout passes every hard rule. The `style-*` layouts are the solver's, one per profile named and one with none, and pass every hard rule too. `bench-at-foot`, `dresser-in-walk-in`, `legroom-36-cm`, `legroom-38-cm` and `tv-over-fireplace` show an arrangement the rules accept. Every other layout breaks one thing on purpose and says what in its `rationale`.

| Room | What it is | Layouts |
|---|---|---|
| `bedroom-bay` | Bedroom with a bay window | `armchair-blocks-bay-window`, `dresser-before-closet`, `good` |
| `bedroom-closet-shelves` | Bedroom with shelves and cabinets built into its two closets | `dresser-on-shelves`, `good` |
| `bedroom-closets` | Bedroom with two closets | `dresser-in-walk-in`, `good` |
| `bedroom-rect` | Bedroom, rectangular | `bed-25-cm-from-wall`, `bed-against-side-wall`, `bench-at-foot`, `bench-off-the-foot`, `good`, `nightstand-adrift`, `style-classical-symmetry`, `style-eclectic-bohemian`, `style-japandi`, `style-mid-century-modern`, `style-none` |
| `dining-cabinets` | Dining room with a cabinet run and an island | `good` |
| `dining-french` | Dining room with French doors | `good` |
| `dining-rect` | Dining room, rectangular | `good`, `table-too-close-to-wall` |
| `living-dining-open` | Open living and dining | `good`, `sideboard-on-column`, `style-classical-symmetry`, `style-eclectic-bohemian`, `style-japandi`, `style-mid-century-modern`, `style-none` |
| `living-l-shaped` | Living room, L-shaped | `armchair-in-notch`, `good`, `ottoman-at-fireplace`, `style-classical-symmetry`, `style-eclectic-bohemian`, `style-japandi`, `style-mid-century-modern`, `style-none`, `tv-over-fireplace` |
| `living-narrow` | Living room, narrow | `good`, `route-through-seating`, `rug-wall-to-wall`, `walkway-50-cm` |
| `living-rect` | Living room, rectangular | `armchair-across-the-room`, `armchair-against-coffee-table`, `armchair-askew`, `armchair-back-to-door`, `bookshelf-blocks-window`, `ceiling-light-off-center`, `chair-in-door-swing`, `coffee-table-30-inches`, `coffee-table-too-small`, `everything-on-one-side`, `good`, `legroom-30-cm`, `legroom-36-cm`, `legroom-38-cm`, `no-focal-point`, `no-lamps`, `pendant-too-low`, `plant-ahead-of-door`, `plant-beside-door`, `plant-in-door-approach`, `reading-chair-facing-wall`, `rug-too-small`, `side-table-facing-wall`, `sofa-back-to-door`, `sofa-floating-awkward-gap`, `sofa-off-center`, `sofa-through-wall`, `style-classical-symmetry`, `style-eclectic-bohemian`, `style-japandi`, `style-mid-century-modern`, `style-none`, `table-overlaps-sofa`, `tv-too-small-for-distance`, `walkway-20-inches` |
| `office-small` | Home office, small | `chair-boxed-in`, `desk-chair-turned-away`, `desk-facing-window`, `good` |

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `ATELIER_FIXTURES_DIR` | `Fixtures/`, found by walking up from the current directory | Where the fixture rooms and layouts live. |
| `ATELIER_DATA_DIR` | `~/Library/Application Support/Atelier` | Where real scans, eval runs and ratings live. Nothing under it goes into git. |
| `ATELIER_EVAL_CALL_CAP` | 100 | The most subscription-billed model calls the ledger allows. |
| `ATELIER_PLAYBOOK_DIR` | `Playbook/`, found by walking up from the current directory | Where the shipped design playbook and profiles live. The owner's override is `ATELIER_DATA_DIR/playbook/` and the personal profile `ATELIER_DATA_DIR/profile.md`, with the learned targets the owner accepted in `ATELIER_DATA_DIR/taste/learned.json`. `just eval` and `just eval-release` set it to the repo's `Playbook/`. |
| `ATELIER_EVALS_DIR` | `Evals/` beside the fixtures | Where the eval cases and their reference layouts live. |
| `ATELIER_CLAUDE_PATH`, `ATELIER_CODEX_PATH`, `ATELIER_AGY_PATH` | `~/.local/bin/claude`, `codex` and `agy` on the login shell's PATH | The CLIs the subscription-billed models run. |

Private Cloud Compute (`pcc`) needs the entitlement only a signed app carries: `just signed-cli` builds one and `just eval …` runs `atelier eval …` through it. Eval summaries worth keeping go in `docs/evals/`.

## License

Drawing Room is free software: you can redistribute it and modify it under the terms of the GNU Affero General Public License, version 3, as published by the Free Software Foundation. The full text is in `LICENSE`. The AGPL applies to network use too: anyone who offers a modified Drawing Room to others over a network must offer those users its source.

Drawing Room is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU Affero General Public License for more details.

Copyright (C) 2026 Buffaloak LLC.

The packages Drawing Room builds on keep their own licenses, listed in `THIRD_PARTY_LICENSES.md`. Contributions are accepted under the Contributor License Agreement in `CLA.md`; `CONTRIBUTING.md` says how to sign it.
