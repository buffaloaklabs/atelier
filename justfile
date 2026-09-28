# Atelier task runner. Run `just` or `just help` to list recipes.

# List the available recipes.
help:
    @just --list

# Lint Swift sources without changing them.
lint:
    xcrun swift format lint --strict --recursive Sources Tests

# Format Swift sources in place.
format:
    xcrun swift format format --in-place --recursive Sources Tests

# Run the unit tests.
test:
    swift test

# Everything that must pass before a commit.
check: lint test schema-check fixtures

# Regenerate the checked-in JSON Schemas under `schemas/`.
schema:
    swift run atelier schema --output schemas

# Fail if the checked-in JSON Schemas are not what the code generates.
schema-check:
    swift run atelier schema --check schemas

# Load, validate and evaluate every fixture.
fixtures:
    swift run atelier fixtures

# Render every fixture room and layout, with its rule report, to SVG and PNG under `build/plans/`.
render-all:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    swift build --product atelier
    atelier="$(swift build --show-bin-path)/atelier"
    for room_file in Fixtures/rooms/*.room.json; do
        room="$(basename "$room_file" .room.json)"
        for format in svg png; do
            "$atelier" render "$room" --output "build/plans/$room/room.$format"
        done
        for layout_file in Fixtures/layouts/"$room"/*.layout.json; do
            [ -e "$layout_file" ] || continue
            variant="$(basename "$layout_file" .layout.json)"
            for format in svg png; do
                "$atelier" render "$room" "$variant" --report --output "build/plans/$room/$variant.$format"
            done
        done
    done
