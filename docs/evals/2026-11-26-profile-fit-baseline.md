# How far profile-free layouts sit from each profile (2026-11-26)

This record measures, before any model or solver is steered by a design profile, how many of each shipped profile's targets layouts made with no profile already meet, and how much each profile's deferrals move their soft scores. It is the baseline the steering measurements compare with. No model call.

## What was measured

- **Build.** The fit was measured at `8f72871` and the deferrals at `3b5133c`, each from a release build run directly. `3b5133c` defers a rule only where its tendency has something to measure in the layout, and grades `balance`'s deferral by how far the layout meets its `symmetry` target (Task 6, fix round 1b); the fit readings at the two commits are identical for all 32 layouts. In both runs `ATELIER_DATA_DIR` pointed at an empty scratch directory, so no owner override was laid over the four shipped profiles.
- **Layouts.** 32, all valid with no profile: the 16 hand-authored reference layouts in `Evals/reference/`, and the 16 layouts `atelier eval solve --seed 1` returned for the cases' hand-written intents (16 of 16 passed, mean soft score 0.96; the references' mean is 0.91).
- **Fit.** `atelier profiles fit <room> <layout> --profiles all --json` on each layout. A layout's share is the targets it meets over the targets that have something to measure in it; its miss is the mean of those targets' misses, each scaled to its measure's unit and capped at 1.
- **Deferrals.** `atelier check <room> <layout> --json`, then once with `--profile` for each of the four profiles. In all 128 profile reports the validity, the hard findings and `softScoreWithoutDeferrals` are exactly those of the report with no profile.

Not every target can be read in every layout. `symmetry` has something to measure in 16 of the 32 (a conversation or media zone with a focal point), `floated`, `seatsServed` and `lowness` in 23, and `tallPiecesAgainstWalls` in 11, so a profile's targeted count varies by layout: classical symmetry reads 3 to 7 of its 7, mid-century modern 3 to 5 of its 5, Japandi 5 to 7 of its 7, and eclectic-Bohemian 5 to 7 of its 7.

## Fit

| Profile | Mean share, references | Mean share, solver | Mean share, all 32 | Layouts at half or more | Layouts meeting every target | Mean miss |
|---|---|---|---|---|---|---|
| Classical symmetry | 0.79 | 0.65 | 0.72 | 30 of 32 | 7 | 0.22 |
| Mid-century modern | 0.61 | 0.60 | 0.60 | 23 of 32 | 2 | 0.27 |
| Japandi | 0.64 | 0.77 | 0.70 | 31 of 32 | 7 | 0.20 |
| Eclectic-Bohemian | 0.07 | 0.08 | 0.07 | 0 of 32 | 0 | 0.57 |

**Three of the four profiles' plain layouts already meet half their targets or more.** Classical symmetry's mean share is 0.72, Japandi's 0.70 and mid-century modern's 0.60; only eclectic-Bohemian's, at 0.07, is under half, and no layout meets half of its targets.

### Which targets miss

Per profile, the targets in order of how many layouts miss them. "Measured" is the number of the 32 layouts the target could be read in; the miss is the mean over the layouts that miss it.

**Classical symmetry**

| Target | Measured | Missed | Mean miss | Median reading |
|---|---|---|---|---|
| `seatsServed` at least 0.67 | 23 | 20 | 0.92 | 0.00 |
| `rugs` exactly 1 | 32 | 12 | 0.50 | 1 |
| `symmetry` at least 0.75 | 16 | 10 | 0.74 | 0.63 |
| `floated` at most 0.34 | 23 | 9 | 1.00 | 0.00 |
| `angledPieces` exactly 0 | 32 | 1 | 1.00 | 0.00 |
| `tallPiecesAgainstWalls` exactly 1 | 11 | 0 | – | 1.00 |
| `rugsOffDirections` exactly 0 | 32 | 0 | – | 0 |

**Mid-century modern**

