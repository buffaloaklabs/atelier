# M1 capture runbook

This runbook decides how Drawing Room captures rooms: with Apple Vision Pro (ARKit room tracking and plane detection) or with an iPhone (RoomPlan). You measure one room with a tape, capture it with both devices, and run a few commands on the Mac that score each capture against the tape.

Allow about an hour: 20–30 minutes for the tape, 5–10 minutes for each capture, 10 minutes on the Mac.

You need a tape measure, a pencil, the Vision Pro, the iPhone, the Mac with this repo, and the room with its lights on.

All commands run in Terminal from the repo's root:

```sh
cd path/to/atelier
```

## 0. Install the two apps

Both apps are named **Drawing Room Capture**. Both were installed for the five-minute check on 2026-09-28. Install again whenever the apps have changed since, as they have for the fixes that check led to.

The commands find each device's identifier in the file `.atelier-devices` in the repo's root. It is kept out of git, so a fresh clone does not have it. It holds two lines of this form (values elided here):

```text
ATELIER_VISION_DEVICE=<the Vision Pro's UDID>
ATELIER_PHONE_DEVICE=<the iPhone's UDID>
```

Each value is the one from the UDID column: run `xcrun devicectl list devices`, find the device's row, and copy the value in its **Identifier** column, without the `(UDID)` after it. The command finds the device's row in that list by this exact value; if it is not in the list, the command prints the list. If a command says no device is set, add the missing line to the file.

1. Connect the Vision Pro the way it was connected for development, then run:

   ```sh
   just install-capture vision
   ```

   The command builds the app first, which takes a minute or two, and needs the device only at the end. The Vision Pro usually locks when you take it off, so put it on (or have someone wear it) and keep it unlocked when the build finishes. If the device reports that it is locked, the command waits up to a minute for you to unlock it.

2. Unlock the iPhone, connect it by cable, then run:

   ```sh
   just install-capture phone
   ```

Each command builds the app with a new build number (the time in seconds since 1970, ten digits), installs it, and ends by printing a table with the app's row (`com.buffaloak.Atelier.VisionCapture` or `com.buffaloak.Atelier.PhoneCapture`) and a line `Installed … build <number> on …`. It exits with an error if the device does not list the app with the build number just built, or does not report which build it has.

If it says the device reports an older build (`the install did not replace the app`), copy any captures off the device first (step 3 or 4), then delete the app from the device by hand and run the command again. Deleting the app deletes its files.

**Reinstalling keeps captures.** Each build has a higher build number than the last, so installing upgrades the app in place, and the app's Documents folder, where the captures are, stays. Still, copy any captures you want to keep to the Mac before reinstalling (step 3 or 4): an upgrade is not a backup.

Ignore lines saying `Failed to load provisioning paramter list` or `devicectl manage create may support a reduced set of arguments`; they are harmless. If a command says the device is locked or not available, unlock it and run it again.

## Before you measure: a five-minute check

This check passed on both devices on 2026-09-28. Run it again only if installing or exporting has changed since. It checks on each device that the app installs, captures, keeps its files across a reinstall, and writes a file the Mac can read. None of this is kept: the captures are throwaways.

**If any step below fails or shows something other than what it describes, stop there and send back what you saw (the terminal output, or a photo of the screen), before measuring anything.**

If you have just installed both apps in step 0, installing again in steps 1 and 5 below is harmless; do it anyway, because the build numbers are what the check compares.

The throwaway files go in one folder on the Desktop. Make it first:

```sh
mkdir -p ~/Desktop/atelier-check
```

### The iPhone

1. **Install.** Unlock the iPhone, connect it by cable, and run:

   ```sh
   just install-capture phone
   ```

   The last line reads `Installed com.buffaloak.Atelier.PhoneCapture build <number> on …`. Write down the build number.

2. **A ten-second throwaway scan.** Open **Drawing Room Capture**, press **Start scan**, allow camera access, point the phone at one corner of any room and sweep across the two walls that meet there for about ten seconds, then press **Done**. After Processing, the main screen shows **Last export** with a file name `roomplan-<date>T<time>.json` and `Saved the JSON and the USDZ model.` The Extraction check below it will probably say it failed or show too few walls; that is expected for ten seconds. If the app says the scan could not be processed, scan again for a little longer. To see the files on the phone: open the **Files** app, then **Browse** > **On My iPhone** > **Drawing Room Capture**; both `roomplan-…` files are there.

