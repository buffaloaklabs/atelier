#!/usr/bin/env bash
# Draws Drawing Room for Vision Pro's app icon from the Mac app's Icon Composer layers (decision 863). visionOS takes no
# Icon Composer document: its icon is a solid image stack of three 1024-pixel layers, which it masks to a circle and
# lifts apart in depth. Back is the oak floor, Middle the rug, the door's sweep and the walls, Front the chair and the
# lamp. The PNGs are checked in under `Apps/AtelierVision/Assets.xcassets/AppIcon.solidimagestack/`; run this again
# only after the Mac icon's layers change. Needs `rsvg-convert` and ImageMagick's `magick` (Homebrew's librsvg and
# imagemagick).
#
# Usage: Tools/VisionAppIcon/make-icon.sh
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
layers="$root/Apps/AtelierMac/Sources/DrawingRoom.icon/Assets"
stack="$root/Apps/AtelierVision/Assets.xcassets/AppIcon.solidimagestack"
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT

draw() { rsvg-convert --width 1024 --height 1024 "$layers/$1.svg" --output "$2"; }

draw 0-background "$stack/Back.solidimagestacklayer/Content.imageset/back.png"
draw 1-floor "$work/floor.png"
draw 3-walls "$work/walls.png"
magick "$work/floor.png" "$work/walls.png" -composite "$stack/Middle.solidimagestacklayer/Content.imageset/middle.png"
draw 2-furniture "$stack/Front.solidimagestacklayer/Content.imageset/front.png"