| Target | Measured | Missed | Mean miss | Median reading |
|---|---|---|---|---|
| `plants` 1 to 2 | 32 | 26 | 0.50 | 0 |
| `lowness` at least 0.6 | 23 | 18 | 0.75 | 0.41 |
| `floated` at least 0.5 | 23 | 14 | 0.98 | 0.00 |
| `tallPieces` at most 1 | 32 | 1 | 0.50 | 0 |
| `openFloor` at least 0.65 | 32 | 0 | – | 0.77 |

**Japandi**

| Target | Measured | Missed | Mean miss | Median reading |
|---|---|---|---|---|
| `lowness` at least 0.7 | 23 | 21 | 0.86 | 0.41 |
| `tallPieces` exactly 0 | 32 | 11 | 0.55 | 0 |
| `openFloor` at least 0.75 | 32 | 10 | 0.11 | 0.77 |
| `lampsPerTenSquareMeters` at most 1 | 32 | 10 | 0.90 | 0.52 |
| `symmetry` at most 0.6 | 16 | 8 | 0.86 | 0.63 |
| `rugs` at most 1 | 32 | 0 | – | 1 |
| `plants` at most 1 | 32 | 0 | – | 0 |

**Eclectic-Bohemian**

| Target | Measured | Missed | Mean miss | Median reading |
|---|---|---|---|---|
| `openFloor` 0.45 to 0.70 | 32 | 32 | 0.28 | 0.77 |
| `rugs` at least 2 | 32 | 32 | 0.69 | 1 |
| `rugsOffDirections` at least 1 | 32 | 32 | 0.50 | 0 |
| `plants` at least 3 | 32 | 32 | 1.00 | 0 |
| `angledPieces` at least 0.15 | 32 | 31 | 0.60 | 0.00 |
| `lowness` at least 0.5 | 23 | 16 | 0.57 | 0.41 |
| `symmetry` at most 0.6 | 16 | 8 | 0.86 | 0.63 |

- Every plain layout leaves between 70% and 87% of its floor open, so mid-century modern's `openFloor` target is met by all 32, Japandi's by 22, and Bohemian's upper bound of 0.70 by none.
- No layout holds more than one rug or one plant, and no rug stands off the room's directions. Classical symmetry's `rugs`, exactly 1, is missed by the 12 layouts with no rug and met by the 20 with one. The targets that cap a count (classical symmetry's `rugsOffDirections`, Japandi's `rugs` and `plants`) are met by every layout, and Bohemian's four count targets are missed by every layout.
- One layout has an angled piece: the solver's `everyday-open-plan` layout turns its sofa, rug and coffee table onto one of the room's 45° steps (`angledPieces` 0.25), which the room's allowed directions permit with no profile. It is classical symmetry's one `angledPieces` miss and Bohemian's one layout inside that target.
- The one layout with two tall pieces, the `fireplace-gathering` reference, is mid-century modern's one `tallPieces` miss.

### Per layout

Targets met of targets measured, then the mean miss.

