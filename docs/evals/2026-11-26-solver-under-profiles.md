# The solver within each profile's tendencies (2026-11-26)

This record measures what the solver does when it searches within a design profile: how far each profile's layouts move toward its targets, what that costs in soft score and time, and how far apart the profiles' layouts sit against the noise between two seeds. No model call.

## What was measured

- **Build.** A release build of `3b5133c` (Task 6 after fix rounds 1 and 1b), run directly; only documents differed from it in the tree. `ATELIER_DATA_DIR` pointed at an empty scratch directory, so no owner override was laid over the four shipped profiles. The load average was 11 to 25 during the runs, so the times are comparable with each other and not with the 5 s target.
- **Runs.** `atelier eval solve --profiles all --seed 1` solved each of the 16 hand-written intents five times: within each of the four shipped profiles and with none, one run each. `atelier eval solve --seed 2` solved them once more with no profile, for the noise between two seeds.
- **The term.** The search maximizes the soft score less `profileTermWeight` (0.04) times the fit's graded miss (`ProfileFit.searchMiss`): each target's miss as reported, and past the cap of 1 a tail that keeps rising toward 1.2 (`profileMissTailShare`, 0.2), so the term stays under 0.048, below the 0.05 an optional item is worth. The fit reported here is `ProfileFit.miss`, capped as before.
- **The `balance` deferral is graded.** Under a `symmetry` target, `balance` is deferred only by the share 1 less the target's miss: in full where the layout meets the target, not at all where it misses it fully, and in between `balance` counts at its weight times the share not deferred. `docs/evals/2026-11-26-profile-fit-baseline.md` gives what that does to plain layouts.
- **Angled furniture.** Under eclectic-Bohemian, the only shipped profile that allows angled furniture, `faces` and `facesFocalPoint` accept a piece's profile yaws (its 15° steps, and for a lounge seat the yaw facing its zone's focal point), and those yaws are offered to pieces whose only turning relations are those two. Pieces that `around`, `seatedAt`, `flanking`, `againstWall` or `inCorner` place, and the targets of `around`, `flanking` and `seatedAt`, stay on the room's yaws.
- **Fit.** `atelier profiles fit <room> <layout> --profiles all --json` on each recorded layout. A layout's share is the targets it meets over the targets it can be measured on; its miss is the mean of those targets' misses, each capped at 1.
- **Soft scores.** Each profile run's report is made with its profile, so it carries the score with deferrals and `softScoreWithoutDeferrals`.
- **Distance.** `ProfileFit.distance` between each case's profile layout and its no-profile layout at seed 1. The noise is the same distance between the two no-profile solves at seeds 1 and 2.

The hand-written intents fix which items a layout holds. The counts (rugs, plants, tall pieces, lamps) and `openFloor` move only as far as the intent's sizes allow, so the search cannot steer those targets here.

## Fit

| Profile | Share, within the profile | Share, no profile | Miss, within the profile | Miss, no profile | Distance from the no-profile layout |
|---|---|---|---|---|---|
| Classical symmetry | 0.67 | 0.65 | 0.24 | 0.26 | 0.06 |
| Mid-century modern | 0.67 | 0.60 | 0.19 | 0.28 | 0.18 |
| Japandi | 0.86 | 0.77 | 0.07 | 0.16 | 0.22 |
| Eclectic-Bohemian | 0.21 | 0.08 | 0.51 | 0.61 | 0.22 |

- **Every profile's mean miss falls, and its mean share rises.** Bohemian's falls by 0.10, Japandi's and mid-century modern's by 0.09, classical symmetry's by 0.02.
- **Three profiles' layouts sit further from the plain layouts than two seeds do.** The mean distance between the seed 1 and seed 2 plain layouts is 0.08, and 12 of its 16 cases are under 0.03; mid-century modern, Japandi and Bohemian sit at 0.18 to 0.22. Classical symmetry's layouts now sit closer to the plain ones than two seeds do (0.06): with its `balance` deferral graded, they keep most of what pulls the plain layouts.

### Targets that count as evidence, and targets held

Under the rule in the fit baseline's last section, only the targets the plain layouts miss in at least half the layouts they are measured in count as evidence of steering. Each cell gives the layouts that meet the target over those it is measured in, among the 16 solver layouts.

