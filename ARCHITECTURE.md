# Architecture

## Overview

Drawing Room lets a person design a room with an AI designer and review the result at true scale. The part that matters most is layout correctness: every design is checked by deterministic design rules, and a layout that breaks a hard rule is never shipped.

Models are advisory. They propose layouts, but `AtelierCore` measures everything — distances, clearances, rule results — and re-measures any number a model returns. The scanned room is geometric truth: nothing moves walls, doors, windows or the ceiling.

## Directory structure

```
Package.swift            SwiftPM manifest
Sources/AtelierCore/     Foundation-only core library
  Geometry/              Plan geometry: boxes, polygons, sectors, clearance field
  Units/                 Meters to feet and inches
  Contracts/             Room, layout, intent, edit and project contracts; validation
  Schema/                JSON Schema for every contract, and a validator
  Rules/                 The design rules and the engine that runs them
  Render/                The plan renderer: scene builder, SVG writer, PNG rasterizer
  Persistence/           The `.atelier` project package on disk
  Fixtures/              Locates fixture files by name
Sources/AtelierCLIKit/   ArgumentParser commands
Sources/atelier/         The `atelier` executable
Tests/                   Swift Testing suites for each library
Fixtures/rooms/          Eight made-up fixture rooms
Fixtures/layouts/        Made-up layouts, good and deliberately broken
Fixtures/expected/       Golden rule reports for every fixture layout, and golden SVG plans for some
schemas/                 Generated JSON Schemas, checked for currency by `just check`
Spikes/                  Earlier experiments, kept for reference
```

## Key design decisions

- **One coordinate frame.** Core, the model-facing types and RealityKit share one frame: right-handed, Y up, meters. In plan view +x points right and +z points down the page, and yaw is counterclockwise as seen from above. There is no conversion layer to get wrong.
- **Core imports Foundation only** (the PNG rasterizer aside, see below). It builds and tests with `swift test` on macOS, and the same code runs on visionOS and iOS.
- **Validation normalizes what it safely can and reports the rest.** A clockwise outline, a repeated closing vertex or a collinear vertex is fixed on load; anything else wrong comes back as a list of issues with JSON Pointer paths, all at once.
- **Rules measure on one shared context.** `RuleContext` derives footprints, entries and access points once, builds a clearance field on first use (for each 5 cm cell, the exact distance to the nearest wall or obstacle), and every rule measures through it. Widths are bottleneck searches over that field, accurate to half a cell. Reaching an item has two stages: a 0.61 m walkway to the item's use zone, then a last step of at least 0.35 m inside it.
- **Thresholds live in one place.** `RuleConstants` holds every number a rule uses, with its source, so prompts can quote the validator's own values.
- **Typed contracts in meters.** Stages talk through `Codable` contracts with JSON Schemas and made-up fixtures. The schemas are generated from Swift, so they cannot drift from the types; they document the file formats and check fixtures, and models get `@Generable` wire types instead. Feet and inches appear only in text shown to a person.

- **One plan, two back ends.** `PlanSceneBuilder` measures and places everything (walls with gaps at openings, door swings, labels, overlays from a rule report) into a `PlanScene` display list; `SVGPlanWriter` and `CGPlanRasterizer` only draw it. The SVG, for people, carries a light and a dark theme; the PNG, for models, is always light. The rasterizer is the one place Core imports anything beyond Foundation: CoreGraphics, CoreText for text and ImageIO for PNG encoding, all behind `#if canImport`.
- **Projects are directories of small files.** A `.atelier` package keeps the manifest, the room, each design variant and the edit history in separate files, so a sync conflict stays local to what changed. Writes are atomic, and a file from a newer schema version is refused rather than guessed at.

## Design rules

The table is `atelier rules --markdown`; a test fails when it is out of date.