3. **Install again and check the file survived.** Run the same command again:

   ```sh
   just install-capture phone
   ```

   The build number in the last line must be higher than the one you wrote down. The app restarts after an install, so its **Last export** section is gone; that is expected, and the file is still on the phone. List the app's files from the Mac:

   ```sh
   source .atelier-devices
   xcrun devicectl device info files --device "$ATELIER_PHONE_DEVICE" --domain-type appDataContainer --domain-identifier com.buffaloak.Atelier.PhoneCapture
   ```

   The throwaway `roomplan-<date>T<time>` files that Last export said were saved must still be listed. If this command fails, check in the Files app instead, and note that the command failed.

4. **Read the throwaway on the Mac.** This is the first time the Mac reads real `CapturedRoom` JSON. Because Last export is gone, send the file from the Files app: open **Files** > **Browse** > **On My iPhone** > **Drawing Room Capture**, touch and hold the `roomplan-<date>T<time>.json` file, choose **Share**, then **AirDrop**, and pick the Mac. Only the JSON is needed for this check. Then, on the Mac:

   ```sh
   mv ~/Downloads/roomplan-*.json ~/Desktop/atelier-check/roomplan.capture.json
   swift run atelier capture extract --source roomplan ~/Desktop/atelier-check/roomplan.capture.json --name "Check" --output ~/Desktop/atelier-check/roomplan.room.json
   ```

   Either `Extracted N walls and M openings to …` or `Extraction failed.` followed by what was found is a pass: the file decoded. A message saying the file `does not decode as a RoomPlan export`, with a key or type, is a failure; send that output back.

### The Vision Pro

5. **Install.** Connect the Vision Pro, put it on, and run:

   ```sh
   just install-capture vision
   ```

   Keep it unlocked when the build finishes. Write down the build number from the `Installed com.buffaloak.Atelier.VisionCapture build <number> on …` line.

6. **A thirty-second throwaway capture.** Open **Drawing Room Capture** from the Home View, press **Start**, and allow access to your surroundings. For about thirty seconds, look around one corner of the room, sweeping your gaze from floor to ceiling on the walls near it. Check three things:
   - The translucent **blue outlines sit on the real walls**: not shifted, rotated or floating in front of them. This is the one thing the Mac cannot check. If they do not sit on the walls, stop here and describe what you see. After thirty seconds they will not cover the whole walls; ARKit grows each outline as you keep looking at it.
   - **Current room wall planes** rises above 0. If it says no current room yet or stays at 0 while **Planes: wall** rises, keep looking around for another minute; note it if it never rises.
   - After **Stop** and **Export**, read the **Extraction check** under Last export and note its warnings. It may say it failed or found too few walls; that is expected for thirty seconds.

   Last export shows the file name `vision-<date>T<time>.json`. On the headset it is in the **Files** app under **On My Apple Vision Pro** > **Drawing Room Capture**.

7. **Install again and check the file survived.** Run:

   ```sh
   just install-capture vision
   ```

   The build number must be higher than the one you wrote down. As on the iPhone, the app's Last export section is gone after the install; that is expected. Then:

   ```sh
   source .atelier-devices
   xcrun devicectl device info files --device "$ATELIER_VISION_DEVICE" --domain-type appDataContainer --domain-identifier com.buffaloak.Atelier.VisionCapture
   ```

   The throwaway `vision-<date>T<time>.json` must still be listed. If this command fails, check in the Files app instead, and note that the command failed.

