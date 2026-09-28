# AGENTS.md

Guidance for agents working in this repo. `CLAUDE.md` is a symlink to this file.

Drawing Room (codename Atelier) designs room layouts that deterministic design rules check. The normative design is the spec at `~/code/agent-specs/2026-09-28-atelier-drawing-room-design.md`; field names, rule IDs, thresholds and weights come from there.

## Project structure

```
Package.swift             One SwiftPM package: AtelierCore, AtelierCLIKit, atelier
Sources/AtelierCore/      Foundation-only core: geometry, contracts, units, schema, rules, renderer
  Geometry/               Vec2, segments, convex shapes, oriented boxes, polygons, sectors, clearance field
  Units/                  `Length`: meters to feet and inches and back
  Contracts/              Room, Layout, DesignIntent, EditOperation, ProjectManifest; validation; JSON coding
  Schema/                 `JSONSchema`, its validator, and every contract's schema
  Rules/                  The design rules: engine, `RuleConstants`, `RuleContext`, access points; `Hard/`, `Soft/`
  Render/                 `PlanScene`, `PlanSceneBuilder`, `SVGPlanWriter`, `CGPlanRasterizer`, the themes
  Persistence/            `ProjectStore`: the `.atelier` project package
  Fixtures/               `FixtureCatalog`, which finds fixtures by name
Sources/AtelierCLIKit/    ArgumentParser commands; `AtelierCommand` is the root
Sources/atelier/          Three-line executable that runs `AtelierCommand`
Tests/AtelierCoreTests/   Swift Testing tests, mirroring Sources/AtelierCore
Tests/AtelierCLIKitTests/ Tests for the CLI commands
Fixtures/rooms/           Eight made-up rooms, `<name>.room.json`
Fixtures/layouts/         Made-up layouts, `<room>/<variant>.layout.json`: `good` ones and deliberately broken ones
Fixtures/expected/        Golden rule reports, `<room>/<variant>.report.json`, and golden plans, `<room>/<variant>.svg`
schemas/                  Generated JSON Schemas, one per top-level contract; never edit by hand
Spikes/                   Earlier throwaway experiments (Private Cloud Compute probe, model bake-off); do not edit
```

## Architecture summary

`AtelierCore` holds everything that measures: geometry, contracts, units, JSON Schema, the design rules, the plan renderer and project persistence. `AtelierCLIKit` wraps Core in ArgumentParser commands, and `atelier` runs them. Later milestones add `AtelierDesigner` (model-facing wire types and prompts), `AtelierDevModels`, `AtelierEvals` and `AtelierUSD` (spec section 4).

## Contracts

Spec section 5 defines them, and `Sources/AtelierCore/Contracts/` holds them: `Room` (`Wall`, `Opening`, `DoorSwing`, `FixedFeature`, `CaptureProvenance`), `Layout` (`PlacedItem`, `Zone`, `FocalPoint`, `StyleDirection`, `LayoutProvenance`), `DesignIntent` (`ZoneIntent`, `ItemIntent`, `Relationship`), `EditOperation` and `ProjectManifest`. Every contract is `Codable`, `Sendable` and `Equatable`. `Room`, `Layout`, `DesignIntent`, `ProjectManifest` and `HistoryEntry` (each line of `history.jsonl`) carry `schemaVersion` at the top level, and each has a schema in `schemas/`.

- Read and write contract JSON only through `ContractCoding.encoder` and `.decoder` (sorted keys, pretty-printed, ISO 8601 dates written in UTC with milliseconds and read with or without fractional seconds).
- Enums with associated values (`FocalPoint`, `Relationship`, `EditOperation`, `AlternativeScope`) encode as `{"type": "<case>", …fields}`.
- Run `Room.validated()` before using a room and `Layout.validated(in:)` before using a layout. Validation normalizes the outline (drops a repeated closing vertex and collinear vertices, turns it counterclockwise from above, rebuilds walls and moves openings to match) and reports every other problem as a `ValidationIssue` with a JSON Pointer path. Files store yaw in [0, 360) and validation reports anything else; normalize a model's yaw with `Angle.normalized(_:)` before building a contract. Geometry helpers such as `Opening.segment(in:)` return `nil` when the opening names an unknown wall.
- `schemas/` is generated from the `SchemaDescribed` conformances in `Sources/AtelierCore/Schema/ContractSchemas.swift`. After changing a contract, update its conformance and run `just schema`; `just check` fails on a stale schema.
- An `OrientedBox`'s `right` is local +x: the right side as seen by someone standing in front of the item looking at its front.

