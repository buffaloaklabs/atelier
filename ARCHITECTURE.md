# Architecture

## Overview

Drawing Room lets a person design a room with an AI designer and review the result at true scale. The part that matters most is layout correctness: every design is checked by deterministic design rules, and a layout that breaks a hard rule is never shipped.

Models are advisory. They propose layouts, but `AtelierCore` measures everything — distances, clearances, rule results — and re-measures any number a model returns. The scanned room is geometric truth: nothing moves walls, doors, windows or the ceiling.

This document is normative for what the code does. The owner keeps a longer design document outside the repo; everything it decided that the code depends on is written down here, and the decisions behind it are logged in `AGENTS.md`.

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
Sources/AtelierDesigner/ Model-facing wire types, their validating conversion, the direct-layout prompt and generator
Sources/AtelierDesignerTestSupport/  `ScriptedLanguageModel`, the model unit tests use instead of a real one
Sources/AtelierDevModels/ macOS only: the `claude` and `codex` CLIs as language models, and the model registry
Sources/AtelierEvals/    Eval cases, the runner, the budget ledger, metrics, run storage, the HTML report, comparison
Sources/AtelierCLIKit/   ArgumentParser commands
Sources/atelier/         The `atelier` executable
Tests/                   Swift Testing suites for each library
Evals/cases/             Sixteen eval cases: a fixture room, a brief, a minimum soft score and what the brief requires
Evals/reference/         A hand-authored layout per eval case that passes it
Fixtures/rooms/          Eight made-up fixture rooms
Fixtures/layouts/        Made-up layouts, good and deliberately broken
Fixtures/expected/       Golden rule reports for every fixture layout, and golden SVG plans for some
schemas/                 Generated JSON Schemas, checked for currency by `just check`
Spikes/                  Earlier experiments, kept for reference
```

## Coordinate frame

One frame is used by Core, by the model-facing wire types and by RealityKit, with no conversion between them.

- Right-handed, Y up, meters. The floor is the X–Z plane at y = 0.
- Plan views look down from above: **+x points right and +z points down the page.**
- `yawDegrees` is rotation about +Y, counterclockwise as seen from above, stored in [0, 360). An item's **front** faces its local +z, so yaw 0 faces +z (down the page), 90 faces +x (right), 180 faces −z (up the page) and 270 faces −x (left). `Angle.normalized(_:)` brings any yaw into range.
- An item's `width` runs along its local x, `depth` along its local z (front to back) and `height` along y. `position` is the center of its footprint. An `OrientedBox`'s `right` is local +x: the right side as seen by someone standing in front of the item looking at its front.
- Room outlines are stored counterclockwise as seen from above. Because +z points down the page, that is a **negative** shoelace sum over (x, z), and `Vec2.cross` is negative for a counterclockwise turn.
- Walls and openings are referenced by ID; compass directions are not part of any contract.
- Every contract and computation is in meters and degrees. Text shown to a person is in feet and inches, rounded to the nearest half inch (`Length.feetAndInches`).

## Contracts and files

Stages talk through `Codable`, `Sendable`, `Equatable` contracts in `Sources/AtelierCore/Contracts/`.

| Contract | What it is | On disk |
|---|---|---|
| `Room` | `id`, `name`, `roomType` (`livingRoom`, `bedroom`, `homeOffice`, `diningRoom`, `other`, or `unspecified` when nobody has chosen), `outline` (a simple polygon), `ceilingHeight`, `walls` (one per outline edge, in order, `wall-1`…), `openings` (door, window, passage or closet door: `wallID`, `offset` from the wall's start to the near edge, `width`, `sillHeight`, `height`, optional `swing` of `style` and, for a hinged door, `hinge` and `direction`), `fixedFeatures` (fireplace, radiator, built-in, column, closet, vent, outlet: an `OrientedBox` footprint, `height`, `blocksFloor`), `provenance`, and an optional `mainEntryID`. Every wall, opening and fixed feature has an optional `origin`: `detected`, `inferred` or `annotated`. | `Fixtures/rooms/<name>.room.json`; `room.json` in a project |
| `Layout` | `id`, `roomID`, `name`, `items` (`PlacedItem`: `kind`, `size`, `position`, `yawDegrees`, `elevation`, `mount` of `floor`, `wall` or `surface`, `locked`, `placedBy`, optional `zoneID` and `rationale`), `zones` (`purpose` and an optional `focalPoint`: an item, opening, feature or point on a wall), optional `style`, `rationale`, `provenance`. | `Fixtures/layouts/<room>/<variant>.layout.json`; `designs/<variant>.json` in a project |
| `DesignIntent` | Zones, items with size ranges, and relationships (`faces`, `againstWall`, `centeredOn`, `inFrontOf`, `beside`, `flanking`, `onRug`, `near`, `awayFrom`, `around`) before any coordinates. | not stored yet |
| `EditOperation` | `move`, `rotate`, `swap`, `add`, `remove`, `restyle`, `changeZoneIntent`, `lock`, `unlock`, `tryAlternative`. | inside history lines |
| `ProjectManifest` | A project's name and variants (`VariantInfo`: name, file, date, note) and which one is active. | `project.json` |
| `HistoryEntry` | One applied edit: timestamp, variant, operation, actor. | one line of `history.jsonl` |

- `Room`, `Layout`, `DesignIntent`, `ProjectManifest` and `HistoryEntry` carry `schemaVersion` at the top level, since each stands alone in its own file or line. A file with a newer version than the code knows is refused, never guessed at.
- JSON is written through `ContractCoding`: sorted keys, pretty-printed (history lines compact), dates in ISO 8601 UTC with milliseconds and read with or without fractional seconds. Enums with associated values encode as `{"type": "<case>", …fields}`.
- `schemas/` holds a JSON Schema per top-level contract, generated from the Swift types (`SchemaDescribed`); `just check` fails when it is stale. The schemas document the file formats and check fixtures; models are given separate `@Generable` wire types.
- `Room.validated()` and `Layout.validated(in:)` are the only way in. Validation normalizes what it safely can (a repeated closing vertex, collinear vertices and a clockwise outline, rebuilding walls and moving openings to match) and reports everything else at once as `ValidationIssue`s with JSON Pointer paths: non-finite or non-positive numbers, a yaw outside [0, 360), crossing outline edges, openings that do not fit their wall or overlap, unknown IDs, an outline vertex more than 1000 m from the origin (re-center the room), a `mainEntryID` that names no door or passage, and a zone whose focal point is one of its own seats.
- The main entry is the room's `mainEntryID`, else its first door, else its first passage. Doors and passages are entries; closet doors and windows are not.
- A hinged door without a `swing` annotation is treated as swinging inward from either hinge (both sectors). A `swing` of style `hinged` must have a `hinge` and a `direction`; on a sliding, pocket or bifold door either may be absent, and is ignored when present (the plan draws a bifold door folding out of the room when `direction` is `outward`).
- `RoomType.unspecified` is treated exactly as `other` everywhere; it says only that nobody has chosen.
- `origin` is read by nothing that measures: no rule, score, plan or prompt. `nil` means unknown, as in every hand-authored room.

### Capture and the owner

Capture supplies a room's geometry; the owner supplies what capture cannot tell, and nothing is inferred in its place. This is the contract between the two capture sources and the person:

| Room field | iPhone (RoomPlan) | Vision Pro (ARKit) | A person |
|---|---|---|---|
| Outline, walls, ceiling height | Detected | Detected | Confirms inferred walls |
| Door and window position and size | Detected | Detected, less reliable | Checks against the tape |
| Door or closet door | Not supplied | Not supplied | Chooses |
| Door style, hinge, direction | Not supplied | Not supplied | Chooses |
| Passage | Detected as an opening | Flagged as a gap in a wall | Confirms |
| Fixed features | Not supplied | Not supplied | Adds |
| Room type | Not supplied | Not supplied | Chooses |
| Main entry | Not supplied | Not supplied | Chooses |

- Capture reports every door as `door`, writes no `swing`, no fixed features and `roomType` `unspecified`, and sets each element's `origin`. A wall fitted to observed planes or surfaces (including a plane the room anchor does not list) is `detected`, and one that closes the outline with nothing observed along it is `inferred`. An opening placed from an observed door, window or opening, including merged fragments, is `detected`; a door read from a surface standing out from a wall is `inferred`. A passage added with `--passage` is `annotated`.
- `Room.annotationGaps` lists what a person still has to supply: the room type if `unspecified`; no door or passage; more than one door or passage and no `mainEntryID`; each wall, opening or fixed feature whose origin is `inferred` (a person confirms or corrects it, which makes it `annotated`); and each door or closet door without a `swing`, which is also where a person says whether it is a closet door. The order is stable: the room's type, a missing way in, an unchosen main entry, then each inferred wall, then each opening in file order (inferred, then without a swing), then each inferred fixed feature. A captured room is ready to design in when the list is empty. The list is not validation: a room with gaps validates and evaluates, and the rules treat a door without a swing as above. `atelier capture extract` prints it after its warnings.
- **A `Room` carries no furniture, and never will.** Capturing a room's furniture is not needed now. A later use case adds new furniture to a room that already has some, and chooses pieces that match it; the furniture already there will be a separate data model, matching the one used for furniture suggestions, and not part of `Room`. It may have an iPhone-only capture path, different from room capture. It is not designed yet.

## Floor occupancy

An item occupies the floor when its `mount` is `floor` and its kind is not `rug`. Rugs never collide. Two items collide only when their footprints penetrate by more than `containmentTolerance` (1 cm, measured as depth: the shortest move that separates them) and their height ranges, `elevation ..< elevation + height`, intersect, so a TV hung above a console clears it and items that touch stay touching when a room's walls are a fraction of a degree off the axes. Wall-mounted items hang flat on a wall; surface items rest on another item (a lamp on a table) or on the ceiling (a ceiling light).

## Design rules

`RuleCatalog.standard.evaluate(room:layout:)` runs every rule in catalog order over one shared `RuleContext` and returns a `RuleReport`: every `RuleFinding` (status `pass`, `fail` or `notApplicable`, the items, openings and features involved, measurements with their ideal and acceptable ranges, a score for soft findings, a message in feet and inches, and overlay geometry for the plan), `isValid` (no hard failure), `softScore`, and one summary per rule. The same input always encodes to the same bytes. The table is `atelier rules --markdown`; a test fails when it is out of date.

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

Every threshold lives in `RuleConstants`, with its imperial value and its source; a value chosen where the design left it open says "interpretation". Prompts quote thresholds from `RuleConstants`, so prompts and validator cannot drift apart. Each rule's doc comment states exactly what it measures and any reading it had to choose. A few that are easy to get wrong:

- `containment` allows a floor item to poke up to 1 cm (`containmentTolerance`) through the outline. A wall-mounted item must face out of a wall within 5° with its back within 5 cm of it, and fails when its span along the wall and its height range both overlap a door, passage or window in that wall; art above a door's head passes.
- `noOverlap` allows two floor items to penetrate each other by up to 1 cm (`containmentTolerance`), measured as depth, not area, the same allowance `containment` gives a wall.
- `doorApproachClear` keeps the area 0.76 m deep in front of every door, passage and closet-door opening clear across its width, clipped to the room. It does not read fixed features: a closet's doors are modeled as a `closetDoor` opening in the wall they are in, since a fixed feature's front is derived from its box's rotation and a captured room will not know which face has the doors, while an opening has a position on a wall and a width and can only face into the room. A `closet` fixed feature is judged only by `fixedFeatureClear`.
- `alignment` accepts an item that is parallel or perpendicular (within 3° ideal, 8° acceptable) to its nearest wall, to any wall within 1.0 m of its footprint, or to the room's dominant wall direction (the length-weighted wall direction modulo 90°), and measures the smallest of those turns. Plants and floor lamps are not judged.
- Measurements that sweep an item's edge to the nearest wall or item (`wallAnchoring`, `bedSideAccess`, `deskChairClearance`, `diningClearance`, the rug border, a narrow bed's side, the wall behind a sofa) count a barrier only where the edge moves into it: an end of the edge moving toward the barrier's side of a barrier edge, or a barrier corner from which the barrier reaches past the edge's line. When the end or corner lies within `containmentTolerance` (1 cm) of the other's line, on either side, the barrier stops the sweep only if the sweep moves into it at more than `contactGrazingAngle` (5°), and then at once if the line has already been crossed over the barrier; at a smaller angle the barrier runs beside the edge and does not stop it. So an item up to 1 cm into a wall is measured as if flush, also when turned a fraction of a degree or exactly as wide as its alcove, and a wall running beside a moving edge never reads as contact.
- `passageConnectivity` fails, with one finding that says so, when the room has no door or passage, whatever the layout holds: every layout in such a room is invalid until an entry is added. (A layout with no items at all gets `notApplicable` from every rule, as below.)

### Access points

Where a person stands to use an item, 0.3 m (`accessPointOffset`) out from the middle of the edge used: seating (sofa, loveseat, sectional, armchair, bench) from its front; a bed from both long sides when it is at least 1.3 m wide, and from its more open side otherwise; dining and desk chairs from behind; a desk from its chair side (behind a desk chair within 1 m of its front); a TV stand, sideboard, bookshelf, dresser or wardrobe from its front. Other kinds have none.

### Reaching an item

A person walks to a piece of furniture and then steps in to use it, and the last step is narrower than a walkway: the ideal gap between a sofa and its coffee table is 0.41–0.46 m, which no 0.61 m walkway fits through. So access has two stages.

- An item's **use zone** is the rectangle along its accessed edge, as long as that edge and 0.60 m (`accessZoneDepth`) deep, clipped to the room. Its **grown zone** is every grid cell any part of whose square lies within half a walkway (0.305 m) of the use zone.
- **Stage one.** From every door and passage, a walkway at least 0.61 m (`minimumPassageWidth`) wide must arrive in the grown zone: the walkway's center comes within 0.305 m of the use zone. A cell only partly within reach is credited only with the clearance its part within reach offers, so arrival does not depend on where the item sits against the grid.
- **Stage two.** From the arrival cells to the access point (snapped to the widest cell of the grown zone within 0.175 m of it), the way may narrow to 0.35 m (`sidleWidth`), but only inside the grown zone. A narrow gap anywhere else is a blocked walkway.
- Consequences: a bed 1.3 m or wider with one long side against a wall is invalid, since that side cannot be reached at all; with 0.36 m beside it the layout is valid and `bedSideAccess` scores 0. A dresser whose only approach is a 0.51 m gap through a barrier 0.3 m deep is invalid once the barrier's near face is more than about 0.44 m from the dresser's front, since the walkway has to come within 0.905 m of the front.
- A walkway starts 0.30 m inside the room from the middle of its door or passage (`Opening.interiorPoint(in:)`), charged the exact clearance there. The doorway's own width does not limit a route: the scan fixes door widths, and a layout is not marked down for them. Every door and passage is open floor for every route.
- `primaryWalkway` and `deadZone` use the same measure: the widest walkway between each pair of entries, and from the main entry into the grown zone of each zone's best access point (its main item's, or its chairs' when the main item has none, like a dining table).

### Measuring widths

Path rules run on a `ClearanceField`: a 5 cm grid (`gridCellSize`) over the room where each cell holds the exact distance from its center to the nearest wall, floor-occupying footprint or floor-blocking feature, computed from the geometry rather than from rasterized cells. A cell outside the room or inside an obstacle holds 0; a point exactly on the outline counts as inside on every side, so a doorway line is open floor.

- The widest route between two places is a bottleneck search (a Dijkstra variant over eight neighbors that maximizes the smallest clearance along the route). A route's measured width is twice the smallest clearance it is charged.
- Each cell's clearance is refined to the best point inside the cell, and a route is also charged where it crosses between cells: a diagonal move the exact clearance at the shared corner, an orthogonal move an upper bound on the best point of the shared edge. Crossings that cannot lower a route are skipped, but only between cells clear of every doorway, where clearance changes by at most the distance moved; a test checks that skipping never changes a width.
- **Accuracy demonstrated:** measured widths are within ± half a cell (2.5 cm) of the true width in every case tried, over sweeps of 100 to 144 grid positions per case. The worst found were 1.7 cm wide (a gap between two obstacle corners at 45°) and 1.8 cm narrow (a corridor at 30°); corridors whose walls run along the axes measure exactly. A route passes a width requirement when its measured width is at least the requirement, so a hard rule can pass a gap up to 2.5 cm under its threshold. An obstacle thinner than a cell is never crossed by a route wider than about two cells.
- Results do not depend on where the room sits in the frame: grid positions round a point within 1e-9 of a cell boundary into the cell above it, and ties that pick a route break by cell index counted from the room's corner. Rooms more than 1000 m from the origin are rejected.
- Evaluating a typical fixture takes about 7 ms (`living-rect`) to 16 ms (`living-dining-open`) in a release build.

### Scoring

- A soft finding scores 1 inside its ideal range, falls linearly to 0 at the edge of its acceptable range, and is 0 outside it (`SoftScore.score`); with several measurements it scores the lowest. It passes while its score is above 0. A pass-or-fail soft rule scores 1 or 0.
- A soft rule with several findings (one per item, window or pair) scores `0.75 × its worst finding + 0.25 × the mean of its findings` (`RuleReport.ruleScore`), so one serious offender is not averaged away and fixing the others still counts.
- `softScore` is the weight-weighted mean of the soft rules that have an applicable finding, and 1 when none does.
- Every rule returns at least one finding: `notApplicable` when there is nothing to check, and for every rule when the layout is empty. A measurement that comes out infinite or NaN fails its finding and says "Could not measure".

## Plan renderer

`PlanSceneBuilder.build(room:layout:report:options:)` measures and places everything into a `PlanScene`, a display list of polylines, polygons, arcs, circles and text, each with a style class, in scene units (100 per meter by default; +x right and +z down the page, no flip). `SVGPlanWriter` (the debug view and eval reports) and `CGPlanRasterizer` (PNG, which models read) only draw it.

- Every plan shows the title and, with a report, `VALID` or `INVALID, fails <rules>` and the soft score; walls with gaps at openings and door swings; wall IDs with their lengths in feet and inches; openings as "DOOR door-1" and features as "FIREPLACE fireplace-1"; each item's outline, ID and a front marker on its front edge (items with no front, such as plants, lamps, rugs and ceiling lights, have none); a ceiling light as a circle with a cross through it; a wall-mounted item as a bar on the room side of its wall, at least 4 px deep; a scale bar in feet and meters; rulers in meters along the top and left of the room (a tick every 0.5 m, a number every 1 m), with the margin grown to fit their widest number; a marker at the origin when it is on the canvas; and a +x/+z axis marker.
- With a report: the clearance zones and walkways of findings that did not pass (`PlanOptions.showClearances`: `.failing` by default, `.all`, `.none`); **hard failures** in solid red with a heavier stroke, each with a tag beside it naming the rule and the measured value in feet and inches ("passageConnectivity: 1′ 8″"), followed by what the value measures when it is not a width or a clear depth ("noOverlap: 1′ 4½″ overlap", "containment: 1′ 8½″ outside", "fixedFeatureClear: 1′ 4½″ overlap", and for a wall-mounted item "off the wall" or "over window-1"); **soft failures** in amber, dashed, with no tag (the report carries the detail). A failing `passageConnectivity` finding draws the widest route it found from the entry toward the access point and marks the narrowest point with its measured width, or marks the access point "no way in" when no route leaves the entry; a failing `primaryWalkway` marks its narrowest point the same way. The legend names each kind drawn, hard and soft failures apart.
- Labels are placed clear of each other, walls, rulers, dimension lines and earlier leaders whenever a spot exists, trying larger gaps and then smaller type; one with no clean spot is drawn at the best spot found and listed in `PlanScene.unplacedLabels`. An item at least 0.5 m on its short side is labeled inside itself when the text fits; otherwise with a leader.
- Draw order, back to front: floor, clearances, rugs, floor items, fixed features, surface items, front markers, walls and openings, wall-mounted items, walkways, soft failures, hard failures, dimensions, scale bar and rulers, leaders, text.
- The SVG carries a light and a dark theme (`PlanOptions.theme`: `.automatic` switches with `prefers-color-scheme`), with every style rule scoped under the root class `atelier-plan`. The PNG is always light, and legible at 100 px per meter.

## Projects

A project is a directory package `<Name>.atelier/`: `project.json`, `room.json`, `designs/<variant>.json`, `history.jsonl` and `captures/`. Separate files keep a sync conflict local to the part that changed. `ProjectStore` writes every file but the history through a flushed temporary file and a rename; appends each history line with one appending write under an `flock`, after cutting away any fragment an interrupted append left (and refusing to append when it cannot read where the last line ends), and truncates back on a failed or unflushed write (when the truncate after a failed flush fails too, it throws `appendUnconfirmed`, which says the entry may be recorded); and holds an `flock` on `<package>/.lock` for every read-modify-write of the manifest. Variant files must be `designs/<stem>.json` inside the package; `history.jsonl` and `.lock` are never followed through a symbolic link, and `history.jsonl` must be a regular file. Sync services can still make conflict copies; nothing resolves them yet.

## Key design decisions

- **One coordinate frame.** Core, the model-facing types and RealityKit share one frame, so there is no conversion layer to get wrong.
- **Core imports Foundation only** (CoreGraphics, CoreText and ImageIO in the PNG rasterizer aside, behind `#if canImport`). It builds and tests with `swift test` on macOS, and the same code builds for visionOS and iOS.
- **Validation normalizes what it safely can and reports the rest**, all at once, with JSON Pointer paths.
- **Rules measure on one shared context.** `RuleContext` derives footprints, entries and access points once and builds the clearance field on first use; every rule measures through it.
- **Thresholds live in one place**, `RuleConstants`, with their sources.
- **Typed contracts in meters**, with generated JSON Schemas and made-up fixtures. Feet and inches appear only in text shown to a person.
- **One plan, two back ends.** The scene builder measures and places; the writers only draw.
- **Projects are directories of small files**, written atomically, and a file from a newer schema version is refused rather than guessed at.

