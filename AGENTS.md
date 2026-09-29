# AGENTS.md

Guidance for agents working in this repo. `CLAUDE.md` is a symlink to this file.

Drawing Room (codename Atelier) designs room layouts that deterministic design rules check. `ARCHITECTURE.md` is normative for what is built: the coordinate frame, the contracts and their files, floor occupancy, the rules and how they reach items, measure widths and score, and the plan renderer's conventions. Field names, rule IDs, thresholds and weights come from there and from `RuleConstants`. The owner also keeps a longer design document, a working document outside the repo; when it and the code disagree, raise it with the owner, and record every decision in the log below.

## Project structure

```
Package.swift             One SwiftPM package: AtelierCore, AtelierDesigner, AtelierDesignerTestSupport, AtelierDevModels,
                          AtelierEvals, AtelierCLIKit, atelier
Sources/AtelierCore/      Foundation-only core: geometry, contracts, units, schema, rules, renderer
  Geometry/               Vec2, segments, convex shapes, oriented boxes, polygons, sectors, clearance field
  Units/                  `Length`: meters to feet and inches and back
  Contracts/              Room, Layout, DesignIntent, EditOperation, ProjectManifest; validation; JSON coding
  Capture/                Vision Pro and RoomPlan capture mirrors, their extractors, synthetic captures, ground truth
  Schema/                 `JSONSchema`, its validator, and every contract's schema
  Rules/                  The design rules: engine, `RuleConstants`, `RuleContext`, access points; `Hard/`, `Soft/`
  Render/                 `PlanScene`, `PlanSceneBuilder`, `SVGPlanWriter`, `CGPlanRasterizer`, the themes
  Persistence/            `ProjectStore`: the `.atelier` project package
  Fixtures/               `FixtureCatalog`, which finds fixtures by name
Sources/AtelierDesigner/  Model-facing `@Generable` wire types, their validating conversion, prompt conventions
Sources/AtelierDesignerTestSupport/  `ScriptedLanguageModel`, the model every unit test uses instead of a real one
Sources/AtelierDevModels/ macOS only: `claude` and `codex` CLIs as language models, and `ModelRegistry` (name to model)
Sources/AtelierEvals/     Eval cases, the runner, the budget ledger, metrics, run storage and the HTML report
Sources/AtelierCLIKit/    ArgumentParser commands; `AtelierCommand` is the root
Sources/atelier/          Three-line executable that runs `AtelierCommand`
Tests/AtelierCoreTests/   Swift Testing tests, mirroring Sources/AtelierCore
Tests/AtelierCLIKitTests/ Tests for the CLI commands
Evals/cases/              Sixteen eval cases, `<room>--<slug>.case.json`: a fixture room, a brief, a minimum soft score,
                          the soft rules that must judge a layout, and any focal point the brief requires
Evals/reference/          A hand-authored layout per eval case that passes it, `<case>.layout.json`; `EvalReferenceTests` checks all 16
Fixtures/rooms/           Eight made-up rooms, `<name>.room.json`
Fixtures/layouts/         Made-up layouts, `<room>/<variant>.layout.json`: `good` ones and deliberately broken ones
Fixtures/expected/        Golden rule reports, `<room>/<variant>.report.json`, and golden plans, `<room>/<variant>.svg`
Fixtures/ground-truth/    Made-up tape-measure ground truth, `<name>.truth.json`
schemas/                  Generated JSON Schemas, one per top-level contract; never edit by hand
Tools/AtelierSignedCLI/    XcodeGen spec for the CLI as a signed macOS app, which Private Cloud Compute needs
Spikes/                   Earlier throwaway experiments (Private Cloud Compute probe, model bake-off); do not edit
Spikes/M1Capture/         M1 capture apps (XcodeGen): VisionCapture (visionOS) and PhoneCapture (iOS) export raw captures
docs/m1-capture-runbook.md  The owner's steps for the M1 capture spike: tape, both captures, extract, compare
```

## Architecture summary

`AtelierCore` holds everything that measures: geometry, contracts, units, JSON Schema, the design rules, the plan renderer and project persistence. `AtelierDesigner` builds prompts and turns a model's answer into a layout, `AtelierDevModels` runs the `claude` and `codex` CLIs as models, and `AtelierEvals` runs eval cases against models, counts calls and stores runs; `ARCHITECTURE.md` ("Models and evals") describes them, including the failure kinds, the ledger and a run's directory. `AtelierCLIKit` wraps them in ArgumentParser commands, and `atelier` runs them. A later milestone adds `AtelierUSD`.

## Contracts

