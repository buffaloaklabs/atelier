# Checking the anchored viewer on Vision Pro

These are the owner's steps for checking Drawing Room for Vision Pro on a real headset: the anchored viewer that the
Mac sends rooms to (decisions 519 to 532), from step 16 the finishes it paints over the real room (decisions 840 to
848), from step 23 the guide to placing the real furniture (decisions 1290 to 1305), and from step 38 changing pieces by
voice (decisions 2107 to 2115). The owner's first check, on
2026-12-12, paired the two, sent a layout and aligned it to the room (decision 864). No check of the finishes, the
placing guide or the voice changes is recorded yet. Follow the steps in order. Each says what a pass looks like and what to send back
when it fails. Write down the exact words each device shows: the words are how a failure is traced.

You need the Mac and the Vision Pro on the same network, a tape measure, and a room you know: one whose plan is in a
house in Drawing Room, ideally with one piece that has a model.

## Things to watch throughout

Seven parts of the app could not be tested off the device. Note anything odd about them in any step:

- **Walls from plane meshes.** The headset finds walls by projecting each wall plane's mesh points onto the floor. If
  the fit never finds walls you are looking at, or finds walls where there are none, note which walls and what was
  in front of them.
- **The floor's height.** The outline and the pieces stand on the largest floor plane the headset has found. If they
  float above the floor or sink into it, estimate by how much and note whether it changes as you look around.
- **Pinches on the room's mesh.** Two-corner alignment reads where a pinch lands on the headset's mesh of the real
  room. If a pinch does nothing, or lands somewhere other than where you aimed, note where you aimed, at what height,
  and what was there (wall, furniture, glass, a mirror).
- **Where the panel sits.** The panel opens about 1.2 m up and 0.8 m in front of where you stood when the room opened.
  Look at the bar under it and pinch to drag it anywhere. When you walk more than 1.5 m away and stop, it comes to you,
  a little to your right, or on the side and at the height you last dragged it to; it stays put while you measure a
  piece. If it comes when you did not want it, stays behind, lands in front of what you were looking at, or the bar is
  hard to grab, note where you stood and what you were doing.
- **How long a fit takes.** The automatic fit runs again each time the headset's view of the walls changes, off the
  part of the app that draws. If the view stutters while you look around, or the panel's words lag more than a second
  or two behind what you see, note it and how many walls the room has.

- **The paint on a bare wall (steps 16 to 22).** A painted wall stands a few centimeters in front of the real one, and
  the system hides it behind whatever real thing is nearer. If patches of the real wall come and go on a bare stretch,
  note how far you stood, the Paint depth, and the light.
- **Furniture's edges against the paint.** Where a real sofa, bookcase or lamp stands in front of a painted wall, note
  how far the paint's edge sits from the real edge, and whether it shimmers as you move.

If alignment goes wrong at any step, Align Again starts the automatic fit over; it is offered once a room is anchored,
lost, being confirmed or waiting for its two corners, and after 10 seconds of looking for a remembered anchor.

## Steps

1. **Check that the headset is free.** Before anything, confirm by your own process that nothing else needs the
   headset now.
   - Pass: the headset is free for the length of this check.
   - On a failure: stop here and check another time.

2. **Install.** On the Mac, run `just install-vision-app`, then `just mac-app`. The install reads the headset's
   identifier from `ATELIER_VISION_DEVICE` or `.atelier-devices`, as `just install-capture` does. Keep the headset
   unlocked.
   - Pass: the recipe ends with "Installed com.buffaloak.Atelier.Vision build <number> on <device>.", and Drawing Room
     appears on the headset.
   - On a failure: send the recipe's last lines. If it says the install did not replace the app, uninstall Drawing Room
     from the headset by hand and run it again; uninstalling deletes its saved room and anchor.

3. **Allow Local Network on both devices.** Open Drawing Room on the headset and on the Mac. Each asks once to find
   devices on the local network; allow it on both. If you miss the question, turn it on in Settings > Privacy &
   Security > Local Network on the headset, and in System Settings > Privacy & Security > Local Network on the Mac.
   - Pass: both apps are allowed, and the headset's window shows no line about being unable to listen.
   - On a failure: send the headset window's words. If the headset says "Drawing Room cannot listen on this network
     now", say whether it goes away after allowing access and reopening the app.

