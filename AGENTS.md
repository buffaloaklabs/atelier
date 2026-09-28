# AGENTS.md

Guidance for agents working in this repo. `CLAUDE.md` is a symlink to this file.

Drawing Room (codename Atelier) designs room layouts that deterministic design rules check. The normative design is the spec at `~/code/agent-specs/2026-09-28-atelier-drawing-room-design.md`; field names, rule IDs, thresholds and weights come from there.

## Project structure

```
Package.swift             One SwiftPM package: AtelierCore, AtelierCLIKit, atelier
Sources/AtelierCore/      Foundation-only core: geometry, contracts, units, schema, rules, renderer
  Geometry/               Vec2 and the plan geometry built on it
Sources/AtelierCLIKit/    ArgumentParser commands; `AtelierCommand` is the root
Sources/atelier/          Three-line executable that runs `AtelierCommand`
Tests/AtelierCoreTests/   Swift Testing tests, mirroring Sources/AtelierCore
Tests/AtelierCLIKitTests/ Tests for the CLI commands
Spikes/                   Earlier throwaway experiments (Private Cloud Compute probe, model bake-off); do not edit
```

## Architecture summary

`AtelierCore` holds everything that measures: geometry, contracts, units, JSON Schema, the design rules, the plan renderer and project persistence. `AtelierCLIKit` wraps Core in ArgumentParser commands, and `atelier` runs them. Later milestones add `AtelierDesigner` (model-facing wire types and prompts), `AtelierDevModels`, `AtelierEvals` and `AtelierUSD` (spec section 4).

## Contracts

Spec section 5 defines them: `Room`, `Wall`, `Opening`, `DoorSwing`, `FixedFeature`, `CaptureProvenance`, `PlacedItem`, `Zone`, `FocalPoint`, `Layout`, `StyleDirection`, `DesignIntent`, `ItemIntent`, `Relationship`, `EditOperation` and the project manifest. Every contract is `Codable`, `Sendable` and `Equatable`, carries `schemaVersion` at the top level of each file, and has a JSON Schema generated into `schemas/`.

## Commands

| Command | Does |
|---|---|
| `just help` | List recipes. |
| `just lint` | `swift format lint --strict` over `Sources` and `Tests`. |
| `just format` | Format `Sources` and `Tests` in place. |
| `just test` | `swift test`. |
| `just check` | Everything that must pass before a commit. |
| `swift run atelier --help` | The CLI's command list. |

## Architecture rules

- `AtelierCore` imports Foundation only, plus CoreGraphics inside `#if canImport(CoreGraphics)` for the rasterizer. Never UIKit, AppKit, RealityKit, ARKit, USDKit or FoundationModels.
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
