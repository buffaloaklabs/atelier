---
title: General
appliesTo: []
version: 1
---

# General

Practice for arranging any room. Every number a rule owns is written as a placeholder, which the prompt fills in from
the design rules' thresholds.

### Sight lines from the entry

Principle: From the doorway a person should see into the room and toward what it is arranged around, not the back of a tall piece or a row of seat backs.
In a plan: Keep tall pieces out of the line of sight from the main door, and let the seating group open toward the way in.
Source: general practice, unverified
Rules: `groupOpensToEntry`

### Anchoring a grouping

Principle: A seating or sleeping area reads as composed when it is arranged around a single focus: a fireplace, a window with a view, a TV or the bed itself.
In a plan: Give each zone a focal point and turn its main seat to face it squarely, the angle between the seat's facing and the focus {threshold:seatingFacesFocal/angle}.
Source: Wharton and Codman, The Decoration of Houses (1897), ch. II; Merrell et al., Interactive Furniture Layout Using Interior Design Guidelines (SIGGRAPH 2011)
Rules: `focalPointDefined`, `seatingFacesFocal`

### A way past the group, not through it

Principle: The walk through a room should pass beside a seating group, never between the seats and what they face, so the group is not cut in two.
In a plan: Route the way between doors behind or beside the seating, and keep the floor between a seat and its fire or TV free of through traffic.
Source: Alexander et al., A Pattern Language (1977), patterns 181 and 185
Rules: `routeAvoidsSeating`

### Symmetry and asymmetry

Principle: Symmetry gives a room order: pieces of matching outline and size answer each other across an axis, though they need not be identical, and an off-center door can be answered by a piece of its height and width.
In a plan: Pair pieces of matching outline across the focal axis, and answer an off-center door with a tall piece on the opposite side. Where a design profile's guidance asks for something else, such as pieces off center, the profile's guidance takes precedence.
Source: Wharton and Codman, The Decoration of Houses (1897), ch. III
Rules: `balance`

### Negative space

Principle: Open floor is part of the design, but a large patch that nobody uses or crosses makes a room look unfinished.
In a plan: Leave open floor where people walk and gather, and give a stretch of empty floor a purpose, such as a reading chair or a plant, rather than leave it bare.
Source: general practice, unverified
Rules: `deadZone`

### Mixing heights

Principle: A room reads better when its pieces rise to different heights, with the tall ones where they take no light from the windows.
In a plan: Stand bookshelves and tall cabinets on solid wall, keep what stands under a window below its sill, and do not set a TV or a lamp on a low piece in front of the glass.
Source: general practice, unverified
Rules: `windowBlocking`

### Scale to the room

Principle: Pieces look right when they are in proportion to the room, to the wall they stand on and to each other.
In a plan: Keep the ratio of a sofa's length to its wall's length {threshold:furnitureScale/sofaToWall}, and of a coffee table's length to the sofa's {threshold:furnitureScale/coffeeTableToSofa}; furnish the floor without crowding it.
Source: Wharton and Codman, The Decoration of Houses (1897), ch. XII
Rules: `furnitureScale`

### Color and material coherence

Principle: A room hangs together when a few colors and materials repeat across it rather than every piece bringing its own.
In a plan: A floor plan shows no color, so state the palette and materials in the layout's style direction and repeat each material in more than a single piece.
Source: general practice, unverified

### Lighting in layers

Principle: A room needs general light to move around in and pools of light where people read or work, rather than a single even glare.
In a plan: Give the room a ceiling light or lamps for general light, and put a lamp {threshold:lightingLayers/lampDistance/acceptable} from every reading seat and desk chair; for a seat against a wall, a wall lamp beside it is one way to give it its pool of light.
Source: Alexander et al., A Pattern Language (1977), pattern 252; Wharton and Codman, The Decoration of Houses (1897), ch. X
Rules: `lightingLayers`

### Every front usable

Principle: What is used from its front needs floor in front of it: a drawer has to open, a shelf has to be reached, and a seat should look into the room.
In a plan: Keep {threshold:frontIsOpen/clearAheadOfShelf} of floor clear ahead of shelving and {threshold:frontIsOpen/clearAheadOfDresser} ahead of a dresser, and turn no seat to face a nearby wall.
Source: Panero and Zelnik, Human Dimension & Interior Space (1979), section C2.1, "Wall Unit/Access by Female" and section C2.3, "Dresser/Bed Clearances"; Merrell et al., Interactive Furniture Layout Using Interior Design Guidelines (SIGGRAPH 2011), table 1, crediting Panero and Repetto
Rules: `frontIsOpen`, `seatFacesRoom`

### Doorways left clear

Principle: A person coming through a door needs room beside it to open it and floor ahead to step into, turn and close it.
In a plan: Keep furniture {threshold:doorwayUncrowded/clearBeside} away from each side of a doorway along its wall, and leave {threshold:doorClearDepth/clearDepth} of open floor ahead of it.
Source: 2010 ADA Standards for Accessible Design, 404.2.4.1
Rules: `doorwayUncrowded`, `doorClearDepth`

### Window coverings

Principle: Window coverings should admit full daylight when open and draw or lower cleanly for privacy and darkness, with shades and blinds fitted neatly inside the frame and drapery hung so it clears the glass when open, unless a profile's architectural trim calls for hanging inside the casing, in materials and colors tied to the room.
In a plan: A floor plan shows no window covering, so state each window or glazed door's covering on the layout, matching its type, mount, opacity, material and color to the room's use and style, or leaving it bare where privacy and style allow, while keeping bedrooms darker than living rooms.
Source: Wharton and Codman, The Decoration of Houses (1897), ch. V; Homes & Gardens, "These 16 curtain ideas take the guesswork out of this tricky window treatment to help you totally transform your space" (2025), https://www.homesandgardens.com/interior-design/curtain-ideas
