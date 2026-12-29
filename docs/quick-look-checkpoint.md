# Quick Look checkpoint: a room at true scale on Vision Pro

This checkpoint answers one question: when you open an exported room on Apple Vision Pro, is it the right size? You export a room and its furniture as a 3D file, send it to the headset, open it, and check its measurements with a tape measure.

It takes about fifteen minutes. You need the Mac with this repository, the Vision Pro, and a tape measure.

> **Not yet tried on a device.** The export has been checked on the Mac. Nobody has yet done steps 2 and 3 on a Vision Pro, so four things there are expected but not confirmed:
>
> - that AirDrop opens the file in Quick Look;
> - that Quick Look shows the model at real size;
> - that you move the model by pinching and dragging the bar below it;
> - that closing and reopening the file brings it back to real size.
>
> Your first run is the check. Where the headset behaves differently, note what you saw, and carry on as best you can.

## 1. Export the room

In Terminal, in the repository's folder, run:

```
swift run atelier export usdz living-rect good --output ~/Desktop/living-rect.usdz
```

This writes `living-rect.usdz` to your Desktop: the made-up rectangular living room with its "good" furniture layout. The first run builds the tool and takes a minute or two; it ends with `Wrote …/living-rect.usdz`.

Two options, if you want them:

- `--wall-opacity 0.4` makes the walls see-through, so you can look into the room from outside it.
- `--ceiling` adds a ceiling. Leave it off for this checkpoint, so you can see into the room from above.

Leaving out `good` exports the empty room.

## 2. Get the file to the Vision Pro

Use either one.

- **AirDrop.** In Finder, Control-click `living-rect.usdz` on the Desktop, choose Share, then AirDrop, and pick the Vision Pro. On the headset, accept the file. It should open in Quick Look.
- **iCloud Drive.** Drag `living-rect.usdz` into iCloud Drive in Finder. On the headset, open the Files app, find it in iCloud Drive (give it a minute to sync) and tap it. It should open in Quick Look.

## 2a. Or send it from Drawing Room

Drawing Room can send a layout to the headset itself. This replaces steps 1 and 2.

> **Not yet tried on a device.** The send has been checked against the headset's software, but nobody has yet worn the headset during one. Whether the room shows at true scale, and whether it stays after Drawing Room closes the session, is what your first run finds out.

1. In Drawing Room, select the room in the sidebar and the layout in the strip.
2. Choose Layout > Send to Vision Pro, or press **3D** in the toolbar and click **Send to Vision Pro** in the view's top-right corner. If the layout fails a hard rule, Drawing Room asks first; choose Send Anyway to see it all the same. The sheet writes the file and sends it straight away. If the sheet's destination is **Anchored in the room**, choose **In Apple's viewer**; Drawing Room remembers the last one you used.
3. For this checkpoint, turn off **Ceiling** before you put the headset on, so you can see into the room from above. Drawing Room writes the file again and sends it again. Wait until the sheet says **Sent to your Vision Pro** after the change; the first send, with the ceiling, may already have arrived.
4. Put on the headset.
   - If you have chosen the headset before, or Mac Virtual Display is running, the sheet says **Sent to your Vision Pro**. Look for the room in the headset.
   - If the sheet says no Vision Pro was found, click **Choose Vision Pro…** and pick it from the list. Drawing Room remembers it for the next send. Layout > Forget Vision Pro clears it.
   - If nothing arrives, click **Show in Finder** and AirDrop the file as in step 2.
5. If the sheet says it went as a **live stage**, the room appears in the headset without opening anything; measure it as in step 4 below. If it went as a **file**, or you sent it by AirDrop, carry on from step 3, "Open it", and measure as in step 4.

The sheet's line under "Sent to …" names how the room went: as a **live stage** (the room streamed to the headset) or as a **file**. Note which one it says.

## 3. Open it

Quick Look should show the room as a 3D model at its real size.

- Walk to an open area in your real room with space around you. The model is up to about 5 m (16 feet) across.
- **Note where the model appeared when it opened:** around you, in front of you, or off to one side.
- To move the model, look at the bar below it, then pinch and drag.
- If you resize it by pinching with both hands, close the file and open it again. It should reopen at real size.

What you should see: a floor, four walls 8′ 0″ (2.44 m) high with a door and two windows cut into them, and the furniture as simple colored boxes. Each piece that has a front (the sofa, chairs, TV, shelves) has a darker strip along the top of its front, so you can see which way it faces. Walls are drawn 4″ (10 cm) thick, on the outside of the room, so the inside of the model is the room's real size.

## 4. Check the measurements

**Measure a wall's height first.** Stand the tape on the model's floor, against the inside of any wall, and read its top. It should be 8′ 0″ (2.44 m).

- If the wall is far from 8′ 0″, for example half as high, the headset has scaled the whole model to fit, and the export is not at fault. Try closing and reopening the file, and measure again. If it is still off, note the height you read, stop here and report back: the other measurements would be off by the same factor.
- If the wall is 8′ 0″, the model is at real size. Go on to the table.

For each measurement, move the model so one of its edges lines up with something real you can measure from, such as a real wall or the edge of a rug. Then hold the tape against the other edge. A difference of up to ½″ (about 1 cm) is fine: that is about how precisely you can line the tape up against a virtual edge.

| What | Where in the model | Should measure |
|---|---|---|
| A wall's height | Floor to the top of any wall, on the inside | 8′ 0″ (2.44 m) |
| The room's length | Inside face of the wall with the TV on it, to the inside face of the wall opposite, behind the sofa | 16′ 0″ (4.88 m) |
| The room's width | Inside face of the wall with the bookshelf, to the inside face of the wall opposite | 14′ 0″ (4.27 m) |
| The doorway's width | Across the door opening, in the wall with the TV | 3′ 0″ (0.91 m) |
| The doorway's height | Floor to the top of the door opening | 6′ 8″ (2.03 m) |
| The sofa's length | End to end | 7′ 2½″ (2.20 m) |
| The sofa's depth | Back to front | 3′ 1½″ (0.95 m) |
| The sofa's height | Floor to top | 2′ 9½″ (0.85 m) |

If you are short of time, measure the first four rows and the sofa's length.

## 4a. A piece's own model (optional)

When a piece in your catalog has a 3D model attached, and a layout puts that piece on an item, export the room with the
catalog so the item is drawn as the model:

```bash
swift run atelier export usdz <room> <layout.json> --pieces "$HOME/Library/Application Support/Atelier/house/pieces" --output ~/Desktop/room.usdz
```

The command prints a note for any piece whose model it drew as a plain box instead, with the reason. On the headset,
check that the model stands on the floor where the box would, faces the same way as the box's darker front strip did,
and measures what the piece's width, depth and height say. A model facing another way is the one thing the export
cannot see.

## 5. Report back

Tell the developer:

- whether the file opened, how you got it to the headset, and where the model appeared when it opened (around you, in front of you, or off to one side);
- anything in steps 2 and 3 that worked differently from how this page describes it;
- each measurement you took, and what the table says it should be;
- anything that looked wrong: a wall missing or in the wrong place, a door or window not cut through, furniture floating or sunk into the floor, a piece facing the wrong way (the sofa should face the TV), or the whole room looking too big or too small.

If the wall height was right but another measurement is off by more than an inch or two (3 to 5 cm), measure it again. If it is still off, report it: that points to the export, not the headset.
