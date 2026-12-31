# Coverings export

A layout's proposed window coverings, keyed by MagicPlan uid, as a small JSON file for the house project's session to read (decision 898). Drawing Room writes it and never reads it back, and it never writes into the house project's folder: the owner or the coordinator hands the file over.

## Making one

- In the studio, Layout > Export Proposed Coverings writes `ATELIER_DATA_DIR/exports/coverings/<room>-<variant>.json` (`<room>` is the room's slug, `<variant>` the layout's name) and says where, with Show in Finder.
- From the command line, `swift run atelier export coverings <room> <layout> --output <file.json>` writes the same file anywhere.

A layout that proposes no coverings exports nothing. Only the layout's *proposals* are exported, not what the room records; a window the layout proposes `none` for is in the file (it means "leave it bare"). The same bytes come out every time: keys are sorted and nothing is time-stamped.

## Format, `schemaVersion` 1

Every length is in meters (multiply by 39.3701 for inches), as in every Drawing Room file. A field that does not apply is left out.

Top level:

| Field | Meaning |
|---|---|
| `schemaVersion` | `1`. A reader should refuse a file with a larger number. |
| `format` | `"drawing-room-window-coverings"`. |
| `units` | `"meters"`. |
| `room` | `{id, name}`: Drawing Room's room. |
| `variant` | The layout's name. |
| `assumptions` | The working figures every `extent` was computed from (below), so a reader knows what was assumed. |
| `openings` | One entry per proposal that can be keyed by uid, in the room's opening order. |
| `unplaced` | `[{openingID, reason}]`: proposals for an opening with no MagicPlan uid (a room added before openings recorded it; match it to its plan first). |

An entry of `openings`:

| Field | Meaning |
|---|---|
| `uid` | MagicPlan's floor-level `<symbolInstance>` uid for the window or door: the key to join on. Not the wall item's own `uid`. |
| `openingID` | Drawing Room's ID for it (`window-1`), for reading the file by eye. |
| `kind` | `window`, `door` or `closetDoor`. A covering on a door is on its glass. |
| `wall`, `wallLength` | The wall it is in, and that wall's length. |
| `offset`, `width`, `sill`, `height` | The opening's own measurements: from the wall's start to its near edge, across, to its bottom, and up. |
| `covering` | The layer nearest the glass (a layer, below). |
| `over` | A drapery hung in front of `covering`, on the room side; a layer. Present only when the layout proposes one. |

A layer:

| Field | Meaning |
|---|---|
| `type` | `honeycomb`, `roller`, `woodBlind`, `sheerBlind`, `zebra`, `vertical`, `panel`, `roman`, `drapery` or `none`. |
| `mount` | `inside`, `outside` or `onDoor`; absent when unsaid. |
| `opacity` | `sheer`, `lightFiltering`, `roomDarkening` or `blackout`; absent when unsaid. |
| `material`, `description` | Plain words. |
| `length` | A drapery's length: `sill`, `apron` or `floor`. |
| `color` | `{l, a, b}`, CIELAB under D65, when the layout gives one. |
| `product` | `{catalogID, entryID, name}`: a match taken from the owner's covering catalog. A label. |
| `extent` | The span the layer is assumed to take on its wall (below); absent for `none`. |
| `conflicts` | `[]`, or each place the extent would cross a neighboring opening's frame or a wall's end. |

An `extent` is `{from, to, bottom, top}`: `from` and `to` are meters along the wall from its start, and `bottom` and `top` are meters above the floor. It is not clamped to the wall, so one that runs off the wall shows as one.

- Inside, on a door, or no mount said: the opening's frame.
- Outside: the frame plus `outsideSideAllowance` each side and `outsideTopAllowance` above, kept under the wall's top.
- Drapery: a stack each side of the opening, `max(draperyMinimumStack, width * draperyStackRatio)` wide, from the outside mount's top down to its length (the floor when unsaid, the sill, or `apronDrop` below the sill).

These are working figures from the house project's rule of thumb (3″ each side, 4″ above), changeable, and not a maker's. `assumptions` carries the values used: `outsideSideAllowance` 0.0762, `outsideTopAllowance` 0.1016, `draperyStackRatio` 0.25, `draperyMinimumStack` 0.15, `apronDrop` 0.1016. How far an outside-mounted shade projects, a drapery's real stack-back, and how far a track runs past the frame are not known, so the file carries none of them.

A conflict is `{kind, overlap}` plus, for a neighbor, `openingID` and, when it has one, `uid`:

- `neighboringOpening`: the extent overlaps another opening on the wall, by span and by height. A frame that only touches the extent is no conflict. `overlap` is how far across, in meters.
- `wallStart` or `wallEnd`: the extent runs past the wall's start or end by `overlap` meters.

## Example

Made-up values:

```json
{
  "assumptions": {
    "apronDrop": 0.1016,
    "draperyMinimumStack": 0.15,
    "draperyStackRatio": 0.25,
    "outsideSideAllowance": 0.0762,
    "outsideTopAllowance": 0.1016
  },
  "format": "drawing-room-window-coverings",
  "openings": [
    {
      "covering": {
        "conflicts": [
          {"kind": "neighboringOpening", "openingID": "window-2", "overlap": 0.12, "uid": "example-uid-2"}
        ],
        "extent": {"bottom": 0.9, "from": 0.2, "to": 1.58, "top": 2.1},
        "material": "Example Linen",
        "mount": "outside",
        "type": "roller"
      },
      "height": 1.2,
      "kind": "window",
      "offset": 0.4,
      "openingID": "window-1",
      "sill": 0.9,
      "uid": "example-uid-1",
      "wall": "wall-2",
      "wallLength": 4.2,
      "width": 1.0
    }
  ],
  "room": {"id": "example-room", "name": "Example Room"},
  "schemaVersion": 1,
  "unplaced": [],
  "units": "meters",
  "variant": "example"
}
```