`ARCHITECTURE.md` ("Contracts and files", "Floor occupancy") describes them, and `Sources/AtelierCore/Contracts/` holds them: `Room` (`Wall`, `Opening`, `DoorSwing`, `FixedFeature`, `CaptureProvenance`), `Layout` (`PlacedItem`, `Zone`, `FocalPoint`, `StyleDirection`, `LayoutProvenance`), `DesignIntent` (`ZoneIntent`, `ItemIntent`, `Relationship`), `EditOperation`, `ProjectManifest` and `HistoryEntry`. Every contract is `Codable`, `Sendable` and `Equatable`. `Room`, `Layout`, `DesignIntent`, `ProjectManifest` and `HistoryEntry` (each line of `history.jsonl`) carry `schemaVersion` at the top level, and each has a schema in `schemas/`.

- Read and write contract JSON only through `ContractCoding.encoder` and `.decoder` (sorted keys, pretty-printed, ISO 8601 dates written in UTC with milliseconds and read with or without fractional seconds).
- Enums with associated values (`FocalPoint`, `Relationship`, `EditOperation`, `AlternativeScope`) encode as `{"type": "<case>", …fields}`.
- Run `Room.validated()` before using a room and `Layout.validated(in:)` before using a layout. Validation normalizes the outline (drops a repeated closing vertex and collinear vertices, turns it counterclockwise from above, rebuilds walls and moves openings to match) and reports every other problem as a `ValidationIssue` with a JSON Pointer path, including an outline vertex more than 1000 m from the origin, a `mainEntryID` that names no door or passage, and a zone whose focal point is one of its own seats. Files store yaw in [0, 360) and validation reports anything else; normalize a model's yaw with `Angle.normalized(_:)` before building a contract. Geometry helpers such as `Opening.segment(in:)` return `nil` when the opening names an unknown wall.
- `schemas/` is generated from the `SchemaDescribed` conformances in `Sources/AtelierCore/Schema/ContractSchemas.swift`. After changing a contract, update its conformance and run `just schema`; `just check` fails on a stale schema.
- Captures are read only through the Codable mirrors in `Capture/` (`VisionCaptureBundle`, `RoomPlanCapture`); both extractors end in the same assembly, so nothing downstream depends on the source. Every wall an extractor closes, squares or infers, every opening it snaps and every plane it discards goes into the `ExtractionLog`.
- An `OrientedBox`'s `right` is local +x: the right side as seen by someone standing in front of the item looking at its front.

## Design rules

`ARCHITECTURE.md` ("Design rules") describes them, including access points, reaching an item, measuring widths and scoring, and `Sources/AtelierCore/Rules/` holds them, one rule per file under `Hard/` and `Soft/`.

- `RuleCatalog.standard.evaluate(room:layout:)` runs every rule in catalog order on a validated room and layout and returns a `RuleReport`: every `RuleFinding`, `isValid` (no hard failure), `softScore` and one `RuleSummary` per rule. The same input always encodes to the same bytes.
- Every threshold lives in `RuleConstants` with its imperial value and source; a value chosen where the design left it open says "interpretation". Never write a threshold into a rule or a prompt; read it from `RuleConstants`.
- Shared measuring helpers live in `RuleContext`, which is built once per evaluation: footprints, the clearance field (built lazily), entries, access points, sweeps to the nearest obstacle, and routes. Its doc comment states how an item is reached (a walkway to the use zone, then a narrower last step inside it) and how widths are measured.
- Soft rules score each finding with `SoftScore.score` (1 inside the ideal range, falling linearly to 0 at the edge of the acceptable range); a pass-or-fail soft rule scores 1 or 0. A rule with several findings scores `0.75 × worst + 0.25 × mean` (`RuleReport.ruleScore`). A rule's doc comment and `rationale` state any reading it had to choose, such as which seat is primary.
- Every rule returns at least one finding; `notApplicable` when there is nothing to check, and for every rule when the layout has no items.
- A finding's `message` shows lengths in feet and inches; its `measurements` are in meters or degrees.

## Plan renderer

`ARCHITECTURE.md` ("Plan renderer") describes it and `Sources/AtelierCore/Render/` holds it.