8. **Read the throwaway on the Mac.** Copy the file over the cable, replacing the file name after `Documents/` with the one the listing in step 7 printed:

   ```sh
   xcrun devicectl device copy from --device "$ATELIER_VISION_DEVICE" --domain-type appDataContainer --domain-identifier com.buffaloak.Atelier.VisionCapture --source Documents/vision-2026-10-01T183000.json --destination ~/Desktop/atelier-check/vision.capture.json
   swift run atelier capture extract --source vision ~/Desktop/atelier-check/vision.capture.json --name "Check" --output ~/Desktop/atelier-check/vision.room.json
   ```

   If the copy fails, send the file by AirDrop instead: open **Files** > **On My Apple Vision Pro** > **Drawing Room Capture**, pinch and hold the `vision-<date>T<time>.json` file, choose **Share**, then **AirDrop**, and pick the Mac. Then move it with `mv ~/Downloads/vision-*[0-9].json ~/Desktop/atelier-check/vision.capture.json` and run the extract command above.

   As for the iPhone, `Extracted …` or `Extraction failed.` is a pass, and `does not decode as a Vision Pro bundle` is a failure. Note any warnings it prints.

If every step passed, delete the throwaways so they do not get mixed up with the real captures:

```sh
rm -r ~/Desktop/atelier-check
```

Send back the check's notes with everything else (section 6, "What to send back"), even when everything passed.

## 1. Measure the room with the tape

Measure before you capture, so you are not tempted to adjust the tape to match a device.

### Wall order: always keep the wall on your right

Walk around the inside of the room with the wall on your **right hand**, and label the walls **A, B, C, …** in the order you pass them. (Seen from above, that order is counterclockwise.)

- **A** is the wall with the room's main door.
- A wall's **start** is the corner where you begin walking along it; its **end** is the corner where the next wall starts. Standing in the room facing a wall, its start is the corner on your right.
- Every straight stretch of wall is its own wall, including short ones in a bay or an L.

This rule works for every room shape. In an L-shaped room seen from above, with the main door on the bottom wall, the walk goes like this; each arrow is the direction you walk, and each wall starts where its arrow begins:

```text
    F starts here                   E starts here
       +<----------------- E ------------------+
       |                                       ^
       |                                       |
       F                                       D
       |                                       |
       v             C starts here             |
       |                 +------- C ------->---+   <- D starts here
       |                 ^
       |                 B    (C starts at the corner
       |                 |     that sticks out into the room)
       +------ A --->----+   <- B starts here
       ^
       A starts here (A has the main door)
```

At the corner that sticks out into the room (where B meets C), the wall is still on your right; you just turn right instead of left.

### What to measure

Measure to the nearest 1/16 inch where you can:

1. **Each wall's length**, corner to corner at about waist height, along the wall. Measure above the baseboards.
2. **Each door, window and open passage** (an archway with no door) in a wall:
   - **Offset**: from the wall's start to the near side of the opening.
   - **Width**: the opening itself, jamb to jamb, inside the trim. Do not include the trim (casing).
   - **Sill**: floor to the bottom of the opening (0 for a door or passage).
   - **Head**: floor to the top of the opening.
   - **Kind**: `door`, `window`, `passage` or `closet` (a closet door).
3. **The ceiling height**, floor to ceiling, in the middle of the room.

### The worksheet file

The worksheet must be a plain-text file. The simplest way to make one:

1. Copy the whole template below (from `# Drawing Room` to the `notes:` line).
2. In Terminal, run:

   ```sh
   pbpaste > ~/Desktop/worksheet.txt
   open -e ~/Desktop/worksheet.txt
   ```

3. Fill in your numbers in TextEdit and save. If TextEdit shows a formatting toolbar (fonts, bold), choose **Format > Make Plain Text** first. Curly quotes that TextEdit types are fine. Any other plain-text editor works too.

Lines starting with `#` are comments and are ignored. Lengths can be written `12' 6 1/2"`, `12'6-1/2"`, `6 1/2"` or `8'`.

```text
# Drawing Room M1 worksheet. Walls in walking order, wall on your right; A has the main door.
room: Living room
ceiling: 8' 0"
wall A: 14' 0"
wall B: 16' 0"
wall C: 14' 0"
wall D: 16' 0"
# Add or remove wall lines to match the room. Labels are one word.
#
# Openings: <kind> on <wall> at <offset> width <width> sill <sill> height <head minus sill>
# The "height" is the opening's own height: subtract the sill from the head. Keep the head reading in a comment.
# head 6' 8"
opening front door: door on A at 11 3/4" width 35 3/4" sill 0" height 6' 8"
# head 7' 0"
opening window: window on B at 4' 11" width 3' 11 1/4" sill 2' 6" height 4' 6"
notes: Tape measure, one person. Anything odd about the room goes here.
```