## Design rules

Spec section 6 defines them and `Sources/AtelierCore/Rules/` holds them, one rule per file under `Hard/` and `Soft/`.

- `RuleCatalog.standard.evaluate(room:layout:)` runs every rule in catalog order on a validated room and layout and returns a `RuleReport`: every `RuleFinding`, `isValid` (no hard failure), `softScore` and one `RuleSummary` per rule. The same input always encodes to the same bytes.
- Every threshold lives in `RuleConstants` with its imperial value and source; a value the spec leaves open says "interpretation". Never write a threshold into a rule or a prompt; read it from `RuleConstants`.
- Shared measuring helpers live in `RuleContext`, which is built once per evaluation: footprints, the clearance field (built lazily), entries, access points, sweeps to the nearest obstacle, and routes. Its doc comment states how an item is reached (a walkway to the use zone, then a narrower last step inside it) and how widths are measured.
- Soft rules score each finding with `SoftScore.score` (1 inside the ideal range, falling linearly to 0 at the edge of the acceptable range); a pass-or-fail soft rule scores 1 or 0. A rule with several findings scores `0.75 × worst + 0.25 × mean` (`RuleReport.ruleScore`). A rule's doc comment and `rationale` state any reading of the spec it had to choose, such as which seat is primary.
- Every rule returns at least one finding; `notApplicable` when there is nothing to check, and for every rule when the layout has no items.
- A finding's `message` shows lengths in feet and inches; its `measurements` are in meters or degrees.

## Plan renderer

Spec section 7 defines it and `Sources/AtelierCore/Render/` holds it.

- `PlanSceneBuilder.build(room:layout:report:options:)` does all the measuring and placing; the writers only draw. Scene units are 100 per meter by default, +x right and +z down the page with no flip.
- Every plan shows wall IDs with their lengths in feet and inches, openings as "DOOR door-1", features as "FIREPLACE fireplace-1", each item's ID and a front marker on its front edge, a scale bar in feet and meters, rulers in meters along the top and left of the room (a tick every 0.5 m, a number every 1 m, `PlanOptions.showCoordinateTicks`), a marker at the room origin (0, 0) when it is on the canvas, and a +x/+z axis marker. The rulers sit a fixed distance outside the room's bounding box, and with them the margin is at least 1.5 m. The legend goes between the scale bar and the axis marker when it fits, else in a row below them. With a report it adds violations in red (the items of failing hard findings and the overlays of every failing finding), the clearance zones and walkways chosen by `PlanOptions.showClearances` (`.failing`, the default, draws those of findings that did not pass; `.all`; `.none`), and a legend naming each kind of overlay drawn.
- A wall-mounted item is drawn above the walls as a bar along its wall, from the wall stroke's face into the room and at least 4 px deep, so the wall line never hides it; surface items (a lamp on a table) are drawn at their footprint.
- A ceiling light is drawn as the lighting-plan symbol, a circle with a cross through it, labeled beside it with a leader.
- Labels are placed clear of each other, walls, rulers, dimension lines and earlier leaders whenever a spot exists: the placer tries larger gaps, then smaller type (10, 9, 8). A label with no clean spot is still drawn at the best one found, and its subject is listed in `PlanScene.unplacedLabels`; `everyFixtureLabelIsPlacedCleanly` keeps that list empty for the fixtures. An item at least 0.5 m on its short side (other than a ceiling light) is labeled inside itself when the text fits clear of other items; otherwise its label sits beside it with a leader line, which may cross a dimension line but never runs along one within 0.15 m. Items are labeled before features.
- The SVG's `<style>` is scoped under the root class `atelier-plan`, so plans inlined in an HTML page style only themselves; `PlanOptions.theme` picks `.automatic` (light, dark under `prefers-color-scheme`), `.light` or `.dark`.
- Draw order, back to front: floor, clearances, rugs, floor items, fixed features, surface items, floor items' front markers, walls and openings, wall-mounted items, walkways, violations, dimensions, leaders, text.
- The PNG is what models see: always the light theme. `CGPlanRasterizer` is the only code in Core that imports more than Foundation (CoreGraphics, CoreText, ImageIO), behind `#if canImport`.
- After changing the renderer, look at the output: `just render-all` writes every fixture to `build/plans/`, and a PNG opens with the Read tool.

