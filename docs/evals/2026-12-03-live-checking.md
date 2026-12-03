# Live checking during a drag (2026-12-03)

This record measures how long one frame of a drag takes in the Drawing Room Mac app, so the app can decide what a drag checks live (decision 250). No model call.

## What was measured

- **Machine.** Apple M2 Max, 12 cores (8 performance, 4 efficiency), 64 GB, macOS 27.0.1. The machine is shared.
- **Load.** The 1-minute load average was 9.2 to 12.5 during every line below, and the 5-minute average was falling from 34 to 31 after an earlier overload. The means are comparable with each other. They may be a little high against an idle machine, so the minimums are given too.
- **Build.** A release build of `69c61bd` (`swift build --configuration release --product atelier`), run directly.
- **Frame.** `atelier bench <room> good --drag <item>` moves the item 1 to 20 cm along +x each run, so no two runs in a row see the same layout. Each run times three things together: the move through `EditApplier.apply`, an evaluation with `.hardOnly`, and an evaluation with the `--mode` given. `--scene` adds `PlanSceneBuilder.build` with the mode's report. The room is prepared once, as the app will prepare it once per project.
- **Rooms.** `living-rect/good` (13 items, dragging `armchair-1`), `living-narrow/good` (12 items, dragging `reading-chair-1`) and `living-dining-open/good` (14 items, dragging `dining-chair-1`): the spec's "living room with about 12 items".
- **Runs.** 200 timed runs after 20 warm-up runs without the scene, and 100 after 10 with it.

## Results

Times are in milliseconds for one frame.

| Room | Frame | Mean | Minimum | Maximum |
|---|---|---|---|---|
| `living-rect` | edit, `.hardOnly`, `.hardOnly` | 5.22 | 4.54 | 9.77 |
| | edit, `.hardOnly`, `.scores` | 8.52 | 5.83 | 164.00 |
| | edit, `.hardOnly`, `.full` | 6.39 | 5.95 | 10.58 |
| | edit, `.hardOnly`, `.scores`, scene | 13.40 | 12.46 | 14.53 |
| | edit, `.hardOnly`, `.full`, scene | 12.87 | 12.36 | 14.26 |
| `living-narrow` | edit, `.hardOnly`, `.hardOnly` | 5.74 | 5.23 | 10.98 |
| | edit, `.hardOnly`, `.scores` | 8.34 | 7.40 | 13.14 |
| | edit, `.hardOnly`, `.full` | 8.93 | 8.35 | 17.10 |
| | edit, `.hardOnly`, `.scores`, scene | 17.40 | 14.38 | 20.97 |
| | edit, `.hardOnly`, `.full`, scene | 17.25 | 15.68 | 20.35 |
| `living-dining-open` | edit, `.hardOnly`, `.hardOnly` | 9.35 | 8.52 | 12.36 |
| | edit, `.hardOnly`, `.scores` | 14.86 | 12.81 | 25.12 |
| | edit, `.hardOnly`, `.full` | 15.23 | 12.95 | 20.13 |
| | edit, `.hardOnly`, `.scores`, scene | 27.40 | 25.18 | 37.99 |
| | edit, `.hardOnly`, `.full`, scene | 26.32 | 24.01 | 32.84 |

`living-rect`'s 164 ms maximum under `.scores` is one outlier on a shared machine; its minimum and the scene line show no such cost.

### Two further lines

These lines fall outside the brief's set. They answer two questions the policy raises.

| Room | Frame | Mean | Minimum | Maximum |
|---|---|---|---|---|
| `living-rect` | edit, `.hardOnly`, `.hardOnly`, scene | 11.42 | 11.15 | 12.70 |
| | `.full` of the unchanged layout (`--prepared`, no drag) | 3.12 | 2.88 | 3.51 |
| `living-narrow` | edit, `.hardOnly`, `.hardOnly`, scene | 13.46 | 11.98 | 14.41 |
| | `.full` of the unchanged layout | 3.89 | 3.74 | 4.33 |
| `living-dining-open` | edit, `.hardOnly`, `.hardOnly`, scene | 22.91 | 20.83 | 24.65 |
| | `.full` of the unchanged layout | 9.10 | 8.53 | 12.26 |

`.full` of an unchanged layout reuses `PreparedRoom`'s way-around widths from the warm-up, so it understates a new layout.

### The way-around cache

`PreparedRoom` caches the way-around widths that `routeAvoidsSeating` measures, keyed on the seat's box. A drag through 20 positions repeats them every 20 runs, so after the warm-up every timed run finds its widths cached. The same `--mode full` drag with no warm-up and 20 timed runs, every run at a position not yet seen, measured:

| Room | Mean, new positions | Mean, after warm-up |
|---|---|---|
| `living-rect` | 6.01 | 6.39 |
| `living-narrow` | 7.11 | 8.93 |
| `living-dining-open` | 18.89 (maximum 28.80) | 15.23 |

The difference is within the noise in two rooms. In `living-dining-open` it is about 3.7 ms, which is small next to the scene's 11 to 13.5 ms.

## Verdict against 16 ms

- **The plan scene is the largest cost of a frame.** Comparing each line with its line without the scene, it adds about 5 to 6.5 ms in `living-rect`, 7.5 to 9 ms in `living-narrow` and 11 to 13.5 ms in `living-dining-open`.
- **`S` = 27.40 ms and `F` = 26.32 ms**, both in `living-dining-open`. Both are over 16 ms, and so are the `living-narrow` means (17.40 and 17.25). Only `living-rect` stays under with the soft rules and the scene.
- **`.scores` saves nothing measurable over `.full`** in these rooms: messages and overlays cost less than the noise.
- **A frame of `.hardOnly` and the scene is also over 16 ms in `living-dining-open`.** The bench line runs `.hardOnly` twice, at 22.91 ms. One `.hardOnly` costs at most half of the 9.35 ms line that runs it twice with the edit, so a frame with one is at least about 18 ms. That room misses 60 frames a second even with no soft rule during the drag; the other two rooms meet it.
- **`.full` without the scene is not reliably under 16 ms.** The commit's evaluation is that line without the second `.hardOnly`. In `living-dining-open` the drag line averages 15.23 ms after warm-up and 18.89 ms at new positions, with maximums of 20 and 29 ms. It is under 16 ms in the other two rooms.