The example numbers are made up. Replace every one.

## 2. Prepare the room

These affect accuracy for both devices:

- Turn all the lights on. Open the blinds unless there is direct sun on the floor.
- Close every door fully where you can. A half-open door hides the opening's edge, and the Vision Pro sees an open door only as its leaf (step 3 says what the Mac does with one). If a door cannot be closed, leave it about half open, near 45°, never square to the wall or flat against it: a leaf square to the wall near a corner, or flat against the wall, looks to the Mac like a closed door on the neighboring stretch of wall.
- Clear the floor along the walls where you can, so each wall is visible from floor to ceiling.
- Capture the same room state with both devices: do not move anything between captures.

## 3. Capture with Apple Vision Pro

1. Close the room's doors, if you have not already (step 2). A door-classified surface standing out from a wall, with one edge on it, may be the leaf of an open door. The Mac places a door on that wall from that edge, as wide as the surface, on the side the surface leans toward, but records no swing. Its warning suggests one: if it is a hinged door standing open, which end it is hinged at and which way it swings. Pocket and sliding doors, and surfaces that are not doors at all, are common sources of a wrong reading, so check the door's offset and width against the tape, and set its style (hinged, sliding, pocket or bifold), hinge and direction by hand afterwards. The width can also be a few centimeters off, by the frame's reveal.
2. Open **Drawing Room Capture** from the Home View, and press **Start**. The first time, allow access to your surroundings (world sensing) when asked. If you denied it, allow it in Settings > Privacy & Security, then press Start again.
3. Walk slowly around the whole room, close to the walls. Look at every corner, and sweep your gaze from the floor to the ceiling on each wall. **Keep looking at each wall until its outline reaches both of its corners and runs from floor to ceiling**: ARKit grows a plane as you look at it, and after a few seconds an outline covers only part of its wall. A wall hidden behind furniture may only ever be outlined above the furniture; once its outline stops growing, move on. Look at every door and window. **Stay inside the room until you press Stop**: stepping through a doorway can make ARKit start a new room, and the Mac keeps only the planes of the room you are in at the end.
4. As planes are found, translucent overlays appear on them: **blue for walls, green for doors, yellow for windows**. **Check that each overlay sits exactly on its surface.** If the overlays are shifted, rotated or floating away from the walls, note it: the five-minute check found them on the walls, and the extractor relies on that.
5. Watch the counts in the window. **Current room wall planes** should reach at least the number of walls you measured. It can be higher: ARKit sometimes splits one wall into several planes, which is fine, because the Mac joins them. Keep walking until the number stops rising. If a warning appears saying some planes have no readable vertices, note the number.
   - If it says **no current room yet**, room tracking has not recognized the room: keep walking and looking around.
   - If it stays at **0** while **Planes: wall** rises, ARKit has not tied the wall planes to the room you are in. Walk once more round the middle of the room. If it is still 0 after a couple of minutes, capture anyway (Stop, then Export) and note it: the Mac then warns that most planes are outside the current room, and the extraction will be poor.
6. Press **Stop**, then **Export**. Leave **Also save raw meshes** off unless asked; it writes a second, much larger file that the extractor does not use. That file also holds where the headset was, about 30 times a second (the count shows under the toggle), and a log of how the meshes changed, each mesh at most every two seconds. By estimate, not yet measured on a device, the poses add about half a megabyte a minute and the mesh log can take the file to several hundred megabytes; the app stops the log at about 750 MB and says so, and **Last export** gives the file's size. **Do not close the app's window before Export**: the capture lives only in the app's memory until it is exported, and closing the window can end the app.
7. Under **Last export**, read the **Extraction check**. It runs the same extractor as the Mac and lists every wall's length, the perimeter, the floor area, the ceiling height and every opening, in feet and inches with meters in parentheses, then any warnings. Compare the wall lengths with your tape: the walls are listed counterclockwise from above, like your worksheet, but may start at a different wall (step 5 says how to line them up). If the wall count or a length is clearly wrong, capture again. A warning that wall planes' vertices `do not match their extent` is, on its own, not a reason to capture again: note it. If the check mentions a possible passage, read "Open archways" below.
   - If it says **Extraction check failed**, the capture could not be turned into a room (for example, too few walls were found). Keep the export anyway, then press Start and capture again, walking closer to the walls; send back both files and the message.
   - If a line says some values were **left out of the export because they were not finite numbers**, note the counts; the rest of the capture was saved.

