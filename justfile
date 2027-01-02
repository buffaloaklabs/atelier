# Atelier task runner. Run `just` or `just help` to list recipes.

# List the available recipes.
help:
    @just --list

# Lint Swift sources without changing them.
lint:
    xcrun swift format lint --strict --recursive Sources Tests Spikes/M1Capture/VisionCapture Spikes/M1Capture/PhoneCapture Spikes/M1Capture/Shared Apps/AtelierMac/Sources Apps/AtelierVision/Sources Apps/AtelierPhone/Sources

# Format Swift sources in place.
format:
    xcrun swift format format --in-place --recursive Sources Tests Spikes/M1Capture/VisionCapture Spikes/M1Capture/PhoneCapture Spikes/M1Capture/Shared Apps/AtelierMac/Sources Apps/AtelierVision/Sources Apps/AtelierPhone/Sources

# Run the unit tests, at most two thirds of the cores' worth at once (`ATELIER_TEST_WIDTH` sets another number), so
# the rest of the machine keeps some cores. With every core busy, the load average climbs far past the core count.
test:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    width="${ATELIER_TEST_WIDTH:-$(( $(getconf _NPROCESSORS_ONLN) * 2 / 3 ))}"
    if [ "$width" -lt 1 ]; then width=1; fi
    SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH="$width" swift test

# Solve every fixture intent with the default options in a release build and check the solver's targets: at least one
# valid layout, the best scoring at least 0.80 and the case's minimum, and under 5 seconds, measured one intent at a
# time in a process of its own (a time under 5 seconds counts at any load; one over it is solved again for up to two
# minutes while the load average is 10 or more, then fails). Then the solver's property tests over all sixteen, and its tests under design profiles
# (`SolverProfileTests`, whose byte-identity test checks all sixteen with no profile) and Improve's search at its standard
# budget (`LayoutImproverReleaseTests`) and the canvas grid's cost a frame (`GridCostTests`), in a second process.
solver-targets:
    swift build --configuration release -Xswiftc -enable-testing --build-tests
    ATELIER_SOLVER_TARGETS=1 swift test --configuration release -Xswiftc -enable-testing --skip-build --filter solvesEveryFixtureIntent
    ATELIER_FIELD_REFERENCE_ALL=1 swift test --configuration release -Xswiftc -enable-testing --skip-build --filter 'SolverIntentTests|SolverProfileTests|SolverProfilePinTests|LookaheadTests|FasterFieldTests|LayoutImproverReleaseTests|GridCostTests|AlternativeResolutionTests' --skip solvesEveryFixtureIntent

# Everything that must pass at the end of each phase of a plan and before a branch is merged (decision 470).
check: lint test schema-check fixtures

# The tests matching the filter (a `swift test --filter` pattern for the area touched) run within the width `test` uses.
# Before each commit: lint, the schema check, and the tests for the area touched (decision 470).
[positional-arguments]
quick-check filter:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    just lint
    just schema-check
    width="${ATELIER_TEST_WIDTH:-$(( $(getconf _NPROCESSORS_ONLN) * 2 / 3 ))}"
    if [ "$width" -lt 1 ]; then width=1; fi
    SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH="$width" swift test --filter "$1"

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