## Projects

`ProjectStore` reads and writes `<Name>.atelier/`: `project.json` (`ProjectManifest`), `room.json`, `designs/<variant>.json`, `history.jsonl` (one `HistoryEntry` per line) and `captures/`. Writes go through a flushed temporary file and a rename; history lines are single appending writes; manifest updates hold an `flock` on `<package>/.lock`. A file or history line with a newer `schemaVersion` is refused with an error that says so. A manifest may only name `designs/<stem>.json` files (stem `[a-z0-9-]`, at most 80 characters) that stay inside `designs/`. `room()` and `layout(variant:)` return validated contracts. `history.jsonl` and `.lock` are opened with `O_NOFOLLOW`; `designs/` and `captures/` must be real directories, and a variant file must resolve into the package's own `designs/`. `save` validates the layout before writing. An append that fails part way is truncated back; `readHistory()` skips (and reports) a final line without its newline. `create` finishes only a directory holding nothing but files the store writes, and of two concurrent creates exactly one succeeds. Sync services can still make conflict copies; nothing resolves them yet.

## Commands

| Command | Does |
|---|---|
| `just help` | List recipes. |
| `just lint` | `swift format lint --strict` over `Sources` and `Tests`. |
| `just format` | Format `Sources` and `Tests` in place. |
| `just test` | `swift test`. |
| `just check` | Everything that must pass before a commit: lint, tests, schema currency, fixtures. |
| `just schema` | Regenerate `schemas/` (`swift run atelier schema --output schemas`). |
| `just schema-check` | Fail if `schemas/` is stale (`swift run atelier schema --check schemas`). |
| `just fixtures` | Load, schema-check, validate and evaluate every fixture (`swift run atelier fixtures`). |
| `just render-all` | Draw every fixture room and layout to `build/plans/` as SVG and PNG. |
| `swift run atelier check <room> <layout>` | Print a layout's rule report; exit 0 valid, 1 invalid, 2 on a usage or load error. |
| `swift run atelier render <room> [<layout>] --output <file.svg\|file.png> [--report]` | Draw a plan. |
| `swift run atelier rules --markdown` | The rule table in `ARCHITECTURE.md`; a test fails when that table is stale. |
| `swift run atelier --help` | The CLI's command list. |

## Architecture rules

- `AtelierCore` imports Foundation only, plus CoreGraphics, CoreText and ImageIO inside `#if canImport(…)` for the PNG rasterizer. Never UIKit, AppKit, RealityKit, ARKit, USDKit or FoundationModels.
- One coordinate frame everywhere, with no conversions: right-handed, Y up, meters, floor at y = 0. In plan view +x points right and **+z points down the page**. `yawDegrees` is counterclockwise as seen from above, in [0, 360); an item's front is its local +z, so yaw 0 faces +z and yaw 90 faces +x. `Vec2(x: 0, z: 1).rotated(byDegrees: 90)` is `(1, 0)`.
- Because +z points down the page, "counterclockwise as seen from above" is a **negative** shoelace sum over (x, z), and `Vec2.cross` is negative for a counterclockwise turn.
- Models never measure. Every number a model sees is computed by Core, and every number a model returns is re-measured by Core.
- No private data in git. The repo may become public: fixtures are made up, and real scans, camera frames, eval runs and ratings live under `ATELIER_DATA_DIR` (default `~/Library/Application Support/Atelier`).
- Meters and degrees in every contract and computation. Feet and inches only in text shown to a person.
- Dependencies: `swift-argument-parser` only. Ask before adding anything else.