4. **Pair.** On the headset, choose Pair with a Mac. On the Mac, choose Send to Vision Pro, then Anchored in the room,
   and type the code. Before the real code, type a wrong one once. Then, on a second pairing later or now (the
   button then reads Pair with Another Mac), type five wrong codes.
   - Pass: the headset shows a six-digit code in large type. A wrong code makes the Mac say "That code did not match"
     and the headset name the tries left. Five wrong codes make the headset say "Too many wrong codes. Choose New
     Code to try again."; New Code shows a fresh code that works. The right code makes the headset say "Paired with
     <Mac>".
   - On a failure: send both devices' words. If the code was refused when the Local Network question had just come
     up, say whether the headset said to choose Pair with a Mac again, and whether that worked. The line about being
     unable to listen goes as soon as a code is shown (decision 1625).

5. **Send a room.** On the Mac, open the room and send it Anchored in the room.
   - Pass: the Mac's toolbar says "In the room on <headset>" with Stop. The headset's window says "Received <layout>.",
     with the invalid line too if the layout fails a hard rule. Show in Room opens the room.
   - On a failure: send the Mac's notice or sheet words and the headset's status line, and how long you waited.

6. **Automatic alignment.** With the room open, look around slowly at every wall. Then Accept.
   - Pass: the panel says "Matched <n> of <m> walls." The outline sits on the real walls, and the pieces appear only
     once the fit is confident. After Accept, the pieces are shown translucent to confirm; nudge if needed and Accept
     again to anchor them.
   - On a failure, or in any case: send the words shown and the value of n of m. Measure with the tape how far the
     outline is from the real wall at the two corners farthest from you, and send those distances.

7. **Choosing a turn.** In a room with one door, partly hidden (furniture along some walls, the door open), Show in
   Room and look around.
   - Pass: either the fit is confident and right, or the panel says "The room fits more than one way." and offers
     Turn; Turn steps through the alternatives ("Turn 1 of 2.") and one of them matches the real room. Keep looking
     around while it offers turns: once it sees enough walls to be sure, the choice ends on its own and the pieces
     appear.
   - On a failure: say whether the fit was confident, ambiguous with a turn offered, or turned 180° without saying so,
     which is the case decision 521's 0.5 m margin is meant to catch. Send the words shown.

8. **Two corners.** With the room anchored, choose Adjust, then Use Two Corners (it is offered while confirming, as
   well as in the fit and the turn step). Pinch the two corners the panel names, corner 1 first, aiming above the
   furniture. Then choose Align Again, then Use Two Corners, and pinch the corners the wrong way round.
   - Pass: the panel names each corner by the two walls it joins, with their lengths, and its small plan marks
     corners 1 and 2. After two pinches the outline lands on the walls. Pinched the wrong way round, the panel says
     "The corners may be the wrong way round."
   - On a failure: send the words shown, including any line saying the corners are some centimeters farther apart or
     closer together than the plan says. Measure the outline's error at the two far corners with the tape.

9. **Nudge.** While the pieces are translucent, use each button of the nudge pad a few times: turn left and right,
   forward, back, left and right.
   - Pass: a turn moves the room half a degree about its middle; a slide moves it a centimeter relative to where you
     face, and forward goes the way you face.
   - On a failure: say which button moved the wrong way or by the wrong amount, and which way you were facing.

10. **Edit on the Mac and watch the headset.** With the room anchored, move a piece on the Mac. Then drag a piece
    slowly and release it.
    - Pass: the piece moves on the headset within a second or two. During the drag nothing moves on the headset; it
      moves once, after you release.
    - On a failure: send the time it took, and whether the drag sent before release.