| Profile | Target | Evidence or held | Within the profile | No profile |
|---|---|---|---|---|
| Classical symmetry | `seatsServed` at least 0.67 | evidence | 2 of 11 | 3 of 11 |
| | `symmetry` at least 0.75 | evidence | 2 of 8 | 1 of 8 |
| | `floated` at most 0.34 | held | 7 of 11 | 5 of 11 |
| | `rugs` exactly 1 | held | 7 of 16 | 7 of 16 |
| | `angledPieces` exactly 0 | held | 15 of 16 | 15 of 16 |
| | `tallPiecesAgainstWalls` exactly 1 | held | 3 of 3 | 3 of 3 |
| | `rugsOffDirections` exactly 0 | held | 16 of 16 | 16 of 16 |
| Mid-century modern | `lowness` at least 0.6 | evidence | 8 of 11 | 3 of 11 |
| | `floated` at least 0.5 | evidence | 7 of 11 | 6 of 11 |
| | `plants` 1 to 2 | evidence | 0 of 16 | 0 of 16 |
| | `openFloor` at least 0.65 | held | 16 of 16 | 16 of 16 |
| | `tallPieces` at most 1 | held | 16 of 16 | 16 of 16 |
| Japandi | `lowness` at least 0.7 | evidence | 10 of 11 | 2 of 11 |
| | `symmetry` at most 0.6 | evidence | 8 of 8 | 5 of 8 |
| | `openFloor` at least 0.75 | held | 11 of 16 | 12 of 16 |
| | `lampsPerTenSquareMeters` at most 1 | held | 12 of 16 | 12 of 16 |
| | `tallPieces` exactly 0 | held | 13 of 16 | 13 of 16 |
| | `rugs` at most 1 | held | 16 of 16 | 16 of 16 |
| | `plants` at most 1 | held | 16 of 16 | 16 of 16 |
| Eclectic-Bohemian | `lowness` at least 0.5 | evidence | 8 of 11 | 3 of 11 |
| | `symmetry` at most 0.6 | evidence | 8 of 8 | 5 of 8 |
| | `angledPieces` at least 0.15 | evidence | 5 of 16 | 1 of 16 |
| | `rugsOffDirections` at least 1 | evidence | 1 of 16 | 0 of 16 |
| | `openFloor` 0.45 to 0.70 | evidence | 1 of 16 | 0 of 16 |
| | `rugs` at least 2 | evidence | 0 of 16 | 0 of 16 |
| | `plants` at least 3 | evidence | 0 of 16 | 0 of 16 |

- **`lowness` moves most.** Under the three profiles that target it, it is met in 8 to 10 of 11 layouts, against 2 or 3 of 11 with no profile. Two things push it: the term, and `SizeChooser` offering the lowest height first under a profile whose selection leans low or whose `lowness` minimum is above 0.5, which all three are.
- **`symmetry` moves under the two profiles that cap it.** Japandi's and Bohemian's at most 0.6 is met in all 8 layouts that measure it, against 5 of 8 with none.
- **Bohemian's angled pieces reach 5 of 16 layouts**, against 1 of 16 with no profile, and its rugs turn 20° in 1.
- **Classical symmetry's two evidence targets barely move:** `seatsServed` 2 of 11 against 3, `symmetry` 2 of 8 against 1. With the `balance` deferral graded, a profile whose only target is that `symmetry` minimum no longer leaves `living-l-shaped--fireplace-gathering` less symmetric than with no profile, and `aSymmetricProfileRaisesSymmetry` passes as written; but a target missed by more than a quarter keeps `balance` in full, and the term's pull alone is small.
- **The counts do not move.** No intent adds a plant or a rug, so mid-century modern's and Bohemian's `plants` and Bohemian's `rugs` are missed by every layout within the profile, as they are with none.

## Soft score and validity

| Profile | Passed | Soft score with deferrals | Soft score without deferrals | No profile |
|---|---|---|---|---|
| Classical symmetry | 16 of 16 | 0.954 | 0.953 | 0.959 |
| Mid-century modern | 16 of 16 | 0.950 | 0.950 | 0.959 |
| Japandi | 16 of 16 | 0.937 | 0.937 | 0.959 |
| Eclectic-Bohemian | 16 of 16 | 0.951 | 0.941 | 0.959 |

- Every layout is valid and every case passes. The mean soft score without deferrals falls by 0.006 to 0.022, the price of the term.
- The largest falls are on the two `living-dining-open` intents and `fireplace-gathering`. Japandi's `dinner-party-hosts` goes from 0.969 to 0.730 and still passes; Bohemian's goes from 0.969 to 0.835, and classical symmetry's `everyday-open-plan` from 0.950 to 0.857.

## Time

| Profile | Mean solve | Median solve | Slowest |
|---|---|---|---|
| No profile | 1.68 s | 0.95 s | 5.51 s |
| Classical symmetry | 1.66 s | 1.05 s | 5.35 s |
| Mid-century modern | 1.61 s | 1.01 s | 5.36 s |
| Japandi | 1.54 s | 0.94 s | 5.40 s |
| Eclectic-Bohemian | 1.62 s | 1.18 s | 5.11 s |

No solve was retried at four times the budget, and no returned layout was dropped for its yaw.

## Steadying

These counts were measured before the fix rounds, with a scratch build that logged, at every item steadying found shaken, whether the soft score alone also moved by more than 0.02 under the wiggle. Across the 64 profile solves, steadying stepped 19 items, and the soft score alone shook every one of them; it stepped none for a profile reading alone. The 16 no-profile solves stepped 5 and left 2 unsteady, also all for the soft score. The graded tail, the angled facing and the graded `balance` deferral were not counted again.

## What this means for the profiles

- The term moves the pose readings (`lowness`, `symmetry` under a cap, `floated`, angled pieces under Bohemian) where the intent leaves room. Three of the four profiles' layouts move further from the plain solver's layouts than seed noise, at a cost of under 0.025 in mean soft score.
- Classical symmetry's minimum targets are mostly missed by more than the term can climb, and with `balance` now kept where `symmetry` is missed, its layouts stay close to the plain ones.
- The counts in Bohemian's targets depend on what the intent holds. A model writing an intent under the profile can move them; the solver alone cannot.
