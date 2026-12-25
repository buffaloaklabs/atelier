# Send to Drawing Room: turning on the Safari extension

Drawing Room carries a Safari web extension, **Send to Drawing Room**. Its toolbar button sends the product page Safari is showing to Drawing Room's waiting list, under PIECES > **Waiting to import**, whether Drawing Room is open or not (decisions 500 to 508). These are the owner's steps to turn it on, and the hand check that confirms it works.

## Why "Allow unsigned extensions" stays off

Apple's "Running your Safari web extension" says: "If you're not part of the Apple Developer Program, or if you haven't yet configured a developer identity for your existing Xcode project, your Safari web extension won't be signed with a development certificate. For security purposes, Safari ignores unsigned extensions by default." The "Allow unsigned extensions" setting is for that unsigned case, and it resets when Safari quits. (Fetched on 2026-12-09 from <https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension>.)

`just mac-app` signs Drawing Room and its extension with team 2T9N6267MP's Apple Development certificate, so the extension needs no such setting (decision 508). Leave it off.

## Turning it on

1. Build with `just mac-app`, then open the `Drawing Room.app` it prints, once. Running the app is what makes the extension available to Safari (Apple: "As soon as your app runs, your extension is ready for use in Safari").
2. Check that one copy is registered:

   ```bash
   pluginkit -m -v -i com.buffaloak.Atelier.Studio.SendToDrawingRoom
   ```

   (`pluginkit` has no long-form flags.) It should list the extension inside the build you opened. Every worktree's build of Drawing Room registers the same identifier, so a stale one can be listed, or listed instead. If a path other than the current build's appears, delete that build's `Drawing Room.app` (or its whole `Apps/AtelierMac/build/` folder), then open the current one again and repeat this check.
3. In Safari > Settings > Extensions, check **Send to Drawing Room**. With Safari profiles, turn it on per profile, under Settings > Profiles > (the profile) > Extensions.
4. Optionally, put its button in the toolbar: View > Customize Toolbar.
5. On a product page, click the button. The first time on each site, Safari should ask whether to allow the extension on that site (the choices it offers are not yet confirmed; the hand check below records them). Allow it for as short a time as Safari offers; the extension never needs every website. If Safari refuses, the popup says "Drawing Room reads only web pages, and Safari did not let it read this one." (decision 511). The popup says what was sent: "Sent: <product name> to Drawing Room", or "No product found on this page; sent it anyway".
6. Drawing Room shows the product under PIECES > **Waiting to import (n)**. Click it (or choose Import from its menu) to import it; the button with an x, or Remove Without Importing, takes it off the list. Sending the same page again replaces the earlier send (decision 512). A file that could not be read shows as "n pages sent from Safari could not be read. Send them again.", and its Remove button deletes those files (decision 510).

If Safari does not list the extension after steps 1 to 3, do not turn on "Allow unsigned extensions". Run this, and send the output to whoever is working on Drawing Room:

```bash
codesign --display --verbose=2 "Apps/AtelierMac/build/Build/Products/Release/Drawing Room.app/Contents/PlugIns/SendToDrawingRoom.appex"
```

## What it reads and where it goes

- It reads only the tab you clicked in, only when you click, with Drawing Room's own reading script, the one its hidden view uses (decision 500).
- It makes no network request, keeps no analytics, and reads no cookies or other saved site data. It asks for no access to every website (decision 504).
- It writes the page to a folder Drawing Room shares with it, the app group's `listing-queue/`. Drawing Room moves each page from there into its own data, `catalog/queue/`, when it reads it (decisions 501 and 502). Nothing goes to git.
- It sends photo addresses, never photos. Drawing Room downloads photos only when the model search reaches a generation offer, as it does for a pasted address; if a site's photo server refuses, drag a photo onto the offer (decision 503).
- A waiting product stays until you remove it, save a piece from it, or save a floor or wall finish with a tile from it, at any age. Canceling the listing sheet, or a page that could not be read, leaves it waiting (decision 506).

## The hand check

After turning it on, please report:

1. Did Safari list the extension, and let you turn it on, with "Allow unsigned extensions" off? (This confirms decision 508.)
2. On one IKEA, one Wayfair and one Crate & Barrel product page: what did the popup say, and did the product appear under Waiting to import?
3. When you opened each one: did the review show the product's name and dimensions? For a product that reached a generation offer, how many photos did the offer show? (This confirms or reopens decision 503.)
4. Did Remove, and saving a piece, each take the product off the list?
5. On the first click on a site: did Safari ask for access, which choices did it offer, and did the popup send the page once you allowed it? (This confirms decision 511.)
