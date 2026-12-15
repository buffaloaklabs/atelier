---
schemaVersion: 2
id: art-deco
title: Art Deco
kind: style
summary: "A style mostly of materials and ornament — lacquer, mirror, chrome, geometric pattern — whose arrangement is a balanced, paired group of low, deep seats and low tables, with tall stepped cases against the walls and a shielded lamp at each place to read."
version: 1
sources:
  - id: new-dimensions
    citation: "Paul T. Frankl, New Dimensions: The Decorative Arts of Today in Words & Pictures (Payson & Clarke, 1928), chs. IV to VI (archive.org scan newdimensionsdec00franrich)"
    checked: source
  - id: homes-and-gardens-deco
    citation: "Molly Malsom, \"8 Art Deco living room ideas to add classic and glamorous style,\" Homes & Gardens (2024), with designers' quotations"
    checked: source
  - id: houzz-deco
    citation: "Amanda Pollard, \"7 Essential Elements for an Art Deco-style Living Room,\" Houzz UK (2018)"
    checked: source
  - id: livingetc-deco-guide
    citation: "Livingetc, “Art Deco Interior Design — Everything You Need to Know,” https://www.livingetc.com/trend/art-deco-interior-design-guide"
    checked: secondhand
  - id: homes-and-gardens-curtains
    citation: "Homes & Gardens, “These 16 curtain ideas take the guesswork out of this tricky window treatment to help you totally transform your space,” 2025-07-04, https://www.homesandgardens.com/interior-design/curtain-ideas"
    checked: secondhand
tendencies:
  # Paired pieces across the group's axis; the source gives no measure, so the bound is an interpretation, set below
  # classical symmetry's so the two profiles do not ask for the same thing.
  - measure: symmetry
    minimum: 0.75
  # Frankl's low, deep seat and decidedly low incidental tables; the bound is an interpretation. It stays at a half, with
  # a standard height bias, so the solver does not offer the lowest heights first, which in the solves of 2026-12-12
  # broke mirrored pairs the plain layouts kept.
  - measure: lowness
    minimum: 0.5
  # Skyscraper bookcases and cabinets, set back in steps against the wall.
  - measure: tallPiecesAgainstWalls
    minimum: 1
    maximum: 1
allowsRugsOffDirections: false
allowsAngledFurniture: false
selection:
  favoredKinds: [armchair, coffeeTable, sideTable, floorLamp, tableLamp, mirror, bookshelf, sideboard]
  avoidedKinds: []
  heightBias: standard
palette:
  - name: Black lacquer
    hex: "#1A1A1A"
  - name: Ivory
    hex: "#EFE6D2"
  - name: Brass
    hex: "#B5973A"
  - name: Emerald
    hex: "#1F5E4A"
materials: [lacquer, macassar ebony, chrome, brass, mirror glass, velvet]
---

# Art Deco

Art Deco is mostly a matter of materials, color and ornament: lacquer and exotic veneers, mirror and chrome, and
geometric pattern. What it says about arrangement is modest, and the targets keep to that: balance in pairs, low and
deep seating, and tall cases against the walls.

## Arrangement

- Make the main group symmetrical about its axis, answering each piece with a matching one on the other side. (source: homes-and-gardens-deco)
- Choose low seats of great depth with low backs over high, shallow ones. (source: new-dimensions)
- Keep small incidental tables decidedly low, beside the seats they serve. (source: new-dimensions)
- Choose tall bookcases and cabinets stepped back in tiers like a skyscraper's towers. (source: new-dimensions)
- Stand tall bookcases against the walls as a matched pair framing the group, each lit from within its shelves. (source: homes-and-gardens-deco)
- Give each place where one reads or works a movable lamp shielded from the eyes, and light the room in general softly, from a plain fixture or from concealed sources that wash the ceiling. (source: new-dimensions)
- Put a club chair, or a pair of them, in the main group. (source: houzz-deco)
- Lay a plain carpet without a border, in gray, taupe, brown or black, as the room's quiet ground. (source: new-dimensions)
- Bring geometric pattern in through one surface, such as the paneling or the wallpaper, rather than everywhere. (source: homes-and-gardens-deco)

## Avoid

- An ornate chandelier as the room's main light. (source: new-dimensions)
- Patterned rugs, Oriental or modernistic, which disturb the floor. (source: new-dimensions)
- High, wide tables in a seating group, which make it formal and clumsy. (source: new-dimensions)
- Angular pieces in rigid, cold materials in the seating. (source: homes-and-gardens-deco)

## Window coverings

- Hang full floor-length pinch-pleat drapery in heavy velvet or lustrous silk, in ivory, champagne, or emerald, with brass or chrome hardware, mounted high and wide outside the frame to elongate the window. (source: livingetc-deco-guide)
- Layer room-darkening drapery over light-filtering sheer panels on the room side of the glass, so the sheer stays against the window and the drapery closes over it. (source: homes-and-gardens-curtains)
- Keep drapery fabric solid with a contrasting border when the walls or paneling already carry geometric pattern, and keep geometric weaves for plain walls, avoiding rustic weaves or loose florals. (source: homes-and-gardens-deco)
