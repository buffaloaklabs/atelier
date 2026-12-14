---
schemaVersion: 2
id: farmhouse
title: Farmhouse
kind: style
summary: "A plain, hard-working family room: the seating gathered to the hearth and set back against the walls, the table kept in the same room as the seats rather than apart, and things of daily use left in view. Mostly a matter of materials and palette; its arrangement asks little."
version: 1
sources:
  - id: country-houses-farm
    citation: "Andrew Jackson Downing, The Architecture of Country Houses (Appleton, 1850), section “What a Farm-house Should Be,” pp. 138–142 (archive.org scan architectureofco00down)"
    checked: source
  - id: country-houses-cottage
    citation: "Andrew Jackson Downing, The Architecture of Country Houses (Appleton, 1850), Design V, “A Workingman's Model Cottage,” p. ~97 (approximate: the archive.org scan's OCR, architectureofco00down)"
    checked: source
  - id: womans-home-decoration
    citation: "Catharine E. Beecher and Harriet Beecher Stowe, The American Woman's Home (J. B. Ford, 1869), ch. VI, “Home Decoration,” Project Gutenberg #6598"
    checked: source
  - id: womans-home-cottage
    citation: "Catharine E. Beecher and Harriet Beecher Stowe, The American Woman's Home (J. B. Ford, 1869), ch. XXXVI, the cottage plan, Project Gutenberg #6598"
    checked: source
  - id: hunker-origins
    citation: "Stefanie Waldek, “Wondering How Farmhouse Style Came To Be? Here's A Quick Overview,” Hunker (updated September 20, 2019)"
    checked: source
  - id: livingetc-farmhouse
    citation: "Lucy Lindfield, “What You Need to Know About Farmhouse-Style Interior Design,” Livingetc (April 6, 2026)"
    checked: source
  - id: homes-and-gardens-farmhouse-curtains
    citation: "Homes & Gardens, “Farmhouse curtain ideas – 15 beautiful yet rustic window treatments,” 2022-12-22, https://www.homesandgardens.com/interior-design/farmhouse-curtain-ideas"
    checked: secondhand
tendencies:
  # The hearth as the room's focus (hunker-origins, country-houses-farm).
  - measure: naturalFocalZones
    minimum: 1
  # The lounge in the corner or the recess beside the chimney (womans-home-decoration); the bound is classical
  # symmetry's, since the sources give none.
  - measure: floated
    maximum: 0.34
  # The living room as the family's common room and eating room (country-houses-cottage, womans-home-cottage). The
  # sources give no distance; 1.5 m, room for a walkway between the table and the seats but not a separate zone, is
  # an interpretation, and it is the opposite of mid-century modern's dining set well apart.
  - measure: diningGap
    maximum: 1.5
allowsRugsOffDirections: false
allowsAngledFurniture: false
selection:
  favoredKinds: [diningTable, bench, armchair, sideboard, bookshelf, rug]
  avoidedKinds: []
  heightBias: standard
palette:
  - name: Warm white
    hex: "#F3EFE6"
  - name: Weathered oak
    hex: "#A3876A"
  - name: Sage
    hex: "#9CA88C"
  - name: Iron black
    hex: "#2B2A28"
materials: [pine, oak, cotton, linen, iron]
---

# Farmhouse

A style named for the American farmhouse and its present-day revival. Most of what makes a room read as farmhouse is
its materials and colors: plain painted or worn wood, cotton and linen, white curtains, iron. Its arrangement asks
only a little, and this profile sets targets only on that. Named for the style; not affiliated with or endorsed by anyone.

## Arrangement

- Make the hearth, or a wood stove, the room's focus and gather the main seating group to it. (source: hunker-origins)
- Treat the living room as the family's common room, where they sit, work and eat together, so keep the table in the same room as the seats and near them rather than set apart. (source: country-houses-cottage)
- Set the sofa or settee back against a wall, in a corner or in the recess beside the chimney, rather than out in the floor. (source: womans-home-decoration)
- Give the room a broad, generous table that the whole family can sit around to work, read or write by its lamp. (source: womans-home-decoration)
- Lay a square of carpet in the middle of the room where people sit around the table, and a small rug before each seat. (source: womans-home-cottage)
- Keep things of daily use in view, on open shelves, a dresser or hooks, rather than hidden away. (source: livingetc-farmhouse)
- Prefer ample, solid, comfortable pieces of ordinary height to delicate or low ones. (source: country-houses-farm)
- Bring in plants, trailing ivy at a window or around a picture. (source: womans-home-decoration)

## Avoid

- Elegance and polished formal symmetry pursued at the cost of comfort and a simple domestic feeling. (source: country-houses-farm)
- Fussiness: ornament and pieces that serve no purpose. (source: livingetc-farmhouse)
- A small formal parlor favored over the room the family lives in. (source: country-houses-farm)
- Expensive cabinet pieces where a plain table under a cloth would serve. (source: womans-home-decoration)

## Window coverings

- Dress windows in honest natural fabrics such as soft linen, plain cotton, or ticking-stripe and subtle-check weaves in warm white, cream, or sage, hung with a relaxed gather or gentle pleat on matte black iron or natural wood rods. (source: homes-and-gardens-farmhouse-curtains)
- Pair inside-mounted woven wood shades, plain white wood blinds, or tailored linen Roman shades with light outer drapery panels, or use short café curtains in kitchens and breakfast nooks where top light matters. (source: homes-and-gardens-farmhouse-curtains)
- Leave workroom or kitchen windows bare when daylight and fresh air are the priority, and avoid stiff box pleats or heavy ornate pelmets. (source: womans-home-decoration)
