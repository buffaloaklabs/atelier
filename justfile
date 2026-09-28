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
check: lint test

# Regenerate the checked-in JSON Schemas under `schemas/`.
schema:
    @echo "The schema generator arrives with the JSON Schema task."

# Load, validate and evaluate every fixture.
fixtures:
    @echo "The fixtures command arrives with the CLI task."

# Render every fixture layout to SVG.
render-all:
    @echo "The plan renderer arrives with the renderer task."