- `PlanSceneBuilder.build(room:layout:report:options:)` does all the measuring and placing; the writers only draw. Scene units are 100 per meter by default, +x right and +z down the page with no flip.
- Every plan shows wall IDs with their lengths in feet and inches, openings as "DOOR door-1", features as "FIREPLACE fireplace-1", each item's ID and a front marker on its front edge, a scale bar in feet and meters, rulers in meters along the top and left of the room (a tick every 0.5 m, a number every 1 m, `PlanOptions.showCoordinateTicks`), a marker at the room origin (0, 0) when it is on the canvas, and a +x/+z axis marker. The rulers sit a fixed distance outside the room's bounding box, and with them the margin is at least 1.5 m and wide enough for the left ruler's widest number. The legend goes between the scale bar and the axis marker when it fits, else in a row below them. With a report it adds hard failures in solid red with a heavier stroke (the items of failing hard findings and their overlays), each tagged with the rule's ID and its measured value in feet and inches, followed by what the value measures when it is not a width or a clear depth ("overlap", "outside", "off the wall", "over <opening>", from `SceneBuilder.valueNoun(of:)`); soft failures in amber, dashed and untagged (`softViolation`); a failing walkway's width at its narrowest point; the clearance zones and walkways chosen by `PlanOptions.showClearances` (`.failing`, the default, draws those of findings that did not pass; `.all`; `.none`); and a legend naming each kind drawn, with hard and soft failures apart. A new style class needs an entry in both themes of `PlanTheme`.
- A wall-mounted item is drawn above the walls as a bar along its wall, from the wall stroke's face into the room and at least 4 px deep, so the wall line never hides it; surface items (a lamp on a table) are drawn at their footprint.
- A ceiling light is drawn as the lighting-plan symbol, a circle with a cross through it, labeled beside it with a leader.
- Labels are placed clear of each other, walls, rulers, dimension lines and earlier leaders whenever a spot exists: the placer tries larger gaps, then smaller type (10, 9, 8). A label with no clean spot is still drawn at the best one found, and its subject is listed in `PlanScene.unplacedLabels`; `everyFixtureLabelIsPlacedCleanly` keeps that list empty for the fixtures. An item at least 0.5 m on its short side (other than a ceiling light) is labeled inside itself when the text fits clear of other items; otherwise its label sits beside it with a leader line, which may cross a dimension line but never runs along one within 0.15 m. Items are labeled before features.
- The SVG's `<style>` is scoped under the root class `atelier-plan`, so plans inlined in an HTML page style only themselves; `PlanOptions.theme` picks `.automatic` (light, dark under `prefers-color-scheme`), `.light` or `.dark`.
- Draw order, back to front: floor, clearances, rugs, floor items, fixed features, surface items, floor items' front markers, walls and openings, wall-mounted items, walkways, soft failures, hard failures, dimensions, annotations (scale bar, axis marker, rulers, legend swatches), leaders, text. Tags and width labels are placed after every item and feature label.
- The PNG is what models see: always the light theme. `CGPlanRasterizer` is the only code in Core that imports more than Foundation (CoreGraphics, CoreText, ImageIO), behind `#if canImport`.
- After changing the renderer, look at the output: `just render-all` writes every fixture to `build/plans/`, and a PNG opens with the Read tool.

## Projects

`ProjectStore` reads and writes `<Name>.atelier/`: `project.json` (`ProjectManifest`), `room.json`, `designs/<variant>.json`, `history.jsonl` (one `HistoryEntry` per line) and `captures/`. Writes go through a flushed temporary file and a rename; history lines are single appending writes; manifest updates hold an `flock` on `<package>/.lock`. A file or history line with a newer `schemaVersion` is refused with an error that says so. A manifest may only name `designs/<stem>.json` files (stem `[a-z0-9-]`, at most 80 characters) that stay inside `designs/`. `room()` and `layout(variant:)` return validated contracts. `history.jsonl` and `.lock` are opened with `O_NOFOLLOW`; `designs/` and `captures/` must be real directories, and a variant file must resolve into the package's own `designs/`. `save` validates the layout before writing. An append that fails part way, or whose flush to disk fails, is truncated back, and when that truncate fails after a failed flush `append` throws `appendUnconfirmed`, which says the entry may be recorded, so a caller reads the history before retrying; an append that cannot read where the last complete line ends writes nothing and throws; `history.jsonl` must be a regular file; `readHistory()` skips (and reports) a final line without its newline. The history's `write`, `pread`, `fsync` and the `ftruncate` after a failed flush go through the internal `POSIXCalls` seam, so tests can make them fail. `create` finishes only a directory holding nothing but files the store writes, and of two concurrent creates exactly one succeeds. Sync services can still make conflict copies; nothing resolves them yet.

## Commands