| Case | Layout | Classical | Mid-century | Japandi | Bohemian |
|---|---|---|---|---|---|
| `bedroom-bay--bay-window-reading` | ref. | 4 of 5, 0.20 | 2 of 5, 0.46 | 3 of 6, 0.34 | 0 of 6, 0.52 |
| `bedroom-bay--bay-window-reading` | solver | 3 of 5, 0.30 | 2 of 5, 0.50 | 3 of 6, 0.36 | 0 of 6, 0.69 |
| `bedroom-bay--bedroom-office` | ref. | 3 of 3, 0.00 | 2 of 3, 0.17 | 3 of 5, 0.23 | 0 of 5, 0.53 |
| `bedroom-bay--bedroom-office` | solver | 2 of 3, 0.17 | 2 of 3, 0.17 | 5 of 5, 0.00 | 0 of 5, 0.68 |
| `bedroom-rect--calm-guest-room` | ref. | 4 of 5, 0.20 | 2 of 5, 0.32 | 3 of 6, 0.23 | 1 of 6, 0.45 |
| `bedroom-rect--calm-guest-room` | solver | 5 of 5, 0.00 | 2 of 5, 0.50 | 3 of 6, 0.32 | 0 of 6, 0.61 |
| `bedroom-rect--keeping-the-bed` | ref. | 3 of 3, 0.00 | 2 of 3, 0.17 | 3 of 5, 0.18 | 0 of 5, 0.53 |
| `bedroom-rect--keeping-the-bed` | solver | 3 of 3, 0.00 | 2 of 3, 0.17 | 3 of 5, 0.16 | 0 of 5, 0.55 |
| `dining-rect--everyday-dining` | ref. | 3 of 3, 0.00 | 3 of 3, 0.00 | 5 of 5, 0.00 | 0 of 5, 0.59 |
| `dining-rect--everyday-dining` | solver | 2 of 3, 0.17 | 2 of 3, 0.17 | 5 of 5, 0.00 | 0 of 5, 0.69 |
| `dining-rect--keeping-the-table` | ref. | 3 of 3, 0.00 | 3 of 3, 0.00 | 5 of 5, 0.00 | 0 of 5, 0.59 |
| `dining-rect--keeping-the-table` | solver | 3 of 3, 0.00 | 2 of 3, 0.17 | 5 of 5, 0.00 | 0 of 5, 0.60 |
| `living-dining-open--dinner-party-hosts` | ref. | 5 of 6, 0.17 | 2 of 5, 0.31 | 5 of 7, 0.25 | 1 of 7, 0.55 |
| `living-dining-open--dinner-party-hosts` | solver | 2 of 6, 0.56 | 4 of 5, 0.10 | 6 of 7, 0.06 | 2 of 7, 0.48 |
| `living-dining-open--everyday-open-plan` | ref. | 4 of 6, 0.33 | 3 of 5, 0.25 | 5 of 7, 0.29 | 0 of 7, 0.62 |
| `living-dining-open--everyday-open-plan` | solver | 2 of 6, 0.67 | 4 of 5, 0.10 | 7 of 7, 0.00 | 3 of 7, 0.36 |
| `living-l-shaped--fireplace-gathering` | ref. | 4 of 7, 0.43 | 3 of 5, 0.26 | 5 of 7, 0.29 | 1 of 7, 0.49 |
| `living-l-shaped--fireplace-gathering` | solver | 3 of 6, 0.34 | 4 of 5, 0.10 | 7 of 7, 0.00 | 2 of 7, 0.47 |
| `living-l-shaped--tv-and-reading-corner` | ref. | 5 of 7, 0.21 | 3 of 5, 0.35 | 4 of 7, 0.36 | 0 of 7, 0.71 |
| `living-l-shaped--tv-and-reading-corner` | solver | 5 of 7, 0.21 | 2 of 5, 0.50 | 4 of 7, 0.36 | 0 of 7, 0.78 |
| `living-narrow--game-night` | ref. | 5 of 7, 0.29 | 3 of 5, 0.20 | 4 of 7, 0.34 | 0 of 7, 0.57 |
| `living-narrow--game-night` | solver | 3 of 6, 0.50 | 3 of 5, 0.30 | 6 of 7, 0.14 | 1 of 7, 0.52 |
| `living-narrow--long-and-lean` | ref. | 6 of 7, 0.10 | 2 of 5, 0.45 | 4 of 7, 0.36 | 0 of 7, 0.63 |
| `living-narrow--long-and-lean` | solver | 3 of 6, 0.25 | 2 of 5, 0.45 | 5 of 7, 0.18 | 0 of 7, 0.59 |
| `living-rect--family-movie-nights` | ref. | 5 of 7, 0.23 | 3 of 5, 0.29 | 4 of 7, 0.21 | 1 of 7, 0.39 |
| `living-rect--family-movie-nights` | solver | 4 of 6, 0.17 | 3 of 5, 0.30 | 5 of 7, 0.23 | 0 of 7, 0.65 |
| `living-rect--keeping-the-sofa` | ref. | 5 of 7, 0.23 | 3 of 5, 0.29 | 4 of 7, 0.21 | 1 of 7, 0.39 |
| `living-rect--keeping-the-sofa` | solver | 3 of 6, 0.42 | 3 of 5, 0.30 | 6 of 7, 0.14 | 1 of 7, 0.61 |
| `office-small--keeping-the-desk` | ref. | 4 of 6, 0.25 | 3 of 5, 0.30 | 3 of 6, 0.32 | 1 of 6, 0.56 |
| `office-small--keeping-the-desk` | solver | 4 of 6, 0.25 | 2 of 5, 0.50 | 2 of 6, 0.42 | 0 of 6, 0.71 |
| `office-small--video-calls` | ref. | 4 of 6, 0.25 | 3 of 5, 0.30 | 3 of 6, 0.32 | 1 of 6, 0.56 |
| `office-small--video-calls` | solver | 3 of 4, 0.12 | 2 of 3, 0.17 | 4 of 5, 0.10 | 0 of 5, 0.72 |