# Render every golden case in the blueprint look, with its rule report, as PNGs in light and dark under
# `build/plans/blueprint/` (decision 405).
render-blueprint:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    swift build --product atelier
    atelier="$(swift build --show-bin-path)/atelier"
    for golden in Fixtures/expected/*/*.blueprint.svg; do
        room="$(basename "$(dirname "$golden")")"
        variant="$(basename "$golden" .blueprint.svg)"
        for theme in light dark; do
            "$atelier" render "$room" "$variant" --report --look blueprint --theme "$theme" --output "build/plans/blueprint/$room/$variant-$theme.png"
        done
    done

# Generate and build the signed CLI, which Private Cloud Compute needs, and print the path of its executable.
signed-cli:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    xcodegen generate --spec Tools/AtelierSignedCLI/project.yml >&2
    xcodebuild -project Tools/AtelierSignedCLI/AtelierSignedCLI.xcodeproj -scheme AtelierSignedCLI -configuration Release -destination 'platform=macOS' -derivedDataPath Tools/AtelierSignedCLI/build -allowProvisioningUpdates -quiet build >&2
    echo "$PWD/Tools/AtelierSignedCLI/build/Build/Products/Release/AtelierSignedCLI.app/Contents/MacOS/AtelierSignedCLI"

# Generate and build the signed Mac app, Drawing Room, and print the path of the app bundle.
mac-app:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    xcodegen generate --spec Apps/AtelierMac/project.yml >&2
    # A fresh build number each build, so iCloud Drive rereads the container's name and icon (decision 811).
    build_number=$(date +%s)
    xcodebuild -project Apps/AtelierMac/AtelierMac.xcodeproj -scheme AtelierMac -configuration Release -destination 'platform=macOS' -derivedDataPath Apps/AtelierMac/build -allowProvisioningUpdates -quiet CURRENT_PROJECT_VERSION="$build_number" build >&2
    app="$PWD/Apps/AtelierMac/build/Build/Products/Release/Drawing Room.app"
    # xcodebuild replaces the binary inside the bundle but leaves the bundle folder's date, so Finder shows a fresh build as old.
    touch "$app"
    echo "$app"

# Archive Drawing Room with the hardened runtime, export it with the team's Developer ID, and notarize it with the
# owner's `atelier-notary` keychain profile. The owner's to run for a release, not part of `just check` (decision 740).
# Build Drawing Room notarized for sharing, and print the path of the stapled app's `Drawing Room.zip`.
mac-app-release:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    out="$PWD/Apps/AtelierMac/build/release"
    rm -rf "$out"
    mkdir -p "$out"
    xcodegen generate --spec Apps/AtelierMac/project.yml >&2
    # The hardened runtime only here, as an override: `just mac-app`'s dev build keeps it off (decision 740).
    # A fresh build number each release, so each reads as a new build and iCloud Drive rereads the container (decision 811).
    build_number=$(date +%s)
    xcodebuild -project Apps/AtelierMac/AtelierMac.xcodeproj -scheme AtelierMac -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$out/derived" -archivePath "$out/Drawing Room.xcarchive" -allowProvisioningUpdates -quiet ENABLE_HARDENED_RUNTIME=YES CURRENT_PROJECT_VERSION="$build_number" archive >&2
    xcodebuild -exportArchive -archivePath "$out/Drawing Room.xcarchive" -exportOptionsPlist Apps/AtelierMac/ExportOptions.plist -exportPath "$out/export" -allowProvisioningUpdates >&2
    app="$out/export/Drawing Room.app"
    codesign --verify --deep --strict "$app" >&2
    ditto -c -k --keepParent "$app" "$out/submit.zip"
    echo "Submitting to Apple's notary service; this takes a few minutes." >&2
    xcrun notarytool submit "$out/submit.zip" --keychain-profile atelier-notary --wait --output-format json > "$out/submission.json" || true
    id="$(plutil -extract id raw -o - "$out/submission.json" 2>/dev/null || true)"
    status="$(plutil -extract status raw -o - "$out/submission.json" 2>/dev/null || true)"
    if [[ "$status" != "Accepted" ]]; then
        echo "Notarization failed (status: ${status:-none}, submission: ${id:-none})." >&2
        cat "$out/submission.json" >&2
        if [[ -n "$id" ]]; then
            xcrun notarytool log "$id" --keychain-profile atelier-notary >&2 || true
        fi
        exit 1
    fi
    xcrun stapler staple "$app" >&2
    xcrun stapler validate "$app" >&2
    rm "$out/submit.zip"
    ditto -c -k --keepParent "$app" "$out/Drawing Room.zip"
    echo "$out/Drawing Room.zip"

# Build the Mac app, open the made-up fixture house in it, and write screenshots to `build/screenshots/light/` and
# `dark/`, and three accessibility shots to `build/screenshots/accessibility/`.
mac-app-shots:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    app="$(just mac-app)"
    export ATELIER_FIXTURES_DIR="$PWD/Fixtures"
    house="$PWD/build/studio-house"
    shots="$PWD/build/screenshots"
    # One launch per shot, in the appearance of the pass (decision 404). No launch reads or leaves saved window state,
    # so one run killed with no window cannot leave every later launch with none (decision 387), and no argument is a
    # file to open, which would keep the window from opening (decision 388). A function keeps every argument's quoting,
    # and an environment set before a call reaches the launch. Every launch goes through `launch`, which gives one that
    # names no data directory an empty one of its own and refuses one outside `build/`, so none reaches the owner's; a
    # value set outside the recipe is dropped (decision 1802).
    unset ATELIER_DATA_DIR
    launch() {
        local file="$1"
        shift
        local data="${ATELIER_DATA_DIR:-}"
        if [ -z "$data" ]; then
            data="$PWD/build/shot-data"
            rm -r -f "${PWD:?}/build/shot-data"
        fi
        case "$data" in
            "$PWD/build/"*) ;;
            *) echo "mac-app-shots: $data is not under build/" >&2; exit 1 ;;
        esac
        mkdir -p "$data"
        ATELIER_DATA_DIR="$data" "$app/Contents/MacOS/Drawing Room" -ApplePersistenceIgnoreState YES -NSTreatUnknownArgumentsAsOpen NO "$@" --screenshot "$file"
    }
    shot() {
        local name="$1"
        shift
        launch "$shots/$appearance/$name.png" --appearance "$appearance" "$@"
    }
    # Setup that runs once. The style gallery reads made-up libraries under `build/`, never the owner's photos
    # (decision 289); the import reads a made-up MagicPlan plan.xml of two fixture rooms with the real file's traps and a
    # made-up Vision Pro capture, never the owner's (decision 363).
    rm -rf build/style-shot-data build/style-shot-empty build/import-shot
    swift Tools/SampleStylePhotos/main.swift "$PWD/build/style-shot-data/style-photos" >&2
    mkdir -p build/style-shot-empty
    swift run atelier capture synthesize-magicplan --room living-rect --room bedroom-rect --traps --output "$PWD/build/import-shot/magicplan" >&2
    swift run atelier capture synthesize --room living-l-shaped --source vision --noise standard --seed 1 --output "$PWD/build/import-shot/vision-capture.json" >&2
    # A made-up before and after plan of one room, for the room update's review (decision 1048).
    swift run atelier capture synthesize-magicplan --room living-rect --output "$PWD/build/import-shot/update-before" --after "$PWD/build/import-shot/update-after" >&2
    swift run atelier capture synthesize-magicplan --room living-rect --several-rooms --output "$PWD/build/import-shot/several-before" --after "$PWD/build/import-shot/several-after" >&2
    # A made-up suite before and after its closets change (decision 1466): one moves, one is deeper, one is gone, one new.
    swift run atelier capture synthesize-magicplan --closets --output "$PWD/build/import-shot/closets-before" --after "$PWD/build/import-shot/closets-after" >&2
    # The same suite with built-ins in its closets (decision 1819).
    swift run atelier capture synthesize-magicplan --closets --cabinets --output "$PWD/build/import-shot/closet-built-ins-before" --after "$PWD/build/import-shot/closet-built-ins-after" >&2
    # Made-up plans with cabinets (decision 1378): a dining room with a run, wall cabinets and an island, and a before
    # and after plan of a living room where one cabinet stays, one moves, one is gone and one is new.
    swift run atelier capture synthesize-magicplan --room dining-rect --cabinets --output "$PWD/build/import-shot/cabinets" >&2
    swift run atelier capture synthesize-magicplan --room living-rect --cabinets --output "$PWD/build/import-shot/cabinets-before" --after "$PWD/build/import-shot/cabinets-after" >&2
    # The taste shots' data directory, always empty: a launch with `--taste-script` keeps its made-up log elsewhere.
    rm -r -f "${PWD:?}/build/taste-shot"
    mkdir -p build/taste-shot
    # A made-up object capture: placeholder files that are not photos and a made-up chair of boxes as the phone's model,
    # turned and off center; a stand-in processor builds from it, so no launch runs photogrammetry (decision 428).
    rm -rf build/capture-shot
    swift run atelier pieces synthesize-capture --output "$PWD/build/capture-shot/Made-up Chair.objcap" --turn 90 >&2
    script="$PWD/Fixtures/studio/design-script.json"
    brief="A reading corner by the window, and movies at night."
    for appearance in light dark; do
        mkdir -p "$shots/$appearance"
        # Each pass starts from fresh data directories: a designer run records itself in its own.
        rm -rf build/designer-shot-data build/send-shot-data build/empty-house-shot
        mkdir -p build/designer-shot-data build/send-shot-data build/empty-house-shot
        shot living-rect --fixture-house "$house" --room living-rect --layout good --reference no-lamps
        shot living-rect-no-sidebar --fixture-house "$house" --room living-rect --layout good --reference no-lamps --hide-sidebar
        # The sidebar hidden and shown again once the window has drawn (decision 416).
        shot living-rect-reshown --fixture-house "$house" --room living-rect --layout good --reference no-lamps --reshow-sidebar
        # Rename House over the fixture house (decision 417).
        shot living-rect-rename-house --fixture-house "$house" --room living-rect --layout good --reference no-lamps --rename-house
        shot living-rect-edited --fixture-house "$house" --room living-rect --layout good --reference no-lamps --move armchair-1@3.35,0.75
        shot living-rect-invalid --fixture-house "$house" --room living-rect --layout chair-in-door-swing
        shot living-rect-dragging --fixture-house "$house" --room living-rect --layout good --reference no-lamps --drag armchair-1@3.35,0.75
        shot living-rect-improve --fixture-house "$house" --room living-rect --layout no-lamps --improve
        # Several items selected (decision 624): the inspector's summary, and a drag moving two together.
        shot living-rect-multi-select --fixture-house "$house" --room living-rect --layout good --select-items sofa-1,coffee-table-1,armchair-1
        shot living-rect-select-rectangle --fixture-house "$house" --room living-rect --layout good --select-rectangle 1.3,1.2:3.6,3.8
        shot living-rect-new-layout --fixture-house "$house" --room living-rect --layout good --new-layout
        # A layout deleted into a stand-in Trash and brought back (decision 2096).
        shot living-rect-delete-layout --fixture-house "$house" --room living-rect --layout good --delete-layout no-lamps@ask
        shot living-rect-deleted-layout --fixture-house "$house" --room living-rect --layout good --delete-layout no-lamps@deleted
        shot living-rect-restore-layout-menu --fixture-house "$house" --room living-rect --layout good --delete-layout no-lamps@put-back
        shot living-rect-restore-layout --fixture-house "$house" --room living-rect --layout good --delete-layout no-lamps@restore
        shot living-rect-rename-layout --fixture-house "$house" --room living-rect --layout good --rename-layout
        shot living-rect-about-room --fixture-house "$house" --room living-rect --layout good --about-room "A reading room for two adults and a large dog. Nothing breakable within the dog's reach."
        shot living-rect-group-drag --fixture-house "$house" --room living-rect --layout good --select-items armchair-1,side-table-1 --drag armchair-1@3.35,2.5
        # One piece on another (decisions 1830 to 1838): a stack of three on the plan, the inspector's Stands on row, a drag
        # and a sidebar piece with Option held, and the stack in 3D.
        shot living-rect-stack --fixture-house "$house" --room living-rect --layout good --stand side-table-1=coffee-table-1
        shot living-rect-stack-inspector --fixture-house "$house" --room living-rect --layout good --stand plant-1=coffee-table-1 --select-item plant-1 --show-selected
        shot living-rect-stack-drag --fixture-house "$house" --room living-rect --layout good --drag plant-1@1.8,3.2 --option-key
        shot living-rect-stack-hover --fixture-house "$house" --room living-rect --layout good --hover-piece paper-shade-lamp@1.8,3.2 --option-key
        shot living-rect-stack-3d --fixture-house "$house" --room living-rect --layout good --stand side-table-1=coffee-table-1 --show-3d
        # A cushion on a seat (decisions 1871 to 1877): the sofa on the plan with the inspector's Seat row, and the reading
        # chair in 3D, where the near wall hides the sofa.
        shot living-rect-cushion --fixture-house "$house" --room living-rect --layout good --add-cushion sofa-1 --select-item sofa-1 --show-selected
        shot living-rect-cushion-3d --fixture-house "$house" --room living-rect --layout good --add-cushion reading-chair-1 --show-3d
        # A lamp on a run of base cabinets (decision 1843): added by a click over the run, on the plan with the inspector and
        # in 3D, and the plant dragged onto the island with Option held.
        shot dining-counter-lamp --fixture-house "$house" --room dining-cabinets --layout good --add tableLamp@0.3,2.0
        shot dining-counter-lamp-3d --fixture-house "$house" --room dining-cabinets --layout good --add tableLamp@0.3,2.0 --show-3d
        shot dining-counter-drag --fixture-house "$house" --room dining-cabinets --layout good --drag plant-1@2.13,1.5 --option-key
        shot living-rect-compare --fixture-house "$house" --room living-rect --layout good --compare-all --rule primaryWalkway
        shot living-l-shaped-style --fixture-house "$house" --room living-l-shaped --layout style-classical-symmetry --reference style-none
        shot living-rect-room-type --fixture-house "$house" --room living-rect --layout good --room-type unspecified
        # Floor and wall finishes (decision 768): the inspector's rows, the walls' sheet with wall-4 highlighted, and
        # the layout's proposed walls, over made-up finishes.
        shot living-rect-finishes --fixture-house "$house" --room living-rect --layout good --finishes "$PWD/Fixtures/studio/finishes.json"
        shot living-rect-finish-sheet --fixture-house "$house" --room living-rect --layout good --finishes "$PWD/Fixtures/studio/finishes.json" --finish-sheet walls@wall-4
        # A made-up paint color's page read into the walls' form through a stand-in loader (decision 838).
        shot living-rect-finish-sheet-paint-link --fixture-house "$house" --room living-rect --layout good --finishes "$PWD/Fixtures/studio/finishes.json" --finish-sheet walls --paint-page "$PWD/Fixtures/listings/pages/paint-labeled.page.json"
        # A made-up Nix reading read into the walls' form through a stand-in text reader (decision 859).
        shot living-rect-finish-sheet-nix --fixture-house "$house" --room living-rect --layout good --finishes "$PWD/Fixtures/studio/finishes.json" --finish-sheet walls --nix-reading "$PWD/Fixtures/studio/nix-reading.txt"
        # A save that was not written, over made-up values (decision 1848): the room's folder locked for the moment, then
        # the same wall finished first by another writer.
        shot living-rect-finish-sheet-refused --fixture-house "$house" --room living-rect --layout good --finishes "$PWD/Fixtures/studio/finishes.json" --finish-sheet walls@wall-4 --save-sheet refused
        shot living-rect-finish-sheet-changed --fixture-house "$house" --room living-rect --layout good --finishes "$PWD/Fixtures/studio/finishes.json" --finish-sheet walls@wall-4 --save-sheet changed
        shot dining-cabinets-finish-sheet-changed --fixture-house "$house" --room dining-cabinets --layout good --finish-sheet built-ins@baseCabinet-1 --save-sheet changed
        shot living-rect-proposed-finishes --fixture-house "$house" --room living-rect --layout good --finishes "$PWD/Fixtures/studio/finishes.json" --finish-sheet proposed-walls@wall-3
        # Window coverings (decisions 888 and 889): the inspector's rows, the room's sheet with the made-up catalog's
        # matches, and a proposed covering's sheet with the style note under Japandi.
        shot living-rect-coverings --fixture-house "$house" --room living-rect --layout style-japandi --coverings "$PWD/Fixtures/studio/coverings.json"
        shot living-rect-covering-sheet --fixture-house "$house" --room living-rect --layout style-japandi --coverings "$PWD/Fixtures/studio/coverings.json" --covering-catalog "$PWD/Fixtures/coverings" --covering-sheet window-1
        shot living-rect-covering-browse --fixture-house "$house" --room living-rect --layout style-japandi --coverings "$PWD/Fixtures/studio/coverings.json" --covering-catalog "$PWD/Fixtures/coverings" --covering-sheet window-1 --browse-coverings ""
        shot living-rect-covering-sheet-refused --fixture-house "$house" --room living-rect --layout style-japandi --coverings "$PWD/Fixtures/studio/coverings.json" --covering-catalog "$PWD/Fixtures/coverings" --covering-sheet window-1 --save-sheet refused
        shot living-rect-covering-sheet-changed --fixture-house "$house" --room living-rect --layout style-japandi --coverings "$PWD/Fixtures/studio/coverings.json" --covering-catalog "$PWD/Fixtures/coverings" --covering-sheet proposed@window-1 --save-sheet changed
        shot living-rect-proposed-covering --fixture-house "$house" --room living-rect --layout style-japandi --coverings "$PWD/Fixtures/studio/coverings.json" --covering-catalog "$PWD/Fixtures/coverings" --covering-sheet proposed@window-1
        # Images on a wall and a rug (decision 829), drawn at launch by `SampleSurfaceImages`, never read from disk: the
        # rug's image on the canvas with the inspector's Image row, the rug piece's sheet, and the walls' sheet with
        # wall-4's image, the wall above the sheet.
        shot living-rect-rug-image --fixture-house "$house" --room living-rect --layout good --rug-image rug-1 --select-item rug-1
        shot living-rect-rug-piece-sheet --fixture-house "$house" --room living-rect --layout good --rug-image rug-1 --edit-piece made-up-rug
        shot living-rect-wall-image-sheet --fixture-house "$house" --room living-rect --layout good --wall-image wall-4 --finish-sheet walls@wall-4
        # Wall art as a picture (decision 1200): art added over the sofa, made the piece `made-up-art`, its sheet over
        # a made-up framed photo drawn by `MadeUpArtwork`, the crop proposed on the frame and the aspect note under it.
        shot living-rect-art-crop --fixture-house "$house" --room living-rect --layout good --add wallArt@1.8,4.8 --art-photo wall-art-1
        # Tiled surfaces (decision 1192): made-up wallpaper, tile and plank pages read into the finish sheet through a
        # stand-in loader, each swatch drawn by `MadeUpSwatches` and served with the pages' other images by a stand-in
        # transport, so no launch reaches an address; and the correction view over the planks' proposal and the straight tile's.
        pages="$PWD/Fixtures/listings/pages"
        shot living-rect-tile-wallpaper-sheet --fixture-house "$house" --room living-rect --layout good --finish-sheet walls --surface-page "$pages/surface-wallpaper-half-drop.page.json"
        shot living-rect-tile-floor-sheet --fixture-house "$house" --room living-rect --layout good --finish-sheet floor --surface-page "$pages/surface-tile-floor.page.json"
        shot living-rect-plank-floor-sheet --fixture-house "$house" --room living-rect --layout good --finish-sheet floor --surface-page "$pages/surface-plank-floor.page.json"
        shot living-rect-tile-correction --fixture-house "$house" --room living-rect --layout good --finish-sheet floor --surface-page "$pages/surface-plank-floor.page.json" --tile-correction
        shot living-rect-tile-correction-straight --fixture-house "$house" --room living-rect --layout good --finish-sheet floor --surface-page "$pages/surface-tile-floor.page.json" --tile-correction
        # The views nearest the design boards: one hard failure and two soft with the chair selected; the owner's
        # dark screenshot; soft failures only.
        shot living-rect-board --fixture-house "$house" --room living-rect --layout chair-in-door-swing --select-item armchair-1
        # The selected item's fields in view: its size and typed yaw (decision 1398).
        shot living-rect-selected-item --fixture-house "$house" --room living-rect --layout chair-in-door-swing --select-item armchair-1 --show-selected
        # Ignored findings (decision 1415): the popover, the failure ignored with its group open and the chair tagged,
        # the chair 8 cm deeper in the swing so the failure is back, with another finding still ignored, that
        # layout's four counts on the score card, and Compare All's mark; `--now` dates the ignores.
        shot living-rect-ignore-popover --fixture-house "$house" --room living-rect --layout chair-in-door-swing --ignore-popover doorSwingClear
        TZ=America/Los_Angeles shot living-rect-ignored --fixture-house "$house" --room living-rect --layout chair-in-door-swing --ignore-finding 'doorSwingClear@we never use this door' --show-ignored --select-item armchair-1 --now 2026-12-21T20:00:00Z
        TZ=America/Los_Angeles shot living-rect-ignored-worse --fixture-house "$house" --room living-rect --layout chair-in-door-swing --ignore-finding 'doorSwingClear@we never use this door' --ignore-finding tvViewingDistance --show-ignored --select-item armchair-1 --move armchair-1@3.84,1.12 --now 2026-12-21T20:00:00Z
        TZ=America/Los_Angeles shot living-rect-ignored-counts --fixture-house "$house" --room living-rect --layout chair-in-door-swing --ignore-finding 'doorSwingClear@we never use this door' --ignore-finding tvViewingDistance --select-item armchair-1 --move armchair-1@3.84,1.12 --now 2026-12-21T20:00:00Z
        TZ=America/Los_Angeles shot living-rect-compare-ignored --fixture-house "$house" --room living-rect --layout chair-in-door-swing --ignore-finding doorSwingClear --compare-all --rule doorSwingClear --now 2026-12-21T20:00:00Z
        shot living-rect-good --fixture-house "$house" --room living-rect --layout good
        shot living-rect-soft --fixture-house "$house" --room living-rect --layout no-lamps
        # The pieces: the sidebar's section, a piece's sheet, and a made-up proposal's marks (no model call). The section's
        # thumbnails show a made-up textured chair drawn and a made-up rug image (decision 1395).
        shot living-rect-pieces --fixture-house "$house" --room living-rect --layout good --piece-model reading-lounge-chair --rug-image rug-1
        # The search field over the pieces (decision 1416).
        shot living-rect-piece-search --fixture-house "$house" --room living-rect --layout good --piece-search "harbor sofa"
        # The piece sheet draws the piece's model with its textures: a made-up textured chair attached at launch
        # (decision 682); the sheet without a model draws its placeholder.
        shot living-rect-piece-sheet --fixture-house "$house" --room living-rect --layout good --piece-model reading-lounge-chair --edit-piece reading-lounge-chair
        shot living-rect-piece-sheet-no-sidebar --fixture-house "$house" --room living-rect --layout good --edit-piece grand-sofa --hide-sidebar
        shot living-rect-piece-proposal --fixture-house "$house" --room living-rect --layout good --piece-proposal "$PWD/Fixtures/pieces/sample-proposal.json"
        # A piece chosen for sofa-1, and the picker over sofa-1 with every cell checked (decision 313).
        shot living-rect-piece-chosen --fixture-house "$house" --room living-rect --layout good --set-piece sofa-1=harbor-sofa
        shot living-rect-piece-picker --fixture-house "$house" --room living-rect --layout good --piece-picker sofa-1
        # Suggest… over sofa-1 in the Japandi layout from a made-up index, and a piece saved from a suggestion's import
        # offered with Use for sofa-1 in the sidebar (decisions 872 and 873); no launch reads the owner's index.
        shot living-rect-suggest --fixture-house "$house" --room living-rect --layout style-japandi --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --suggest sofa-1
        # The first suggestion's photo opened larger beside its row, drawn at launch (decision 1540).
        shot living-rect-suggest-photo --fixture-house "$house" --room living-rect --layout style-japandi --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --suggest sofa-1 --suggest-photo
        # Three products marked Not Interested, and the list Show… opens to show any of them again (decision 2100).
        shot living-rect-suggest-not-interested --fixture-house "$house" --room living-rect --layout style-japandi --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --suggest sofa-1 --not-interested 3
        # Suggest… over rug-1: a made-up rug sold in six sizes, each only in its name, suggested at the size closest to
        # the item with that size's price and page, "6′ 0″ × 9′ 0″ · 1 of 6 sizes" (decisions 1140 and 1141).
        shot living-rect-suggest-rug-sizes --fixture-house "$house" --room living-rect --layout style-japandi --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --suggest rug-1
        shot living-rect-suggest-use-for --fixture-house "$house" --room living-rect --layout style-japandi --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --suggest-saved sofa-1=harbor-sofa
        # Suggest…'s Size unknown section open, one product's size being read from its page over the listing script's
        # page that never loads, and one sized earlier from its page listed with the sofas (decisions 980 to 986).
        shot living-rect-suggest-size-unknown --fixture-house "$house" --room living-rect --layout style-japandi --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --listing-script "$PWD/Fixtures/studio/listing-script-reading.json" --suggest sofa-1 --suggest-read-size MU-0102
        # The same section read on its own (decisions 1130 to 1132): the first product's page being read after the
        # script's made-up robots.txt allowed it, the page never loading, and the line and setting under the section;
        # the ranked list ends in the row counting the products still to find (decision 1144).
        shot living-rect-suggest-auto-read --fixture-house "$house" --room living-rect --layout style-japandi --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --listing-script "$PWD/Fixtures/studio/listing-script-auto-read.json" --suggest sofa-1 --suggest-auto-read
        # Products over the same index: every item of the layout with its product, the total and the credits, then the
        # total over a room budget with `example-furniture`'s credited chair EF-4 pinned to the two armchairs, and
        # Import All…'s question over scripted listing services that start nothing
        # (decision 1235). The data directory is under `build/`, where the shopping list goes.
        products_shot() {
            local name="$1"
            shift
            ATELIER_DATA_DIR="$PWD/build/products-shot-data" shot "$name" --fixture-house "$house" --room living-rect --layout good --products "$@"
        }
        rm -rf build/products-shot-data
        mkdir -p build/products-shot-data
        auto_read="$PWD/Fixtures/studio/listing-script-auto-read.json"
        products_shot living-rect-products --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json"
        products_shot living-rect-products-budget --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --catalogs-demo --pin-product armchair-1=example-furniture-ce148fd94c --room-budget 4000 --products-select armchair-1
        products_shot living-rect-products-import-all --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --listing-script "$auto_read" --products-import-all
        # Products marked Not Interested, listed from the footer with Show Again (decision 2100).
        products_shot living-rect-products-not-interested --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --not-interested 3
        # See the Room with These (decision 1891): the one question, each product offered a made-up generation, then the
        # room in 3D with the products in it, the page's free made-up model on those of its shape and boxes for the rest.
        products_shot living-rect-products-preview --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --listing-script "$PWD/Fixtures/studio/listing-script-offer.json" --products-preview ask
        products_shot living-rect-products-preview-room --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --listing-script "$PWD/Fixtures/studio/listing-script.json" --products-preview room
        # The same over a script that sends each product its own way (decision 1906): the question, a store's model of
        # another shape leading to the paid offer, then the panel with a product in each state and one product's item
        # selected.
        products_shot living-rect-products-preview-ask-states --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --listing-script "$PWD/Fixtures/studio/listing-script-preview-states.json" --products-preview ask
        products_shot living-rect-products-preview-states --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --listing-script "$PWD/Fixtures/studio/listing-script-preview-states.json" --products-preview states
        # With the made-up products of `products-script.json`: a table lamp whose resize is offered, a tree whose resize is
        # refused, and pendants with no size, the first being read over the script's page, which never loads.
        gaps="$PWD/Fixtures/studio/products-script.json"
        products_shot living-rect-products-resize --suggestion-script "$gaps" --products-select table-lamp-1
        products_shot living-rect-products-resize-refused --suggestion-script "$gaps" --products-select plant-1
        products_shot living-rect-products-size-unknown --suggestion-script "$gaps" --listing-script "$auto_read" --products-auto-read
        # Beside the two made-up plugins: `example-home`'s out-of-date sofa EH-1 pinned to the sofa, and
        # `example-furniture`'s credited chair EF-4 to the two armchairs; and the shopping list written.
        products_shot living-rect-products-pinned --suggestion-script "$gaps" --catalogs-demo --pin-product sofa-1=example-home-54ef0b304d --pin-product armchair-1=example-furniture-ce148fd94c --products-select sofa-1 --export-shopping-list
        # Settings' Catalogs pane over two made-up plugins installed in a temporary data directory (decision 954): the
        # installed plugins with their terms and what they still need, the install review of the sample plugin, the
        # removal question, and Suggest… crediting a source and marking an out-of-date catalog's products
        # (decisions 951 and 1868). Stand-ins replace the network, the login keychain and git, and the plugins sit in a temporary folder
        # under `build/`, so no launch reaches a real address or the owner's plugins.
        rm -rf build/catalogs-shot
        mkdir -p build/catalogs-shot
        ATELIER_DATA_DIR="$PWD/build/catalogs-shot" shot living-rect-catalogs --fixture-house "$house" --room living-rect --layout good --catalogs-demo --catalogs-pane
        ATELIER_DATA_DIR="$PWD/build/catalogs-shot" shot living-rect-catalogs-install --fixture-house "$house" --room living-rect --layout good --catalogs-demo --catalogs-pane --catalogs-install "$PWD/docs/plugins/samples/example-feed"
        ATELIER_DATA_DIR="$PWD/build/catalogs-shot" shot living-rect-catalogs-remove --fixture-house "$house" --room living-rect --layout good --catalogs-demo --catalogs-pane --catalogs-remove example-home
        # Update…'s review over a made-up version 1.1.0 of example-home written where it was installed from: what
        # changed, the products its new terms no longer let be stored, and a destructive Delete and Update (decision 1033).
        ATELIER_DATA_DIR="$PWD/build/catalogs-shot" shot living-rect-catalogs-update --fixture-house "$house" --room living-rect --layout good --catalogs-demo --catalogs-pane --catalogs-update example-home
        ATELIER_DATA_DIR="$PWD/build/catalogs-shot" shot living-rect-suggest-catalogs --fixture-house "$house" --room living-rect --layout good --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --catalogs-demo --suggest sofa-1
        # Delete Piece…'s confirmation over the piece chosen for sofa-1, which names where it stands (decision 665).
        shot living-rect-delete-piece --fixture-house "$house" --room living-rect --layout good --set-piece sofa-1=harbor-sofa --delete-piece harbor-sofa
        # Delete Room…'s confirmation over living-rect, which counts its layouts and says it goes to the Trash; nothing is
        # deleted (decision 722).
        shot living-rect-delete-room --fixture-house "$house" --room living-rect --layout good --delete-room living-rect
        # Import Capture…: processing, the failure with the phone's model offered, turning to the front, and the piece
        # sheet with the model pending (decision 427). `living-rect-piece-chosen` draws harbor-sofa's made-up outline.
        capture="$PWD/build/capture-shot/Made-up Chair.objcap"
        shot capture-processing --fixture-house "$house" --room living-rect --layout good --import-capture "$capture" --capture-processor processing
        shot capture-failed --fixture-house "$house" --room living-rect --layout good --import-capture "$capture" --capture-processor failing
        shot capture-placing --fixture-house "$house" --room living-rect --layout good --import-capture "$capture" --capture-processor done --capture-turn 270
        shot capture-piece-sheet --fixture-house "$house" --room living-rect --layout good --import-capture "$capture" --capture-processor done --capture-turn 270 --capture-continue
        # Add from Product Page… over made-up listing scripts: no page, download or generation is reached, the made-up
        # photos and models are drawn at launch, and the data directory is under `build/` (decision 451). Settings'
        # Generation pane is shown as a sheet, with a made-up key held in memory, never the Keychain.
        rm -rf build/listing-shot
        mkdir -p build/listing-shot
        listing="$PWD/Fixtures/studio/listing-script"
        product="https://shop.example.com/p/made-up-lounge-chair/"
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-reading --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-reading.json" --listing-url "$product" --listing-stop reading
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-page-model --fixture-house "$house" --room living-rect --layout good --listing-script "$listing.json" --listing-url "$product"
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-catalog-hit --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-cataloged.json" --listing-url "$product"
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-offer --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-offer.json" --listing-url "$product" --listing-stop offer
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-offer-page-model --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-offer-page-model.json" --listing-url "$product" --listing-stop offer
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-offer-own-photo --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-offer.json" --listing-url "$product" --listing-stop offer --listing-own-photo
        # A made-up photo of a chair, a side table and a plant, its parts and its reading the script's own (no Vision and
        # no model call): the box holding the made-up suggestion, then the photo prepared from it (decision 1336).
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-offer-instruction --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-offer-busy.json" --listing-url "$product" --listing-stop offer
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-offer-prepared --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-offer-busy.json" --listing-url "$product" --listing-stop prepared
        # The same photo edited by a stand-in editor, which only this script has, so the other shots show no edit button
        # (decision 1339); then other words typed, so the edit is offered back.
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-offer-edited --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-offer-edit.json" --listing-url "$product" --listing-stop edited
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-offer-edit-kept --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-offer-edit.json" --listing-url "$product" --listing-stop edit-kept
        # An edit paid for whose image could not be downloaded, offered again for nothing (decision 1791).
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-offer-edit-lost --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-offer-edit-lost.json" --listing-url "$product" --listing-stop edited
        # The edit waiting its turn behind a made-up one, in the sheet and in its row (decision 1341).
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-offer-edit-waiting --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-offer-edit.json" --listing-url "$product" --listing-stop edit-waiting
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-offer-hand --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-offer-hand.json" --listing-url "https://www.example.com/products/made-up-sectional?variant=900008&o.Legs=Walnut" --listing-stop offer
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-generating --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-offer.json" --listing-url "$product" --listing-stop generating
        # The page's fabric and walnut legs baked in the placing step, painted a made-up flat tint by the stand-in
        # finisher, with the catalog's model drawn small as "Before"; then the legs' finish turned off (decision 547).
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-finishes --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-placing-hand.json" --listing-url "https://www.example.com/products/made-up-sectional?variant=900008&o.Legs=Walnut" --listing-photo 3 --listing-stop placing
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-finishes-legs-off --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-placing-hand.json" --listing-url "https://www.example.com/products/made-up-sectional?variant=900008&o.Legs=Walnut" --listing-photo 3 --listing-stop placing --finish-off legs
        # Retry with Tripo…: its price asked, then the made-up retexture beside the stand-in finish (decision 568).
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-retexture-offer --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-placing-hand.json" --listing-url "https://www.example.com/products/made-up-sectional?variant=900008&o.Legs=Walnut" --listing-photo 3 --listing-stop retexture-offer
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-retexture-compare --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-placing-hand.json" --listing-url "https://www.example.com/products/made-up-sectional?variant=900008&o.Legs=Walnut" --listing-photo 3 --listing-stop retexture-compare
        # The same over textured models whose materials name their textures as a generated model's do: the placing
        # step and Retry with Tripo's comparison draw the textures, not a plain white (decision 680).
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-textured-placing --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-textured.json" --listing-url "https://www.example.com/products/made-up-sectional?variant=900008&o.Legs=Walnut" --listing-photo 3 --listing-stop placing
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-textured-compare --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-textured.json" --listing-url "https://www.example.com/products/made-up-sectional?variant=900008&o.Legs=Walnut" --listing-photo 3 --listing-stop retexture-compare
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-placing --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-generated.json" --listing-url "$product" --listing-stop placing
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-failed --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-blocked.json" --listing-url "$product" --listing-stop failed
        # Wall art from a made-up framed print's page (decision 1200): read as art by a made-up extraction, its second
        # photo the made-up framed print; the review with no model line or price, and Confirm Picture…'s crop.
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-wall-art-review --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-wall-art.json" --listing-url "https://shop.example.com/made-up-framed-print" --listing-stop review
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot listing-wall-art-crop --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-wall-art.json" --listing-url "https://shop.example.com/made-up-framed-print" --listing-stop art-crop
        # Several imports at once as rows, no sheet up: failed, ready to place, a photo to choose, generating and reading
        # (decision 616).
        ATELIER_DATA_DIR="$PWD/build/listing-shot" TZ=America/Los_Angeles shot listing-rows --fixture-house "$house" --room living-rect --layout good --listing-rows "$PWD/Fixtures/studio/listing-rows.json"
        # New Piece from a Photo…, with no page, over the same made-up scripts (decision 2105): its sheet, the offer of a
        # busy photo, the same photo again once its model is made, the finished model, the size asked for, and a rug.
        photo_shot() {
            local name="$1" script="$2"
            shift 2
            ATELIER_DATA_DIR="$PWD/build/listing-shot" shot "$name" --fixture-house "$house" --room living-rect --layout good --listing-script "$listing-$script.json" --photo-piece "$@"
        }
        photo_shot photo-piece-choose offer choose
        photo_shot photo-piece-offer offer-busy offer
        photo_shot photo-piece-made generated made
        photo_shot photo-piece-ready generated ready
        photo_shot photo-piece-size generated piece
        photo_shot photo-piece-rug generated rug
        ATELIER_DATA_DIR="$PWD/build/listing-shot" shot settings-generation --fixture-house "$house" --room living-rect --layout good --listing-script "$listing.json" --generation-settings
        # Settings' Accounts tab over the made-up Claude account a screenshot launch always reads (decision 1181).
        TZ=America/Los_Angeles shot living-rect-settings-accounts --fixture-house "$house" --room living-rect --layout good --account-settings
        # Send to Drawing Room's waiting list over made-up snapshots, each launch over a fresh copy because collecting
        # moves them: never the owner's inbox or queue (decisions 502 and 507).
        waiting_shot() {
            local name="$1"
            shift
            rm -rf build/waiting-shot
            mkdir -p build/waiting-shot/inbox
            cp Fixtures/listings/queue/*.json build/waiting-shot/inbox/
            ATELIER_DATA_DIR="$PWD/build/waiting-shot/data" TZ=America/Los_Angeles shot "$name" --fixture-house "$house" --room living-rect --layout good --listing-inbox "$PWD/build/waiting-shot/inbox" --now 2026-12-09T18:00:00Z "$@"
        }
        waiting_shot living-rect-waiting
        waiting_shot living-rect-waiting-opened --listing-script "$listing.json" --open-waiting 1
        waiting_shot living-rect-waiting-refused --listing-script "$listing.json" --open-waiting 2 --listing-stop failed
        # A made-up wallpaper page sent from Safari, used as the walls' image from its row (decisions 1191 and 1192),
        # its swatches from the same stand-in transport, over a fresh inbox of that page alone.
        rm -rf build/waiting-shot
        mkdir -p build/waiting-shot/inbox
        cp Fixtures/listings/surface-queue/*.json build/waiting-shot/inbox/
        ATELIER_DATA_DIR="$PWD/build/waiting-shot/data" TZ=America/Los_Angeles shot living-rect-sent-surface-sheet --fixture-house "$house" --room living-rect --layout good --listing-inbox "$PWD/build/waiting-shot/inbox" --now 2026-12-09T18:00:00Z --use-sent-page 0
        # Items added by a click: a lamp on the coffee table and art on the wall over the sofa (decision 314).
        shot living-rect-add-lamp --fixture-house "$house" --room living-rect --layout good --add tableLamp@1.4,3.2
        shot living-rect-add-wall-art --fixture-house "$house" --room living-rect --layout good --add wallArt@1.8,4.8
        # A piece from the sidebar (decisions 490 to 494): dragged over open floor (its footprint at the pointer),
        # dropped there, dragged over the sofa (the sofa outlined), dropped on the sofa, and added by Add to Room.
        shot living-rect-hover-piece --fixture-house "$house" --room living-rect --layout good --hover-piece reading-lounge-chair@3.6,2.2
        shot living-rect-drop-piece --fixture-house "$house" --room living-rect --layout good --drop-piece reading-lounge-chair@3.6,2.2
        shot living-rect-hover-piece-on-item --fixture-house "$house" --room living-rect --layout good --hover-piece harbor-sofa@1.8,4.4
        shot living-rect-drop-piece-on-item --fixture-house "$house" --room living-rect --layout good --drop-piece harbor-sofa@1.8,4.4
        shot living-rect-add-to-room --fixture-house "$house" --room living-rect --layout no-lamps --add-to-room paper-shade-lamp
        ATELIER_DATA_DIR="$PWD/build/style-shot-data" shot living-rect-style-gallery --fixture-house "$house" --room living-rect --layout style-japandi --style-gallery
        ATELIER_DATA_DIR="$PWD/build/style-shot-data" shot living-rect-style-gallery-other --fixture-house "$house" --room living-rect --layout style-japandi --room-type other --style-gallery
        ATELIER_DATA_DIR="$PWD/build/style-shot-empty" shot living-rect-style-gallery-empty --fixture-house "$house" --room living-rect --layout style-japandi --style-gallery
        # The room's style from its pieces over made-up readings, no model call (decision 1068): the gallery's badge, the
        # piece sheet's Style row and the designer sheet's mark.
        pieces="$PWD/Fixtures/studio/piece-styles.json"
        ATELIER_DATA_DIR="$PWD/build/style-shot-data" shot living-rect-piece-styles-gallery --fixture-house "$house" --room living-rect --layout good --piece-styles "$pieces" --style-gallery
        shot living-rect-piece-style-sheet --fixture-house "$house" --room living-rect --layout good --piece-styles "$pieces" --edit-piece harbor-sofa
        # Judge Styles of All Pieces… over a stand-in judge whose calls never answer, no model call (decision 1396).
        ATELIER_DATA_DIR="$PWD/build/style-shot-data" shot living-rect-judge-all-styles --fixture-house "$house" --room living-rect --layout good --piece-styles "$pieces" --piece-model reading-lounge-chair --judge-all-styles ask
        ATELIER_DATA_DIR="$PWD/build/style-shot-data" shot living-rect-judging-styles --fixture-house "$house" --room living-rect --layout good --piece-styles "$pieces" --piece-model reading-lounge-chair --judge-all-styles judging
        # The stars and Settings' Taste tab over a made-up taste log, which each launch installs in a temporary folder of
        # its own (decision 1251): a rating of the layout as it is, one of a layout edited since, the Stars row of Compare
        # All, and the tab from its top, from its end, and from its end with Not proposed unfolded.
        taste="$PWD/Fixtures/studio/taste-script.json"
        ATELIER_DATA_DIR="$PWD/build/taste-shot" shot living-rect-rated --fixture-house "$house" --room living-rect --layout good --taste-script "$taste"
        ATELIER_DATA_DIR="$PWD/build/taste-shot" shot living-rect-rated-stale --fixture-house "$house" --room living-rect --layout no-lamps --taste-script "$taste"
        ATELIER_DATA_DIR="$PWD/build/taste-shot" shot living-rect-compare-stars --fixture-house "$house" --room living-rect --layout no-lamps --taste-script "$taste" --compare-all
        ATELIER_DATA_DIR="$PWD/build/taste-shot" TZ=America/Los_Angeles shot living-rect-taste --fixture-house "$house" --room living-rect --layout good --taste-script "$taste" --taste-pane
        ATELIER_DATA_DIR="$PWD/build/taste-shot" TZ=America/Los_Angeles shot living-rect-taste-accepted --fixture-house "$house" --room living-rect --layout good --taste-script "$taste" --taste-pane --taste-pane-section accepted
        ATELIER_DATA_DIR="$PWD/build/taste-shot" TZ=America/Los_Angeles shot living-rect-taste-not-proposed --fixture-house "$house" --room living-rect --layout good --taste-script "$taste" --taste-pane --taste-pane-section not-proposed
        # Designer runs and critiques replay a made-up script: no model call, no ledger entry (decision 377). The data
        # directory is under `build/`, so no personal profile of the owner's reaches the style list, and the time zone
        # is fixed, so the names read `…-1432`.
        ATELIER_DATA_DIR="$PWD/build/designer-shot-data" TZ=America/Los_Angeles shot living-rect-designer --fixture-house "$house" --room living-rect --layout style-japandi --design-script "$script" --designer-sheet --design-brief "$brief" --design-styles japandi,mid-century-modern,none
        # The same with no brief: its example and the line under it (decision 704).
        ATELIER_DATA_DIR="$PWD/build/designer-shot-data" TZ=America/Los_Angeles shot living-rect-piece-styles-designer --fixture-house "$house" --room living-rect --layout good --piece-styles "$PWD/Fixtures/studio/piece-styles.json" --design-script "$script" --designer-sheet --design-brief "$brief" --design-styles mid-century-modern,none
        ATELIER_DATA_DIR="$PWD/build/designer-shot-data" TZ=America/Los_Angeles shot living-rect-designer-empty --fixture-house "$house" --room living-rect --layout style-japandi --design-script "$script" --designer-sheet --design-styles japandi,mid-century-modern,none
        # The interview over made-up questions, its photos from the made-up index (decision 2157).
        for step in open choice looks layouts summary; do
            ATELIER_DATA_DIR="$PWD/build/designer-shot-data" TZ=America/Los_Angeles shot "living-rect-interview-$step" --fixture-house "$house" --room living-rect --layout good --design-script "$script" --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --designer-sheet --interview "$step"
        done
        ATELIER_DATA_DIR="$PWD/build/designer-shot-data" TZ=America/Los_Angeles shot living-rect-designing --fixture-house "$house" --room living-rect --layout good --design-script "$script" --design --design-brief "$brief" --design-styles japandi,mid-century-modern,classical-symmetry,none --now 2026-12-05T22:32:00Z
        ATELIER_DATA_DIR="$PWD/build/designer-shot-data" TZ=America/Los_Angeles shot living-rect-designed --fixture-house "$house" --room living-rect --layout good --design-script "$script" --design --design-brief "$brief" --design-styles japandi,none --now 2026-12-05T22:32:00Z
        # The same over the made-up suggestion index: each saved card's products and their total (decision 1234).
        ATELIER_DATA_DIR="$PWD/build/designer-shot-data" TZ=America/Los_Angeles shot living-rect-designed-products --fixture-house "$house" --room living-rect --layout good --design-script "$script" --suggestion-script "$PWD/Fixtures/studio/suggestion-script.json" --design --design-brief "$brief" --design-styles japandi,none --now 2026-12-05T22:32:00Z
        ATELIER_DATA_DIR="$PWD/build/designer-shot-data" TZ=America/Los_Angeles shot living-rect-critique --fixture-house "$house" --room living-rect --layout good --design-script "$script" --critique good,no-lamps,style-japandi --critique-result --now 2026-12-05T22:32:00Z
        # The critique's card with Show Review, and Compare All's line about it (decisions 1645 and 1648).
        ATELIER_DATA_DIR="$PWD/build/designer-shot-data" TZ=America/Los_Angeles shot living-rect-critique-card --fixture-house "$house" --room living-rect --layout good --design-script "$script" --critique good,no-lamps,style-japandi --now 2026-12-05T22:32:00Z
        ATELIER_DATA_DIR="$PWD/build/designer-shot-data" TZ=America/Los_Angeles shot living-rect-compare-critique --fixture-house "$house" --room living-rect --layout good --design-script "$script" --critique good,no-lamps,style-japandi --compare-all --now 2026-12-05T22:32:00Z
        # The appearance boxes over made-up finishes (decision 1273): the Designer sheet with both boxes, a run whose
        # Japandi layout proposes a floor and walls, selected so the inspector's Proposed rows show, and the Critique
        # sheet with Consider, over three valid layouts from the top of its list, so their checked boxes show.
        finishes_script="$PWD/Fixtures/studio/design-script-finishes.json"
        ATELIER_DATA_DIR="$PWD/build/designer-shot-data" TZ=America/Los_Angeles shot living-rect-designer-appearance --fixture-house "$house" --room living-rect --layout style-japandi --finishes "$PWD/Fixtures/studio/finishes.json" --design-script "$finishes_script" --designer-sheet --suggest-finishes --design-brief "$brief" --design-styles japandi,none
        ATELIER_DATA_DIR="$PWD/build/designer-shot-data" TZ=America/Los_Angeles shot living-rect-designed-finishes --fixture-house "$house" --room living-rect --layout good --finishes "$PWD/Fixtures/studio/finishes.json" --design-script "$finishes_script" --design --suggest-finishes --show-designed --design-brief "$brief" --design-styles japandi,none --now 2026-12-05T22:32:00Z
        ATELIER_DATA_DIR="$PWD/build/designer-shot-data" TZ=America/Los_Angeles shot living-rect-critique-appearance --fixture-house "$house" --room living-rect --layout good --finishes "$PWD/Fixtures/studio/finishes.json" --design-script "$finishes_script" --critique armchair-across-the-room,armchair-against-coffee-table,armchair-back-to-door --critique-sheet
        # The designer conversation over a made-up script (decision 1218): no model call and no ledger entry. The script
        # adds the made-up Cove Sofa to the fixture house, and an empty suggestion index stands in for the owner's.
        mkdir -p build/conversation-shot-data
        conversation="$PWD/Fixtures/studio/conversation-script.json"
        ask() {
            local name="$1"
            shift
            ATELIER_DATA_DIR="$PWD/build/conversation-shot-data" shot "living-rect-conversation-$name" --fixture-house "$house" --room living-rect --layout good --conversation-script "$conversation" "$@"
        }
        ask swap --ask "Swap the sofa for something narrower"
        ask alternative --ask "Try the reading chair another way"
        ask question --ask "Move the armchair closer to the coffee table"
        ask refusal --lock sofa-1 --ask "Move the sofa left a foot"
        ask kept --ask "Swap the sofa for something narrower" --keep-proposal 1
        # The inspector's History group over the edits the launch made, the kept request among them (decision 1528).
        ATELIER_DATA_DIR="$PWD/build/conversation-shot-data" shot living-rect-history --fixture-house "$house" --room living-rect --layout good --conversation-script "$conversation" --ignore-finding tvViewingDistance --move armchair-1@3.3,3.3 --lock coffee-table-1 --ask "Swap the sofa for something narrower" --keep-proposal 1 --undo --show-history
        # A proposal that fails a hard rule, and a swap that also finds made-up products to import, after two requests, so
        # the transcript is at its cap.
        ask invalid --ask "Push armchair-1 three feet toward the coffee table"
        ask import --suggestion-script "$PWD/Fixtures/studio/conversation-suggestion-script.json" --ask "Move the armchair closer to the coffee table" --ask "Try the reading chair another way" --ask "Swap the sofa for something narrower"
        # The room in 3D in the canvas's place, Send to Vision Pro in its corner (decision 834).
        shot living-rect-3d --fixture-house "$house" --room living-rect --layout good --show-3d
        # The same with a made-up textured chair whose texture is named on its material, as a generated model's is, a
        # made-up wallpaper and a made-up rug image, each drawn with its texture (decision 854).
        shot living-rect-3d-textured --fixture-house "$house" --room living-rect --layout good --piece-model reading-lounge-chair --set-piece armchair-1=reading-lounge-chair --wall-image wall-4 --rug-image rug-1 --show-3d
        # Wall art with its made-up picture stored, drawn upright on its panel (decision 1200): over the reading chair on
        # wall-1, a wall the 3D view's opening camera sees from inside, where the sofa's wall it sees from behind.
        shot living-rect-3d-wall-art --fixture-house "$house" --room living-rect --layout good --show-3d --add wallArt@0.05,0.97 --art-image wall-art-1
        # Tiled surfaces in 3D (decision 1192): a made-up half-drop wallpaper on the walls with a plank floor along the
        # longest wall, and a made-up tile floor, each stored as the finish sheet stores a tile.
        shot living-rect-3d-tiled --fixture-house "$house" --room living-rect --layout good --tiled-finish walls=wallpaper --tiled-finish floor=planks --show-3d
        shot living-rect-3d-tile-floor --fixture-house "$house" --room living-rect --layout good --tiled-finish floor=tile --show-3d
        # Send to Vision Pro over a made-up headset (`--spatial-preview`), so no launch reaches a real one, with the data
        # directory under `build/` (decision 393). Each send starts from the 3D view, where its button is (decision 834).
        ATELIER_DATA_DIR="$PWD/build/send-shot-data" shot living-rect-send --fixture-house "$house" --room living-rect --layout good --send-to-vision-pro --spatial-preview none
        ATELIER_DATA_DIR="$PWD/build/send-shot-data" shot living-rect-sent --fixture-house "$house" --room living-rect --layout good --send-to-vision-pro --spatial-preview connected
        ATELIER_DATA_DIR="$PWD/build/send-shot-data" shot living-rect-send-invalid --fixture-house "$house" --room living-rect --layout chair-in-door-swing --send-to-vision-pro --spatial-preview none
        # The anchored destination over a made-up headset (`--anchored-viewer`, decision 527): pairing, the session on,
        # no headset found, and the toolbar's item with the sheet closed.
        ATELIER_DATA_DIR="$PWD/build/send-shot-data" shot living-rect-anchored-pairing --fixture-house "$house" --room living-rect --layout good --send-to-vision-pro --anchored-viewer unpaired
        ATELIER_DATA_DIR="$PWD/build/send-shot-data" shot living-rect-anchored --fixture-house "$house" --room living-rect --layout good --send-to-vision-pro --anchored-viewer paired
        ATELIER_DATA_DIR="$PWD/build/send-shot-data" shot living-rect-anchored-none --fixture-house "$house" --room living-rect --layout good --send-to-vision-pro --anchored-viewer none
        ATELIER_DATA_DIR="$PWD/build/send-shot-data" shot living-rect-anchored-on --fixture-house "$house" --room living-rect --layout good --send-to-vision-pro --anchored-viewer paired --dismiss-send
        # A change asked for in the made-up headset, not kept: beside the plan with Keep and Discard (decision 2116).
        ATELIER_DATA_DIR="$PWD/build/send-shot-data" shot living-rect-spoken-change --fixture-house "$house" --room living-rect --layout good --send-to-vision-pro --anchored-viewer paired --dismiss-send --conversation-script "$conversation" --say-change 'sofa-1=Move the sofa left a foot'
        # A house with no rooms, nothing selected: no house named, so the app makes one in a fresh data directory under
        # `build/`, never the owner's (decision 390).
        ATELIER_DATA_DIR="$PWD/build/empty-house-shot" shot empty-house
        # Import. Found room 4 is the laundry whose window rises above its ceiling.
        shot import-found --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/magicplan"
        shot import-found-reshown --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/magicplan" --reshow-sidebar
        shot import-checklist --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/magicplan" --add-found 0=Made-up-Living
        shot import-door --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/magicplan" --add-found 0=Made-up-Living --answer-row door-1
        # The house project's window board (decision 897): a made-up board whose uids are the made-up plan's, shown on the added room's checklist.
        shot import-house-coverings --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/magicplan" --add-found 0=Made-up-Living --house-board "$PWD/Fixtures/studio/house-board"
        shot import-measure --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/magicplan" --add-found 2=Made-up-Hall --answer-row measure-ceiling
        shot import-problem --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/magicplan" --select-found 4
        shot import-capture --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/vision-capture.json" --add-found 0=Made-up-Corner-Room
        # The plan's furniture as owned pieces (decision 577): before and after Add.
        shot import-furniture --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/magicplan" --select-furniture
        shot import-furniture-added --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/magicplan" --add-furniture
        # A room updated from a newer plan (decision 1048): the review over the made-up after plan, then the checklist after Update Room.
        shot import-update-review --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/update-before" --add-found 0=Made-up-Living --update-from "$PWD/build/import-shot/update-after" --now 2026-12-17T18:00:00Z
        shot import-updated --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/update-before" --add-found 0=Made-up-Living --update-from "$PWD/build/import-shot/update-after" --apply-update --now 2026-12-17T18:00:00Z
        # A plan's rooms updated one review after another (decisions 2090 to 2092): the button, the second room's review, one of a room matched by name and the notice at the end.
        shot import-update-rooms --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/several-before" --add-found 0=Made-up-Living --add-found 1=Made-up-Den --add-found 2=Made-up-Office --add-found 3=Made-up-Studio --update-from "$PWD/build/import-shot/several-after" --update-rooms offered --now 2026-12-29T18:00:00Z
        shot import-update-rooms-second --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/several-before" --add-found 0=Made-up-Living --add-found 1=Made-up-Den --add-found 2=Made-up-Office --add-found 3=Made-up-Studio --update-from "$PWD/build/import-shot/several-after" --update-rooms second --now 2026-12-29T18:00:00Z
        shot import-update-rooms-named --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/several-before" --add-found 0=Made-up-Living --add-found 1=Made-up-Den --add-found 2=Made-up-Office --add-found 3=Made-up-Studio --update-from "$PWD/build/import-shot/several-after" --update-rooms named --now 2026-12-29T18:00:00Z
        shot import-update-rooms-done --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/several-before" --add-found 0=Made-up-Living --add-found 1=Made-up-Den --add-found 2=Made-up-Office --add-found 3=Made-up-Studio --update-from "$PWD/build/import-shot/several-after" --update-rooms done --now 2026-12-29T18:00:00Z
        # The suite's closets in the review and after Update Room (decision 1466): the launch adds a closet drawn by hand
        # and puts a bookcase in the closet the after plan no longer has.
        shot import-update-closets --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/closets-before" --add-found 0=Made-up-Suite --update-from "$PWD/build/import-shot/closets-after" --now 2026-12-23T18:00:00Z
        shot import-updated-closets --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/closets-before" --add-found 0=Made-up-Suite --update-from "$PWD/build/import-shot/closets-after" --apply-update --now 2026-12-23T18:00:00Z
        # Closets (decision 1325): the hall's, found and drawn dashed, checked in the Add sheet and attached; the made-up
        # bedroom's two, one with a dresser in it; and the hall and its closet added as two rooms, the closet's attach sheet.
        shot import-closets --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/magicplan" --select-found 2
        shot import-closets-add --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/magicplan" --select-found 2 --add-sheet
        shot import-closets-added --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/magicplan" --add-found 2=Made-up-Hall --window-size 1512x1000
        shot bedroom-closets --fixture-house "$house" --room bedroom-closets --layout good
        shot bedroom-closets-dresser --fixture-house "$house" --room bedroom-closets --layout dresser-in-walk-in --select-item dresser-2 --show-selected
        shot bedroom-closets-attach-room --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/magicplan" --add-found 2=Made-up-Hall --add-found 3=Made-up-Closet --no-closets --attach-room made-up-closet
        # The closets in 3D, and the closet sheet (decisions 1438 and 1442): a reach-in and a walk-in changed, and one added
        # behind a new door on a wall with no window, each drawn dashed over the plan.
        shot bedroom-closets-3d --fixture-house "$house" --room bedroom-closets --layout dresser-in-walk-in --show-3d
        shot bedroom-closets-change --fixture-house "$house" --room bedroom-closets --layout good --closet-sheet closet-1
        shot bedroom-closets-change-walk-in --fixture-house "$house" --room bedroom-closets --layout dresser-in-walk-in --closet-sheet closet-2
        shot living-rect-add-closet --fixture-house "$house" --room living-rect --layout good --closet-sheet add@wall-4
        # Cabinetry (decision 1378): the made-up kitchen run on the plan and in the Built-ins group, a run's finish sheet
        # with its scopes, a scope of several finishes, the wall cabinets in another color, and the room in 3D.
        shot dining-cabinets --fixture-house "$house" --room dining-cabinets --layout good --hide-sidebar
        shot dining-cabinets-built-ins --fixture-house "$house" --room dining-cabinets --layout good
        shot dining-cabinets-finish-sheet --fixture-house "$house" --room dining-cabinets --layout good --finish-sheet built-ins@baseCabinet-1
        shot dining-cabinets-finish-sheet-mixed --fixture-house "$house" --room dining-cabinets --layout good --finish-sheet built-ins@baseCabinet-1@run
        shot dining-cabinets-two-tone --fixture-house "$house" --room dining-cabinets --layout good --built-in-finish wallCabinet-1=#f2efe6
        # The built-in sheet (decision 1734): one cabinet, an island placed from two walls, a whole run at once, a new
        # cabinet where one fits, and a new island in the way of the layout's chairs, which the sheet names.
        shot dining-cabinets-change --fixture-house "$house" --room dining-cabinets --layout good --built-in-sheet baseCabinet-2
        shot dining-cabinets-change-island --fixture-house "$house" --room dining-cabinets --layout good --built-in-sheet island-1
        shot dining-cabinets-change-run --fixture-house "$house" --room dining-cabinets --layout good --built-in-sheet baseCabinet-1@run
        shot dining-cabinets-add --fixture-house "$house" --room dining-cabinets --layout good --built-in-sheet add
        shot dining-cabinets-add-island --fixture-house "$house" --room dining-cabinets --layout good --built-in-sheet add@island
        # A closet's built-ins (decisions 1812 and 1814): on the plan and in the Built-ins group, in 3D, shelves of the
        # walk-in changed, a cabinet added to it, and the closet sheet with them on its plan.
        shot bedroom-closet-shelves --fixture-house "$house" --room bedroom-closet-shelves --layout good
        shot bedroom-closet-shelves-3d --fixture-house "$house" --room bedroom-closet-shelves --layout good --show-3d
        shot bedroom-closet-shelves-change --fixture-house "$house" --room bedroom-closet-shelves --layout good --built-in-sheet shelving-2
        shot bedroom-closet-shelves-add --fixture-house "$house" --room bedroom-closet-shelves --layout good --built-in-sheet add@baseCabinet@closet-2
        shot bedroom-closet-shelves-finish --fixture-house "$house" --room bedroom-closet-shelves --layout good --finish-sheet built-ins@shelving-2
        shot bedroom-closet-shelves-closet --fixture-house "$house" --room bedroom-closet-shelves --layout good --closet-sheet closet-2
        # The question before a closet's built-in is removed and before a closet is, and the list of closets.
        shot bedroom-closet-shelves-remove --fixture-house "$house" --room bedroom-closet-shelves --layout good --built-in-sheet shelving-2 --ask-removal
        shot bedroom-closet-shelves-remove-closet --fixture-house "$house" --annotate bedroom-closet-shelves --answer-row closet-closet-1 --ask-removal
        shot bedroom-closet-shelves-closets --fixture-house "$house" --room bedroom-closet-shelves --layout good --show-closets
        # A plan's built-ins in closets (decision 1815): in the Add sheet, in Attach as a Closet to…, in Attach to a Room as a Closet…
        # with the room's own and with only its plan's, in Find Built-Ins and in an update.
        shot import-closet-built-ins-add --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/closet-built-ins-before" --select-found 0 --add-sheet --window-size 1512x1000
        shot import-closet-built-ins-attach --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/closet-built-ins-before" --add-found 0=Made-up-Suite --no-closets --attach-found 2=made-up-suite
        shot import-closet-built-ins-attach-room --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/closet-built-ins-before" --add-found 0=Made-up-Suite --add-found 2=Made-up-Walk-in --no-closets --accept-features --attach-room made-up-walk-in
        shot import-closet-built-ins-attach-room-plan --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/closet-built-ins-before" --add-found 0=Made-up-Suite --add-found 2=Made-up-Walk-in --no-closets --attach-room made-up-walk-in
        shot import-closet-built-ins-find --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/closet-built-ins-before" --add-found 0=Made-up-Suite --find-built-ins made-up-suite --window-size 1512x1000
        shot import-closet-built-ins-update --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/closet-built-ins-before" --add-found 0=Made-up-Suite --accept-features --update-from "$PWD/build/import-shot/closet-built-ins-after" --check-feature 2/a17e1023.00001023 --now 2026-12-25T18:00:00Z --window-size 1512x1000
        shot dining-cabinets-3d --fixture-house "$house" --room dining-cabinets --layout good --show-3d
        # A plan's cabinets by run: in the Add sheet, in Find Built-Ins' review of a room added without them, and in an
        # update's review, one of the run's three boxes checked and a cabinet gone from the plan checked for removal.
        shot import-cabinets --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/cabinets" --select-found 0 --add-sheet
        shot import-find-built-ins --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/cabinets" --add-found 0=Made-up-Dining --find-built-ins made-up-dining
        shot import-cabinets-update --fixture-house "$house" --room living-rect --import "$PWD/build/import-shot/cabinets-before" --add-found 0=Made-up-Living --accept-features --update-from "$PWD/build/import-shot/cabinets-after" --check-feature a17e0204.00000204 --now 2026-12-22T18:00:00Z
    done
    # The board view under the accessibility settings, forced by the studio's own flags (decision 404).
    mkdir -p "$shots/accessibility"
    for variant in light-increased-contrast dark-increased-contrast dark-reduced-transparency; do
        appearance="${variant%%-*}"
        flag="--increase-contrast"
        if [ "$variant" = dark-reduced-transparency ]; then flag="--reduce-transparency"; fi
        launch "$shots/accessibility/$variant.png" --appearance "$appearance" "$flag" --fixture-house "$house" --room living-rect --layout chair-in-door-swing --select-item armchair-1
    done

# Run `atelier eval` with the given arguments through the signed CLI, so `pcc` works. Each argument reaches it as given,
# spaces and all. `ATELIER_PLAYBOOK_DIR` defaults to the repo's `Playbook/`, so the playbook is found wherever the
# executable runs from.
[positional-arguments]
eval *ARGS:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    export ATELIER_PLAYBOOK_DIR="${ATELIER_PLAYBOOK_DIR:-{{ justfile_directory() }}/Playbook}"
    executable="$(just signed-cli)"
    "$executable" eval "$@"

# Run `atelier suggestions` with the given arguments through the signed CLI, so `pcc` can judge (decisions 780 to 787).
# The playbook defaults to the repo's, as `eval` does.
[positional-arguments]
suggestions *ARGS:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    export ATELIER_PLAYBOOK_DIR="${ATELIER_PLAYBOOK_DIR:-{{ justfile_directory() }}/Playbook}"
    executable="$(just signed-cli)"
    "$executable" suggestions "$@"

# Run `atelier pieces` with the given arguments through the signed CLI, so `pcc` can judge pieces' styles
# (`just pieces judge-styles --pieces <dir>`; decision 1075). The playbook defaults to the repo's, as `eval` does.
[positional-arguments]
pieces *ARGS:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    export ATELIER_PLAYBOOK_DIR="${ATELIER_PLAYBOOK_DIR:-{{ justfile_directory() }}/Playbook}"
    executable="$(just signed-cli)"
    "$executable" pieces "$@"

# Run `atelier edit` with the given arguments through the signed CLI, so `pcc` can read the request (decision 1215). The
# playbook defaults to the repo's, as `eval` does.
[positional-arguments]
edit *ARGS:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    export ATELIER_PLAYBOOK_DIR="${ATELIER_PLAYBOOK_DIR:-{{ justfile_directory() }}/Playbook}"
    executable="$(just signed-cli)"
    "$executable" edit "$@"

# Run `atelier eval` with the given arguments from a release build, without the signed CLI (so not `pcc`): the intent
# path's solves take about a third longer in a debug build, so its solver times are only comparable in release.
# Each argument reaches it as given, spaces and all. `ATELIER_PLAYBOOK_DIR` defaults to the repo's `Playbook/`, as in
# `eval`.
[positional-arguments]
eval-release *ARGS:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    export ATELIER_PLAYBOOK_DIR="${ATELIER_PLAYBOOK_DIR:-{{ justfile_directory() }}/Playbook}"
    swift build --configuration release --product atelier >&2
    "$(swift build --configuration release --show-bin-path)/atelier" eval "$@"

# Generate and build Drawing Room for Vision Pro for a generic visionOS device, and print the app bundle's path.
vision-app:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    xcodegen generate --spec Apps/AtelierVision/project.yml >&2
    xcodebuild -project Apps/AtelierVision/AtelierVision.xcodeproj -scheme AtelierVision -configuration Release -destination 'generic/platform=visionOS' -derivedDataPath Apps/AtelierVision/build -allowProvisioningUpdates -quiet build >&2
    echo "$PWD/Apps/AtelierVision/build/Build/Products/Release-xros/DrawingRoomVision.app"

# Generate the M1 capture spike's Xcode project and build both apps for a generic device.
capture-apps:
    xcodegen generate --spec Spikes/M1Capture/project.yml
    xcodebuild -project Spikes/M1Capture/M1Capture.xcodeproj -scheme VisionCapture -configuration Release -destination 'generic/platform=visionOS' -derivedDataPath Spikes/M1Capture/build -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
    xcodebuild -project Spikes/M1Capture/M1Capture.xcodeproj -scheme PhoneCapture -configuration Release -destination 'generic/platform=iOS' -derivedDataPath Spikes/M1Capture/build -allowProvisioningUpdates -allowProvisioningDeviceRegistration build

# Build one capture app and install (not launch) it on the owner's device: `vision` or `phone`. Every build gets a
# new, higher build number, so installing upgrades the app in place and keeps its Documents, where the captures are.
# The device comes from ATELIER_VISION_DEVICE or ATELIER_PHONE_DEVICE, or else that line (KEY=value) in the gitignored
# `.atelier-devices`. The recipe finds the device's row in `xcrun devicectl list devices` by this exact value, so use
# the UDID from that list's Identifier column: the value before "(UDID)".
# Build and install a capture app (vision or phone) on the device whose UDID is in ATELIER_*_DEVICE or `.atelier-devices`.
install-capture which:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    case "{{ which }}" in
        vision) scheme=VisionCapture; platform=visionOS; products=Release-xros; variable=ATELIER_VISION_DEVICE ;;
        phone) scheme=PhoneCapture; platform=iOS; products=Release-iphoneos; variable=ATELIER_PHONE_DEVICE ;;
        *) echo "Use 'vision' or 'phone'." >&2; exit 2 ;;
    esac
    # The device first, so a missing one stops before the build.
    device=$(just --quiet --justfile "{{ justfile() }}" _device "$variable" "{{ which }}")

    # Build, so the device is needed only at the end. A generic build is signed for every device registered to the
    # team. The build number is the time in seconds since 1970: ten digits, higher than any earlier build's so the
    # install upgrades, and below 2^31 until 2038, so no installer that reads it as a 32-bit integer can overflow.
    build_number=$(date +%s)
    xcodegen generate --spec Spikes/M1Capture/project.yml
    xcodebuild -project Spikes/M1Capture/M1Capture.xcodeproj -scheme "$scheme" -configuration Release -destination "generic/platform=$platform" -derivedDataPath Spikes/M1Capture/build -allowProvisioningUpdates -allowProvisioningDeviceRegistration CURRENT_PROJECT_VERSION="$build_number" build
    app="Spikes/M1Capture/build/Build/Products/$products/$scheme.app"
    just --quiet --justfile "{{ justfile() }}" _install-built-app "$device" "$variable" "$app" "$build_number" "Copy captures off the device first (runbook step 3 or 4). Then uninstall the app by hand and run this recipe again; uninstalling deletes the app's files."

# Build Drawing Room for Vision Pro with the current time as its build number and install (not launch) it on the
# owner's Vision Pro, whose UDID is in ATELIER_VISION_DEVICE or `.atelier-devices` (decision 529). Installing upgrades
# the app in place and keeps its saved room and anchors. Only the owner runs it.
install-vision-app:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    device=$(just --quiet --justfile "{{ justfile() }}" _device ATELIER_VISION_DEVICE vision)
    build_number=$(date +%s)
    xcodegen generate --spec Apps/AtelierVision/project.yml
    xcodebuild -project Apps/AtelierVision/AtelierVision.xcodeproj -scheme AtelierVision -configuration Release -destination 'generic/platform=visionOS' -derivedDataPath Apps/AtelierVision/build -allowProvisioningUpdates -allowProvisioningDeviceRegistration CURRENT_PROJECT_VERSION="$build_number" build
    app="Apps/AtelierVision/build/Build/Products/Release-xros/DrawingRoomVision.app"
    just --quiet --justfile "{{ justfile() }}" _install-built-app "$device" ATELIER_VISION_DEVICE "$app" "$build_number" "Uninstall Drawing Room from the Vision Pro by hand and run this recipe again; uninstalling deletes its saved room and anchor."

# Generate Drawing Room for iPhone and iPad's Xcode project, build it for a generic device and print the app's path
# (decision 1467). Not part of `just check`.
phone-app:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    xcodegen generate --spec Apps/AtelierPhone/project.yml >&2
    xcodebuild -project Apps/AtelierPhone/AtelierPhone.xcodeproj -scheme AtelierPhone -configuration Release -destination 'generic/platform=iOS' -derivedDataPath Apps/AtelierPhone/build -allowProvisioningUpdates -quiet CURRENT_PROJECT_VERSION="$(date +%s)" build >&2
    echo "$PWD/Apps/AtelierPhone/build/Build/Products/Release-iphoneos/DrawingRoomPhone.app"

# Build Drawing Room for iPhone and iPad with the current time as its build number and install (not launch) it on the
# device whose UDID is in ATELIER_PHONE_DEVICE or `.atelier-devices`. Only the owner runs it, or asks for it.
install-phone-app:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    device=$(just --quiet --justfile "{{ justfile() }}" _device ATELIER_PHONE_DEVICE phone)
    build_number=$(date +%s)
    xcodegen generate --spec Apps/AtelierPhone/project.yml
    xcodebuild -project Apps/AtelierPhone/AtelierPhone.xcodeproj -scheme AtelierPhone -configuration Release -destination 'generic/platform=iOS' -derivedDataPath Apps/AtelierPhone/build -allowProvisioningUpdates -allowProvisioningDeviceRegistration -quiet CURRENT_PROJECT_VERSION="$build_number" build
    app="Apps/AtelierPhone/build/Build/Products/Release-iphoneos/DrawingRoomPhone.app"
    just --quiet --justfile "{{ justfile() }}" _install-built-app "$device" ATELIER_PHONE_DEVICE "$app" "$build_number" "Uninstall Drawing Room from the device by hand and run this recipe again; the house stays in iCloud."

# The device identifier in `variable`: the environment variable, or else its line in the gitignored
# `.atelier-devices`. Prints it, or says how to set it and exits 2.
[private]
_device variable label:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    variable="{{ variable }}"
    device="${!variable:-}"
    if [ -z "$device" ] && [ -f .atelier-devices ]; then
        while IFS='=' read -r key value || [ -n "$key" ]; do
            key="${key//[[:space:]]/}"
            if [ "$key" = "$variable" ]; then
                device="${value//[[:space:]\"\']/}"
            fi
        done < .atelier-devices
    fi
    if [ -z "$device" ]; then
        echo "No device is set for {{ label }}. Find its UDID in the Identifier column of the list this prints (the" >&2
        echo "value before \"(UDID)\"):" >&2
        echo "  xcrun devicectl list devices" >&2
        echo "Then either run: export $variable=<identifier>" >&2
        echo "or add the line $variable=<identifier> to .atelier-devices in the repo's root, and run this again." >&2
        exit 2
    fi

    echo "$device"

# Install a built app on a device and check that the device lists the build just made: the device's availability, a
# lock, the install, and the installed version. `hint` is said when the install did not replace the app.
[private]
_install-built-app device variable app build_number hint:
    #!/usr/bin/env bash
    set -o errexit -o nounset -o pipefail
    device="{{ device }}"
    variable="{{ variable }}"
    app="{{ app }}"
    build_number="{{ build_number }}"
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    bundle_id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$app/Info.plist")
    built_version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$app/Info.plist")
    if [ "$built_version" != "$build_number" ]; then
        echo "The built app's CFBundleVersion is $built_version, not $build_number; stopping without installing." >&2
        exit 1
    fi

    # The list shows each device's UDID in its Identifier column, so the device's row is the one holding this exact
    # value. Then any state that says available but not unavailable, such as "available (paired)".
    devices=$(xcrun devicectl list devices 2>/dev/null || true)
    row=$(grep --fixed-strings -- "$device" <<<"$devices" || true)
    if [ -z "$row" ]; then
        echo "Device $device is not in the list from 'xcrun devicectl list devices':" >&2
        echo "$devices" >&2
        echo "Connect it and run this again. If it is listed above under another identifier, set $variable to the" >&2
        echo "UDID in its Identifier column (the value before \"(UDID)\")." >&2
        exit 1
    fi
    if ! grep --quiet "available" <<<"$row" || grep --quiet "unavailable" <<<"$row"; then
        echo "Device $device is not available:" >&2
        echo "$row" >&2
        echo "Unlock it and connect it, then run this again." >&2
        exit 1
    fi
    # devicectl reports "passcodeRequired: true" for a locked device. Wait a minute for it to be unlocked, then try
    # anyway: the install itself says clearly if the device is still locked.
    waited=0
    while xcrun devicectl device info lockState --device "$device" --json-output "$work/lock.json" >/dev/null 2>&1 \
        && [ "$(plutil -extract result.passcodeRequired raw -o - "$work/lock.json" 2>/dev/null)" = true ]; do
        if [ "$waited" -eq 0 ]; then
            echo "Device $device reports that it is locked. Unlock it and keep it unlocked; waiting up to 60 seconds." >&2
        fi
        if [ "$waited" -ge 60 ]; then
            echo "It still reports locked; trying the install anyway." >&2
            break
        fi
        sleep 3
        waited=$((waited + 3))
    done

    if ! xcrun devicectl device install app --device "$device" "$app" 2>"$work/errors"; then
        cat "$work/errors" >&2
        echo "Installing $app failed; devicectl's output is above. If it says the device is locked, unlock it and run this again." >&2
        exit 1
    fi

    # Check what landed: the device must list the app with the build number just built.
    if ! xcrun devicectl device info apps --device "$device" --bundle-id "$bundle_id" --json-output "$work/apps.json" >"$work/listing" 2>"$work/errors"; then
        cat "$work/errors" >&2
        echo "The install reported success, but listing the device's apps failed (devicectl's output is above), so the installed version is unchecked. Unlock the device and run: xcrun devicectl device info apps --device $device --bundle-id $bundle_id" >&2
        exit 1
    fi
    cat "$work/listing"
    if ! plutil -extract result.apps.0 json -o /dev/null "$work/apps.json" 2>/dev/null; then
        echo "$bundle_id is not in the device's app list after installing." >&2
        exit 1
    fi
    installed_version=$(plutil -extract result.apps.0.bundleVersion raw -o - "$work/apps.json" 2>/dev/null || true)
    if [ -z "$installed_version" ]; then
        echo "devicectl's raw listing for $bundle_id:" >&2
        cat "$work/apps.json" >&2
        echo "The device lists $bundle_id but not its bundleVersion, so the installed version could not be confirmed as build $built_version (the raw listing is above). Unlock the device and run this recipe again." >&2
        exit 1
    elif [ "$installed_version" != "$built_version" ]; then
        echo "The device reports $bundle_id at build $installed_version, not the $built_version just built: the install did not replace the app." >&2
        echo "{{ hint }}" >&2
        exit 1
    else
        echo "Installed $bundle_id build $installed_version on $device."
    fi