| Command | Does |
|---|---|
| `just help` | List recipes. |
| `just lint` | `swift format lint --strict` over `Sources`, `Tests` and the capture apps' sources. |
| `just format` | Format the same sources in place. |
| `just test` | `swift test`. |
| `just check` | Everything that must pass before a commit: lint, tests, schema currency, fixtures. |
| `just schema` | Regenerate `schemas/` (`swift run atelier schema --output schemas`). |
| `just schema-check` | Fail if `schemas/` is stale (`swift run atelier schema --check schemas`). |
| `just fixtures` | Load, schema-check, validate and evaluate every fixture, and check that every eval case loads and its reference layout passes it (`swift run atelier fixtures`). |
| `just render-all` | Draw every fixture room and layout to `build/plans/` as SVG and PNG. |
| `swift run atelier check <room> <layout>` | Print a layout's rule report; exit 0 valid, 1 invalid, 2 on a usage or load error. |
| `swift run atelier render <room> [<layout>] --output <file.svg\|file.png> [--report]` | Draw a plan. |
| `swift run atelier rules --markdown` | The rule table in `ARCHITECTURE.md`; a test fails when that table is stale. |
| `swift run atelier --help` | The CLI's command list. |
| `swift run atelier models list` | Model names with their billing and concurrency. `atelier models probe <name>` makes one tiny counted call and prints the answer, latency and tokens, or the error in full with its kind. |
| `swift run atelier design <room> --brief <file\|text> --model <name> [--output <layout.json>] [--plan <file.svg>] [--no-image]` | One layout from one model, scored and printed; the call is counted in the ledger. |
| `swift run atelier eval run --models <a,b> [--cases <glob,glob>] [--name <name>] [--cap <n>] [--no-image] [--resume <run-dir>] [--allow-prompt-change]` | Run eval cases into a new run directory under `ATELIER_DATA_DIR/evals/`; exit 0 completed, 3 stopped at budget, 4 completed with errors, 5 stopped by a model's usage limit, 130 interrupted. Ctrl-C terminates the CLIs of the calls in flight (counted, no outcome) and ends the run; a second Ctrl-C quits at once. `--resume` refuses a prompt that differs from the run's unless `--allow-prompt-change`. |
| `swift run atelier eval report\|compare\|import-ratings\|summary …` | Rewrite a run's `report.html`, compare two runs, import ratings, write a run's Markdown summary. |
| `just signed-cli` | Generate and build `Tools/AtelierSignedCLI`, the CLI as a signed app carrying the Private Cloud Compute entitlement (team `2T9N6267MP`, `-allowProvisioningUpdates`), and print its executable's path. |
| `just eval <args>` | `atelier eval <args>` through the signed CLI, so `pcc` can be one of the models. |
| `swift run atelier eval ledger [--verbose]` / `eval record-manual --model <name> --note <text>` | Print the budget ledger (`ATELIER_DATA_DIR/evals/ledger.json`); count a call made by hand. |
| `swift run atelier capture --help` | Extract rooms from Vision Pro or RoomPlan captures, convert a tape-measure worksheet, compare, synthesize. |
| `just capture-apps` | Generate `Spikes/M1Capture/M1Capture.xcodeproj` and build both capture apps for a generic visionOS and iOS device (output in `Spikes/M1Capture/build`). |
| `just install-capture <vision\|phone>` | Build one capture app with the current time in seconds since 1970 (`date +%s`) as its build number, then install (not launch) it on the owner's device, which upgrades it in place and keeps its captures, and check the device lists that build. The device identifier, the UDID from the Identifier column of `xcrun devicectl list devices`, comes from `ATELIER_VISION_DEVICE` / `ATELIER_PHONE_DEVICE` or the gitignored `.atelier-devices`; never commit one. The device must be unlocked at the end. |

## Architecture rules