## Deferrals

A profile defers a rule's finding only where the tendency that judges it instead has something to measure in the layout. Classical symmetry, Japandi and eclectic-Bohemian target `symmetry`, which can defer `balance` in the 16 layouts where `symmetry` is measured, graded: the share deferred is 1 less the target's miss, so a layout that meets the target defers `balance` in full, one that misses it by a quarter or more (the ratio scale) keeps it in full and defers nothing, and one in between keeps `balance` in the soft score at its weight times the share not deferred. Classical symmetry and mid-century modern target `floated`, so each defers `wallAnchoring`'s finding for a sofa standing at least `floatedWallClearance` from every wall; four layouts have one. Eclectic-Bohemian allows rugs off the room's directions, so it defers `alignment`'s rug findings, in 20 layouts. No profile defers furniture from `alignment`, since no plain layout has a piece on one of Bohemian's extra yaws.

| Profile | Layouts with a deferral | Rules deferred (layouts) | Score rises | Score falls | Unchanged | Largest change |
|---|---|---|---|---|---|---|
| Classical symmetry | 12 of 32 | `balance` (11), `wallAnchoring` (4) | 2 | 8 | 22 | +0.011 |
| Mid-century modern | 4 of 32 | `wallAnchoring` (4) | 0 | 0 | 32 | 0 |
| Japandi | 10 of 32 | `balance` (10) | 2 | 7 | 23 | +0.015 |
| Eclectic-Bohemian | 23 of 32 | `alignment` (20), `balance` (10) | 2 | 7 | 23 | +0.015 |

- Classical symmetry's minimum of 0.75 is missed in full by 5 of the 16 layouts that measure `symmetry`, which keep `balance`; of the 11 that defer it, 7 meet the target and defer it in full and 4 defer 13% to 67% of it. Japandi's and Bohemian's maximum of 0.6 is missed in full by 6, and of the 10 that defer `balance`, 8 do so in full and 2 in part (40% and 73%).
- Every deferred `wallAnchoring` and `alignment` finding scored 1, so taking it out moves no score: the four floated sofas already passed `wallAnchoring`, and every rug stands on the room's directions.
- A deferred `balance` finding that scores above the layout's mean lowers the score as it leaves, and one that scores under it raises it. The largest change is +0.015, the solver's `living-rect--keeping-the-sofa` under Japandi and Bohemian; under classical symmetry it is +0.011, the `living-narrow--long-and-lean` reference.
- Japandi's and Bohemian's scores are identical to each other on every layout, since Bohemian defers nothing else that scores under 1; classical symmetry's now differ from theirs, since its `symmetry` target is a minimum where theirs is a maximum.

