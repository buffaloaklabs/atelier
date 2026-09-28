# Architecture

## Overview

Drawing Room lets a person design a room with an AI designer and review the result at true scale. The part that matters most is layout correctness: every design is checked by deterministic design rules, and a layout that breaks a hard rule is never shipped.

Models are advisory. They propose layouts, but `AtelierCore` measures everything — distances, clearances, rule results — and re-measures any number a model returns. The scanned room is geometric truth: nothing moves walls, doors, windows or the ceiling.

## Directory structure

```
Package.swift            SwiftPM manifest
Sources/AtelierCore/     Foundation-only core library
  Geometry/              Plan geometry: boxes, polygons, sectors, occupancy grid
  Units/                 Meters to feet and inches
  Contracts/             Room, layout, intent, edit and project contracts; validation
  Schema/                JSON Schema for every contract, and a validator
  Fixtures/              Locates fixture files by name
Sources/AtelierCLIKit/   ArgumentParser commands
Sources/atelier/         The `atelier` executable
Tests/                   Swift Testing suites for each library
Fixtures/rooms/          Eight made-up fixture rooms
schemas/                 Generated JSON Schemas, checked for currency by `just check`
Spikes/                  Earlier experiments, kept for reference
```

## Key design decisions

- **One coordinate frame.** Core, the model-facing types and RealityKit share one frame: right-handed, Y up, meters. In plan view +x points right and +z points down the page, and yaw is counterclockwise as seen from above. There is no conversion layer to get wrong.
- **Core imports Foundation only.** It builds and tests with `swift test` on macOS, and the same code runs on visionOS and iOS.
- **Validation normalizes what it safely can and reports the rest.** A clockwise outline, a repeated closing vertex or a collinear vertex is fixed on load; anything else wrong comes back as a list of issues with JSON Pointer paths, all at once.
- **Typed contracts in meters.** Stages talk through `Codable` contracts with JSON Schemas and made-up fixtures. The schemas are generated from Swift, so they cannot drift from the types; they document the file formats and check fixtures, and models get `@Generable` wire types instead. Feet and inches appear only in text shown to a person.

## Data flow

A room (from a scan or a hand-authored fixture) and a layout (from a designer, a solver or the user) go into Core, which validates them and evaluates the design rules. The CLI prints the result.