If Export shows an error, the capture is still in memory: press Export again. Pressing Export when nothing has been captured since the last export writes nothing; the app says which file already holds the capture.

If the immersive space closes for any reason (for example, you press the Digital Crown), press Export before pressing Start again. Start begins a new capture and discards the one in memory, so while a capture has not been exported, Start asks "Discard the capture that has not been exported?"; press Cancel, then Export, to keep it.

The file is named `vision-<date>T<time>.json` and is saved in the app's Documents folder. With raw meshes on, a second file, `vision-<date>T<time>-meshes.json`, is saved beside it.

**Get it to the Mac** over the cable: connect the Vision Pro the way it was connected to install the app, then, from the repo's root, read the device identifiers, list the app's files, and copy the export.

```sh
source .atelier-devices
xcrun devicectl device info files --device "$ATELIER_VISION_DEVICE" --domain-type appDataContainer --domain-identifier com.buffaloak.Atelier.VisionCapture
xcrun devicectl device copy from --device "$ATELIER_VISION_DEVICE" --domain-type appDataContainer --domain-identifier com.buffaloak.Atelier.VisionCapture --source Documents/vision-2026-10-01T183000.json --destination ~/Downloads/vision-2026-10-01T183000.json
```

Replace the file name, in both places, with the one Last export shows and the first command lists. The copy lands in `~/Downloads`, where step 5 picks it up.

If the copy fails, use AirDrop: press **Share (AirDrop to the Mac)** under Last export and pick the Mac. It lands in `~/Downloads` too. The same file is also in the Files app under On My Apple Vision Pro > Drawing Room Capture.

### Open archways

ARKit has no classification for an open archway (a passage with no door). The Mac sees one only as a gap between two wall planes on one line, and closes it as solid wall. When such a gap is between 0.60 m and 2.50 m (about 2 ft to 8 ft 2 in) wide and no door or window fills it, the extract command in step 5 prints a line like this:

```text
Possible passage on wall-2: a 0.914 m gap 1.219 m from the wall's start was closed as wall.
If it is an open archway, run this command again with this added at the end:
  --passage wall-2:1.219:0.914
```

The app's Extraction check names the same wall, with the gap in feet and inches. If the room really has an archway there, run the same extract command again with the last line (`--passage wall-2:1.219:0.914`) added at the end. The opening count then goes up by one and the possible-passage lines no longer appear. To add more than one, repeat `--passage`. If there is no archway there (for example, a plane was simply not detected), ignore the line. Note either way in what you send back.

## 4. Capture with the iPhone

1. Open **Drawing Room Capture** and press **Start scan**. Allow camera access the first time.
2. Follow RoomPlan's on-screen coaching. Walk the perimeter slowly, pointing the phone at every corner and from floor to ceiling, and at every door and window. Keep about 3–6 feet from the walls.
3. When the outline on screen is complete, press **Done**. Wait while it says Processing; the finished model shows briefly, then the app returns to its main screen.
4. On the main screen, read the **Extraction check** under Last export: every wall's length, the perimeter, the floor area, the ceiling height and every opening, as for the Vision Pro in step 3.7. If the wall count or a length is clearly wrong, press Start scan again. If the scan could not be processed, the app says why and returns to the main screen; press Start scan again. If it says **Extraction check failed**, keep the export, scan again, and send back both.

Two files are saved in the app's Documents folder: `roomplan-<date>T<time>.json` (the raw `CapturedRoom` data the Mac reads) and `roomplan-<date>T<time>.usdz` (a 3D model to look at). They are saved independently, and Last export says which were saved. If either failed, the scanned room stays in memory: press **Retry export** to save both again. Start scan discards it.