11. **A model.** Send a layout with a piece that has a model, ideally one known to be Z-up if you have one. This step is
    the only check of how the headset stands a model up (decision 522): a Z-up model lying on its back is the thing to
    look for.
    - Pass: the model stands upright, at its item's place and size, facing the way the plan's front marker points.
      Items without a model are solid boxes with a darker front strip (translucent only while you confirm the alignment), and a sofa, chair or bed that something stands on is drawn as a seat with a back.
    - On a failure: say which model, how it was wrong (lying down, the wrong size, the wrong place or facing), and
      where the model came from.

12. **Tracking lost.** With the room anchored, cover the headset's cameras briefly with your hand.
    - Pass: the pieces hide, the panel says "The Vision Pro has lost track of the room. The pieces come back when it
      finds it again.", and they come back in place when you uncover the cameras.
    - On a failure: send the words shown and whether the pieces came back where they were.

    Then choose Hide Room, walk a few meters or into the next room, and choose Show in Room (decision 1626).
    - Pass: nothing is drawn until the headset finds the room, with the same words, and the pieces then stand where they
      were.
    - Send back in any case: how long it took. On a failure, say where the pieces stood first.

13. **Stop.** On the Mac, choose Stop in the toolbar.
    - Pass: the Mac's toolbar item goes away, and the headset keeps showing the room. Its status says "Waiting for your
      Mac".
    - On a failure: send both devices' words, and whether Stop answered at once.

