---
schemaVersion: 2
id: rustic
title: Rustic
kind: style
summary: "A cabin or lodge room, mostly a matter of rough wood, stone, hides and wool: one gathering place turned to the hearth, dining close beside it, and heavy, high-backed pieces that do not match."
version: 1
sources:
  - id: craftsman-homes-hearth
    citation: "Gustav Stickley, Craftsman Homes (Craftsman Publishing, 1909), pp. 195–196 (archive.org scan craftsmanhome00stic)"
    checked: source
  - id: craftsman-homes-log-house
    citation: "Gustav Stickley, Craftsman Homes (Craftsman Publishing, 1909), “A Log House that Will Serve either as a Summer Camp or a Country Home,” pp. 74–75 (archive.org scan craftsmanhome00stic)"
    checked: source
  - id: craftsman-homes-mountain-camp
    citation: "Gustav Stickley, Craftsman Homes (Craftsman Publishing, 1909), “A Country House that Was Originally Planned for a Mountain Camp,” pp. 94–95 (archive.org scan craftsmanhome00stic)"
    checked: source
  - id: craftsman-homes-rustic-furniture
    citation: "Gustav Stickley, Craftsman Homes (Craftsman Publishing, 1909), pp. ~182–183 (approximate: the archive.org scan's OCR), figures twenty-eight to thirty-three"
    checked: source
  - id: craftsman-homes-intro
    citation: "Gustav Stickley, Craftsman Homes (Craftsman Publishing, 1909), p. ~6 (approximate: the archive.org scan's OCR)"
    checked: source
  - id: log-cabins-and-cottages
    citation: "William S. Wicks, Log Cabins and Cottages: How to Build and Furnish Them (Forest and Stream, 1908 printing, archive.org scan logcabinscottage00wick), pp. ~8, 36–38 (approximate: the scan's OCR)"
    checked: source
  - id: houzz-rustic-cabin
    citation: "Michelle Fries, “10 Ways to Get the Rustic Cabin Look,” Houzz, 2012-05-19"
    checked: source
  - id: homes-and-gardens-cabin
    citation: "Kaitlin Madden, “Cabin decor ideas – 15 ways to create a cozy, rustic space,” Homes & Gardens, updated 2022-07-20"
    checked: source
  - id: homes-and-gardens-country-curtains
    citation: "Andrea Childs, “Country curtain ideas for living rooms – window dressings for rural settings,” Homes & Gardens, 2022-02-12, https://www.homesandgardens.com/interior-design/country-curtain-ideas-for-living-rooms"
    checked: secondhand
  - id: homes-and-gardens-farmhouse-curtains
    citation: "Homes & Gardens, “Farmhouse curtain ideas – 15 beautiful yet rustic window treatments,” 2022-12-22, https://www.homesandgardens.com/interior-design/farmhouse-curtain-ideas"
    checked: secondhand
tendencies:
  # The hearth as the room's center (Stickley, Houzz). Read only where a conversation or reading zone holds a seat.
  - measure: naturalFocalZones
    minimum: 1
  # Stickley puts the dining room "almost or wholly a part of the living room"; no distance is given, so 1.5 m, a
  # walkway's width and a little more, is an interpretation. It is the opposite of mid-century modern's gap.
  - measure: diningGap
    maximum: 1.5
  # Pieces that do not match, not a mirrored suite (Houzz). The reading counts mismatched sizes against symmetry; 0.8,
  # just under classical symmetry's minimum, is an interpretation.
  - measure: symmetry
    maximum: 0.8
  # Rugs in rich color on the floor (Stickley); the sources ask for rugs, not for how many.
  - measure: rugs
    minimum: 1
  # One gathering place, the great hall where all meet (Stickley's mountain camp), not separate groups.
  - measure: seatingGroups
    maximum: 1
  # Heavy, substantial pieces with high backs (Wicks, Stickley), not the low ones Japandi and mid-century modern ask
  # for. The sources give no height; at most 0.6, so the pieces stand on average no lower than about two fifths of the
  # way up each kind's typical height range, is an interpretation.
  - measure: lowness
    maximum: 0.6
allowsRugsOffDirections: false
allowsAngledFurniture: false
selection:
  favoredKinds: [armchair, sofa, bench, rug, floorLamp]
  avoidedKinds: []
  heightBias: standard
palette:
  - name: Weathered log
    hex: "#6B4A2E"
  - name: Fieldstone
    hex: "#8A8580"
  - name: Forest green
    hex: "#2F4A36"
  - name: Rust red
    hex: "#8B3A2B"
materials: [pine, cedar, fieldstone, leather, wool, iron]
---

# Rustic

A style that is mostly materials: rough wood, stone, hides, wool and iron. What it asks of the arrangement is little,
and the targets keep to that: the room gathers at the hearth, dining sits close by, and the pieces are not a matched set.

## Arrangement

- Make the hearth the center of the room and turn the main seating group to the fire. (source: craftsman-homes-hearth)
- Gather the seats into one place where everyone meets at the end of the day, rather than spreading them in separate groups. (source: craftsman-homes-mountain-camp)
- Make a fireside nook, with seats drawn close to the hearth, that is part of the larger room and not shut off from it. (source: craftsman-homes-log-house)
- Keep dining in the living room or just beside it, open to the rest of the room, rather than set well apart. (source: craftsman-homes-hearth)
- Mix pieces that do not match, collected over time rather than bought as a set. (source: houzz-rustic-cabin)
- Choose heavy, substantial pieces of plain wood that keep some of the shape of the tree they came from. (source: craftsman-homes-rustic-furniture)
- Give chairs tall backs and keep seats and tables at an ordinary height rather than low to the floor. (source: log-cabins-and-cottages)
- Soften seats and benches with skins, blankets and cushions. (source: log-cabins-and-cottages)
- Warm the floor with rugs in rich color. (source: craftsman-homes-intro)
- Keep the room dim and cozy rather than brightly lit. (source: homes-and-gardens-cabin)

## Avoid

- Crowding the room: leave free space between the pieces. (source: craftsman-homes-intro)
- A matched suite set out in mirrored pairs. (source: houzz-rustic-cabin)
- A radiator or a screen taking the hearth's place as the focus. (source: craftsman-homes-hearth)
- Polished, finished-looking furniture where pieces made from the material at hand would do. (source: log-cabins-and-cottages)

## Window coverings

- Leave high gable or private forest-view windows bare so timber framing and scenery stay unobstructed, or hang sturdy curtains of unbleached homespun linen, brushed wool, or cabin plaid in oatmeal, forest green, fieldstone gray, or rust on plain iron or wood rods. (source: homes-and-gardens-cabin)
- Fit inside-mounted natural wood blinds, alone or under warm room-darkening wool or heavy linen drapery on the room side, for evening coziness and winter insulation. (source: homes-and-gardens-country-curtains)
- Keep window hardware and headings plain and unadorned, avoiding glossy silk and formal ornate headings. (source: homes-and-gardens-farmhouse-curtains)