**Get them to the Mac**: press **Share JSON and USDZ (AirDrop to the Mac)** and pick the Mac. If only one of the two files was saved, the button reads **Share (AirDrop to the Mac)** and sends that one. They land in `~/Downloads`. They are also in the Files app under On My iPhone > Drawing Room Capture.

A cable alternative, which works on the Vision Pro but has not been tried on the iPhone: from the repo's root, read the device identifiers, list the app's files, then copy one.

```sh
source .atelier-devices
xcrun devicectl device info files --device "$ATELIER_PHONE_DEVICE" --domain-type appDataContainer --domain-identifier com.buffaloak.Atelier.PhoneCapture
xcrun devicectl device copy from --device "$ATELIER_PHONE_DEVICE" --domain-type appDataContainer --domain-identifier com.buffaloak.Atelier.PhoneCapture --source Documents/roomplan-2026-10-01T183000.json --destination ~/Downloads/roomplan-2026-10-01T183000.json
```

Replace the file name with the one the first command lists. If `--source Documents/…` is rejected, try the path the first command prints.

## 5. Extract and compare on the Mac

Captures and measurements stay out of the repo. Put them in a folder for this room under Atelier's data folder (`ATELIER_DATA_DIR` if you have set it, otherwise `~/Library/Application Support/Atelier`). The first line sets one variable, `CAPTURE_DIR`, with today's date and your room's name in it:

```sh
export CAPTURE_DIR="${ATELIER_DATA_DIR:-$HOME/Library/Application Support/Atelier}/captures/$(date +%Y-%m-%d)-living-room"
mkdir -p "$CAPTURE_DIR"
mv ~/Downloads/vision-*[0-9].json "$CAPTURE_DIR/vision.capture.json"
mv ~/Downloads/roomplan-*.json "$CAPTURE_DIR/roomplan.capture.json"
mv ~/Downloads/roomplan-*.usdz "$CAPTURE_DIR/roomplan.usdz"
cp ~/Desktop/worksheet.txt "$CAPTURE_DIR/worksheet.txt"
```

`CAPTURE_DIR` lasts only for this Terminal window. If you open a new window, set it again before the other commands. If that is on a later day (for example, after midnight), type the folder's date by hand instead of using `$(date …)`, like this:

```text
export CAPTURE_DIR="${ATELIER_DATA_DIR:-$HOME/Library/Application Support/Atelier}/captures/2026-10-01-living-room"
```

The `vision-*[0-9].json` pattern leaves a `-meshes.json` file behind; move that by hand only if asked. If `~/Downloads` holds more than one export of a kind, `mv` stops with `is not a directory`; move the one you want by its full name instead.

Convert the worksheet to ground truth (meters):

```sh
swift run atelier capture truth --worksheet "$CAPTURE_DIR/worksheet.txt" --output "$CAPTURE_DIR/truth.json"
```

It prints `Wrote N walls and M openings to …`. If it reports a worksheet line number, fix that line and run it again. If it says the file is rich text, open it in TextEdit, choose Format > Make Plain Text, save, and run it again. If it says the file is not UTF-8, save it again in TextEdit with Plain Text Encoding set to Unicode (UTF-8).

Extract a room from each capture, once with wall squaring (the default) and once without. Squaring turns a wall that is within 2° of square with the room onto square; the unsquared run shows what the device measured.

```sh
swift run atelier capture extract --source vision "$CAPTURE_DIR/vision.capture.json" --name "Living room" --output "$CAPTURE_DIR/vision.room.json" --log "$CAPTURE_DIR/vision.log.json"
swift run atelier capture extract --source roomplan "$CAPTURE_DIR/roomplan.capture.json" --name "Living room" --output "$CAPTURE_DIR/roomplan.room.json" --log "$CAPTURE_DIR/roomplan.log.json"
swift run atelier capture extract --source vision "$CAPTURE_DIR/vision.capture.json" --name "Living room" --no-squaring --output "$CAPTURE_DIR/vision-unsquared.room.json" --log "$CAPTURE_DIR/vision-unsquared.log.json"
swift run atelier capture extract --source roomplan "$CAPTURE_DIR/roomplan.capture.json" --name "Living room" --no-squaring --output "$CAPTURE_DIR/roomplan-unsquared.room.json" --log "$CAPTURE_DIR/roomplan-unsquared.log.json"
```

