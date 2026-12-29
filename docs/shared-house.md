# Sharing the house through iCloud Drive

These are the owner's steps for keeping the house in an iCloud Drive folder shared with a partner, so both Macs open the same rooms, layouts and pieces (decisions 750 to 757, 810 and 812). Each Mac keeps its own local model catalog, call ledger, eval runs, style photos, Settings and Tripo key.

## On the owner's Mac

1. In Drawing Room, choose **File > Move House to Folder…**. With iCloud Drive on, the panel opens in **iCloud Drive > Drawing Room** (the folder with the app's icon), inside a new, empty folder named `House`. Choose **Move House** to use it, or pick or make another empty folder inside iCloud Drive > Drawing Room. With iCloud Drive off, the panel opens where it always did; any empty folder still works, in iCloud Drive or not. The house is copied there, checked file by file, and the window switches to it and says where the house is now. Pinned products and budgets are kept with it on this Mac. Drawing Room remembers the folder on this Mac. A `House` folder the panel made and you did not choose is removed when the panel closes.
2. In Finder, open iCloud Drive > Drawing Room, right-click the house's folder and choose **Keep Downloaded**, so its files are always on this Mac.
3. Catalogs, saved product models, ratings, style photos and the Tripo key stay on this Mac. The pieces in the house keep their models.
4. The old folder (`~/Library/Application Support/Atelier/house` unless `ATELIER_DATA_DIR` says otherwise) is left as it was. Delete it once the house opens from the new folder.
5. In Finder, right-click the house's folder (not the Drawing Room folder itself), choose **Share > Share Folder…** (or **Collaborate**), and invite the partner with permission to make changes.

The first launch of a build with this container can take a moment before iCloud Drive shows the Drawing Room folder, and iCloud Drive picks up its name and icon only from a build whose build number changed.

## On the partner's Mac

1. Accept the invitation. The folder appears in iCloud Drive (wherever Finder puts a folder shared with you, which need not be the partner's own Drawing Room folder).
2. Right-click the folder and choose **Keep Downloaded**.
3. Install Drawing Room from the build the owner shared, and open it. It opens an empty house of its own first.
4. Choose **File > Open House Folder…** and pick the shared folder. The window says "Downloading from iCloud…" until every file is on the Mac, then opens the house. Drawing Room remembers the folder on this Mac.

## Switching houses

- **File > Open Recent House** lists the house folders opened on this Mac, most recent first, by the house's name; hover over one to see its folder. Choosing one opens it as Open House Folder… does. **The House Kept Only on This Mac** opens the house kept in `~/Library/Application Support/Atelier/house` and makes it the one Drawing Room opens at launch. It is a separate house: after Move House it is the old copy, or an empty house if you deleted that, and the other Mac never sees what you change in it. A folder that can't be found stays in the menu, dimmed, until **Clear Menu**, which empties the list and leaves the house that is open (decision 812).

## How the two Macs work together

- When the shared folder can't be found or opened, for example with iCloud Drive off, Drawing Room says "The House Isn't Available" and offers Try Again, Choose Folder… and Use the House Kept Only on This Mac, which opens that separate house. It never opens another house in its place without asking.

- A change made on one Mac shows on the other once iCloud has synced it, without relaunching. The window says "Updated from another Mac." when it reads a room or layout again.
- The window never reads the other Mac's change while something is being dragged or saved. It waits until the edit lands, then reads the change.
- When both Macs change the same layout at once, the second save is refused and the layout is read again: "Updated from another Mac. Your last edit wasn't saved, because the layout had changed on the other Mac." Nothing is merged. Make the edit again.
- A piece added or changed on one Mac shows in the other's PIECES once iCloud has synced it.
- When iCloud keeps both versions of a file, the room says "A copy from another Mac was found." Reveal in Finder shows the copy, such as `room 2.json`. A copy of `house.json` shows under the house's name, and a copy of the piece catalog or a model, such as `catalog 2.json`, under PIECES. Drawing Room never reads it. Compare it with the original and delete it once it is not needed.

## The check

1. On the owner's Mac, check that iCloud Drive shows a Drawing Room folder with the app's icon, and that Move House to Folder… opens inside `Drawing Room/House`. Move the house there, share that folder, and open it on the partner's Mac.
2. On the owner's Mac, move an item in a layout. Within a minute the partner's window shows the move, with "Updated from another Mac."
3. On the partner's Mac, move another item. The owner's window shows it.
4. With the same layout open on both Macs, disconnect one Mac from the network, move an item on each, and reconnect. One Mac's save is refused and named, or iCloud keeps a copy, which the room lists. Neither Mac's edit disappears without a word.
