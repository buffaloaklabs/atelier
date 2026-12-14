---
schemaVersion: 2
id: scandinavian
title: Scandinavian
kind: style
summary: "A light, airy, lived-in room: daylight kept free at the windows, storage against the walls, plants in the light, and every seat given its own lamp and table, with many small lamps in place of one light overhead."
version: 1
sources:
  - id: beauty-for-all
    citation: "Ellen Key, Skönhet för alla (1899), essay “Skönhet i hemmen,” Project Gutenberg #39213, read in Swedish"
    checked: source
  - id: ett-hem
    citation: "Carl Larsson, Ett hem (second edition, 1904; archive.org scan carl-larsson-ett-hem-andra-upplagan-1904), the text and the plates “Blomsterfönstret” and “Lathörnet,” read in Swedish"
    checked: source
  - id: scandinavian-design-1961
    citation: "Ulf Hård af Segerstad, Scandinavian Design (1961; archive.org scan scandinavian-design-1961), the introduction and the section on lamps (approximate: the scan's OCR)"
    checked: source
  - id: louis-poulsen-guide
    citation: "Louis Poulsen, “Light Source Buying Guide,” louispoulsen.com (read 2026-12-12)"
    checked: source
  - id: wiking-homes-and-gardens
    citation: "Jo Bailey, “What is wellness in design? A happiness expert shares his secrets,” Homes & Gardens, 2023-01-09: Meik Wiking's advice in the writer's words"
    checked: source
  - id: livingetc-rules
    citation: "James Cunningham, “7 Scandinavian Design Rules That Almost No One Else Follows in Their Homes, but Really Should,” Livingetc, 2026-06-16"
    checked: source
  - id: livingetc-scandi-windows
    citation: "James Cunningham, “8 Scandi-Inspired Window Treatments That Will Make Your Home Feel Calmer, Brighter, and More Grounded,” Livingetc, 2026-06-12, https://www.livingetc.com/advice/scandi-inspired-window-treatments"
    checked: secondhand
tendencies:
  # Many small lamps, after Louis Poulsen's islands of light and Wiking's lamps by the sofa; the density is an
  # interpretation, set above Japandi's ceiling so the two cannot both be met.
  - measure: lampsPerTenSquareMeters
    minimum: 1.2
  # Every seat its own lamp and table within reach: a floor lamp beside the reading chair (Louis Poulsen), the nook
  # (Wiking, Larsson's lazy corner). Two seats in three is an interpretation.
  - measure: seatsServed
    minimum: 0.67
  # Airy and uncluttered (Key), but lived in rather than bare; looser than Japandi's floor on purpose.
  - measure: openFloor
    minimum: 0.7
  # Foliage plants and flowers in the windows (Key; Larsson's flower window).
  - measure: plants
    minimum: 2
  # Storage as architecture, against the walls (Livingetc; Key's bookshelf).
  - measure: tallPiecesAgainstWalls
    minimum: 1
    maximum: 1
allowsRugsOffDirections: false
allowsAngledFurniture: false
selection:
  favoredKinds: [armchair, floorLamp, tableLamp, sideTable, plant, bookshelf]
  avoidedKinds: [sectional]
  heightBias: standard
palette:
  - name: Chalk white
    hex: "#F4F2ED"
  - name: Birch
    hex: "#E2CDA6"
  - name: Dove gray
    hex: "#BDBFBD"
  - name: Faded blue
    hex: "#8FA3B5"
materials: [birch, pine, ash, wool, linen, sheepskin]
---

# Scandinavian

## Arrangement

- Keep the windows free and let the daylight in: light curtains, and nothing tall standing in front of the glass. (source: beauty-for-all)
- Furnish for the people who live in the room, with the pieces it needs and no more, so the floor stays airy and calm. (source: beauty-for-all)
- Light the room with several small lamps, each making its own island of light: a floor lamp beside the reading chair, a table lamp on a sill, a chest or a bookcase, a pendant hung low over the dining table. (source: louis-poulsen-guide)
- Set floor or table lamps by the sofa and in the sitting area rather than lighting the room from the middle of the ceiling alone. (source: wiking-homes-and-gardens)
- Give each chair a nook of its own, a corner to settle into with a lamp and a small table within reach, best of all beside a window. (source: wiking-homes-and-gardens)
- Gather the evening's seats within the circle of a lamp, so the room's comfort is found where its light falls. (source: scandinavian-design-1961)
- Bring plants into the room and set them in the windows, where the light reaches them. (source: ett-hem)
- Let a shelf of books and some well-kept foliage plants be the room's ornament. (source: beauty-for-all)
- Treat storage as part of the architecture: shelves and cases set against the walls, built in where possible, never standing out in the room. (source: livingetc-rules)
- In an open room, mark the zones softly, with rugs and lamps rather than barriers, and keep the sightlines open to the light. (source: livingetc-rules)

## Avoid

- Heavy, dark curtains or tall pieces that keep the daylight out. (source: beauty-for-all)
- A room so full of furniture and ornaments that the people seem to be there for the furniture's sake. (source: beauty-for-all)
- A single bright fixture in the middle of the ceiling as the room's only light. (source: wiking-homes-and-gardens)
- A bare bulb that glares; a lamp should hide its source and give soft light. (source: scandinavian-design-1961)
- Storage added as a freestanding object out in the room. (source: livingetc-rules)

## Window coverings

- Leave windows bare where privacy allows so sills stay open for plants and small lamps, or hang sheer and light-filtering linen curtains in chalk white, pale oatmeal, or dove gray that blend calmly into the wall. (source: livingetc-scandi-windows)
- Mount airy floor-skimming curtains on slender minimal rods extended past the frame so drawn-back fabric clears the glass, or fit light linen Roman shades, pale wood blinds, or pale roller shades where privacy or summer sleeping darkness is needed. (source: livingetc-scandi-windows)
- Avoid heavy, dark, opaque draperies and ornate headings that steal daylight from the room. (source: beauty-for-all)