### Per layout

The soft score with no profile, which is also every profile's `softScoreWithoutDeferrals`, then the score with deferrals under each profile. B marks a deferred `balance` finding, with the share deferred when it is deferred in part; W a deferred `wallAnchoring` finding and A a deferred `alignment` finding.

| Case | Layout | No profile | Classical | Mid-century | Japandi | Bohemian |
|---|---|---|---|---|---|---|
| `bedroom-bay--bay-window-reading` | ref. | 0.980 | 0.980 | 0.980 | 0.980 | 0.980 A |
| `bedroom-bay--bay-window-reading` | solver | 1.000 | 1.000 | 1.000 | 1.000 | 1.000 |
| `bedroom-bay--bedroom-office` | ref. | 0.934 | 0.934 | 0.934 | 0.934 | 0.934 A |
| `bedroom-bay--bedroom-office` | solver | 1.000 | 1.000 | 1.000 | 1.000 | 1.000 |
| `bedroom-rect--calm-guest-room` | ref. | 0.939 | 0.939 | 0.939 | 0.939 | 0.939 A |
| `bedroom-rect--calm-guest-room` | solver | 0.994 | 0.994 | 0.994 | 0.994 | 0.994 A |
| `bedroom-rect--keeping-the-bed` | ref. | 0.940 | 0.940 | 0.940 | 0.940 | 0.940 A |
| `bedroom-rect--keeping-the-bed` | solver | 0.958 | 0.958 | 0.958 | 0.958 | 0.958 A |
| `dining-rect--everyday-dining` | ref. | 0.865 | 0.865 | 0.865 | 0.865 | 0.865 A |
| `dining-rect--everyday-dining` | solver | 0.913 | 0.913 | 0.913 | 0.913 | 0.913 |
| `dining-rect--keeping-the-table` | ref. | 0.865 | 0.865 | 0.865 | 0.865 | 0.865 A |
| `dining-rect--keeping-the-table` | solver | 0.943 | 0.943 | 0.943 | 0.943 | 0.943 A |
| `living-dining-open--dinner-party-hosts` | ref. | 0.897 | 0.894 W B | 0.897 W | 0.897 | 0.897 A |
| `living-dining-open--dinner-party-hosts` | solver | 0.969 | 0.969 B 13% | 0.969 | 0.968 B | 0.968 B |
| `living-dining-open--everyday-open-plan` | ref. | 0.898 | 0.895 W B | 0.898 W | 0.898 | 0.898 A |
| `living-dining-open--everyday-open-plan` | solver | 0.950 | 0.950 W | 0.950 W | 0.949 B | 0.949 A B |
| `living-l-shaped--fireplace-gathering` | ref. | 0.911 | 0.911 | 0.911 | 0.908 B | 0.908 A B |
| `living-l-shaped--fireplace-gathering` | solver | 0.866 | 0.866 | 0.866 | 0.861 B | 0.861 A B |
| `living-l-shaped--tv-and-reading-corner` | ref. | 0.791 | 0.783 B | 0.791 | 0.791 | 0.791 |
| `living-l-shaped--tv-and-reading-corner` | solver | 0.963 | 0.962 B | 0.963 | 0.963 | 0.963 |
| `living-narrow--game-night` | ref. | 0.841 | 0.836 B | 0.841 | 0.841 | 0.841 A |
| `living-narrow--game-night` | solver | 0.922 | 0.922 | 0.922 | 0.920 B | 0.920 A B |
| `living-narrow--long-and-lean` | ref. | 0.935 | 0.946 B | 0.935 | 0.935 | 0.935 A |
| `living-narrow--long-and-lean` | solver | 0.984 | 0.990 B 67% | 0.984 | 0.991 B 73% | 0.991 B 73% |
| `living-rect--family-movie-nights` | ref. | 0.905 | 0.904 B 40% | 0.905 | 0.902 B | 0.902 A B |
| `living-rect--family-movie-nights` | solver | 1.000 | 1.000 W B | 1.000 W | 1.000 B 40% | 1.000 A B 40% |
| `living-rect--keeping-the-sofa` | ref. | 0.905 | 0.904 B 40% | 0.905 | 0.902 B | 0.902 A B |
| `living-rect--keeping-the-sofa` | solver | 0.944 | 0.944 | 0.944 | 0.959 B | 0.959 B |
| `office-small--keeping-the-desk` | ref. | 0.978 | 0.978 | 0.978 | 0.978 | 0.978 |
| `office-small--keeping-the-desk` | solver | 1.000 | 1.000 | 1.000 | 1.000 | 1.000 |
| `office-small--video-calls` | ref. | 0.978 | 0.978 | 0.978 | 0.978 | 0.978 |
| `office-small--video-calls` | solver | 0.948 | 0.948 | 0.948 | 0.948 | 0.948 |

