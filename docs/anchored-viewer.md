# Checking the anchored viewer on Vision Pro

These are the owner's steps for the first check of Drawing Room for Vision Pro on a real headset: the anchored
viewer that the Mac sends rooms to (decisions 519 to 532), and, from step 16, the finishes it paints over the real
room (decisions 840 to 848). No agent has installed the app or run it on a headset, so
this check is the first time it runs. Follow the steps in order. Each says what a pass looks like and what to send
back when it fails. Write down the exact words each device shows: the words are how a failure is traced.

You need the Mac and the Vision Pro on the same network, a tape measure, and a room you know: one whose plan is in a
house in Drawing Room, ideally with one piece that has a model.

## Things to watch throughout

Four parts of the app could not be tested off the device. Note anything odd about them in any step:

- **Walls from plane meshes.** The headset finds walls by projecting each wall plane's mesh points onto the floor. If
  the fit never finds walls you are looking at, or finds walls where there are none, note which walls and what was
  in front of them.
- **The floor's height.** The outline and the pieces stand on the largest floor plane the headset has found. If they
  float above the floor or sink into it, estimate by how much and note whether it changes as you look around.
- **Pinches on the room's mesh.** Two-corner alignment reads where a pinch lands on the headset's mesh of the real
  room. If a pinch does nothing, or lands somewhere other than where you aimed, note where you aimed, at what height,
  and what was there (wall, furniture, glass, a mirror).
- **Where the alignment panel sits.** The panel opens at a fixed spot, about 1.2 m up and 0.8 m in front of where you
  stood when the room opened. If it is hard to reach, behind you, or inside furniture, note where it was.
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
   and type the code. Before the real code, type a wrong one once. Then, on a second pairing later or now, type five
   wrong codes.
   - Pass: the headset shows a six-digit code in large type. A wrong code makes the Mac say "That code did not match"
     and the headset name the tries left. Five wrong codes make the headset say "Too many wrong codes. Choose New
     Code to try again."; New Code shows a fresh code that works. The right code makes the headset say "Paired with
     <Mac>".
   - On a failure: send both devices' words. If the code was refused when the Local Network question had just come
     up, say whether the headset said to choose Pair with a Mac again, and whether that worked.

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
      Items without a model are translucent boxes with a darker front strip.
    - On a failure: say which model, how it was wrong (lying down, the wrong size, the wrong place or facing), and
      where the model came from.

12. **Tracking lost.** With the room anchored, cover the headset's cameras briefly with your hand.
    - Pass: the pieces hide, the panel says "The Vision Pro has lost track of the room. The pieces come back when it
      finds it again.", and they come back in place when you uncover the cameras.
    - On a failure: send the words shown and whether the pieces came back where they were.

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

## What to send back

The words each step showed, the distances you measured, the times you counted, and anything that looked wrong, with
the step's number. The fit's thresholds are first guesses (decision 521): tuning them is a decision of its own, made
on what this check finds.
