---
schemaVersion: 2
id: traditional
title: Traditional
kind: style
summary: "A comfortable, furnished room in the English and American tradition: sofas with chairs drawn up beside them, every seat with a small table and a lamp of its own, the main group balanced about the fireplace or a large window on an area rug, and bookcases and cabinets flat against the walls. Fuller and more lamplit than Classical symmetry, and balanced rather than held to a strict axis."
version: 1
sources:
  - id: de-wolfe-ch10
    citation: "Elsie de Wolfe, The House in Good Taste (Century, 1913), ch. X, “The Drawing-Room,” Project Gutenberg #14715"
    checked: source
  - id: de-wolfe-ch11
    citation: "Elsie de Wolfe, The House in Good Taste (Century, 1913), ch. XI, “The Living-Room,” Project Gutenberg #14715"
    checked: source
  - id: de-wolfe-ch13
    citation: "Elsie de Wolfe, The House in Good Taste (Century, 1913), ch. XIII, “A Light, Gay Dining-Room,” Project Gutenberg #14715"
    checked: source
  - id: chairish-traditional
    citation: "Chairish, “Traditional Interior Design Guide: Expert Tips & Timeless Ideas,” The Chairish Blog, January 9, 2025"
    checked: source
  - id: homes-and-gardens-curtains
    citation: "Homes & Gardens, “These 16 curtain ideas take the guesswork out of this tricky window treatment to help you totally transform your space,” 2025-07-04, https://www.homesandgardens.com/interior-design/curtain-ideas"
    checked: secondhand
  - id: homes-and-gardens-layering
    citation: "Homes & Gardens, “How to layer window treatments like an interior designer,” 2025-03-18, https://www.homesandgardens.com/interior-design/window-treatments/how-to-layer-window-treatments"
    checked: secondhand
tendencies:
  # De Wolfe, ch. XI: "wherever there is a lone chair there is a small table to hold a reading-light"; every seat, where
  # Classical symmetry asks for two in three.
  - measure: seatsServed
    minimum: 1
  # De Wolfe's "dozens of lighting-fixtures, brackets, and lamps" (ch. X) and Chairish's layered lighting ask for a
  # lamplit room; 1.2 lamps per 10 square meters, above Japandi's cap, is an interpretation.
  - measure: lampsPerTenSquareMeters
    minimum: 1.2
  # Chairish: symmetrical arrangements around the focal point, with lamps and seating in pairs. De Wolfe (ch. XIII)
  # keeps strict pairing for the dining room, so the bound is well below Classical symmetry's; 0.5 is an
  # interpretation.
  - measure: symmetry
    minimum: 0.5
  - measure: naturalFocalZones
    minimum: 1
  - measure: rugs
    minimum: 1
  - measure: tallPiecesAgainstWalls
    minimum: 1
    maximum: 1
allowsRugsOffDirections: false
allowsAngledFurniture: false
selection:
  favoredKinds: [sofa, armchair, sideTable, tableLamp, coffeeTable, sideboard]
  avoidedKinds: [sectional]
  heightBias: standard
palette:
  - name: Cream
    hex: "#EFE6D2"
  - name: Burgundy
    hex: "#6E1F2B"
  - name: Navy
    hex: "#1F2F4A"
  - name: Mahogany
    hex: "#5A2E1E"
materials: [mahogany, cherry, walnut, velvet, damask, wool]
---

# Traditional

A style profile: it restates in its own words the comfortable, furnished room of the English and American tradition as
Elsie de Wolfe's book describes it, with a current guide to the style. Where Classical symmetry holds the main group to
the hearth's axis, this profile asks for a room that is balanced, full and lit at every seat.

## Arrangement

- Give every chair and sofa a small table within reach that holds a lamp, so no seat is without a light and a place to set something down. (source: de-wolfe-ch11)
- Draw comfortable chairs up beside the sofas, so the seats form conversation groups and no chair stands apart from the rest. (source: de-wolfe-ch10)
- In a large room, make several small conversation groups rather than one ring of seats. (source: de-wolfe-ch10)
- Set a sofa near the fireplace with a small table at its head, for tea or books. (source: de-wolfe-ch11)
- Arrange the main group about the fireplace or a large window and balance it there, with lamps, side tables and chairs in pairs across it. (source: chairish-traditional)
- Light the room in layers, with table lamps by the seats as well as the overhead light. (source: chairish-traditional)
- Lay an area rug under the main group to anchor it. (source: chairish-traditional)
- Stand bookshelves flat against the wall, and place china cabinets and sideboards against the walls for storage and display. (source: de-wolfe-ch11)
- In a dining room, place the furniture formally, with pieces that pair logically in pairs, such as consoles or cupboards flanking the chimney-piece. (source: de-wolfe-ch13)

## Avoid

- A chair set apart from every group, where a shy guest will sit alone. (source: de-wolfe-ch10)
- A seat with no table or lamp beside it. (source: de-wolfe-ch11)
- A piano or any single large piece placed so that it dominates the room. (source: de-wolfe-ch11)
- A sparse room stripped to a few pieces, as a minimal contemporary room is. (source: chairish-traditional)
- Surfaces littered with ornaments that are not used. (source: de-wolfe-ch10)

## Window coverings

- Hang tailored pinch-pleat drapery to the floor in rich silk, velvet, damask, or glazed chintz and printed linen in cream, burgundy, or deep navy, mounted high and wide on brass or turned wood rods. (source: homes-and-gardens-curtains)
- Layer light-filtering sheer curtains or tailored Roman shades close to the pane beneath lined outer hangings so harsh glare softens by day and the room feels warm and enclosed at night. (source: homes-and-gardens-layering)
- Avoid bare plastic blinds or stiff, dust-catching swags that block daylight and air. (source: homes-and-gardens-layering)
