# Drawing Room

Drawing Room (codename Atelier) is a personal tool for designing room layouts that are checked by deterministic design rules.

This repo holds the Swift package: `AtelierCore`, a Foundation-only library for plan geometry, room contracts, the design rules, the plan renderer and project files; `AtelierDesigner`, which asks a language model for a layout; `AtelierDevModels`, which runs the `claude` and `codex` CLIs as models billed to their subscriptions; `AtelierEvals`, the eval harness; and the `atelier` command-line tool built on them.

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
swift run atelier capture --help            # extract rooms from captures and compare them with ground truth
swift run atelier models list                # the models the design and eval commands can name
just eval run --models codex:gpt-6-astra,pcc --cases 'living-rect--*'   # run eval cases through the signed CLI
```

## Commands

| Command | Does |
|---|---|
| `atelier check <room> <layout> [--json] [--verbose]` | Evaluates every design rule and prints the report: `VALID` or `INVALID` with the soft score, hard failures first, then soft rules by score lost, with measurements in feet and inches and in meters. Exits 0 when valid, 1 when a hard rule fails, 2 on a usage or load error. `--json` prints the `RuleReport`. |
| `atelier render <room> [<layout>] --output <file.svg\|file.png> [--report] [--all-clearances] [--no-dimensions] [--no-ticks] [--scale <n>]` | Draws the top-down plan. `--report` adds violations in red, the clearance zones and walkways of findings that did not pass (every one with `--all-clearances`), and a legend. PNG is drawn at `--scale` (default 2) times 100 pixels per meter. |
| `atelier fixtures [--root <dir>] [--evals <dir>]` | Loads every fixture room and layout, checks it against its JSON Schema, validates it and evaluates it, one line each, then checks that every eval case loads and its reference layout passes it. Exits 1 if anything fails to load or validate, or if the directory is missing or empty. |
| `atelier solve <room> --intent <file\|fixture> [--keep <layout.json>] [--seed <n>] [--count <n>] [--workers <n>] [--budget <n>] [--output <dir>] [--plans]` | Places a design intent's items by search and prints each layout returned with its soft score, preferences met, dropped items and repair, then the evaluations and the time. Run it from a release build. Exits 0 when a layout is returned, 1 when none is, 2 on a usage or load error. |
| `atelier repair <room> <layout> [--output <file>] [--plan <file.svg>] [--no-snap]` | Clears a layout's hard failures by the nearest moves and squares items turned a few degrees off the room's directions, printing what moved, each soft finding it lowered and the soft score before and after, or why it rejects the layout. Exits 0 when the result is valid, 1 when repair rejects it, 2 on a usage or load error. |
| `atelier export usdz <room> [<layout>] --output <file.usdz> [--ceiling] [--wall-opacity <0–1>]` | Writes the room and layout as USDZ for Quick Look at true scale, in meters, Y up, in the room's own frame. Exits 2 on a usage or load error. |
| `atelier bench <room> <layout> [--runs <n>] [--warm-up <n>] [--mode <full\|hard-only\|first-hard-failure\|scores>] [--prepared]` | Times rule evaluation and prints the mean, minimum and maximum milliseconds of one evaluation. Run it from a release build. Exits 2 on a usage or load error. |
| `atelier models list` / `models probe <name>` | Lists model names with their billing, or makes one tiny counted call and prints the answer, latency and tokens. |
| `atelier design <room> --brief <file\|text> --model <name> [--output <layout.json>] [--plan <file.svg>] [--no-image]` | Asks one model for one layout and prints its rule report. |
| `atelier eval run --models <a,b> [--cases <glob,glob>] [--name <name>] [--cap <n>] [--no-image] [--path <direct\|intent>] [--resume <run-dir>] [--allow-prompt-change]` | Runs eval cases against models into a run directory under `ATELIER_DATA_DIR/evals/`, recording the prompt it used, and writes an HTML report. `--path intent` has each model state a design intent that the solver places; run it from a release build, `just eval-release run …`. Exits 0 when complete, 3 when stopped at the budget, 4 when some calls failed, 5 when a model's usage limit stopped its part of the run, 130 when interrupted. `--resume` refuses a changed prompt unless `--allow-prompt-change` is given. |
| `atelier eval repair <run-dir> [--name <name>]` | Makes a new run from a run's recorded layouts with no model call: each rescored by this build and repaired by the repairer, side by side. |
| `atelier eval solve [--cases <glob,glob>] [--seed <n>] [--name <name>]` | Solves each eval case's hand-written intent into a new run (model `none`, path `solver-hand-intent`), with no model call: the control for the intent path. Run it from a release build, `just eval-release solve …`. |
| `atelier eval resolve <run-dir> [--name <name>] [--seed <n>]` | Converts and solves an intent run's recorded answers again with this build into a new run (path `intent-resolved`), with no model call: the intent path measured again after a change to the conversion or the solver. Run it from a release build. |
| `atelier eval report\|compare\|summary\|import-ratings\|ledger\|record-manual` | Rewrites a run's report, compares two runs, writes a Markdown summary, imports ratings, prints the call ledger, or counts a call made by hand. |
| `atelier rules [--markdown]` | Lists the design rules in catalog order. |
| `atelier schema --output <dir>` / `--check <dir>` | Writes the contracts' JSON Schemas, or checks that a directory holds the current ones. |

A room or layout argument is a fixture name (`living-rect`, `good`) or a path to a JSON file.

## Fixtures

Made-up rooms under `Fixtures/rooms/` and layouts under `Fixtures/layouts/<room>/`. A `good` layout passes every hard rule; every other layout breaks one thing on purpose and says what in its `rationale`.

| Room | What it is | Layouts |
|---|---|---|
| `bedroom-bay` | Bedroom with a bay window | `armchair-blocks-bay-window`, `dresser-before-closet`, `good` |
| `bedroom-rect` | Bedroom, rectangular | `bed-25-cm-from-wall`, `bed-against-side-wall`, `good`, `nightstand-adrift` |
| `dining-rect` | Dining room, rectangular | `good`, `table-too-close-to-wall` |
| `living-dining-open` | Open living and dining | `good`, `sideboard-on-column` |
| `living-l-shaped` | Living room, L-shaped | `armchair-in-notch`, `good`, `ottoman-at-fireplace`, `tv-over-fireplace` |
| `living-narrow` | Living room, narrow | `good`, `route-through-seating`, `rug-wall-to-wall`, `walkway-50-cm` |
| `living-rect` | Living room, rectangular | `armchair-across-the-room`, `armchair-askew`, `bookshelf-blocks-window`, `chair-in-door-swing`, `coffee-table-30-inches`, `coffee-table-too-small`, `everything-on-one-side`, `good`, `legroom-30-cm`, `legroom-36-cm`, `legroom-38-cm`, `no-focal-point`, `no-lamps`, `plant-beside-door`, `plant-in-door-approach`, `rug-too-small`, `side-table-facing-wall`, `sofa-floating-awkward-gap`, `sofa-off-center`, `sofa-through-wall`, `table-overlaps-sofa`, `tv-too-small-for-distance`, `walkway-20-inches` |
| `office-small` | Home office, small | `chair-boxed-in`, `desk-chair-turned-away`, `desk-facing-window`, `good` |

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `ATELIER_FIXTURES_DIR` | `Fixtures/`, found by walking up from the current directory | Where the fixture rooms and layouts live. |
| `ATELIER_DATA_DIR` | `~/Library/Application Support/Atelier` | Where real scans, eval runs and ratings live. Nothing under it goes into git. |
| `ATELIER_EVAL_CALL_CAP` | 100 | The most subscription-billed model calls the ledger allows. |
| `ATELIER_EVALS_DIR` | `Evals/` beside the fixtures | Where the eval cases and their reference layouts live. |
| `ATELIER_CLAUDE_PATH`, `ATELIER_CODEX_PATH` | `~/.local/bin/claude`, `codex` on the login shell's PATH | The CLIs the subscription-billed models run. |

Private Cloud Compute (`pcc`) needs the entitlement only a signed app carries: `just signed-cli` builds one and `just eval …` runs `atelier eval …` through it. Eval summaries worth keeping go in `docs/evals/`.

## License

The owner has not chosen a license yet.
