# Drawing Room

Drawing Room (codename Atelier) is a personal tool for designing room layouts that are checked by deterministic design rules.

This repo holds the Swift package: `AtelierCore`, a Foundation-only library for plan geometry and room contracts, and the `atelier` command-line tool built on it.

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
```

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `ATELIER_FIXTURES_DIR` | `Fixtures/`, found by walking up from the current directory | Where the fixture rooms and layouts live. |
| `ATELIER_DATA_DIR` | `~/Library/Application Support/Atelier` | Where real scans, eval runs and ratings live. Nothing under it goes into git. |

## License

The owner has not chosen a license yet.