## What this predicts for Task 17

The targets stand as the profiles' definitions, which are the owner's to change. Task 17 reports steering target by target, and counts as evidence of steering only the targets the plain layouts miss in at least half the layouts they are measured in; it reports the others as held. From the tables above, those targets are:

| Profile | Targets that count as evidence of steering | Targets reported as held |
|---|---|---|
| Classical symmetry | `seatsServed` (20 of 23), `symmetry` (10 of 16) | `rugs`, `floated`, `angledPieces`, `tallPiecesAgainstWalls`, `rugsOffDirections` |
| Mid-century modern | `plants` (26 of 32), `lowness` (18 of 23), `floated` (14 of 23) | `tallPieces`, `openFloor` |
| Japandi | `lowness` (21 of 23), `symmetry` (8 of 16) | `tallPieces`, `openFloor`, `lampsPerTenSquareMeters`, `rugs`, `plants` |
| Eclectic-Bohemian | all seven: `openFloor`, `rugs`, `rugsOffDirections`, `plants` (32 of 32 each), `angledPieces` (31 of 32), `lowness` (16 of 23), `symmetry` (8 of 16) | none |

- **Classical symmetry, Japandi and mid-century modern.** Their plain layouts already meet 60% to 72% of their targets, and 23 to 31 of the 32 meet half or more. Under the rule above, steering toward them shows only in the targets the plain layouts mostly miss: for classical symmetry `seatsServed` and `symmetry`; for mid-century modern `plants`, `lowness` and `floated`; for Japandi `lowness` and `symmetry`. Their other targets (classical symmetry's `rugs`, `floated`, `angledPieces`, `tallPiecesAgainstWalls` and `rugsOffDirections`; mid-century modern's `tallPieces` and `openFloor`; Japandi's `tallPieces`, `openFloor`, `lampsPerTenSquareMeters`, `rugs` and `plants`) are reported as held. A comparison of mean share alone would show at most 0.28 to 0.40 of headroom over a baseline this high.
- **Eclectic-Bohemian.** Its plain layouts meet 7% of its targets and none meets half. Its count targets (two or more rugs, one off the room's directions, three or more plants) and its upper bound on open floor are missed by every plain layout, so all seven of its targets count as evidence, and steering toward it has the most room to show on fit.
- **Several targets depend on what the layout holds, not where it stands.** Plants, rugs, tall pieces and lamps are counts of the items a layout contains, and lowness reads their heights. A model writing a layout under a profile chooses them; the solver placing a hand-written intent does not add a plant or a rug, so on the hand intents those counts stay where the intent puts them.
- **Deferrals move plain layouts' scores by at most 0.015.** On these layouts the difference between a profile run's pass rate on the score with deferrals and on the score without will come from what the profile changes in the layout, such as a sofa floated under mid-century modern, not from the deferral of findings these layouts already pass.