## Models and evals

Models are reached only through `LanguageModelSession` (FoundationModels), so a model is any `LanguageModel`: Private Cloud Compute, Claude through `ClaudeForFoundationModels`, or, on the Mac, the `claude` and `codex` CLIs wrapped by `AtelierDevModels` and billed to their subscriptions. `ModelRegistry` turns a name such as `claude-code:claude-opus-5-5` into a `ModelDescriptor` (billing, concurrency, how to make the model).

- **The direct path.** `DirectLayoutGenerator` sends `DirectLayoutPrompt`'s instructions and prompt (the room described by Core, the kept items, the brief, its requirements, the rule digest from `RuleConstants`, the furniture sizes and the procedure), with the plan image when the model can see, and asks for a `LayoutProposal`. The conversion trusts nothing: it drops or corrects what does not fit the room and records an issue for each. Core validates and scores the result.
- **CLI calls.** `SystemSubprocess` runs each call through a login shell with the API-key variables removed, in a fresh empty directory. The child leads its own process group, so the terminal's Ctrl-C does not reach it; canceling the call signals the whole group, and SIGKILL follows five seconds later while `atelier` runs. `ProcessGroups` tracks each group until no process is left in it, not only until its CLI exits, and before a command that calls models returns, however it ended, it waits for any call still launching its CLI to track that CLI's group (a canceled call returns at once, and a `LanguageModelSession` whose task is canceled does not wait for its model's call, so a run can end while a launch is in progress), sends SIGTERM to every group still tracked, waits up to five seconds, sends SIGKILL to what remains and confirms none is left: no process in any group is running, and each CLI, a child of `atelier`, has been reaped, so no CLI or helper outlives `atelier`. A helper whose CLI has died is reaped by launchd, which `atelier` does not wait for. A call that runs past 20 minutes is stopped. Once the child has exited, the call waits at most three seconds for its output pipes, so a helper that keeps them open cannot turn a finished answer into a timeout.
- **Failure kinds.** A call that produces no layout is one of five kinds. `answer`: the model's unusable result (not JSON, invalid, no items of its own, a refusal). `timeout`: the call ran to the 20-minute limit with the model still working. Both count against the model and are never retried. `setup`: the harness or request is at fault and will recur (no login, unknown model, a prompt too long, a CLI that cannot be launched or refuses a flag); never retried and not counted against the model. `transport`: the call did not complete and may on a retry (a dropped connection, an overload, a rate limit); retried once per case and model in a run. `limit`: the vendor's usage limit; see below.
- **The ledger.** `BudgetLedger` (`ATELIER_DATA_DIR/evals/ledger.json`) counts every model call when it is reserved, before it starts, under an `flock`, and caps subscription calls (`ATELIER_EVAL_CALL_CAP`, default 100). A crash leaves a call counted. A call known not to have reached a model (a launch failure, a refused flag, a model that cannot be made, a usage limit) is released, not counted.
- **A run's directory.** `ATELIER_DATA_DIR/evals/<UTC timestamp>-<name>/` holds `run.json` (the cases in full, the models, the plan-image setting, the status of the last pass, and the prompts its passes used), `results.jsonl` (one `CaseOutcome` per line, every attempt kept, the latest for each case and model read back), `layouts/`, `plans/`, `prompts/` (the prompt template and each case's prompt, named by their SHA-256 digests) and `report.html`.
- **Passing a case.** A layout passes when it is hard-valid, has a zone with items for each required purpose, has each required kind, gets an applicable finding from each of the case's `expectedRules`, names each of the case's `requiredFocalPoints` from a zone with items, and reaches the case's minimum soft score. The rules that judge how pieces relate apply only when a layout declares the relation, so without `expectedRules` a layout that declares fewer relations would be judged by fewer rules. A required kind with no item in a zone is reported (`unzonedKinds`) but does not fail the case, since the prompt allows an item in no zone.
- **Resuming.** `eval run --resume <dir>` runs what has no outcome, retries each `transport` failure once and reruns each `limit` case as the same attempt. It refuses a change of plan-image setting and a changed case, naming what differs. A case whose checks (`expectedRules`, `requiredFocalPoints`) differ from the recorded ones is always refused, since verdicts from two sets of checks cannot be mixed in one run; a run started before cases recorded their checks is refused this way whenever its cases now have checks, so such a run can be resumed only with the build that started it. After those, it refuses a prompt whose template or case digest differs from the run's latest record, or a run that recorded no prompt, unless `--allow-prompt-change` is given; the run then records both prompts, and `eval compare` and the run's summary say so.
- **Ctrl-C.** The first cancels the run: calls in flight are canceled, which terminates their CLIs; they stay counted but get no outcome, so a resume runs them again. `atelier` exits 130 once every process group it started is gone. A second Ctrl-C sends SIGKILL to every tracked group at once and exits 130.
- **A usage limit.** On a model's first `limit` failure the run makes no further call to that model, releases the failed call's reservation, records its remaining cases as not run (also `limit`), prints the vendor's message with its reset time once, and ends `stoppedAtLimit` (exit status 5). `codex`'s wording is matched in its error events and on stderr; `claude`'s only in a `result` event that carries an error, and has not been observed.
- **The report.** `report.html` is one self-contained page: the owner's guide to rating layouts (with links to a case per room type when the run has four or more), the model table, then a section per case with a card per outcome, its plan, why it failed, and stars and notes kept in the browser and exported as `ratings.json`.
- **Rates.** Pass, generation, validity and coverage rates are over the outcomes that are the model's doing: layouts, `answer` failures and `timeout`s. `transport`, `setup` and `limit` outcomes are counted in columns of their own.

## Data flow

A room (from a scan or a hand-authored fixture) and a layout (from a designer, a solver or the user) go into Core, which validates them and evaluates the design rules. The CLI prints the result (`atelier check`) or draws it (`atelier render`), and `ProjectStore` keeps a project's room, variants and history on disk. On the direct path, a model's proposal is converted into a layout before it reaches Core, and the eval harness stores each case's outcome, layout and plan in its run directory.
