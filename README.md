# Drawing Room

Drawing Room (codename Atelier) is a personal tool for designing room layouts that are checked by deterministic design rules.

This repo holds the Swift package: `AtelierCore`, a Foundation-only library for plan geometry, room contracts, the design rules, the plan renderer and project files, and the `atelier` command-line tool built on it.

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
```

## Commands

| Command | Does |
|---|---|
| `atelier check <room> <layout> [--json] [--verbose]` | Evaluates every design rule and prints the report: `VALID` or `INVALID` with the soft score, hard failures first, then soft rules by score lost, with measurements in feet and inches and in meters. Exits 0 when valid, 1 when a hard rule fails, 2 on a usage or load error. `--json` prints the `RuleReport`. |
| `atelier render <room> [<layout>] --output <file.svg\|file.png> [--report] [--all-clearances] [--no-dimensions] [--no-ticks] [--scale <n>]` | Draws the top-down plan. `--report` adds violations in red, the clearance zones and walkways of findings that did not pass (every one with `--all-clearances`), and a legend. PNG is drawn at `--scale` (default 2) times 100 pixels per meter. |
| `atelier fixtures [--root <dir>]` | Loads every fixture room and layout, checks it against its JSON Schema, validates it and evaluates it, one line each. Exits 1 if anything fails to load or validate, or if the directory is missing or empty. |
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
| `living-narrow` | Living room, narrow | `good`, `rug-wall-to-wall`, `walkway-50-cm` |
| `living-rect` | Living room, rectangular | `armchair-askew`, `armchair-crowding-sofa`, `bookshelf-blocks-window`, `chair-in-door-swing`, `coffee-table-30-inches`, `coffee-table-too-small`, `everything-on-one-side`, `good`, `legroom-30-cm`, `legroom-36-cm`, `legroom-38-cm`, `no-focal-point`, `no-lamps`, `plant-in-door-approach`, `rug-too-small`, `sofa-floating-awkward-gap`, `sofa-off-center`, `sofa-through-wall`, `table-overlaps-sofa`, `tv-too-small-for-distance`, `walkway-20-inches` |
| `office-small` | Home office, small | `chair-boxed-in`, `desk-facing-window`, `good` |

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `ATELIER_FIXTURES_DIR` | `Fixtures/`, found by walking up from the current directory | Where the fixture rooms and layouts live. |
| `ATELIER_DATA_DIR` | `~/Library/Application Support/Atelier` | Where real scans, eval runs and ratings live. Nothing under it goes into git. |

## License

The owner has not chosen a license yet.