Each extract prints, in order:

- `Extracted N walls and M openings to …`
- `Walls, in order counterclockwise as seen from above:`, then every wall's ID (`wall-1`, `wall-2`, …) and length, then the perimeter, the floor area and the ceiling height, then every opening's kind, wall, offset and width (for example `door-1: door on wall-3, offset 0′ 11″ (0.281 m), width 3′ 0″ (0.910 m)`), all in feet and inches with meters in parentheses, and what set the floor height. **Check these against your tape before anything else**: the wall lengths in order should match your worksheet's, and the area should be about what the tape gives. A room that looks plausible but has a wall too many, a wall too long, or the lengths in the reverse order is the thing to catch here.
- A squaring line: `Squaring on (within 2.0°): turned N walls, largest turn X°.`; `Squaring off: every wall keeps its measured angle.` for the `--no-squaring` runs; or `Squaring found no dominant direction; every wall is as measured.` when squaring is on but the walls share no grid to square onto, so every wall keeps its measured angle, as with `--no-squaring`. A largest turn above 1° adds a warning line, because the room may really be that far out of square; the unsquared comparison then shows which is closer to the tape.
- For Vision Pro only, any `Possible passage on wall-N …` lines, followed by the `--passage` value to add on a line of its own (see "Open archways" in step 3). Add it to both Vision Pro extract commands, using the value each one prints.
- `The capture covered the whole room.` or `Incomplete: the room was completed with geometry the capture did not contain.`
- When there are warnings, `N warning(s):` and each warning on its own line. Three of them name something the Mac filled in from evidence it would once have discarded, so check that part against the tape: `used a wall plane the room anchor does not list` or `used the room anchor's classified wall geometry` (a wall built from a plane or surface ARKit did not tie to the room, where a wall would otherwise have been inferred), `door inferred from what may be an open leaf` (see step 3.1), and `merged window fragments` (a window seen in pieces, now one window spanning them). Warnings about `planes` (vertices that do not match their extent or do not fit inside it, planes read from extents, most planes outside the current room) or about a wall that is not vertical or not flat mean the device's data is not laid out as the extractor assumes; keep the output. The warning that wall planes' vertices `do not match their extent` is, on its own, not a reason to capture again: the extractor reads the vertices, and the comparison shows whether the walls came out right.
- `Still to supply by hand:` and one line for each thing neither device can tell and a person has to (the room's type, how each door moves and whether it is a closet door, which way in is the main one, and any wall or door the Mac inferred rather than saw), or `Ready to design in: nothing is left to supply by hand.` None of it affects the comparison, so nothing needs doing about it for this run.

**Lining up `wall-N` with your worksheet's letters.** The extractor numbers walls from a corner of its own choosing, so `wall-1` is usually not A. The walls are listed in the same order as your worksheet, counterclockwise from above, so find A and read on from there:

1. In the Openings lines, find the room's main door, by its offset and width: `door-N: door on wall-K, …`. That `wall-K` is A.
2. The next wall in the list is B, the one after it C, and so on; after the last wall, go on from `wall-1`.

For example, with four walls and the main door on `wall-3`: A is `wall-3`, B is `wall-4`, C is `wall-1` and D is `wall-2`. This is a guide for checking by eye. The comparison below does its own matching, and its report is the authority: in each device's section, the table `Truth wall | Truth length | Extracted wall | Extracted length | Error` pairs every worksheet letter with the extracted wall it was matched to, and the line above it says whether they matched in the same direction or the other way round.

If an extract prints `Extraction failed.` (rather than a decoding error), the capture decoded but no room could be built from it; the message lists what was found, such as `only 2 usable wall observation(s)`. Keep the output and the capture file, and send them back; if there is time, capture the room again with that device, walking closer to the walls. The other device's extract and a comparison with only its room still work.

To try a squaring tolerance other than 2°, add `--squaring-degrees <degrees>` (at least 0, less than 22.5) instead of `--no-squaring`. If an extract fails to decode the file, it prints the exact key or type that differs; keep that output, because it is what needs fixing.

Compare both devices against the tape, with and without squaring:

```sh
swift run atelier capture compare --truth "$CAPTURE_DIR/truth.json" "$CAPTURE_DIR/vision.room.json" "$CAPTURE_DIR/roomplan.room.json" --output "$CAPTURE_DIR/comparison.md"
swift run atelier capture compare --truth "$CAPTURE_DIR/truth.json" "$CAPTURE_DIR/vision-unsquared.room.json" "$CAPTURE_DIR/roomplan-unsquared.room.json" --output "$CAPTURE_DIR/comparison-unsquared.md"
```

Each prints `Wrote the comparison to …` and a one-line recommendation (with a warning at the end if a capture matched the tape only with its walls in reverse order, which is what a mirrored capture looks like), and writes the full report: per-wall length errors, opening offset and width errors, and ceiling error, in millimeters and in inches and sixteenths. A device is recommended only when its mean wall error is at least 5 mm (about 3/16 inch) better than the other's. Opening sill and head heights are recorded but not scored.

## 6. What to send back

Send back everything in `$CAPTURE_DIR`: the raw captures (`vision.capture.json`, `roomplan.capture.json`, `roomplan.usdz`), `worksheet.txt`, `truth.json`, the four `*.room.json` rooms, the four `*.log.json` logs, `comparison.md` and `comparison-unsquared.md`. To see them all:

```sh
open "$CAPTURE_DIR"
```

Also send:

- The terminal output of the extract commands, especially any warnings, possible passages, `Extraction failed` or decoding errors, and whether you added a `--passage`
- Whether the Vision Pro overlays sat on the walls (step 3.4), whether **Current room wall planes** stayed at 0, any "no readable vertices" or "not finite" message, and the Extraction check both apps showed
- Anything odd about the room: a wall that is not straight, a door you could not close, furniture you could not move
- From the five-minute check: both pairs of build numbers, whether the throwaway files survived the second install, whether the file-listing commands worked, and what the two throwaway extracts printed

Do not add anything from `$CAPTURE_DIR` to the repo.

## What is not verified yet

This is a spike. The five-minute check on 2026-09-28 confirmed that real `CapturedRoom` JSON decodes, that RoomPlan puts a wall's transform at its center with its length along local x, that the Vision Pro's plane vertices are in the plane anchor's space, that installing a new build keeps each app's files, and that the cable copy works on the Vision Pro. These points are still open until your captures come back:

- **The Vision Pro extractor on a full room.** The check's capture showed four defects, all fixed since: wall labels shifted by one when the loop was reversed, a wall plane ARKit left out of the room replaced by an inferred wall, a door-classified surface standing out from a wall discarded, and a window kept as its smaller fragment. How ARKit splits, merges and trims wall planes in other rooms, and whether its door and window planes line up with their walls, is still unknown. The 0.60–2.50 m possible-passage range is a guess.
- **Walls filled in from set-aside evidence.** A wall plane the room anchor does not list, or the room anchor's classified wall geometry, is used where a wall would otherwise be inferred. Only one real capture has exercised the first, and none the second. The room anchor's geometry is assumed to be in the room anchor's space.
- **Doors read from what may be an open leaf.** The surface may be a pocket or sliding door, or not a door at all. Which side of the edge the doorway lies on assumes a hinged door open less than a right angle, and the width is the surface's, not the opening's. A door open about square near a corner is placed on the neighboring wall as a closed door, with a warning naming the other reading. Check all of these against the tape.
- **The extent layout of ARKit's planes.** Apple's documentation does not say which extent axis is width and which is height. The extractor reads each plane's own mesh vertices instead, so this matters only for a plane recorded without them.
- **The 2° squaring tolerance** was chosen on synthetic noise. The unsquared comparison shows whether it helps.
- **The cable copy on the iPhone**, and the Files app location names on the Vision Pro.
