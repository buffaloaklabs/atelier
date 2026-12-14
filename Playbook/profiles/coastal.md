---
schemaVersion: 2
id: coastal
title: Coastal
kind: style
summary: "A light, breezy room that a beach house would be: mostly a matter of white and sand colors and natural fibers, and in its arrangement few, low pieces turned to the window, the middle of the floor left open and anything tall kept to the walls."
version: 1
sources:
  - id: houzz-coastal
    citation: "Lisa Frederick, “So Your Style Is: Coastal,” Houzz, 2012-03-02"
    checked: source
  - id: chairish-beach-house
    citation: "Dennis Sarlo, “Beach House Design Ideas From the Pros,” Chairish Blog, 2021-07-16, quoting the designer Sarah Barnard"
    checked: source
  - id: firstdibs-beach-houses
    citation: "Jess Cherner and Trent Morse, “14 Ravishing and Restful Beach Houses,” The Study (1stDibs), 2025-06-18"
    checked: source
  - id: homes-and-gardens-coastal
    citation: "Jennifer Ebert, “Coastal living room ideas – 15 essential style rules for modern beach house decor,” Homes & Gardens, updated 2022-11-09, quoting the designer Becca Casey"
    checked: source
  - id: livingetc-coastal
    citation: "Faaizah Shah, “‘Not a Seashell in Sight’ — 7 Modern Coastal Living Room Ideas That Set a Cool, Laidback Tone,” Livingetc, 2024-07-18"
    checked: source
  - id: homes-and-gardens-coastal-home
    citation: "Andrea Childs, “How to decorate a coastal home – with Emma Sims Hilditch's expertise,” Homes & Gardens, 2022-11-09, https://www.homesandgardens.com/interior-design/how-to-decorate-a-coastal-home"
    checked: secondhand
  - id: homes-and-gardens-sheer
    citation: "Charlotte Olby, “Interior designers love sheer window treatments – here's why it is the easiest summer update for your home,” Homes & Gardens, 2024-06-23, https://www.homesandgardens.com/interior-design/window-treatments/sheer-window-treatments"
    checked: secondhand
tendencies:
  # Coastal style is mostly palette and materials; these are the few things its sources say about arrangement.
  # Every bound is an interpretation: the sources ask in words for few pieces, low pieces, the seating turned to the
  # view and tall pieces kept to the edges, and none gives a number.
  - measure: naturalFocalZones
    minimum: 1
  - measure: openFloor
    minimum: 0.7
  - measure: lowness
    minimum: 0.6
  - measure: tallPiecesAgainstWalls
    minimum: 1
allowsRugsOffDirections: false
allowsAngledFurniture: false
selection:
  favoredKinds: [sofa, armchair, coffeeTable, rug, plant]
  avoidedKinds: []
  heightBias: low
palette:
  - name: Crisp white
    hex: "#F7F5F0"
  - name: Sand
    hex: "#D8C8A8"
  - name: Pale sea blue
    hex: "#BFD4DE"
  - name: Navy
    hex: "#1F3A5A"
  - name: Driftwood
    hex: "#A89F91"
materials: [linen, cotton, jute, sisal, seagrass, rattan, wicker, whitewashed oak]
---

# Coastal

## Arrangement

- Turn the main seating toward the largest window and its view, and let the view rather than an object be the room's focus. (source: firstdibs-beach-houses)
- In a bedroom with a view, face the bed toward the window where the room allows it. (source: firstdibs-beach-houses)
- Choose low pieces with simple outlines, so the eye runs over them to the windows. (source: chairish-beach-house)
- Furnish with fewer pieces than the room could hold, and keep the middle of the floor open so the room feels as though a breeze could pass through it. (source: houzz-coastal)
- Keep the sight lines to the windows clear: set any tall piece against a wall at the edge of the room, never out in the floor between the seats and the view. (source: houzz-coastal)
- In an open room, let a rug mark each area rather than a piece of furniture standing across the floor. (source: livingetc-coastal)

## Avoid

- Over-furnishing the room. (source: homes-and-gardens-coastal)
- Clogging the center of the room with furniture and accessories. (source: houzz-coastal)
- Anything standing in front of a window or blocking the view. (source: houzz-coastal)

## Window coverings

- Leave prime view windows bare where privacy allows, or dress living and dining windows in airy sheer or light-filtering linen and cotton curtains in crisp white, sand, or pale sea blue that diffuse glare while keeping the view open. (source: homes-and-gardens-sheer)
- Fit tailored linen Roman shades or clean white wood blinds inside the frame where sun control and easy airflow are needed, adding pale room-darkening lining in bedrooms. (source: homes-and-gardens-coastal-home)
- Hang floor-length panels lightly from simple rods outside the glass so open curtains clear the window and let daylight flood the room, avoiding dark or formal ornate drapery. (source: homes-and-gardens-sheer)
