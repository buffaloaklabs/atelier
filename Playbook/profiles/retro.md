---
schemaVersion: 2
id: retro
title: Retro (sixties and seventies)
kind: style
summary: "The sixties and seventies living room: a single low, inward-facing seating group of modular pieces pulled off the walls into the room, a room within the room as the conversation pit made it, set on a deep shag rug and turned to the fireplace or the hi-fi, in warm earth tones and bold pattern. Unlike mid-century modern, it gathers the seating in the middle of the floor rather than keeping the pieces close to the walls."
version: 1
sources:
  - id: moma-italy-1972
    citation: "Emilio Ambasz, ed., Italy: The New Domestic Landscape (Museum of Modern Art, 1972), the section “Objects selected for their implications of more flexible patterns of use and arrangement” (Matta's Malitte, Bellini's Camaleonda, Boeri's Serpentone), read in MoMA's scan of the catalog"
    checked: source
  - id: time-fall-of-the-pit
    citation: "“Design: Fall of the Pit,” Time, February 22, 1963, read in Time's online archive"
    checked: source
  - id: time-miller-house
    citation: "“Introducing the Miller House,” Time photo essay, May 11, 2011, read in Time's online archive"
    checked: source
  - id: another-conversation-pit
    citation: "“The Conversation Pit,” AnOther Magazine, August 18, 2015"
    checked: source
  - id: mental-floss-shag
    citation: "Jake Rossen, “Fuzzy Memory: Why Shag Carpeting Fell Out of Fashion,” Mental Floss, October 6, 2025"
    checked: source
  - id: cooper-hewitt-casements
    citation: "Susan Brown, “Casements with More Structural Interest,” Cooper Hewitt, Smithsonian Design Museum, 2013-11-04, https://www.cooperhewitt.org/2013/11/04/casements-with-more-structural-interest/"
    checked: secondhand
  - id: vam-post-war-textiles
    citation: "“Post-war textiles,” Victoria and Albert Museum, last updated April 17, 2024, https://www.vam.ac.uk/articles/post-war-textiles"
    checked: secondhand
  - id: cranbrook-magnum
    citation: "Jack Lenor Larsen and Win Andersen, Magnum (1970), Cranbrook Art Museum, https://cranbrookartmuseum.org/artwork/jack-lenor-larsen-win-andersen/"
    checked: secondhand
tendencies:
  # The conversation pit and the modular group that stood in for it sit out in the room, a room without walls, with
  # the seats in it; the sources give no share, so three in four lounge seats off the walls is an interpretation that
  # leaves room for a chair kept by a wall.
  - measure: floated
    minimum: 0.75
  # One gathered group, the pit, rather than several.
  - measure: seatingGroups
    maximum: 1
  # Cushion systems seated near the floor; the bound is set above mid-century modern's.
  - measure: lowness
    minimum: 0.85
  # A shag rug under the group.
  - measure: rugs
    minimum: 1
allowsRugsOffDirections: false
allowsAngledFurniture: false
selection:
  favoredKinds: [sectional, sofa, ottoman, coffeeTable, rug, floorLamp]
  avoidedKinds: [bookshelf, wardrobe]
  heightBias: low
palette:
  - name: Avocado
    hex: "#6B7A2E"
  - name: Harvest gold
    hex: "#DA9A1E"
  - name: Burnt orange
    hex: "#C0581E"
  - name: Chocolate brown
    hex: "#4A2E1E"
materials: [shag wool, velvet, molded plastic, chrome, walnut veneer]
---

# Retro (sixties and seventies)

## Arrangement

- Gather the seating into one round or U-shaped group, as the conversation pit did, rather than lining the pieces along the walls. (source: another-conversation-pit)
- Pull the group off the walls into the open floor, so it reads as a room within the room, defined without walls of its own. (source: time-miller-house)
- Build the group from low modular seats, cushions and ottomans that combine and rearrange, in an L or a U. (source: moma-italy-1972)
- Turn the group toward the fireplace, or toward the hi-fi or the television where there is no fireplace. (source: another-conversation-pit)
- Lay a deep-pile shag rug under the group to mark its floor, in a color that hides wear, such as avocado or brown. (source: mental-floss-shag)
- Keep the group apart from the paths through the room, so it can stay a quiet place of its own or join the rest of the room at a party. (source: time-fall-of-the-pit)

## Avoid

- Seats strung along the walls facing across an empty middle of the room. (source: another-conversation-pit)
- A path that runs along the group's open edge, where people passing stand over those seated. (source: time-fall-of-the-pit)
- Tall, upright formal seating that breaks the group's low line. (source: moma-italy-1972)

## Window coverings

- Hang floor-to-ceiling open-weave linen casement curtains on clean ceiling tracks to filter daylight across wide glass without breaking the room's low horizontal line. (source: cooper-hewitt-casements)
- Hang drapery in large-scale, boldly colored fabric, as the late sixties moved from delicate prints to bigger motifs. (source: vam-post-war-textiles)
- Favor rich texture and bold, lively color in drapery fabric over pale, delicate treatments. (source: cranbrook-magnum)
