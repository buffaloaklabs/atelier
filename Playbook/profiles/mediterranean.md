---
schemaVersion: 2
id: mediterranean
title: Mediterranean
kind: style
summary: "The Spanish and Italian house: few substantial pieces with open floor around each, seats and chests set along the walls, the seating gathered at the hearth or a window, a single rug at most on a tile floor, and potted plants brought indoors."
version: 1
sources:
  - id: spanish-interiors-byne
    citation: "Arthur Byne and Mildred Stapley, Spanish Interiors and Furniture, vol. I (William Helburn, 1921), introduction, “Various Types of Interiors” and “Majorcan Interiors,” and the plate “Salon plans illustrating the Spanish predilection for arranging furniture against the walls” (archive.org scan gri_33125001114806)"
    checked: source
  - id: spanish-interiors-eberlein
    citation: "Harold Donaldson Eberlein, introduction to Spanish Interiors, Furniture and Details from the 14th to the 17th Century (Architectural Book Publishing, 1925) (archive.org scan spanishinteriors00eber)"
    checked: source
  - id: italian-renaissance-eberlein
    citation: "Harold Donaldson Eberlein, introduction to Interiors, Fireplaces & Furniture of the Italian Renaissance (Architectural Book Publishing, 1916; 1927 printing), pp. ~viii–x (approximate: the archive.org scan interiorsfirepla00eber's OCR)"
    checked: source
  - id: spanish-house-newcomb
    citation: "Rexford Newcomb, The Spanish House for America: Its Design, Furnishing, and Garden (Lippincott, 1927), ch. XII “Spanish Interiors,” pp. ~105–116, and ch. XIV “Furniture and Furnishings” (approximate: the archive.org scan spanishhousefora0000rexf's OCR)"
    checked: source
  - id: homes-and-gardens-mediterranean
    citation: "Pippa Blenkinsop, “Mediterranean decor – 11 ways to embrace this relaxed look at home,” Homes & Gardens, 2022-04-17"
    checked: source
  - id: livingetc-mediterranean-decor
    citation: "Iokasti Sotirakopoulou, “For Living Rooms That Feel Like a Year Round Holiday, This Is How I’d Style One With Mediterranean Decor in 2026,” Livingetc, 2026-02-23, https://www.livingetc.com/features/mediterranean-living-room-decor-ideas"
    checked: secondhand
  - id: livingetc-mediterranean-guide
    citation: "Livingetc, “Mediterranean Interior Design — Everything You Need To Know,” 2026-04-14, https://www.livingetc.com/advice/mediterranean-interior-design"
    checked: secondhand
tendencies:
  # Every source asks for few pieces with space around each; the sources give no figure, so 0.72, between no
  # profile's usual reading and Japandi's emptier floor, is an interpretation.
  - measure: openFloor
    minimum: 0.72
  # Seats and chests along the walls (Byne and Stapley's salon plans); the same ceiling as classical-symmetry's,
  # one floated seat in three, is an interpretation.
  - measure: floated
    maximum: 0.34
  # Byne and Stapley's salon plans set every piece square to the walls, the chairs "stiffly set" around them.
  - measure: angledPieces
    minimum: 0
    maximum: 0
  # The chairs set in rows at right angles to the chimney-place, or gathered at the brazier; a window stands in
  # for the brazier, which no room holds.
  - measure: naturalFocalZones
    minimum: 1
  # Tile and brick floors left bare or with a few rugs (Newcomb); at most one in a room is an interpretation.
  - measure: rugs
    maximum: 1
  # Potted plants indoors (Homes & Gardens: "plenty of houseplants"); at least two is an interpretation.
  - measure: plants
    minimum: 2
allowsRugsOffDirections: false
allowsAngledFurniture: false
selection:
  favoredKinds: [bench, armchair, plant, consoleTable, sideboard, diningTable]
  avoidedKinds: [sectional]
  heightBias: standard
palette:
  - name: Whitewash
    hex: "#F3EEE4"
  - name: Terracotta
    hex: "#C0643C"
  - name: Sea blue
    hex: "#2E5E8C"
  - name: Olive
    hex: "#76784A"
materials: [walnut, terracotta, wrought iron, plaster, leather, linen]
---

# Mediterranean

A style profile after the Spanish and Italian interiors that American books of the early twentieth century described
for adaptation, with a current design publication for the plants, the palette and the materials. The style is as much
in its plaster, tile, iron and color as in its arrangement; the targets keep to what the sources say of the
arrangement. Named for the style; not affiliated with or endorsed by anyone.

## Arrangement

- Furnish with few pieces of real substance, and give each room enough to stand apart from its neighbors, since the fewness is what makes the room read clearly. (source: spanish-interiors-eberlein)
- Set seats, benches and chests along the walls, square to them, rather than out in the room or turned across it. (source: spanish-interiors-byne)
- Gather the chairs at the hearth, in two rows running out from it on either side, and where there is no fireplace, at the room's other source of warmth or light. (source: spanish-interiors-byne)
- Make room for intimacy as well, with a few small tables and comfortable chairs grouped about each. (source: spanish-interiors-byne)
- Leave the tile or brick floor mostly bare, with a single rug of subdued color where one is wanted. (source: spanish-house-newcomb)
- Turn the room toward its largest windows, onto the courtyard or the garden. (source: spanish-house-newcomb)
- Bring plants indoors in terracotta or woven pots. (source: homes-and-gardens-mediterranean)

## Avoid

- Crowding: a larger piece needs space free of small objects around it. (source: italian-renaissance-eberlein)
- Filling the room with too many things, where restraint is the style. (source: spanish-house-newcomb)
- Small ornaments scattered over every surface. (source: spanish-interiors-byne)

## Window coverings

- Use solid or louvered wooden shutters in warm walnut or whitewashed wood, or woven bamboo and reed blinds inside the frame, to temper harsh midday sun while keeping air moving. (source: livingetc-mediterranean-guide)
- Hang lightweight, breezy linen or sheer cotton drapery in whitewash, warm cream, or sun-faded earth tones on simple wrought-iron rods so curtains stir in the breeze. (source: livingetc-mediterranean-decor)
- Keep deep plastered window reveals clean and avoid heavy, formal, darkly lined velvet draperies that shut out the garden and light. (source: spanish-house-newcomb)
