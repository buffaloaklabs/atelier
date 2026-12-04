---
schemaVersion: 1
id: eclectic-bohemian
title: Eclectic and Bohemian
kind: style
summary: "A collected, layered room: denser than most, with rugs overlapping and turned off the walls, pieces set at angles and plants throughout, and open floor still kept on purpose. Named for the style; not affiliated with or endorsed by anyone."
version: 2
sources:
  - id: homes-and-gardens-interviews
    citation: "Justina Blakeney, interviews in Homes & Gardens (2025), among them Pip Rich, “3 Design Lessons Justina Blakeney Just Taught Us About Refined Maximalism,” 2025-10-20"
    checked: source
  - id: the-new-bohemians
    citation: "Justina Blakeney, The New Bohemians (Abrams, 2015), known through the publisher's page"
    checked: secondhand
  - id: wit-and-delight
    citation: "Justina Blakeney, interview in Wit & Delight"
    checked: secondhand
tendencies:
  # The floor keeps some open floor, after Blakeney; the 0.75 ceiling is an interpretation, since the source asks
  # for bare floor, not a density (decision 279).
  - measure: openFloor
    minimum: 0.45
    maximum: 0.75
  - measure: symmetry
    maximum: 0.6
  - measure: rugs
    minimum: 2
  - measure: rugsOffDirections
    minimum: 1
  - measure: plants
    minimum: 3
  - measure: angledPieces
    minimum: 0.15
  - measure: lowness
    minimum: 0.5
allowsRugsOffDirections: true
allowsAngledFurniture: true
selection:
  favoredKinds: [plant, rug, ottoman, armchair, floorLamp]
  avoidedKinds: []
  heightBias: low
palette:
  - name: Terracotta
    hex: "#C46A4A"
  - name: Teal
    hex: "#2A7F7A"
  - name: Mustard
    hex: "#D9A441"
materials: [rattan, jute, wool, ceramic]
---

# Eclectic and Bohemian

## Arrangement

- Layer rugs, with a smaller rug turned at an angle over a larger one. (source: homes-and-gardens-interviews)
- Set an accent chair or a side piece at an angle rather than square to the walls. (source: homes-and-gardens-interviews)
- Bring in plants as a main element of the room, at several heights. (source: the-new-bohemians)
- Mix low seating and floor cushions with chairs. (unsourced)
- Mix pattern and color freely across the textiles. (source: wit-and-delight)
- Keep some open floor among the layers, as a rest between the busy parts. (source: homes-and-gardens-interviews)

## Avoid

- Filling every bit of floor, which leaves the layers no room to be seen. (source: homes-and-gardens-interviews)
- A single rug squared neatly to the walls with nothing over it. (source: homes-and-gardens-interviews)