- `AtelierCore` imports Foundation only, plus CoreGraphics, CoreText and ImageIO inside `#if canImport(…)` for the PNG rasterizer. Never UIKit, AppKit, RealityKit, ARKit, USDKit or FoundationModels.
- One coordinate frame everywhere, with no conversions: right-handed, Y up, meters, floor at y = 0. In plan view +x points right and **+z points down the page**. `yawDegrees` is counterclockwise as seen from above, in [0, 360); an item's front is its local +z, so yaw 0 faces +z and yaw 90 faces +x. `Vec2(x: 0, z: 1).rotated(byDegrees: 90)` is `(1, 0)`.
- Because +z points down the page, "counterclockwise as seen from above" is a **negative** shoelace sum over (x, z), and `Vec2.cross` is negative for a counterclockwise turn.
- Models never measure. Every number a model sees is computed by Core, and every number a model returns is re-measured by Core.
- No private data in git. The repo may become public: fixtures are made up, and real scans, camera frames, eval runs and ratings live under `ATELIER_DATA_DIR` (default `~/Library/Application Support/Atelier`).
- Meters and degrees in every contract and computation. Feet and inches only in text shown to a person.
- Dependencies: `swift-argument-parser` and `ClaudeForFoundationModels` (pinned exactly). Ask before adding anything else.
- Unit tests never call a real model: they use `ScriptedLanguageModel`, inject a `SubprocessRunning`, or point `ATELIER_CLAUDE_PATH` or `ATELIER_CODEX_PATH` at a stand-in CLI, a shell script the test writes. The CLI-backed models honor `ATELIER_CLAUDE_PATH` and `ATELIER_CODEX_PATH`, and never read a CLI's stored credentials.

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
8. **Milestone worktree (2026-09-28).** M0 was built in a worktree the controlling agent created before the first task, so it could own the progress ledger; the plan's step that creates the worktree was skipped.
9. **Agent scratch stays out of git (2026-09-28).** `.gitignore` lists `.superpowers/`, where agents keep plans and review notes, because the repo may become public.
10. **Local merges (2026-09-28).** Merging a milestone into local `main` after its final review is pre-authorized by the owner; nothing is ever pushed without asking. A wrong merge is undone with `git reset` on local `main`.
11. **Grid fixes before the rules (2026-09-28).** Chunk A's minor findings on the occupancy grid (seeding, endpoints, accuracy, schema edges, date precision) were fixed first in chunk B, because the rule engine builds on them. The grid was later replaced by the clearance field (entry 15).
12. **Dates to the millisecond (2026-09-28).** Dates encode as ISO 8601 in UTC with milliseconds and decode with or without fractions, so round trips are lossless.
13. **`ValidationError` keeps its name (2026-09-28).** It clashes with ArgumentParser's; CLIKit writes `AtelierCore.ValidationError`. Renaming would ripple through every consumer for little gain.
14. **Reviews overlap implementation (2026-09-28).** From chunk B on, the next chunk's implementer started as soon as the previous chunk reported done, with that chunk's review in parallel; fixes landed as follow-up commits.
15. **Widths from a clearance field (2026-09-28).** Widths come from exact distances on a 5 cm grid and a bottleneck search, accurate to ±2.5 cm, because the rasterize-and-erode grid failed true 0.70 m gaps at a 0.61 m requirement. A hard rule can pass a gap up to 2.5 cm under its threshold.
16. **Reaching an item has two stages (2026-09-28).** A 0.61 m walkway to within 0.305 m of the item's use zone, then a last step of at least 0.35 m inside it, because the design's own ideal coffee-table gap made a 0.61 m path to a sofa impossible; the sidle width rose from 0.30 to 0.35 m to match the coffee table's acceptable minimum. A bed for two with one long side against a wall is invalid (flagged for the owner).
17. **A soft rule scores 0.75 × worst + 0.25 × mean (2026-09-28).** A plain mean hid a single bad offender and made "a broken variant scores at most 0.3" impossible. It changes how the solver and critics rank layouts (flagged for the owner).
18. **Golden reports hold summaries and non-passing findings (2026-09-28).** Full goldens turned a threshold tweak into a 67,000-line diff nobody could review; goldens no longer pin passing measurements. `atelier check --json` prints a full report.
19. **Interpretations stand (2026-09-28).** The acceptable bounds the implementer chose where the design gave only an ideal, the room-size rug reading of the rug border, `deskGlare` judged by bearing, and `deadZone` counting the primary walkways as used floor stand, each marked "interpretation" in `RuleConstants` or the rule's doc comment, for the owner to review.
20. **One writer per worktree (2026-09-28).** A fix round waits for another implementer working in the same worktree to finish.
21. **The PNG rasterizer may import CoreText and ImageIO (2026-09-28).** CoreGraphics alone cannot draw text or encode a PNG; both stay behind `#if canImport` in `CGPlanRasterizer`.
22. **Project writes under concurrency (2026-09-28).** History lines are appended with `O_APPEND` and manifest updates hold an `flock`, because both apps and the CLI may touch one project. Sync-service conflict copies remain unresolved and documented.
23. **Plans carry rulers, an origin marker and a legend (2026-09-28).** The PNG is what critic models read, and nothing in it gave absolute positions. Plans also draw ceiling lights as a symbol and only failing walkways by default; `--no-ticks` turns the rulers off.
24. **Front markers only on items with a front (2026-09-28).** Plants, lamps, rugs and ceiling lights carry none.
25. **Refined cell clearance (2026-09-28).** A measured width refines each cell's clearance to the best point inside the cell instead of adding half a cell, which read a 0.62 m corridor as 0.605 m at some grid offsets.
26. **Doorways are open floor (2026-09-28).** Every door and passage is open floor for every route, since a route between two entries passes through both.
27. **`Measurement` became `RuleMeasurement` (2026-09-28).** The name clashed with Foundation's `Measurement`, and renaming only got more expensive with each consumer.
28. **Red commits stay (2026-09-28).** Commits `dae5f5f` and `ea8f602` were made with one failing test (fixed by `d70315e` and `96aafa8`); they stay, since rewriting a branch that two others were cut from costs more than skipping them in a bisect. Run `just check` on its own, never through a pipe, before committing.
29. **Crossings are charged (2026-09-28).** A diagonal move is capped by the exact clearance at the shared grid corner and an orthogonal move by the shared edge, and a cell is in a grown use zone when any part of its square is. Without this, widths overread by up to 3.8 cm at diagonal saddles and the design's own bed example failed at some grid offsets.
30. **Entry seeds on the wall line (2026-09-28), reversed by entry 33.** Each entry's search was seeded at the middle of the opening on the wall line, so a narrow doorway limited every route through it.
31. **`lightingLayers` needs someone to light for (2026-09-28).** It does not apply to a layout with no seats and no floor lamp, such as a ceiling light and wall art alone (flagged for the owner).
32. **Wall-mounted items drawn above the walls (2026-09-28).** As a bar on the room side, because a TV 6 cm deep vanished under the wall stroke.
33. **Walkways are measured inside the room (2026-09-28).** A route starts 0.30 m in from the middle of its opening, and a doorway's own width does not limit it: seeding on the wall line capped `primaryWalkway` at the door's width, so no layout behind a standard 0.81 m door could reach the 0.91 m ideal. The scan fixes door widths, and a layout is never warned that its door is narrow.
34. **`save` validates, `create` finishes only its own work (2026-09-28).** A variant could otherwise be stored that could not be read back, and `create` could overwrite files in an unrelated folder.
35. **Hard and soft failures are drawn apart (2026-09-28).** Hard failures are solid red with a heavier stroke and a tag naming the rule and its measured value; soft failures amber and dashed; a failing walkway carries its width at its narrowest point; the legend names both. One red gave a plant before a window the weight of the failure that makes a layout invalid, and critic models read these plans. The tag names the rule by its ID, the name the status line and the report use.
36. **`ARCHITECTURE.md` carries the normative content (2026-09-28).** The owner's design document lives outside a repo that may become public, so `ARCHITECTURE.md` states what the code depends on and this log records every ruling; both are kept in step with that document by hand.
37. **Alignment to nearby walls and the room (2026-09-28).** An item is aligned to its nearest wall, to any wall within 1.0 m, or to the room's dominant wall direction, because a chair squared to the room beside a 45° bay segment failed. An item aligned to nothing nearby but to the room's axes passes.
38. **A room with no door fails reachability (2026-09-28), completed by entry 50.** `passageConnectivity` fails with a finding that says the room has no door or passage, since reachability cannot be checked and a capture that missed the door should be noticed; a layout with nothing to reach is not judged.
39. **`Room.mainEntryID` (2026-09-28).** An optional field naming the entry people mostly come in by, since the first door in file order was an accident of capture. Backward compatible; validation rejects an ID that names no door or passage.
40. **Results independent of position (2026-09-28).** Rooms with an outline vertex beyond 1000 m of the origin are rejected, and `deadZone`'s route and every tie that picks a route are made canonical, because results changed with the room's absolute position. Captures must be re-centered (M1's room frame already is).
41. **Wall items clear of openings (2026-09-28).** A wall-mounted item whose span and height range overlap a door, passage or window in its wall fails `containment`, because a TV hung across a window passed.
42. **Parked for the solver (2026-09-28).** Stable measurement keys, thresholds as data per rule, a smaller `RuleContext` surface, and a prepared-room API with hard-only and scores-only modes belong in the solver's plan, with their first consumer. M0.5's prompt digest keeps its hand mapping until then.
43. **Contact within tolerance (2026-09-28), refined by entry 48.** A barrier an item's edge has crossed by at most `containmentTolerance` counts as touching in every edge sweep, because an item `containment` accepts at 5 mm into a wall read as infinitely far from it and flipped layouts to invalid.
44. **Doorway grid points and the crossing skip (2026-09-28).** A point on the outline counts as inside on every side of a room, and a crossing is skipped only between cells clear of every doorway, because the skip assumed clearance changes by at most the distance moved, which fails where the floor ends at a doorway line.
45. **A seat cannot be its zone's focal point (2026-09-28).** Validation rejects a zone whose focal point is one of its own seats; a sleeping zone may still face its own bed.
46. **A built-in closet's front is a closet door (2026-09-28), reversed by entry 51.** `doorApproachClear` keeps 0.76 m clear in front of a `closet` fixed feature, as it does for a closet door in a wall, because nothing kept a built-in closet's doors usable.
47. **`HistoryEntry` has a schema (2026-09-28).** Each line of `history.jsonl` carries `schemaVersion` and is a contract like the others, so it has a JSON Schema in `schemas/`.
48. **Contact needs the right side and angle (2026-09-28).** A sweep counts a barrier only where the moving edge moves into it. Within `containmentTolerance` of a barrier, on either side of its line, the edge is stopped at once only when it moves into the barrier at more than `contactGrazingAngle` (5°); at a smaller angle the barrier is beside the edge and passed over. Entry 43 measured distance to the barrier's line alone, so a wall running beside a moving edge read as contact: a twin bed with its head on a wall became invalid when turned 0.1°, and a sofa 0.40 m off its wall read as anchored. Its interior test left an item exactly as wide as its alcove infinitely far from the back wall. 5° is above `alignment`'s 3° ideal. A corner within 1 cm of a wall and converging on it at under 5° now reads the floor beyond, where it read up to 0.76 m at 0.3°.
49. **`noOverlap` tolerates 1 cm (2026-09-28).** Two items whose footprints penetrate by at most `containmentTolerance` do not overlap, measured as depth, not area. `bedroom-bay/good` failed `noOverlap` when its room was turned 0.1° with the items keeping round yaws, as a captured room's walls will be, and a model that places a nightstand 1 mm into a bed should not get an invalid layout. Items may now interpenetrate by up to 1 cm.
50. **A doorless room fails whatever the layout holds (2026-09-28).** Entry 38's exception for a layout with nothing to reach is dropped, as the ruling behind it said: a coffee table and a plant in a room whose capture missed the door were valid, and every layout in such a room is invalid until an entry is added. A layout with no items at all still gets `notApplicable` from every rule, since there is nothing to judge.
51. **Closet doors are openings, not a feature's front (2026-09-28).** Entry 46 is reversed by the owner: `doorApproachClear` covers doors, passages and closet-door openings only and no longer reads fixed features, and `bedroom-bay` models its closet's doors as a sliding `closetDoor` in `wall-1` spanning the closet's front (offset 0.6 m, 1.8 m wide), as `bedroom-rect` does, with the `closet` feature removed. A fixed feature's front is derived from its box's rotation, several descriptions draw the same rectangle with different fronts, and a captured room will not know which face has the doors; an opening has a position on a wall and a width and can only face into the room. The closet is now a recess behind the wall, so the room gains 0.6 m of floor along it, and `dresser-before-closet` moves its dresser to 0.1 m from the doors to keep failing as its rationale says.
52. **M1 capture code ready, decision pending (2026-09-28).** Both extractors, the comparison, the CLI (`atelier capture extract` has `--no-squaring` to score captures without wall squaring, and `--passage` to add an open archway that Vision Pro can only report as a possible passage), and the two capture apps are built; the apps record each plane's own mesh vertices, which the Vision extractor prefers over the plane extent because Apple does not document the extent's axes. Neither app has run on a device yet. The choice between Vision Pro and RoomPlan waits for the owner's run of `docs/m1-capture-runbook.md` on a real room.
53. **Direct-path baseline (2026-09-28).** 16 cases, one sample each (`docs/evals/2026-09-28-baseline-direct.md`): GPT-6 Astra passed 16 of 16, Fable 5.1 15, Opus 5.5 14, Sonnet 5 6 of the 16 it attempted (the run's table says 6 of 14, since its two calls that ran past the 20-minute timeout were then left out; entry 64 counts them), Private Cloud Compute 0. The baseline ran on the prompt before the focal-point sentence was added. Almost every subscription-model failure is `passageConnectivity`, a walkway 0.42–0.61 m wide where 0.61 m is required. A prompt step asking the model to measure every gap on each route helped Sonnet and hurt Opus on the same eight cases, so it was not kept; a sentence saying a zone cannot face its own seat was. `ModelRoles.provisional` is unchanged: two cases on one sample do not separate the frontier models, and Opus is the fastest. Next: three samples per case, and Sonnet at a lower reasoning effort.
54. **CLI calls time out after 20 minutes (2026-09-28), amended by entry 64.** Sonnet 5 at its default effort took up to 1,186 s on a successful direct-layout call in the baseline, and two calls still ran past the limit. A timeout counts the call; it is no longer retried.
55. **Final review of M0.5, fix wave (2026-09-28).** The final whole-branch review found no Critical issue and no privacy leak; entries 56 to 68 are the controller's rulings on its findings and on a usage limit met in the repeat runs. Findings 6 (the soft-score minimum separates nothing, pending the owner's ratings) and 12 (`just eval` loses quoting) are parked; the model roles and the recorded runs are left as they are.
56. **A case names the soft rules that must judge it (2026-09-28).** The rules that judge how pieces relate apply only when a layout declares the relation, so a layout that put few items in zones passed `living-rect--family-movie-nights` at a soft score of 1.00. `EvalCase.expectedRules` lists, per case, the soft rules the brief's required kinds and zones imply, a subset of those that apply to its reference, and an outcome lacking an applicable finding from one of them fails (`missingRules`). A required kind whose items are all in no zone fails too (`unzonedKinds`), since `office-small--video-calls--degenerate-1` is judged by every expected rule; that check would have failed one recorded pass, Sonnet 5's `bedroom-rect--calm-guest-room` in the baseline, whose bench is in no zone. The review's degenerate layouts are tests under `Tests/AtelierEvalsTests/Degenerate/`.
57. **A kept item's zone survives the `zone-` prefix (2026-09-28).** The answer format's guide gave `zone-conversation` as an example ID while the prompt asked for `conversation`, and 13 recorded kept-item layouts lost the kept item's zone. The guide now suggests `conversation`, and the conversion assigns a kept item to the one proposed zone whose ID differs from its own only by the prefix, with an issue. No recorded pass or fail would change.
58. **Ctrl-C ends a run promptly (2026-09-28).** Calls in flight are cancelled, which terminates their CLIs' process groups; a stopped call stays counted but gets no outcome, so a resume runs it as the same attempt. A second Ctrl-C kills every CLI and exits 130.
59. **A run records its prompt (2026-09-28).** Each pass stores the prompt template and each case's prompt under `prompts/`, and records their SHA-256 digests and, when it can be known, the commit the CLI was built from, in `run.json`. A resume with a different prompt, or of a run that recorded none, is refused unless `--allow-prompt-change`, and `eval compare` says whether two runs used the same prompt. The commit is trusted only when the source tree is clean and nothing in it changed after the executable was built, since SwiftPM gives a build no way to carry it.
60. **The baseline summary corrected (2026-09-28).** It had said `direct-prompt-v2` produced layouts for both cases the focal-point sentence targeted; that run ran only one of them, and it cannot show the sentence's own effect.
61. **The fireplace case needs the fireplace (2026-09-28).** `EvalCase.requiredFocalPoints` makes `living-l-shaped--fireplace-gathering` require a conversation zone facing `fireplace-1`, and its reference was replaced by one whose sofa faces the hearth. Every recorded layout for the case already named the fireplace. The prompt does not state the requirement; the brief's own words ask for it.
62. **A walkway within the measurement's error says so (2026-09-28).** When a width and its requirement read the same in feet and inches, `passageConnectivity`'s message gives both in meters with enough decimals to differ, and a shortfall of at most 2.5 cm adds "within the measurement's ±2.5 cm". Only the message changed; `minimumPassageWidth` stays 0.61 m for the owner to weigh against 24″ (0.6096 m).
63. **The prompt says what narrows a path (2026-09-28).** `passageConnectivity`'s sentence now says a path's width is the clear floor between walls, fixed features that block the floor and every floor item however small. Untested on a run.
64. **A timeout is the model's result (2026-09-28).** A call that runs to the 20-minute limit is a `timeout`: in every rate's denominator, a failed call in the ledger, never retried. Sonnet 5's baseline reads 6 of 16 under it.
65. **A call that never reached a model is never counted (2026-09-28).** `models probe` makes the model before reserving, and a CLI that refuses a flag (`error: unknown option`, `error: unexpected argument`, with no events) is a `setup` failure whose reservation is released. The wordings come from the installed binaries' strings.
66. **A finished answer is not a timeout (2026-09-28).** Once a CLI exits, its call waits at most three seconds for its output pipes, then returns what it read and terminates the rest of its process group.
67. **A usage limit stops that model's part of a run (2026-09-28).** `limit` is a fifth failure kind (entry 64 made `timeout` the fourth). On the first, the run makes no further call to the model, releases the failed call's reservation, records the model's remaining cases as not run, prints the vendor's message once and exits 5; `--resume` runs them as the same attempt. `codex`'s wording is matched as seen on 2026-09-28; `claude`'s has not been observed. A wrong `limit` stops a model early, which a resume recovers; a missed one wastes reservations, as 32 were in the repeat runs.
68. **Signals and timing in tests (2026-09-28).** The interrupt's signal source is registered before its work starts, and time bounds in the interrupt tests are loose, because the synchronous Core tests can hold the cooperative pool for seconds.