14. **Relaunch with the remembered anchor.** Quit Drawing Room on the headset (and, for a stronger check, leave the
    Mac's app closed). Reopen it and choose Show in Room.
    - Pass: the window says "Showing <layout>." before any Mac connects. The room comes back in its anchored place once
      the headset finds the anchor, with no alignment asked for. Adjust starts from where the room is, not from
      elsewhere. If the anchor is not found within 10 seconds, the panel offers Align Again; note how long it took,
      and whether Align Again then works.
    - On a failure: say whether the room came back at all, how far off it was, and whether the pieces were boxes (the
      window then says "Some pieces are shown as boxes until your Mac sends again.").

15. **Unpair.** On the headset, choose Unpair. On the Mac, choose Layout > Unpair Vision Pro.
    - Pass: the headset says "Not paired with a Mac. Choose Pair with a Mac." A send from the Mac asks for a code
      again, and pairing again works.
    - On a failure: send both devices' words.

16. **A painted wall.** On the Mac, give one wall of the room a strong color as a proposal on the layout (the walls'
    sheet, Proposed), and send. Give another wall a recorded finish (the room's own, not a proposal) as well.
    - Pass: the proposed wall is the color and the others are not, the recorded wall included. The panel shows the
      Finishes switch, Paint depth 6 cm, and "Painting 1 wall."
    - On a failure: whether patches of the real wall show through, from where you stood, and the Paint depth.

17. **Furniture in front.** Stand so a sofa, a bookcase and a floor lamp are between you and the painted wall.
    - Pass: each shows in front of the paint.
    - On a failure: how far the paint's edge is from each real edge, and anything thin that was painted over (legs, a
      lamp's stem, a plant).

18. **Decoration and the depth.** Look at a framed picture, a switch and a shelf on the painted wall. Step Paint depth
    from 4 to 10 cm with − and +.
    - Pass: at some depth the picture and the switch are covered, and the shelf shows in front of the paint.
    - Send back in any case: the depth at which the picture disappears, the depth at which the back of the nearest
      furniture starts to be covered, and the depth you would keep as the default.

19. **Pieces.** Have a piece of the layout stand where real furniture is, in front of the painted wall.
    - Pass: the piece shows whole, in front of both, and casts a soft shadow on the floor.
    - On a failure: which of the three was drawn over which.

20. **An image.** On the Mac, propose an image with clear stripes for a wall with a door, and give a rug piece under a
    real table an image. Send.
    - Pass: the stripes run the way the Mac's Export USDZ… shows them, the door and its casing are not painted, the
      rug's image lies on the floor the way the Mac's plan shows it, and the table's legs show on it.
    - On a failure: the gap around the door, which way the stripes or the rug ran, and what the legs looked like.

21. **Off the wall.** Choose Adjust and nudge the room 15 cm off a painted wall.
    - Pass: the panel names that wall: "wall-2: no real wall found near the plan's. Look at that wall, or choose
      Adjust." Nudging back clears the line.
    - On a failure: the panel's words, and how far you nudged.

22. **Switch, relaunch, people.** Turn Finishes off and on. Quit Drawing Room on the headset and reopen it with the
    Mac's app closed. Then have someone walk in front of the painted wall.
    - Pass: off shows no paint and on shows it again; after the relaunch the paint comes back with the room once its
      anchor is found. A person painted over is expected in this version (the owner's answer); note it, it is not a
      failure.
    - Send back: what each showed, and whether the view ever stuttered.

### The gate

The paint passes its first check when, at some Paint depth from 4 to 10 cm:

1. a bare stretch of painted wall is solid from 1 to 4 m away, with no patches of the real wall coming and going;
2. a sofa or bookcase against the wall shows in front of the paint, its edge within about 5 cm;
3. a framed picture on the wall is covered;
4. the layout's pieces show in front of the paint and over real furniture, as before;
5. the view does not stutter.

If 1 or 2 fails at every depth, send that back: it is what decides whether the app builds its own occluder from the
room's mesh, a second design round with its own check (decision 848).

## Placing pieces

Place Pieces guides you in moving the real furniture to match the layout: each piece has a ghost where the design puts
it, and pinches on the real piece's corners say how far it still has to go (decisions 1290 to 1305). Steps 23 to 37 are
its first check on a headset. The first time you choose Place Pieces, the headset asks for hand tracking, a new
permission. No step needs a cleared room: leave everything else where it is, and move only the piece a step names.

You also need a level, and a plumb bob or a weight on a string. Someone to hold the framed piece in steps 33 and 34
helps.

Four things to know before you start:

- The numbered marks stand on the **ghost's** corners. Pinch the same corners of the **real** piece, in the same order:
  the ghost's own corners would read as placed.
- A pinch while measuring counts wherever it lands. If one registers by mistake, choose Cancel, then Measure (or Check
  Again) to start over.
- Choose a piece in the panel's list, or look at its ghost and pinch. Neither works while a piece is being measured.
- The headset shows a closet's items but not the closet, and the guide may match a wall piece hung in a closet to the
  room's own wall, because the headset is sent no closets (decision 1320).

23. **A room worth placing.** Send a room whose layout has a rug, a sofa against a wall, a coffee table, two matching
    chairs, a table lamp on a table, a framed piece on a wall and a ceiling light. Align it with Use Two Corners and
    Accept. Measure with the tape how far the outline is from two real walls that meet.
    - Pass: both walls are within 2″ of the outline.
    - On a failure: send both distances, then choose Adjust and nudge until they pass. Every ghost inherits this error,
      so the steps after this one mean little without it.
    - Get this right before you go on. Aligning the room again later, with Adjust or Align Again and then Accept, sends
      every piece you placed by measuring back to be measured: "The room was aligned again since you placed this.
      Measure it again."

24. **Place Pieces and the permission.** Choose Place Pieces and allow hand tracking. Look at the ghosts and the list.
    Then turn hand tracking off for Drawing Room in Settings > Privacy & Security, and go back to the room. If the app
    or the panel has closed, reopen the app, choose Show in Room, wait for the room, and choose Place Pieces again.
    Choose Place Here Anyway for the first piece, choose that piece in the list, and choose Undo. Last, allow hand
    tracking in Settings again and come back to the room without choosing Done.
    - Pass: the layout's pieces give way to ghosts, boxes drawn as their edges, one for every item; the active ghost
      may also show its model, faintly. The panel is headed "PLACE PIECES  0 of <n>", each chair counted. The list
      starts with the ceiling light, then the rug, then the largest piece against a wall (the sofa), and ends with the
      framed piece.
    - Pass, with hand tracking off: the panel says "Drawing Room cannot see your hands. Allow hand tracking in Settings,
      or place by eye and choose Place Here Anyway.", Measure cannot be pressed, and Place Here Anyway still places the
      piece. Once it is allowed again, that line goes away and Measure works.
    - On a failure: send the panel's words, the list's order, and whether changing the setting closed the app or the
      room.

25. **A ghost on the real wall.** Choose the sofa and look at the back of its ghost, with the real wall in view.
    - Pass: its back touches the real wall, or stands off it by the gap the layout gives, even where the outline, which
      is the plan's, does not meet the wall.
    - On a failure: send the gap in the layout, the gap between the ghost's back and the real wall, and between the
      outline and the wall.

26. **Two corners.** Stand the real sofa about 3 feet off its ghost, roughly parallel to it. Choose Measure. The panel
    says "Pinch corner 1 on the real piece.", then "Pinch corner 2 on the real piece."; hold each pinch until the words
    change. Then look straight down at the two corners you pinched and compare them with the white outline on the floor.
    - To compare the words with the tape, stand square to the sofa, facing its front or its back straight on, and read
      the card over the ghost, not the panel: the slide is split by where your head faces, so turning to the panel
      changes it. It also runs from the sofa's center to the ghost's, so one corner is not enough. Tape both corners you
      pinched to the same corners of the ghost, the part left or right and the part away or toward you apart, and
      average the two corners. Or straighten the sofa until the card says no turn, when either corner will do.
    - Choose Check Again and do the same from the other side of the sofa.
    - Pass: each pinch registers within about a second. A white outline lands under the real sofa, and each part of the
      words ("Slide 3′ 0″ left and 2″ toward you.") agrees with the average within 2″, as do the arrow and the ghost.
      Left, right, away and toward you are as you face, and change as you turn.
    - Send back in any case: how long each pinch took; whether one registered while you reached for the panel; whether
      opening your fingers after the pinch that completes a reading taps anything, such as a ghost or the card's button;
      and how far, and which way, the outline is from each real corner. If every outline is off by the same amount in
      the same direction, say so: the headset moves the hand it reports to match the picture you see, and a constant
      offset can be corrected. Fingertips that hide each other may be lost, so if a pinch does not register, say how
      your hand was turned.
    - Send back too: the ghost's color before and after the reading. It is blue until the sofa is measured, then warms
      from blue toward amber as the sofa gets nearer, and at 3 feet it is already closer to amber. Say whether that
      still reads as "far".

27. **The fill.** Start with no reading: choose Done, then Place Pieces, which clears a reading you have not placed, and
    choose the sofa. The panel says "Not measured". Push the sofa into the ghost by eye.
    - Send back: how much of the pale fill on the floor still shows once the sofa is in, and whether the sofa hid it
      cleanly, around its legs too.
    - Then pull the sofa out about a foot, choose Measure and pinch its two numbered corners. The part of the ghost it
      covers is now drawn solid on the floor. Look at that part from a few places.
    - Pass: the sofa hides the solid part as it hid the pale fill. The outline, the arrow and the ghost's edges still
      show through it.
    - Send back: whether the solid part flickers against the paler fill around it; where it shows through the sofa, if
      it does; and whether the lines you see through the sofa are comfortable to look at.

28. **Near, then placed.** Push the sofa back into the ghost, then swing one end of it out until it is turned about 3°
    (about 4″ at the end of a 7-foot sofa, the other end left where it is), and Check Again. Then push that end back in
    and Check Again, but do not choose Placed yet. Measure the sofa's two front corners from the side wall with the
    tape. For the plan's distances, select the sofa on the Mac: Position in the inspector gives its center, x from the
    plan's left edge and z from its top, and each end is half the sofa's width from there.
    - Pass: amber, with the turn still to make in words; then green within 2″ and 2°, with words such as "Placed. Within
      1″ and 1°." and the button now reading Placed.
    - Send back in any case: both front corners' distances with the plan's, and whether "Placed. Within 1″ and 1°."
      reads as already done, although you have not chosen Placed. Also say whether the turn's arc and its arrowhead can
      be seen when only 2° or 3° are left, and which way they point, and whether you can tell this amber from the color
      in step 26.

29. **Placed, Undo, relaunch.** Choose Placed. Choose the sofa in the list, then Undo, then Placed again. Quit Drawing
    Room on the headset, reopen it, choose Show in Room, and choose Place Pieces once the room is back.
    - Pass: Placed gives the sofa thin green edges, a check on the floor and a check in the list. Undo makes it active
      again with its reading. After the relaunch the sofa is still placed.
    - On a failure: send the panel's words, and the sofa's row before and after the relaunch.
    - Send back in any case: which piece became active after Placed. It should be the ceiling light, although you
      started with the sofa: after Placed or Skip, the list goes back to the first piece still to place from the top.
      Say whether that feels right, or whether it should go on to the piece after the one you placed.

30. **Twins.** Choose the chairs in the list. One chair's ghost becomes active; stand a real chair in the **other**
    ghost, choose Measure and pinch the two numbered corners. Leave Round off if the panel offers it. Choose Placed.
    Place the second chair in the ghost that is left. Then, with both real chairs standing in their ghosts, look at one
    chair's ghost and pinch to choose it, and choose Undo.
    - Pass: the reading is taken for the nearer ghost, which becomes the active one, and after Placed the list reads
      "<name>: 1 of 2 placed". The pinch chooses the ghost you looked at, with the real chair in it, and Undo takes back
      that chair and not the other.
    - On a failure: send which ghost took the reading, or which was chosen, and whether the pinch did nothing.
    - Choose Placed again before you go on.

31. **An edit from the Mac.** Check that the Mac's toolbar still says "In the room on <headset>", and send the room
    again if it does not. On the Mac, move the sofa 10″ along its wall. On the headset, choose the sofa in the list,
    face its wall squarely and read the card: at an angle, the same slide is said in two parts.
    - Pass: the sofa's check is gone and its ghost has moved. Without another pinch, it reads about "Slide 10″ …", from
      the earlier reading and so off by as much as that reading was, and says "The design moved since you placed this."
    - On a failure: send the sofa's row, its words, and how long the edit took to arrive.
    - Undo the move on the Mac and choose Placed on the headset before you go on.

32. **The rug.** Choose the rug and Measure, and pinch its two numbered corners on the floor.
    - Send back: whether pinches register at floor height, how long each took, and how far the outline is from the real
      rug.

33. **A piece on the wall.** Choose the framed piece. Hold the real one against the wall about 3″ below its rectangle
    and 2″ to the right of it. Choose Measure and pinch its top-left corner, then its bottom-right. Then move it as the
    words say until Check Again reads "Placed.", and measure its center above the floor with the tape. A piece with a
    picture is drawn as a plain box, and its ghost does not show the picture: that is how this version works, not a
    failure.
    - Pass: "Slide 2″ left. Raise 3″.", each within 1″ of the tape, with the arrow drawn on the wall. Left and right are
      as you see them facing the wall.
    - Send back in any case: the center's height you measured, with the card's "Center … above the floor".
    - On a failure: send the words, any line about a pinch being off the wall, and the tape's two distances.

34. **Level.** Tilt the frame about 10°, choose Check Again and pinch the same two corners. Then level it with the level
    and Check Again once more.
    - Pass: the first reading says to tilt it back, about 10° and the right way. Once it is level, a frame under about
      5′ 4″ from corner to corner says "About level — check with a level.", since two pinches cannot tell 1° on a piece
      that small; a larger one says "level within 1°". A small frame may read "Placed." while it is tilted, since its
      tilt is said but does not count.
    - Send back: the frame's size, the tilt shown with what the level says, and the words once it was level.

35. **The ceiling light.** Choose the ceiling light. Find the ring on the floor at the foot of its plumb line. Hang the
    plumb bob from the real fixture or its box, choose Measure, and pinch the floor where the bob points.
    - The tape gives one straight distance from the bob's point to the cross in the ring, and the card two parts. Face
      along the line from the bob's point to the cross, so that the card says one part, or tape each part by itself.
    - Pass: the slide agrees with the tape within 2″. The card, which hangs below the ghost, says that the fixture's
      height is not measured, nor whether your point is straight under it.
    - Send back in any case: whether the ring and the line were easy to find without looking up.

36. **A lamp on a table.** Check where the table lamp is in the list, and stand the real lamp a few inches off its
    ghost. Choose the lamp, choose Measure, and pinch it once in the middle of its base, at its pole or stem. Look at
    the reading, then choose the button that places it, Placed or Place Here Anyway.
    - Pass: one pinch is enough, and the lamp comes after its table in the list. The reading shows as a white dot, with
      a slide and no turn, and the dot and the arrow are drawn at the height of the tabletop, not on the floor. Once
      placed, the lamp has green edges and no check of its own in the room.
    - On a failure: send the lamp's and the table's places in the list, and the words after the pinch.

37. **A room full of ghosts.** Stand in the doorway and look over the whole room. Then choose the framed piece, and walk
    from one side of it to the other, looking at the solid part and the marks' numbers. Only then press the button on
    its card while you walk, since that settles the piece and takes the card to another. Last, choose Done.
    - Pass: Done brings the layout's pieces back at once.
    - Send back: whether the ghosts that are not active read as clutter; whether the solid part flickers against the
      wall rectangle; whether the numbers on the marks turn to face you; whether the card's button can be pressed as the
      card turns; and anything that made placing slower than placing by eye.

## Changing pieces by voice

These steps check Change Pieces (decisions 2107 to 2115). The Mac needs indexed catalogs, and a model chosen for the
designer conversation if it is to compare looks. A 3D model made by Tripo costs money, so step 38 is where you say how
much may be spent. Only made-up products and a made-up Mac have been tried so far: speech, the pinch on a piece and the
drawing have never run on a headset.

38. **Start.** Send a room, accept its place, and choose Change Pieces in the panel. Allow the microphone. If the panel
    asks how much may be spent on models, choose Free Ones Only for now.
    - Pass: the panel says to look at a piece and pinch, and any line about getting ready to listen goes away.
    - On a failure: send the panel's words. If Change Pieces is not offered, check that the Mac runs the same version.

39. **Ask for a piece.** Look at a chair, a sofa or a table, pinch, and say something like "something lighter, in wood".
    Then stop talking.
    - Pass: blue edges show on the piece, and on others like it. Your words appear on its card as you speak. When you
      pause, the piece turns gray and faint with a spinner over it, and then a new piece stands there with its name,
      price and Keep.
    - Send back: whether the pinch chose the piece you looked at; what the card heard, if it was not what you said; how
      long the new piece took; and whether the card hides the piece or is hard to read.

40. **Say what next.** Choose the same piece again and say "show me another one", then "undo that". Ask once more, then
    choose Keep.
    - Pass: Undo brings back the piece from before, and only Keep changes the layout on the Mac, where Edit > Undo takes
      it back.

41. **Move and remove.** Choose a piece and say "turn it around", then "move it closer to the window". Choose another
    and say "take it away".
    - Pass: the removed piece stays as a faint ghost until you choose Keep or Undo.

42. **Type.** Choose a piece, choose Type, and type a request in the window that opens.
    - Pass: a keyboard comes up, and the request does what a spoken one does.

43. **Lose the Mac.** Ask for a change, and close Drawing Room on the Mac while the piece is gray. Open it again and send
    the room.
    - Pass: within about 20 seconds the piece has its color back and the card says the Mac stopped or disconnected.
      Quitting the Mac's app asks first about changes not kept.

44. **Wall art.** Send a room that has wall art with a picture. Then choose the art in Change Pieces and ask for
    another, "something with more blue" say.
    - Pass: the picture hangs upright on the wall where the plan has it, not mirrored, and the new one takes its place
      with no price asked for a model.

45. **Thumbs.** Choose a piece that is a real product or one of your own, and look at a thumb on its card and pinch it.
    Pinch it again, then the other one. Say "I don't like it" of another piece.
    - Pass: the thumb lights at once, goes out when pinched again, and the other takes its place. The room does not
      change. On the Mac, a suggested product with a thumb down is under Not Interested in Suggest… for that style. A
      plain piece, which stands for no product yet, shows no thumbs.

## What to send back

The words each step showed, the distances you measured, the times you counted, and anything that looked wrong, with
the step's number. The fit's thresholds are first guesses (decision 521): tuning them is a decision of its own, made
on what this check finds.
