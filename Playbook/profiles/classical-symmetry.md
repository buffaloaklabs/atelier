---
schemaVersion: 2
id: classical-symmetry
title: Classical symmetry
kind: book
summary: "A formal, balanced arrangement after The Decoration of Houses: a main group turned to the fireplace and centered on its axis, pieces paired across it, small groups each with its own lamp, and tall pieces against the walls. Not affiliated with or endorsed by anyone."
version: 2
sources:
  - id: decoration-of-houses
    citation: "Edith Wharton and Ogden Codman Jr., The Decoration of Houses (1897), Project Gutenberg #40367"
    checked: source
  - id: decoration-of-houses-ch2
    citation: "Edith Wharton and Ogden Codman Jr., The Decoration of Houses (1897), ch. II"
    checked: source
  - id: decoration-of-houses-p20
    citation: "Edith Wharton and Ogden Codman Jr., The Decoration of Houses (1897), ch. II, p. 20 (archive.org scan decorationofhous00wharrich)"
    checked: source
  - id: decoration-of-houses-ch3
    citation: "Edith Wharton and Ogden Codman Jr., The Decoration of Houses (1897), ch. III"
    checked: source
  - id: decoration-of-houses-ch10
    citation: "Edith Wharton and Ogden Codman Jr., The Decoration of Houses (1897), ch. X"
    checked: source
  - id: decoration-of-houses-ch12
    citation: "Edith Wharton and Ogden Codman Jr., The Decoration of Houses (1897), ch. XII"
    checked: source
  - id: practical-book-ch6
    citation: "Harold Donaldson Eberlein, Abbot McClure and Edward Stratton Holloway, The Practical Book of Interior Decoration (Lippincott, 1919), ch. VI, pp. 283–290 (archive.org scan cu31924019525611)"
    checked: source
  - id: parsons-1915
    citation: "Frank Alvah Parsons, Interior Decoration: Its Principles and Practice (Doubleday, Page, 1915), pp. ~80–86 (approximate: the archive.org scan's OCR)"
    checked: source
  - id: homes-and-gardens-curtains
    citation: "Homes & Gardens, “These 16 curtain ideas take the guesswork out of this tricky window treatment to help you totally transform your space,” 2025-07-04, https://www.homesandgardens.com/interior-design/curtain-ideas"
    checked: secondhand
tendencies:
  - measure: symmetry
    minimum: 0.85
  # The sources ask for the group centered on the hearth's axis and give no tolerance; 0.15 m, about the depth of a
  # sofa's arm, is an interpretation (decision 277).
  - measure: focalAxisOffset
    maximum: 0.15
  - measure: naturalFocalZones
    minimum: 1
  - measure: floated
    maximum: 0.34
  - measure: tallPiecesAgainstWalls
    minimum: 1
    maximum: 1
  - measure: rugs
    minimum: 1
    maximum: 1
  - measure: rugsOffDirections
    minimum: 0
    maximum: 0
  - measure: angledPieces
    minimum: 0
    maximum: 0
  - measure: seatsServed
    minimum: 0.67
allowsRugsOffDirections: false
allowsAngledFurniture: false
selection:
  favoredKinds: [armchair, sideTable, tableLamp, bookshelf, consoleTable]
  avoidedKinds: [sectional]
  heightBias: standard
palette:
  - name: Ivory
    hex: "#F2EBDD"
  - name: Deep green
    hex: "#2F4A3A"
  - name: Walnut
    hex: "#5C4033"
materials: [walnut, marble, wool, linen]
---

# Classical symmetry

A profile after a book, not a person: it restates in its own words the arrangement Wharton and Codman's book describes,
with two books of the same tradition by Parsons and by Eberlein, McClure and Holloway, and is not affiliated with or
endorsed by anyone.

## Arrangement

- Make the fireplace the focus: center the main seating group on it, with the middle of the group on the hearth's axis (without a fireplace, on the room's strongest feature), and pair pieces across that axis. (source: decoration-of-houses-p20)
- Place the pieces on the fireplace's two sides at equal distances from it, each answering its partner, so the group is balanced on the fireplace as its central object. (source: practical-book-ch6)
- Turn the main group to the fireplace, or without one to a window, before a TV. (source: decoration-of-houses-p20)
- Answer an off-center door with a tall piece of matching outline on the opposite side of the room. (source: decoration-of-houses-ch3)
- Balance pieces by matching outline and size; they need not be identical. (source: decoration-of-houses-ch3)
- Gather chairs in small groups around tables, each group with a lamp of its own. (source: decoration-of-houses-ch10)
- Stand tall pieces such as bookcases and cabinets against the walls, in scale with the room. (source: decoration-of-houses-ch12)
- Place a seat by a window so its light falls on what is read or worked on. (source: decoration-of-houses-ch2)
- Lay a rug centered in the room with floor showing all around it. (source: decoration-of-houses)

## Avoid

- A path between doors that runs across the hearth. (source: decoration-of-houses-ch3)
- A seat in line with a doorway. (source: decoration-of-houses-ch3)
- A rug fitted from wall to wall. (source: decoration-of-houses)
- Tall pieces standing free in the middle of the room. (source: decoration-of-houses-ch12)
- Pieces set across the room's corners, which break its lines. (source: parsons-1915)

## Window coverings

- Hang paired, working curtains able to draw fully across the glass at night and pull back cleanly by day, hung inside the casing or close beneath the cornice rather than partway down a bare wall. (source: decoration-of-houses)
- Choose tailored pinch-pleat drapery to the floor in substantial silk, velvet, or heavy linen, in ivory, walnut brown, or deep green, or fit a tailored Roman shade or inside-mounted wood blind that leaves the window trim clear. (source: homes-and-gardens-curtains)
- Avoid fixed ornamental festoons that cannot be drawn, and avoid redundant layers of sheer curtains that obscure the window's architectural trim. (source: decoration-of-houses)