| ID | Name | Severity | Rationale |
|---|---|---|---|
| `containment` | Inside the room | hard | Furniture has to fit inside the walls; the scan is geometric truth and nothing moves a wall. Wall-mounted pieces such as a TV or art hang flat on a wall. |
| `noOverlap` | No overlapping items | hard | Two pieces of furniture cannot occupy the same space. |
| `fixedFeatureClear` | Fixed features clear | hard | Columns, radiators, built-ins and closets are part of the room; furniture cannot stand on them. |
| `doorSwingClear` | Door swing clear | hard | A door that hits furniture cannot open fully. |
| `doorApproachClear` | Door approach clear | hard | A person needs room to step through a doorway and to stand while opening a door or closet. |
| `fireplaceClear` | Fireplace clear | hard | Sparks and heat need open floor in front of a fireplace. |
| `passageConnectivity` | Everything reachable | hard | A person has to be able to walk from every way into the room to every seat, bed side, desk and storage front, and then step in to use it. |
| `primaryWalkway` | Primary walkways | soft, weight 3 | The main routes through a room, between its doors and from the main door to each area, should let a person walk straight through without turning sideways. |
| `coffeeTableGap` | Coffee table reach | soft, weight 2 | A coffee table should be close enough to reach a drink from the sofa and far enough for knees and feet. |
| `conversationDistance` | Conversation distance | soft, weight 2 | People talk comfortably across two to three meters; closer feels crowded and farther means raising voices. |
| `tvViewingDistance` | TV viewing distance | soft, weight 2 | Too close and the eyes scan the screen; too far and the picture loses detail. Distance scales with screen size. |
| `seatingFacesFocal` | Seating faces the focal point | soft, weight 3 | The main seat should look straight at what the area is arranged around, not crane toward it. |
| `focalPointDefined` | Focal point defined | soft, weight 2 | A seating or sleeping area reads as composed when it is arranged around one thing: a fireplace, a TV, a view or the bed itself. |
| `bedSideAccess` | Bed side access | soft, weight 3 | Getting in and out of bed, and making it, needs room along each side used and at the foot. |
| `nightstandPairing` | Nightstands at the bed | soft, weight 1 | A nightstand is used from bed: a lamp, a book and a glass of water within arm's reach. |
| `rugSizing` | Rug sizing | soft, weight 2 | A rug too small for its furniture floats like a bath mat; it should anchor the grouping, with the furniture's front legs on it and a frame of floor around it. |
| `furnitureScale` | Furniture scale | soft, weight 2 | Pieces read as right when they are in proportion: to the wall they sit on, to each other, and to the room, which should be neither crowded nor bare. |
| `wallAnchoring` | Anchored to the wall | soft, weight 2 | Case pieces and beds look deliberate against a wall; a bookshelf, dresser or sideboard standing free in the room reads as misplaced, however far from the wall it stands. A narrow gap behind a sofa is wasted space that collects clutter; either close it or make it a walkway. |
| `alignment` | Aligned to the walls | soft, weight 1 | Furniture squared to the room looks intentional; a few degrees off looks like a mistake. |
| `balance` | Visual balance | soft, weight 1 | A room with all its weight on one side feels lopsided. |
| `deadZone` | No dead zones | soft, weight 1 | A large patch of floor that nothing uses and nobody crosses makes a room feel unfinished. |
| `windowBlocking` | Windows unblocked | soft, weight 2 | Tall furniture against a window blocks light and the view. |
| `deskChairClearance` | Desk chair clearance | soft, weight 2 | A desk chair needs room to roll back and for a person to stand up and step away. |
| `deskGlare` | Desk glare | soft, weight 1 | Facing a bright window strains the eyes against a screen; a window behind puts glare on it. Side light is best. |
| `diningClearance` | Dining clearance | soft, weight 3 | Diners need room to pull their chairs out and sit down, and others to walk behind them. |
| `lightingLayers` | Lighting layers | soft, weight 1 | A room needs general light to move around in, and task light where people read or work. |

## Data flow

A room (from a scan or a hand-authored fixture) and a layout (from a designer, a solver or the user) go into Core, which validates them and evaluates the design rules. The CLI prints the result (`atelier check`) or draws it (`atelier render`), and `ProjectStore` keeps a project's room, variants and history on disk.
