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
check: lint test schema-check

# Regenerate the checked-in JSON Schemas under `schemas/`.
schema:
    swift run atelier schema --output schemas

# Fail if the checked-in JSON Schemas are not what the code generates.
schema-check:
    swift run atelier schema --check schemas

# Load, validate and evaluate every fixture.
fixtures:
    @echo "The fixtures command arrives with the CLI task."

# Render every fixture layout to SVG.
render-all:
    @echo "The plan renderer arrives with the renderer task."