## Code quality

- Swift 6 language mode with strict concurrency; every public type is `Sendable`.
- `swift format` with the checked-in `.swift-format` (120 columns, 4-space indent). Never disable a lint rule silently; raise noisy rules with the owner.
- American English in identifiers, comments, docs, fixtures and commit messages.
- Long-form flags in every shell command written into a file.

## Testing

- Swift Testing (`import Testing`, `@Test`, `#expect`), not XCTest.
- `swift test --filter <name>` while iterating; `just check` before every commit.
- Fixture rooms under `Fixtures/rooms/` and layouts under `Fixtures/layouts/` are made up and hand-authored, with coordinates to a few decimals and furniture sizes inside `FurnitureKind.typicalSize`. A broken variant breaks one thing on purpose; its `rationale` says what.
- `goldenReportsMatch` compares every fixture layout's report with `Fixtures/expected/`. A golden holds the header, one line per rule summary and one line per finding that did not pass, without overlays (`goldenText` in the test support); `atelier check --json` prints a full report. `goldenReportsAreSmall` keeps the golden reports (`*.report.json`) under 300 KB. After an intended change to a rule or a fixture, rewrite the goldens with `ATELIER_UPDATE_GOLDENS=1 swift test --filter goldenReportsMatch` and review the diff before committing. `goldenSVGsMatch` does the same for the plans of every `good` layout and three broken ones: `ATELIER_UPDATE_GOLDENS=1 swift test --filter goldenSVGsMatch`, then look at the changed plans before committing. `FixtureCatalog` finds `Fixtures/` through `ATELIER_FIXTURES_DIR` or by walking up from the current directory.

## Commits

- Conventional commits (`feat|fix|docs|style|refactor|test|chore|ci`, optional scope). A `commit-msg` hook prepends the gitmoji; never place one by hand.
- Hooks may not run in agent environments, so check the message format yourself.
- Never run `cz bump` locally, and never create or edit `CHANGELOG.md` by hand.

## Decisions log

1. **Reference repo audit (2026-09-27).** `utsapoddar/ai-interior-designer` (MIT): its 40 tests pass with every model call stubbed. Ported as ideas: intent/placement split with validate → repair, a typed repair log, slot-constrained substitution when an item is dropped, pairings as relationships. Not ported: its prompts (they invite made-up products and URLs), URL verification, image generation, the rectangle-only geometry, a scoring function that rewards filling the floor.
2. **Provider-agnostic model layer (2026-09-28).** Everything goes through `LanguageModelSession`. Claude comes from `ClaudeForFoundationModels`; development and evals on the Mac use CLI-backed models billed to subscriptions.
3. **Bake-off (2026-09-28).** Ten trials each of numeric placement, plan image reading, rule critique and edit parsing. Opus 5.5, Sonnet 5, Fable 5.1 and GPT-6 Astra: all correct except one shared `swap`/`alternative` confusion. Private Cloud Compute: 10/10 on image reading and edit parsing, 1/10 on placement and critique, inventing measurements. Consequence: models never measure; Private Cloud Compute is a candidate for parsing only.
4. **Coordinate frame (2026-09-28).** One frame shared with RealityKit, +z down the page, yaw counterclockwise from above, front is local +z.
5. **Wire types are separate from contracts (2026-09-28).** Keeps `AtelierCore` free of FoundationModels and lets prompts change without touching file formats.
6. **No private data in git (2026-09-28).** The repo may become public. Real scans, frames, eval runs and ratings live under `ATELIER_DATA_DIR`.
7. **Evals before the solver (2026-09-28).** The direct path is measured first so the solver has a baseline to beat.
