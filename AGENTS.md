# AGENTS.md

Guidance for agents working in this repo. `CLAUDE.md` is a symlink to this file.

Drawing Room (codename Atelier) designs room layouts that deterministic design rules check. `ARCHITECTURE.md` is normative for what is built: the coordinate frame, the contracts and their files, floor occupancy, the rules and how they reach items, measure widths and score, and the plan renderer's conventions. Field names, rule IDs, thresholds and weights come from there and from `RuleConstants`. The owner also keeps a longer design document, a working document outside the repo; when it and the code disagree, raise it with the owner, and record every decision in `docs/decisions.md`.

## Project structure

```
Package.swift             One SwiftPM package: AtelierCore, AtelierDesigner, AtelierDesignerTestSupport, AtelierDevModels,
                          AtelierEvals, AtelierUSD, AtelierCLIKit, atelier, AtelierStudio, AtelierStudioUI,
                          AtelierStudioModels
Sources/AtelierCore/      Foundation-only core: geometry, contracts, units, schema, rules, renderer
  Geometry/               Vec2, segments, convex shapes, oriented boxes, polygons, sectors, clearance field
  Units/                  `Length`: meters to feet and inches and back
  Contracts/              Room, Layout, DesignIntent, EditOperation, ProjectManifest, HouseManifest; validation;
                          JSON coding
  Capture/                Vision Pro and RoomPlan capture mirrors, their extractors, synthetic captures, ground truth
  Schema/                 `JSONSchema`, its validator, and every contract's schema
  Rules/                  The design rules: engine, `RuleConstants`, `RuleContext`, access points; `Hard/`, `Soft/`
  Placement/              `RoomDirections` (the yaws an item may take, "against a wall"), `WallSlots`, `RoomCorner`,
                          `MountedPlacement` (the support under a point, a wall item's pose, a hand-added ceiling light),
                          `Resting`, `RelationGeometry` (what each relation of a design intent means on the plan), and
                          `FocalAxis` (a zone's focal axis, which `symmetry` and `focalAxisOffset` read)
  Solver/                 The solver's contracts (`SolverInput`, `SolverOptions`, `SolverOutput`), `SeededGenerator`,
                          `SizeChooser`, `PoseProposer`, `QuickChecks`, and the search: `LayoutSolver`, `BeamSearch`,
                          `HillClimb`, `Diversity`
  Repair/                 `LayoutRepairer`: the nearest moves that clear a layout's hard failures, or a rejection
  Improve/                `LayoutImprover`: the solver's hill climb from a placed layout, locked items fixed, for a
                          higher soft score
  Edits/                  `EditApplier`: a critic's `move`, `rotate` and `remove`, and a person's `lock`, `unlock`,
                          `resize`, `place`, `setProfile` (the layout's style) and `setPiece` (a catalog piece on an
                          item), applied through the validator
  Critique/               `CandidateComparison`: the table a critic reads, candidates side by side in Core's numbers
  Render/                 `PlanScene`, `PlanSceneBuilder`, `PlanFrame` (room meters to scene units), `SVGPlanWriter`,
                          `CGPlanRasterizer`, the themes (`PlanTheme`)
  Persistence/            `ProjectStore`: the `.atelier` project package; `Slug` (the slug rule a variant file's stem
                          and a house room share); `DataDirectory` (`ATELIER_DATA_DIR`, else Application Support)
  Fixtures/               `FixtureCatalog`, which finds fixtures (rooms, layouts, intents) by name
  Profiles/               `DesignProfile`: a design direction's tendencies (targets on a layout) and guidance;
                          `TendencyReadings` and `ProfileFit`; `Deferral`; `ProfileYaws` (the yaws a profile allows)
  Playbook/               `FrontMatter` (YAML front matter read as JSON, the one file that imports Yams), `PlaybookError`,
                          `Playbook` (loads the shipped playbook and the owner's override), `PlaybookLint` (no numbers
                          in the text), `PlaybookSelection` (the entries for a prompt, placeholders filled in)
Sources/AtelierDesigner/  Model-facing `@Generable` wire types, their validating conversion, prompt conventions, the critique
                          loop and `ReportFormatter`
Sources/AtelierDesignerTestSupport/  `ScriptedLanguageModel`, the model every unit test uses instead of a real one
Sources/AtelierDevModels/ macOS only: `claude` and `codex` CLIs as language models, and `ModelRegistry` (name to model)
Sources/AtelierEvals/     Eval cases, the runner, the budget ledger, metrics, run storage and the HTML report
Sources/AtelierUSD/       The only target that imports USDKit: `USDExporter` writes a room and layout as USDZ for Quick Look,
                          pieces' models in place of their boxes; `PieceModelCheck` measures a model against its piece's
                          size and refuses one that refers to files outside it
Sources/AtelierCLIKit/    ArgumentParser commands; `AtelierCommand` is the root
Sources/atelier/          Three-line executable that runs `AtelierCommand`
Sources/AtelierStudio/    The design studio's logic, Foundation, AtelierCore and Synchronization only: `House` (the
                          house library), `FixtureHouse` (a house of the fixtures), `LayoutDiff` (the edits from one
                          layout to another), `ReportDelta` (a report's change, findings sorted by what changed),
                          `EditSession` (edits, saving, history, undo and redo), `LiveChecker` and `LivePolicy` (rule
                          checks during a drag), `SceneRebuildSchedule` (when a drag rebuilds the plan),
                          `CanvasGestureState` (the canvas's drag gesture, which Escape cancels), `KeyPressEdge` (a
                          key's presses from samples of its state, for Escape during a drag), `ItemHitTest` (the
                          item under a click), `RotationStep` (the next yaw a turn takes), `ItemFactory` (items added
                          by hand), `PlanViewport` (a scene fitted into a view), `Comparison` (Compare All's table),
                          `FindingText` (a finding's telling measurement in feet and inches), `StyleFitText` (a
                          profile fit's targets and a report's deferrals in the CLI's words), `RoomTypeText` (a room's
                          type in words), `PieceCatalog` (`<house>/pieces/`: the catalog and its models), `PieceForm`
                          (the piece sheet's fields, units and proposed marks; `PieceExtracting`), `PieceFit` and
                          `PieceFitText` (a piece checked in a layout, and its verdict), `PiecePlacements` (where each
                          piece stands in the house), `StylePhotoLibrary` (the owner's style photos in
                          `ATELIER_DATA_DIR/style-photos/`, read from `index.json`), `MagicPlan/` (`MagicPlanPlanFile`,
                          MagicPlan's `plan.xml` read; `MagicPlanDefaults`; `MagicPlanImporter`, its rooms found with
                          proposals and unconfirmed values; `SyntheticMagicPlanExport`, made-up plans for tests and
                          screenshots), `RoomImport` (a plan or capture file to `FoundRoom`s), `ImportLibrary`
                          (`<house>/imports/`, `ImportRecord`), `AnnotationChecklist` and `AnnotationMarks` (a room's
                          questions and the plan's marks), `DoorText` (a hinge in words, from inside the room),
                          `LengthEntry` (a typed length kept exact until edited) and `SourceFile` (a file read for
                          import: regular, links resolved, capped)
  Designer/               Designer and critique runs: `DesignCalling` and `CritiqueCalling` (the seams to one designer
                          or critic call, which `AtelierStudioModels` fills), `DesignJob` and `CritiqueJob` (a run's
                          calls, rescoring, repair and saving, each result a new layout), `DesignVariantName` (a
                          result's name), `DesignRunLibrary` (each run's record in `<house>/designer/`), `CallTally`
                          (the ledger's tally, `ModelChoice` and `CallLedgerReading`) and `ScriptedDesignService` (a
                          made-up designer, critic and tally replayed for screenshots)
Sources/AtelierStudioUI/  macOS only, its sources inside `#if os(macOS)`: the studio's SwiftUI views over
                          `AtelierStudio`. `StudioModel` (the window's state, one `EditSession` per variant;
                          `StudioModel+Editing`, the drag, keys and inspector edits; `StudioModel+Style`, the layout's
                          style, its fit and the style gallery; `StudioModel+Room`, the room's type;
                          `StudioModel+Pieces`, the catalog, the piece sheet and the model checks;
                          `StudioModel+Designer`, designer and critique runs, their sheets' state and the quit
                          question), `StudioAppDelegate` (quitting or closing the window during a run, the one public
                          type besides `StudioApp` and `StudioServices`), `PiecesSection` (the
                          sidebar's PIECES) and `PieceSheet` (the piece form, the paste area and the model drop),
                          `StudioModel+PiecePicker` and `PiecePicker` (a piece checked in every layout of the room),
                          `StudioModel+Import` (the import mode: importing, adding, answering), `ImportsSection` (the
                          sidebar's IMPORTS), `ImportView` (the rooms found, the Add sheet and the checklist),
                          `AnswerEditors` (one editor per checklist row) and `AnnotationCanvas` (the plan with its
                          marks), `StudioApp` and
                          `StudioWindow`, `StudioToolbar`, `Sidebar`, `CanvasArea` and `PlanCanvas` (the plans),
                          `LayoutStrip`, `Inspector` (with the Room section), `FindingRow` and `InspectorText`,
                          `StyleViews` (the style button and the style fit section), `StyleGallery` (the style
                          gallery's sheet) and `StylePhotoImages` (its thumbnails, decoded off the main actor and
                          cached), `RepairSheet`, `ImproveSheet` and
                          `ImproveText`, `CompareAllView`, `DesignerSheet` (the brief, styles, model and method),
                          `RunCards` (a run's cards in the strip), `CritiqueSheet` (the critique's setup and its
                          result, the critic's words set apart), `ModelCallsView` (the session's calls, the ledger's
                          counts and the models), `StudioCommands` (the Edit menu's Undo, Redo and Delete, the View
                          menu's sidebar item, File > Import…, the Layout menu and the Designer menu),
                          `StudioPlaybook`, `ScreenshotWatchdog` (a `--screenshot` launch ended after 180 s, started
                          before any scene; decisions 378 and 380), `StudioLaunchOptions` (the command line) and
                          `WindowSnapshot`
Sources/AtelierStudioModels/  macOS only: `StudioCallBudget` (one count of the studio's calls per launch, every call in
                          the ledger, and the tally; decision 371) and `StudioPieceExtractor`, the piece extraction
                          through `ModelRegistry`, handed to the app as a `PieceExtracting` (decision 310);
                          `StudioDesigner` (one designer call over the generators and the solver; decision 374) and
                          `StudioCritic` (the critique loop; decision 375), and `StudioAppSupport` (the app's
                          `StudioServices` in one call, and the end of every CLI on quit; decision 376)
Tests/AtelierCoreTests/   Swift Testing tests, mirroring Sources/AtelierCore
Tests/AtelierCLIKitTests/ Tests for the CLI commands
Tests/AtelierUSDTests/    Tests for the USDZ export, which read each file back with USDKit
Tests/AtelierStudioTests/ Tests for `AtelierStudio`, and the test that keeps it to Foundation and AtelierCore
Tests/AtelierStudioUITests/  Tests for `StudioModel` and the views; building them makes `swift test` compile every view
Tests/AtelierStudioModelsTests/  Tests for `AtelierStudioModels`, with `ScriptedLanguageModel` and a ledger in a temporary
                          data directory; `StudioServicesImportTests` fails when a test names `StudioCallBudget.shared`,
                          `StudioDesigner()` or `StudioCritic()`, which read the owner's ledger
Evals/cases/              Sixteen eval cases, `<room>--<slug>.case.json`: a fixture room, a brief, a minimum soft score,
                          the soft rules that must judge a layout, and any focal point the brief requires
Evals/reference/          A hand-authored layout per eval case that passes it, `<case>.layout.json`; `EvalReferenceTests` checks all 16
Fixtures/rooms/           Eight made-up rooms, `<name>.room.json`
Fixtures/layouts/         Made-up layouts, `<room>/<variant>.layout.json`: `good` ones, deliberately broken ones, and
                          `style-<profile-id>` and `style-none` samples in four rooms, made by the solver (decision 284)
Fixtures/expected/        Golden rule reports, `<room>/<variant>.report.json`, and golden plans, `<room>/<variant>.svg`
Fixtures/ground-truth/    Made-up tape-measure ground truth, `<name>.truth.json`
Fixtures/pieces/          Made-up pieces: `catalog.json` (`PieceList`, five pieces sized against `living-rect/good`) and
                          `sample-proposal.json` (a `PieceFormProposal` for the piece sheet's screenshot)
Fixtures/studio/          `design-script.json`: a made-up designer, critic and ledger tally that `--design-script`
                          replays for the designer screenshots (`ScriptedDesignService`, decision 377)
Fixtures/intents/         A hand-written design intent per eval case, `<case>.intent.json`; `atelier fixtures` validates each
Playbook/                 The shipped design playbook: `general.md` and one file per room type, entries citing their
                          sources, numbers only as `{threshold:<ruleID>/<key>}`; `profiles/`, four profiles, none
                          named for a person. The owner's override is `ATELIER_DATA_DIR/playbook/`
Tests/Support/Playbook/   Made-up playbook files for the loader, lint, selection and command tests
schemas/                  Generated JSON Schemas, one per top-level contract; never edit by hand
Apps/AtelierMac/          XcodeGen spec (`project.yml`) for Drawing Room, the studio app: `AtelierMacApp` runs
                          `StudioApp` from `AtelierStudioUI`; its entitlements, `Info.plist` and app icon,
                          `DrawingRoom.icon` (an Icon Composer document). The generated `.xcodeproj` and `build/`
                          are gitignored
Tools/AtelierSignedCLI/    XcodeGen spec for the CLI as a signed macOS app, which Private Cloud Compute needs
Tools/SampleStylePhotos/   A script that draws a made-up style photo library under `build/` for `just mac-app-shots`
Spikes/                   Earlier throwaway experiments (Private Cloud Compute probe, model bake-off); do not edit
Spikes/M1Capture/         M1 capture apps (XcodeGen): VisionCapture (visionOS) and PhoneCapture (iOS) export raw captures
                          VisionCapture's optional meshes file adds the meshes, the headset's poses and a mesh-update log
docs/m1-capture-runbook.md  The owner's steps for the M1 capture spike: tape, both captures, extract, compare
docs/decisions.md         The decisions log: every decision, numbered in the order made
docs/quick-look-checkpoint.md  The owner's steps for checking an exported room at true scale on Vision Pro
```

## Architecture summary

`AtelierCore` holds everything that measures: geometry, contracts, units, JSON Schema, the design rules, the solver and repair, design profiles, their fit and deferral, the design playbook, edits, the plan renderer and project persistence. `AtelierDesigner` builds prompts and turns a model's answer into a layout (the direct path) or into a design intent the solver places (the intent path), `AtelierDevModels` runs the `claude` and `codex` CLIs as models, and `AtelierEvals` runs eval cases against models, counts calls and stores runs; `ARCHITECTURE.md` ("Models and evals") describes them, including the failure kinds, the ledger and a run's directory. `AtelierUSD` writes a room and layout as a USDZ file (`ARCHITECTURE.md`, "USDZ export"), and is the only target that imports USDKit. `AtelierCLIKit` wraps them in ArgumentParser commands, and `atelier` runs them. `AtelierStudio` is the Mac design studio's logic that needs no SwiftUI: the house library, the edit session with its undo, live checking during a drag, the canvas's gesture and geometry, Compare All's table, and designer and critique runs (`Designer/`). `AtelierStudioUI` holds the studio's SwiftUI views and `StudioModel`, the window's state, which commits edits off the main actor in the order asked, and exports `StudioApp`, the app's scene, with `StudioServices`, the models' services the app hands it, which `AtelierStudioModels` fills, and `StudioAppDelegate`, which the app's `@main` type sets (decisions 300 and 376); `swift test` compiles it, so `just check` catches a broken view without `xcodebuild`. `AtelierStudioModels` (macOS only) connects the studio to the models and the ledger: `StudioCallBudget` (one count of calls per launch), `StudioPieceExtractor`, `StudioDesigner` and `StudioCritic`, which the app hands to `StudioApp(services:)` through `StudioAppSupport.services()`, so the views link no model. `Apps/AtelierMac` is Drawing Room, the app that runs it, built by `just mac-app` (`ARCHITECTURE.md`, "Design studio").

## Contracts

`ARCHITECTURE.md` ("Contracts and files", "Capture and the owner", "Floor occupancy") describes them, and `Sources/AtelierCore/Contracts/` holds them: `Room` (`Wall`, `Opening`, `DoorSwing`, `FixedFeature`, `CaptureProvenance`, `ElementOrigin`, and the computed `annotationGaps`), `Layout` (`PlacedItem`, `Zone`, `FocalPoint`, `StyleDirection`, `LayoutProvenance`), `DesignIntent` (`ZoneIntent`, `ItemIntent`, `Relationship`), `DesignBrief`, `EditOperation`, `ProjectManifest`, `HouseManifest` (`house.json`, the house's name and its rooms in order by slug), `Piece` and `PieceList` (`<house>/pieces/catalog.json`, the house's catalog of real pieces; an item names one by `PlacedItem.pieceID`), `RoomAnswer` (a person's answer to one of a room's annotation gaps, applied by `Room.answering(_:)`) and `HistoryEntry` (a layout edit, a room-type change or an answer); `Sources/AtelierCore/Profiles/` holds `DesignProfile` (`ARCHITECTURE.md`, "Design profiles"), read from Markdown with YAML front matter. Every contract is `Codable`, `Sendable` and `Equatable`. `Room`, `Layout`, `DesignIntent`, `DesignBrief`, `DesignProfile`, `ProjectManifest`, `HouseManifest`, `PieceList` (one version for the whole catalog, none per `Piece`) and `HistoryEntry` (each line of `history.jsonl`) carry `schemaVersion` at the top level, and each has a schema in `schemas/`.

- Read and write contract JSON only through `ContractCoding.encoder` and `.decoder` (sorted keys, pretty-printed, ISO 8601 dates written in UTC with milliseconds and read with or without fractional seconds).
- Enums with associated values (`FocalPoint`, `Relationship`, `EditOperation`, `AlternativeScope`) encode as `{"type": "<case>", …fields}`.
- Run `Room.validated()` before using a room, `Layout.validated(in:)` before using a layout and `DesignIntent.validated(in:keptItems:)` before using an intent. `Room.ceilingPeakHeight` (optional, decision 364) is a vaulted room's highest point; openings may reach it, and rules read `ceilingHeight` alone. Validation normalizes the outline (drops a repeated closing vertex and collinear vertices, turns it counterclockwise from above, rebuilds walls and moves openings to match) and reports every other problem as a `ValidationIssue` with a JSON Pointer path, including an outline vertex more than 1000 m from the origin, a `mainEntryID` that names no door or passage, and a zone whose focal point is one of its own seats. Files store yaw in [0, 360) and validation reports anything else; normalize a model's yaw with `Angle.normalized(_:)` before building a contract. Geometry helpers such as `Opening.segment(in:)` return `nil` when the opening names an unknown wall.
- `schemas/` is generated from the `SchemaDescribed` conformances in `Sources/AtelierCore/Schema/ContractSchemas.swift`. After changing a contract, update its conformance and run `just schema`; `just check` fails on a stale schema.
- Captures are read only through the Codable mirrors in `Capture/` (`VisionCaptureBundle`, `RoomPlanCapture`); both extractors end in the same assembly, so nothing downstream depends on the source. `VisionCaptureBundle`'s `meshes`, `devicePoses` (the headset's pose, sampled at 30 Hz) and `meshUpdates` (each mesh anchor at most every 2 s, and every removal) are written only in the app's `-meshes.json` file, through `writeCompact`, for later offline work; extraction reads none of them, and `MeshUpdateThrottle` decides which mesh updates are logged. Every wall an extractor closes, squares or infers, every opening it snaps and every plane it discards goes into the `ExtractionLog`.
- An `OrientedBox`'s `right` is local +x: the right side as seen by someone standing in front of the item looking at its front.
- Capture supplies geometry; a person supplies what capture cannot tell (closet doors, how doors move, fixed features, the room type, the main entry), and nothing is inferred in its place. `Room.annotationGaps` lists what is left. No rule, score, plan or prompt reads `origin`, and `RoomType.unspecified` is treated exactly as `other`. A `Room` never carries furniture.

## Design rules

`ARCHITECTURE.md` ("Design rules") describes them, including access points, reaching an item, measuring widths and scoring, and `Sources/AtelierCore/Rules/` holds them, one rule per file under `Hard/` and `Soft/`.

- `RuleCatalog.standard.evaluate(room:layout:)` runs every rule in catalog order on a validated room and layout and returns a `RuleReport`: every `RuleFinding`, `isValid` (no hard failure), `softScore` and one `RuleSummary` per rule. The same input always encodes to the same bytes. To evaluate many layouts in one room, prepare it once (`PreparedRoom`) and call `evaluate(prepared:layout:mode:)`; `EvaluationMode` also runs the hard rules alone, stops at the first hard failure, or skips messages and overlays.
- Every measurement has a stable `key`, free of IDs, and every rule declares its thresholds per key (`thresholds(_:)`) and the constants it reads (`constantsRead`). A new measurement needs a key and a threshold; a rule that reads a new constant lists it, or a test fails.
- Every threshold lives in `RuleConstants` with its imperial value and source; a value chosen where the design left it open says "interpretation". Never write a threshold into a rule or a prompt; read it from `RuleConstants`.
- Shared measuring helpers live in `RuleContext`, which is built once per evaluation: footprints, the clearance field (built lazily), entries, access points, sweeps to the nearest obstacle, and routes. Its doc comment states how an item is reached (a walkway to the use zone, then a narrower last step inside it) and how widths are measured.
- Soft rules score each finding with `SoftScore.score` (1 inside the ideal range, falling linearly to 0 at the edge of the acceptable range, or, for a two-tier threshold, in two linear pieces through a knee, `SoftScore.Knee`, between them: decision 272); a pass-or-fail soft rule scores 1 or 0. A rule with several findings scores `0.75 × worst + 0.25 × mean` (`RuleReport.ruleScore`). A rule's doc comment and `rationale` state any reading it had to choose, such as which seat is primary.
- Every rule returns at least one finding; `notApplicable` when there is nothing to check, and for every rule when the layout has no items.
- Under a design profile, `evaluate(…profile:)` defers some soft findings of `wallAnchoring`, `balance` and `alignment` to the profile's tendencies, finding by finding (`Deferral`; `ARCHITECTURE.md`, "Deferral"): a deferred finding is `deferred`, never failed, and leaves the soft score as a not-applicable one does, and the report carries `profileID`, `deferrals` and `softScoreWithoutDeferrals`. No hard finding defers, and a profile never changes a rule, threshold or weight. With no profile the report is byte for byte what it was before profiles existed; `noProfileReportsAreByteIdentical` and the goldens hold it.
- A finding's `message` shows lengths in feet and inches; its `measurements` are in meters or degrees.

## Plan renderer

`ARCHITECTURE.md` ("Plan renderer") describes it and `Sources/AtelierCore/Render/` holds it.

- `PlanSceneBuilder.build(room:layout:report:options:)` does all the measuring and placing; the writers only draw. Scene units are 100 per meter by default, +x right and +z down the page with no flip.
- Every plan shows wall IDs with their lengths in feet and inches, openings as "DOOR door-1", features as "FIREPLACE fireplace-1", each item's ID and a front marker on its front edge, a scale bar in feet and meters, rulers in meters along the top and left of the room (a tick every 0.5 m, a number every 1 m, `PlanOptions.showCoordinateTicks`), a marker at the room origin (0, 0) when it is on the canvas, and a +x/+z axis marker. The rulers sit a fixed distance outside the room's bounding box, and with them the margin is at least 1.5 m and wide enough for the left ruler's widest number. The legend goes between the scale bar and the axis marker when it fits, else in a row below them. With a report it adds hard failures in solid red with a heavier stroke (the items of failing hard findings and their overlays), each tagged with the rule's name for people (`RuleCatalog.displayName(of:)`, the table the studio reads too) and its measured value in feet and inches, followed by what the value measures when it is not a width or a clear depth ("overlap", "outside", "off the wall", "over <opening>", from `SceneBuilder.valueNoun(of:)`), a rule's tag that would read the same for several items drawn once (decision 331); soft failures in amber, dashed and untagged (`softViolation`); a failing walkway's width at its narrowest point; the clearance zones and walkways chosen by `PlanOptions.showClearances` (`.failing`, the default, draws those of findings that did not pass; `.all`; `.none`); and a legend naming each kind drawn, with hard and soft failures apart. A new style class needs an entry in both themes of `PlanTheme`.
- A wall-mounted item is drawn above the walls as a bar along its wall, from the wall stroke's face into the room and at least 4 px deep, so the wall line never hides it; surface items (a lamp on a table) are drawn at their footprint.
- A ceiling light is drawn as the lighting-plan symbol, a circle with a cross through it, labeled beside it with a leader.
- Labels are placed clear of each other, walls, rulers, dimension lines and earlier leaders whenever a spot exists: the placer tries larger gaps, then smaller type (10, 9, 8). A label with no clean spot is still drawn at the best one found, and its subject is listed in `PlanScene.unplacedLabels`; `everyFixtureLabelIsPlacedCleanly` keeps that list empty for the fixtures. An item at least 0.5 m on its short side (other than a ceiling light) is labeled inside itself when the text fits clear of other items; otherwise its label sits beside it with a leader line, which may cross a dimension line but never runs along one within 0.15 m. Items are labeled before features.
- The SVG's `<style>` is scoped under the root class `atelier-plan`, so plans inlined in an HTML page style only themselves; `PlanOptions.theme` picks `.automatic` (light, dark under `prefers-color-scheme`), `.light` or `.dark`.
- Draw order, back to front: floor, clearances, rugs, floor items, fixed features, surface items, floor items' front markers, walls and openings, wall-mounted items, walkways, soft failures, hard failures, dimensions, annotations (scale bar, axis marker, rulers, legend swatches), leaders, text. Tags and width labels are placed after every item and feature label.
- The PNG is what models see: always the light theme. `CGPlanRasterizer` is the only code in Core that imports more than Foundation (CoreGraphics, CoreText, ImageIO), behind `#if canImport`.
- After changing the renderer, look at the output: `just render-all` writes every fixture to `build/plans/`, and a PNG opens with the Read tool.

## Projects

`ProjectStore` reads and writes `<Name>.atelier/`: `project.json` (`ProjectManifest`), `room.json`, `designs/<variant>.json`, `history.jsonl` (one `HistoryEntry` per line) and `captures/`. Writes go through a flushed temporary file and a rename; history lines are single appending writes; manifest updates hold an `flock` on `<package>/.lock`. A file or history line with a newer `schemaVersion` is refused with an error that says so. A manifest may only name `designs/<stem>.json` files (stem `[a-z0-9-]`, at most 80 characters) that stay inside `designs/`. `room()` and `layout(variant:)` return validated contracts. `history.jsonl` and `.lock` are opened with `O_NOFOLLOW`; `designs/` and `captures/` must be real directories, and a variant file must resolve into the package's own `designs/`. `save` validates the layout before writing, reading the room inside the manifest lock. `replaceRoom(with:expecting:recording:)` writes an answered room as a compare-and-swap under that lock, refusing a room changed on disk (`roomChanged`), another `id`, an invalid room, or one under which a variant's layout would no longer validate (`layoutInvalidated`), and appends the answer's history line, writing the earlier room back when the append fails (decision 352). `addVariant(named:layout:)` adds a variant holding a given layout, validated under the lock, and refuses a name already taken rather than overwrite it. `removeVariant(named:)` refuses the active and the only variant and one whose file another variant names, and under the manifest lock writes the manifest without it before deleting its file; history lines naming it stay. An append that fails part way, or whose flush to disk fails, is truncated back, and when that truncate fails after a failed flush `append` throws `appendUnconfirmed`, which says the entry may be recorded, so a caller reads the history before retrying; an append that cannot read where the last complete line ends writes nothing and throws; `history.jsonl` must be a regular file; `readHistory()` skips (and reports) a final line without its newline. The history's `write`, `pread`, `fsync` and the `ftruncate` after a failed flush go through the internal `POSIXCalls` seam, so tests can make them fail. `create` finishes only a directory holding nothing but files the store writes, and of two concurrent creates exactly one succeeds. Sync services can still make conflict copies; nothing resolves them yet.

## Commands

| Command | Does |
|---|---|
| `just help` | List recipes. |
| `just lint` | `swift format lint --strict` over `Sources`, `Tests` and the capture apps' sources. |
| `just format` | Format the same sources in place. |
| `just test` | `swift test`, running at most two thirds of the cores' worth of tests at once (`SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH`; `ATELIER_TEST_WIDTH` sets another number). |
| `just check` | Everything that must pass before a commit: lint, tests, schema currency, fixtures. |
| `just schema` | Regenerate `schemas/` (`swift run atelier schema --output schemas`). |
| `just schema-check` | Fail if `schemas/` is stale (`swift run atelier schema --check schemas`). |
| `just fixtures` | Load, schema-check, validate and evaluate every fixture and the made-up piece catalog, check that every eval case loads and its reference layout passes it, and load and lint the shipped playbook alone (`swift run atelier fixtures`). |
| `swift run atelier playbook check` | Load the shipped playbook with the owner's override and personal profile, and print each warning and lint finding; exit 0 clean, 1 on a finding, 2 when it cannot load. |
| `swift run atelier playbook select <room-type> [--profile <id>] [--budget <tokens>]` | Print the playbook selection a prompt would carry, placeholders filled, and its estimated tokens. |
| `just render-all` | Draw every fixture room and layout to `build/plans/` as SVG and PNG. |
| `swift run atelier check <room> <layout> [--profile <id>]` | Print a layout's rule report; exit 0 valid, 1 invalid, 2 on a usage or load error. `--profile` evaluates under a design profile (without it, under the profile the layout's provenance names, when the playbook holds it): the report adds the score without deferrals and one line per deferred finding (`ARCHITECTURE.md`, "Deferral"). |
| `swift run atelier profiles list` / `profiles fit <room> <layout> [--profile <id>]… [--profiles all] [--json]` | List the loaded profiles with their targets, what they allow and their warnings; print a layout's nineteen tendency readings and, per profile, each target, whether it is met and its miss (`ARCHITECTURE.md`, "Profile fit"). Exit 2 on an unknown profile or a load error. |
| `swift run --configuration release atelier solve <room> --intent <file\|fixture> [--keep <layout.json>] [--seed <n>] [--count <n>] [--workers <n>] [--budget <n>] [--output <dir>] [--plans] [--profile <id>]… [--profiles all]` | Place a design intent's items by search (`ARCHITECTURE.md`, "The search"; with `--profile`, one solve within each profile, and `--profiles all` every loaded profile then none, "The search under a profile") and print each layout's soft score, preferences met, dropped items and repair, the evaluations and the time; `--output` writes `layout-N.json` and `layout-N.report.json` (under a profile in `<output>/<id>/` or `<output>/none/`), `--plans` an SVG beside each; exit 0 with a layout, 1 with none, 2 on a usage or load error. |
| `just solver-targets` | Solve every fixture intent with the default options in a release build and check the targets and the solver's property tests over all sixteen, and the lookahead tests' release stage (`swift test --configuration release -Xswiftc -enable-testing --filter SolverIntentTests`, then `SolverProfileTests`, `SolverProfilePinTests` (the solves under three shipped profiles, pinned), `LookaheadTests`, `FasterFieldTests` and `LayoutImproverReleaseTests`, Improve's search at its standard budget: both test layouts, workers that do not change the result, repair first, and a profile under which neither score falls). Not part of `just check`. |
| `swift run atelier repair <room> <layout> [--output <file>] [--plan <file.svg>] [--no-snap]` | Clear a layout's hard failures by the nearest moves and square items turned a few degrees off the room's directions (`ARCHITECTURE.md`, "Repair"); print what moved, each soft finding it lowered with both scores, and the soft score before and after, or why repair rejects it; exit 0 valid, 1 rejected, 2 on a usage or load error. |
| `swift run atelier render <room> [<layout>] --output <file.svg\|file.png> [--report]` | Draw a plan. |
| `swift run atelier export usdz <room> [<layout>] --output <file.usdz> [--ceiling] [--wall-opacity <0–1>] [--pieces <dir>]` | Write the room and layout as USDZ for Quick Look at true scale; with `--pieces` (a house's `pieces/` folder) an item naming a piece with a model is drawn as the model, and a note is printed for each drawn as a box; exit 2 on a usage or load error. `docs/quick-look-checkpoint.md` is the owner's check on Vision Pro. |
| `swift run atelier rules --markdown` | The rule table and the threshold table in `ARCHITECTURE.md`; a test fails when they are stale. `--json` prints each rule with its thresholds and the `RuleConstants` it reads. |
| `swift run --configuration release atelier bench <room> <layout> [--runs <n>] [--warm-up <n>] [--mode <full\|hard-only\|first-hard-failure\|scores>] [--prepared] [--drag <item-id> [--scene]]` | Time rule evaluation: `--warm-up` untimed runs (default 5), then `--runs` timed ones (default 20); prints the mean, minimum and maximum in milliseconds. `--prepared` prepares the room once before the timed runs. `--drag` prepares the room once, moves the item 1 to 20 cm each run, through `EditApplier`, and times the edit, `.hardOnly` and the mode together, and with `--scene` the plan scene too. Exit 2 on a usage or load error, or when the drag's edit is refused. |
| `swift run atelier --help` | The CLI's command list. |
| `swift run atelier models list` | Model names with their billing and concurrency. `atelier models probe <name>` makes one tiny counted call and prints the answer, latency and tokens, or the error in full with its kind. |
| `swift run atelier design <room> --brief <file\|text> --model <name> [--path <direct\|intent>] [--budget <n>] [--profile <id>]… [--profiles all] [--playbook <on\|off>] [--output <layout.json\|dir>] [--plan <file.svg\|dir>] [--no-image]` | One layout from one model, scored and printed; the call is counted in the ledger. The prompt carries the playbook's selection for the brief's room type and the profile the brief names, unless `--playbook off`. `--profile` (repeatable) and `--profiles all` (the four shipped profiles and none) make one counted call per profile, write each layout as `<dir>/<profile-id>.json` or `<dir>/none.json` (and each plan as `.svg`), and print each report with its deferrals and the layout's fit. With `--path intent` the model states a design intent and the solver places it (`--budget`, its evaluation budget); it prints the intent's relations, what the conversion dropped, the solver's result and the best layout's report. Run the intent path from a release build (`swift run --configuration release atelier design …`); a debug build solves about twenty times slower and says so. |
| `swift run atelier critique <room> --brief <file\|text> --model <name> [--profile-of <layout.json>=<id>]… [--rounds <n>] [--output <layout.json>] [--no-image] <layout.json>…` | A critic reviews each candidate layout (one counted call each), its revisions (move, rotate or remove, never a locked item) applied, repaired and kept only when valid and at 0.95 of its score without deferrals before its first review, so every round's revisions together cost at most 5%; candidates whose review proposed revisions are reviewed again, up to three rounds; then one counted call chooses (`ARCHITECTURE.md`, "The critique loop"). A candidate is judged under the profile `--profile-of` names, else its provenance's. Prints each round's reviews and refusals, the comparison table and the choice; `--output` writes the chosen layout with its `CritiqueNote`. Exit 0 with a choice, 1 without (a failed or unknown choice, or the model's usage limit), 2 on a usage or load error before any call, 3 when the budget is spent, 130 on an interrupt. |
| `swift run atelier eval run --models <a,b> [--cases <glob,glob>] [--name <name>] [--cap <n>] [--no-image] [--path <direct\|intent>] [--playbook <on\|off>] [--profile <id>]… [--profiles all] [--resume <run-dir>] [--allow-prompt-change]` | Run eval cases into a new run directory under `ATELIER_DATA_DIR/evals/`, on the direct path or, with `--path intent`, the intent path (a resume must keep the run's path; run the intent path from a release build, `swift run --configuration release atelier eval run …` or `just eval-release run …`, since a debug build solves about twenty times slower and its solver times are not comparable; it prints a warning); exit 0 completed, 3 stopped at budget, 4 completed with errors, 5 stopped by a model's usage limit, 130 interrupted. Ctrl-C terminates the CLIs of the calls in flight (counted, no outcome) and ends the run; a second Ctrl-C quits at once. `--resume` refuses a prompt that differs from the run's unless `--allow-prompt-change`. every prompt carries the design playbook with the owner's personal profile (decision 235), and `--playbook off` runs without it, to measure the planner alone; a resume keeps the run's setting unless `--playbook` is given; `--profile <id>` (repeatable, `none` for no profile) and `--profiles all` (the four shipped profiles and none) run each case once per profile, scored under it, with its fit recorded; a profile needs the playbook, and a resume must keep the run's playbook setting and profiles. |
| `swift run atelier eval critique <run-dir> --model <name> [--cases <glob,glob>] [--rounds <n>] [--name <name>] [--no-image] [--cap <n>]` | Critique a run's layouts into a new run on the path `critiqued`: per case and model, the latest valid layout of each profile (the repaired ones of a run `eval repair` made) are reviewed, revised through the validator and one is chosen (`ARCHITECTURE.md`, "A critiqued run"); a case with fewer than two candidates is recorded as not critiqued, with the reason. Every call is counted in the ledger. Exit 0 completed, 2 on a usage or load error, 3 stopped at budget, 4 when a case ended in a transport or setup failure, 5 stopped by the critic's usage limit, 130 interrupted. |
| `swift run atelier eval judge <run-dir> --model <name> [--seed <n>] [--cases <glob,glob>] [--no-image] [--resume] [--cap <n>]` | Ask a blind judge which profile each of a profile run's layouts was made under (`ARCHITECTURE.md`, "Steering"): per case and model with a valid layout under every profile and none, one call shows them renamed and in an order drawn from the seed, and the answer must be a permutation (anything else counts zero correct). Writes `<run-dir>/steering/judge-<model>-<seed>.json` after every case; when it exists the command refuses unless `--resume`, which keeps the judged cases and asks only the rest. Every call is counted in the ledger. Exit 0 completed, 2 on a usage or load error, 3 stopped at budget, 4 when a case ended in a transport or setup failure, 5 stopped by the judge's usage limit, 130 interrupted. |
| `swift run atelier eval steering <run-dir> [--noise <run-dir>] [--judge <file>]… [--output <file.md>]` | Print, or write to `--output`, whether a profile run's profiles steer its layouts, as Markdown tables: each profile's fit to itself against the same cases' no-profile layouts, each profile's distance from none against the noise between two no-profile samples (this run's and `--noise`'s), each case's mean distance between its layouts, and each `--judge` result against the exact chance level. No model call. Exit 2 on a usage or load error. |
| `swift run atelier eval report\|compare\|import-ratings …` | Rewrite a run's `report.html`, compare two runs, import ratings. |
| `swift run atelier eval summary <run-dir> [<run-dir>…] --output <file.md> [--profile <id\|none>]` | Write a run's Markdown summary, or several runs' pooled, counting every sample; refuses runs whose prompts or checks differ. `--profile` keeps only that profile's outcomes from each run (`eval compare` takes it too), so a profile run's no-profile outcomes pool with a plain run's. |
| `swift run --configuration release atelier eval repair <run-dir> [--name <name>]` | Make a new run from a run's recorded layouts, with no model call and no ledger entry: each rescored by this build (`direct`) and repaired (`direct-repaired`); print each verdict before and after, the verdicts rescoring changed, and the table. Exit 0, or 2 on a usage or load error. |
| `just signed-cli` | Generate and build `Tools/AtelierSignedCLI`, the CLI as a signed app carrying the Private Cloud Compute entitlement (team `2T9N6267MP`, `-allowProvisioningUpdates`), and print its executable's path. Run outside the repo, the executable needs `ATELIER_PLAYBOOK_DIR` to find the playbook, as `just eval` sets it. |
| `just eval <args>` | `atelier eval <args>` through the signed CLI, so `pcc` can be one of the models. The signed CLI is a release build. Each argument reaches it as given, so a quoted path with a space stays one argument. `ATELIER_PLAYBOOK_DIR` defaults to the repo's `Playbook/` (as in `just eval-release`). |
| `just eval-release solve [--cases <glob,glob>] [--seed <n>] [--name <name>] [--profile <id>]… [--profiles all]` | Solve each case's hand-written intent (with a profile flag, one run per profile, named with its ID) with its kept items into a new run directory (model `none`, path `solver-hand-intent`), the control for the intent path: no model call and no ledger entry, the solve time as the latency and `solverSeconds`; a case the solver places nothing for is an `answer` failure giving its reasons. Run from a release build, as the intent path is. Exit 0, or 2 on a usage or load error. |
| `just eval-release resolve <run-dir> [--name <name>] [--seed <n>]` | Convert and solve an intent-path run's recorded answers again with this build into a new run directory (path `intent-resolved`, named `<run>-resolved` by default): no model call and no ledger entry; each outcome keeps the original call's record with the new solver time; a run made with the playbook or profiles is refused. Run from a release build. Exit 0, or 2 on a usage or load error. |
| `just eval-release <args>` | `atelier eval <args>` from `swift build --configuration release`, without the signed CLI (so not `pcc`): for the intent path, whose solver times are comparable only in release. Each argument reaches it as given. |
| `swift run atelier eval ledger [--verbose]` / `eval record-manual --model <name> --note <text>` | Print the budget ledger (`ATELIER_DATA_DIR/evals/ledger.json`); count a call made by hand. |
| `swift run atelier capture --help` | Extract rooms from Vision Pro or RoomPlan captures, convert a tape-measure worksheet, compare, synthesize. |
| `swift run atelier capture magicplan <plan.xml\|folder> --output <dir> [--log] [--floor <name>]` | Import a MagicPlan `plan.xml` (`ARCHITECTURE.md`, "MagicPlan import"): writes `<room-id>.room.json` for each room found that validates, and prints each room's problems, warnings, gaps, unconfirmed values and MagicPlan's proposals; exit 1 when the import fails, 2 on an unknown floor. `capture synthesize-magicplan --room <fixture>… --output <folder> [--traps]` writes a made-up `plan.xml` of fixture rooms. |
| `ATELIER_MAGICPLAN_ORACLE_PLAN=<plan.xml or its folder> swift test --filter OwnersPlanTests` | The owner's check of the importer against their own MagicPlan plan (decision 359); skipped when the variable is unset. `ATELIER_MAGICPLAN_ORACLE_PROBLEMS=<n>` also checks how many rooms do not validate. It prints only room types, floor positions and differences. |
| `just mac-app` | Generate `Apps/AtelierMac/AtelierMac.xcodeproj` and build Drawing Room, the studio app (`com.buffaloak.Atelier.Studio`, team `2T9N6267MP`, not sandboxed, the playbook as a resource), in release with `-allowProvisioningUpdates` into its own derived data, `Apps/AtelierMac/build/` (gitignored), and print the app bundle's path, `Apps/AtelierMac/build/Build/Products/Release/Drawing Room.app`. Not part of `just check`: `swift test` compiles the views (decision 255). |
| `just mac-app-shots` | Build the app, open the made-up fixture house in it (`--fixture-house build/studio-house`) many times, and write the window each time with `--screenshot`, which waits for the evaluations, writes the PNG and quits, or after 180 s writes what it has, says where it was stuck and exits 3 (decision 378); no launch reads or writes saved window state (decision 387); no screen-recording permission needed. It writes to `build/screenshots/`: `living-rect.png` (`good` with `no-lamps` as the reference), `living-rect-no-sidebar.png` (the same with `--hide-sidebar`), `living-rect-edited.png` (after `--move armchair-1@3.35,0.75`), `living-rect-invalid.png` (`chair-in-door-swing`), `living-rect-dragging.png` (mid-drag, `--drag armchair-1@3.35,0.75`), `living-rect-improve.png` (`no-lamps` with `--improve`, the improve sheet over the window), `living-rect-compare.png` (`--compare-all --rule primaryWalkway`), `living-l-shaped-style.png` (`style-classical-symmetry` with `style-none` as the reference, the style fit section open), `living-rect-room-type.png` (`--room-type unspecified`, the sidebar and the Room section reading "Not set"), `living-rect-pieces.png` (the sidebar's PIECES section), `living-rect-piece-sheet.png` (`--edit-piece grand-sofa`), `living-rect-piece-sheet-no-sidebar.png` (the same with `--hide-sidebar`: the sheet shows with the sidebar hidden), `living-rect-piece-proposal.png` (`--piece-proposal Fixtures/pieces/sample-proposal.json`, a made-up proposal's fields marked, no model call), `living-rect-piece-chosen.png` (`--set-piece sofa-1=harbor-sofa`, the inspector's Piece row and the sidebar's "In living-rect"), `living-rect-piece-picker.png` (`--piece-picker sofa-1`, every cell checked), `living-rect-add-lamp.png` (`--add tableLamp@1.4,3.2`, a lamp on the coffee table) and `living-rect-add-wall-art.png` (`--add wallArt@1.8,4.8`, art on the wall over the sofa), and three of the style gallery over `style-japandi` with `ATELIER_DATA_DIR` under `build/`, never the owner's photos: `living-rect-style-gallery.png` (made-up images `Tools/SampleStylePhotos` draws), `living-rect-style-gallery-other.png` (the same with `--room-type other`, labeled "Living room photos") and `living-rect-style-gallery-empty.png` (no library: placeholders and the folder line). Then six of the import mode, over a made-up MagicPlan `plan.xml` of `living-rect` and `bedroom-rect` with the real file's traps (`capture synthesize-magicplan --traps`) and a made-up Vision Pro capture of `living-l-shaped`, both under `build/import-shot/`: `import-found.png` (`--import`, the rooms found by floor), `import-checklist.png` (`--add-found 0=Made-up-Living`, its checklist), `import-door.png` (`--answer-row door-1`, the door editor on MagicPlan's proposal with its swing drawn), `import-measure.png` (the hall's ceiling, the floor's, To Measure), `import-problem.png` (`--select-found 4`, the laundry whose window rises above its ceiling, Add off) and `import-capture.png` (the capture added). `--annotate <slug>` shows a house room's checklist; `--preview-swing` draws a door's swing in place of the editor's. Then the designer, over the made-up script `Fixtures/studio/design-script.json` (`--design-script`, no model call and no ledger entry) with `ATELIER_DATA_DIR` under `build/` and `TZ=America/Los_Angeles`: `living-rect-designer.png` (`--designer-sheet` over `style-japandi`, three styles checked, the model with its billing and the Model Calls section), `living-rect-designing.png` (`--design` with four styles at `--now 2026-12-05T22:32:00Z`: a card held asking the model, `japandi-20261205-1432` saved, `none-20261205-1432` repaired and a failed card) `living-rect-designed.png` (two styles, both new layouts in the strip with Core's scores) and `living-rect-critique.png` (`--critique good,no-lamps,style-japandi --critique-result`: the choice `style-japandi-critic-20261205-1432`, one round of reviews with Core's scores, the made-up rationale under "The critic's words"). Look at the PNGs after UI work. |
| `just capture-apps` | Generate `Spikes/M1Capture/M1Capture.xcodeproj` and build both capture apps for a generic visionOS and iOS device (output in `Spikes/M1Capture/build`). |
| `just install-capture <vision\|phone>` | Build one capture app with the current time in seconds since 1970 (`date +%s`) as its build number, then install (not launch) it on the owner's device, which upgrades it in place and keeps its captures, and check the device lists that build. The device identifier, the UDID from the Identifier column of `xcrun devicectl list devices`, comes from `ATELIER_VISION_DEVICE` / `ATELIER_PHONE_DEVICE` or the gitignored `.atelier-devices`; never commit one. The device must be unlocked at the end. |

## Architecture rules

- `AtelierCore` imports Foundation only, plus CoreGraphics, CoreText and ImageIO inside `#if canImport(…)` for the PNG rasterizer, and Yams in `Playbook/FrontMatter.swift` only, to read YAML front matter. Never UIKit, AppKit, RealityKit, ARKit, USDKit or FoundationModels.
- `AtelierStudio` imports Foundation, `AtelierCore` and `Synchronization` only; SwiftUI and AppKit live in `AtelierStudioUI` and `Apps/AtelierMac`.
- One coordinate frame everywhere, with no conversions: right-handed, Y up, meters, floor at y = 0. In plan view +x points right and **+z points down the page**. `yawDegrees` is counterclockwise as seen from above, in [0, 360); an item's front is its local +z, so yaw 0 faces +z and yaw 90 faces +x. `Vec2(x: 0, z: 1).rotated(byDegrees: 90)` is `(1, 0)`.
- Because +z points down the page, "counterclockwise as seen from above" is a **negative** shoelace sum over (x, z), and `Vec2.cross` is negative for a counterclockwise turn.
- Models never measure. Every number a model sees is computed by Core, and every number a model returns is re-measured by Core.
- No private data in git. The repo may become public: fixtures are made up, and real scans, camera frames, eval runs and ratings live under `ATELIER_DATA_DIR` (default `~/Library/Application Support/Atelier`).
- Meters and degrees in every contract and computation. Feet and inches only in text shown to a person.
- Dependencies: `swift-argument-parser`, `ClaudeForFoundationModels` (pinned exactly) and Yams (pinned exactly, a dependency of `AtelierCore` alone, for YAML front matter). Ask before adding anything else.
- Unit tests never call a real model: they use `ScriptedLanguageModel`, inject a `SubprocessRunning`, or point `ATELIER_CLAUDE_PATH` or `ATELIER_CODEX_PATH` at a stand-in CLI, a shell script the test writes. The CLI-backed models honor `ATELIER_CLAUDE_PATH` and `ATELIER_CODEX_PATH`, and never read a CLI's stored credentials.

## Code quality

- Swift 6 language mode with strict concurrency; every public type is `Sendable`.
- `swift format` with the checked-in `.swift-format` (120 columns, 4-space indent). Never disable a lint rule silently; raise noisy rules with the owner.
- American English in identifiers, comments, docs, fixtures and commit messages.
- Long-form flags in every shell command written into a file.

## Testing

- Swift Testing (`import Testing`, `@Test`, `#expect`), not XCTest.
- `swift test --filter <name>` while iterating; `just check` before every commit.
- The solver's property tests over the fixture intents (`SolverIntentTests`) solve three intents with small options in a debug build and all sixteen with the default options in a release build; after changing the solver, the proposer, the rules or an intent, run `just solver-targets` as well.
- Keep the test process inside the width `just test` gives it, so the machine keeps free cores: with every core busy, the rest of the desktop queues behind the tests and the load average passed 170 on a 12-core Mac. A test's own parallel work (a task group, `concurrentPerform`, `RepairOptions.parallel`) is for testing that parallel path only; to spread heavy work, split it into test cases (`@Test(arguments:)`), which run within the width. A bare `swift test` has no width limit; for a full run, prefer `just test`.
- Fixture rooms under `Fixtures/rooms/` and layouts under `Fixtures/layouts/` are made up and hand-authored, with coordinates to a few decimals and furniture sizes inside `FurnitureKind.typicalSize`. A broken variant breaks one thing on purpose; its `rationale` says what. The `style-*` samples are the exception: the solver's best layout for a case's intent under each shipped profile and none, seed 1, positions rounded to the millimeter, each hard-valid and naming its profile in `provenance.profileID` (decision 284).
- `goldenReportsMatch` compares every fixture layout's report with `Fixtures/expected/`. A golden holds the header, one line per rule summary (a short string, "frontIsOpen: fail 0.125, 4 findings, 2 failing"; decision 295) and one line per finding that did not pass, without overlays (`goldenText` in the test support); `atelier check --json` prints a full report. `goldenReportsAreSmall` keeps the golden reports (`*.report.json`) under 400 KB (decision 284). After an intended change to a rule or a fixture, rewrite the goldens with `ATELIER_UPDATE_GOLDENS=1 swift test --filter goldenReportsMatch` and review the diff before committing. `goldenSVGsMatch` does the same for the plans of every `good` layout and three broken ones: `ATELIER_UPDATE_GOLDENS=1 swift test --filter goldenSVGsMatch`, then look at the changed plans before committing. `FixtureCatalog` finds `Fixtures/` through `ATELIER_FIXTURES_DIR` or by walking up from the current directory.

## Commits

- Conventional commits (`feat|fix|docs|style|refactor|test|chore|ci`, optional scope). A `commit-msg` hook prepends the gitmoji; never place one by hand.
- Hooks may not run in agent environments, so check the message format yourself.
- Never run `cz bump` locally, and never create or edit `CHANGELOG.md` by hand.

## Decisions log

`docs/decisions.md` records every decision, numbered in the order made. Read the entries that touch what you are changing before you change it, add an entry for every new decision at the end, and when an entry changes an earlier one, say so in both. Code, docs and tests cite entries by number.
