# Repair on the recorded direct runs (2026-09-29)

The figures in the sections after the next are superseded, first by `docs/evals/2026-09-29-task6-rules.md`, which measured repair again after Task 6 changed the soft rules, and then by the next section, which measures it after the final fix wave of M2.

## After the final fix wave (2026-10-01)

M2's final review found a repair that cleared a walkway by pushing a coffee table flush against its sofa: the move took the table's gap to the sofa from passing to 0 and was kept, because the input already scored low and the floor, 0.95 of the input's score, let it through. Repair now refuses a move that takes a soft finding naming an item it moves from above 0 in the input to 0, whatever the floor allows, and a kept repair lists every soft finding it lowered, with both scores (decisions-log entry 184).

`atelier eval repair` ran on the baseline and the nine repeat runs twice more, with no model call: once with the build just before the change (`-repaired-pre-i1`, at `8000f7c`) and once with it (`-repaired-final`), both from release builds, with the standard options. The first separates the change from the rule changes made since Task 6's last measurement (`-repaired-task6-fix3`): Task 6b added three soft rules and changed others.

Valid layouts after repair (passed is the same in every cell but Private Cloud Compute's):

| Runs | Model | Valid before repair | After repair, Task 6's last measurement | After repair, before this change | After repair, with it |
|---|---|---|---|---|---|
| Repeats (48 samples) | Opus 5.5 | 39 | 46 | 46 | 45 |
| Repeats | Fable 5.1 | 47 | 48 | 48 | 48 |
| Repeats (46 with a layout) | GPT-6 Astra | 45 | 46 | 45 | 45 |
| Baseline (16) | Opus 5.5 | 14 | 15 | 15 | 15 |
| Baseline | Fable 5.1 | 15 | 16 | 16 | 16 |
| Baseline | GPT-6 Astra | 16 | 16 | 16 | 16 |
| Baseline | Sonnet 5 | 6 | 10 | 10 | 9 |
| Baseline | Private Cloud Compute | 0 | 3 (1 passed) | 3 (1 passed) | 1 (0 passed) |

- **Since Task 6's last measurement.** One of Astra's repairs is now rejected, before this change: under Task 6b's rules the move that repaired it lowers the score under the floor (`softScoreFloor`, the nearest refused move costing most in `rugSizing`).
- **This change.** Four repairs became rejections: one of Opus's repeats (`zeroedSoftFinding`, `conversationDistance` 0.43 → 0), one of Sonnet's (`softScoreFloor`), and two of Private Cloud Compute's (both `zeroedSoftFinding`: `wallAnchoring` 1.00 → 0, and `bedSideAccess` 0.47 → 0, which before the screen covered every passing finding read as `softScoreFloor`). One more of Private Cloud Compute's rejections changed its reason, from `noMoveWithinLimit` to `zeroedSoftFinding`. Every other outcome is the same, row for row: the same verdicts, moves and scores.
- **What the kept repairs cost.** No kept repair takes a soft finding to 0. Three of Opus's six kept repeat repairs lowered a soft finding (five findings in all), and Private Cloud Compute's one; none of Sonnet's three did, at the two decimals a loss is shown with, and the snaps lowered none.
- **Pooled, Opus plus repair** now passes 45 of 48 repeat samples, against Fable's 48 of 48 and Astra's 45 of 46, all three after repair. The comparison with fresh runs, `2026-10-01-three-paths.md`, is unchanged by this measurement (entry 184).

Does the fastest model plus repair match the slowest model alone? This answers it from layouts the models had already placed, with no model call. `atelier eval repair` rescored each recorded layout with this build (path `direct`) and ran `LayoutRepairer` on it (path `direct-repaired`), and `atelier eval summary` pooled each model's three repeat runs. Repair changes no rule: every layout it returns passes the same hard rules the originals failed, judged by the same code.

The figures below are from the second fix-round build (the `-repaired-fix2` run directories), which supersede the first measurement's (`-repaired`) and the first fix round's (`-repaired-fix1`). The fix rounds changed how a room's directions are found, which items rest on others and move with them, and when and how a snap is made. No count changed and no repair of a hard failure moved an item differently. One rejection changed its reason, from a locked item to the soft-score floor, because what rests on a moved item now moves with it. Which layouts are snapped changed too (see "Snapping").

## What was measured

- The nine repeat runs of 2026-09-28 night, three per model, 16 cases each: `claude-code:claude-opus-5-5`, `claude-code:claude-fable-5-1` and `codex:gpt-6-astra`. Pooled per model, so each model has 48 samples.
- The baseline run of the same night, apart, because its prompt lacked the focal-point sentence. It also holds `claude-code:claude-sonnet-5` and Private Cloud Compute (`pcc`), which show how far repair reaches when a layout breaks several rules.
- Each layout is judged against its case as its run recorded it. None of these runs recorded its prompt or its cases' checks (`expectedRules`, `requiredFocalPoints`), since they predate both, so the pooling rests on the runs' names and dates: the controller started them from one binary built at `364b3b6` with one prompt.
- Repair used the standard options: 0.75 m per item, a soft-score floor of 0.95 of the input's, snapping to the room's directions within 8°. Snaps and moves share that one floor: the repaired layout, snaps and moves together, must keep 95% of the input's score, so a snap can spend part of the margin a later move needs. Times are from a release build on one machine, judging one candidate per processor, as `atelier eval repair` does.

## The fix rate is in-sample

Repair's candidate moves for a walkway were widened after the first measurement, by looking at these same layouts: the brief's candidates (the items beside the widest route's narrowest point) often missed the item that actually hemmed in the walkway. So there are two figures for Opus's repeats, and the second is in-sample:

| Build | Opus's 9 invalid repeat layouts fixed | Opus passed after repair | 95% interval (Wilson) |
|---|---|---|---|
| The brief's candidates (`25910f0`, measured by the chunk B review) | 3 of 9 | 42 of 48 (88%) | 75% to 94% |
| Widened after looking at these layouts (this build) | 5 of 9 | 44 of 48 (92%) | 80% to 97% |

With the baseline, 4 of 11 and 6 of 11. The out-of-sample rate, on layouts repair has never seen, will come from fresh runs in the three-way comparison later in this milestone. No change in the fix round was tuned against these layouts.

## Repeats, pooled

From `atelier eval summary` over each model's three repaired runs. Median seconds per case is the call plus, on `direct-repaired`, the repair. The mean soft score is over hard-valid layouts.

| Model | Path | Passed | Hard-valid | Mean soft score | Median seconds per case | Hard failures by rule (findings) |
|---|---|---|---|---|---|---|
| Opus 5.5 | direct | 39 of 48 (81%) | 39 of 48 (81%) | 0.95 | 50.1 | passageConnectivity ×14, doorApproachClear ×2 |
| Opus 5.5 | direct-repaired | 44 of 48 (92%) | 44 of 48 (92%) | 0.94 | 50.6 | passageConnectivity ×9 |
| Fable 5.1 | direct | 47 of 48 (98%) | 47 of 48 (98%) | 0.99 | 201.7 | doorApproachClear ×1 |
| Fable 5.1 | direct-repaired | 48 of 48 (100%) | 48 of 48 (100%) | 0.99 | 201.7 | — |
| GPT-6 Astra | direct | 45 of 46 (98%) | 45 of 46 (98%) | 0.98 | 139.8 | containment ×1 |
| GPT-6 Astra | direct-repaired | 46 of 46 (100%) | 46 of 46 (100%) | 0.98 | 139.8 | — |

Astra's two other samples stopped at the vendor's usage limit; the harness recorded them as transport failures, and they are counted apart, as a usage limit is.

| Model | Layouts in | Valid before → after | Repairs | Median move | Largest move | Repair time, median / mean / largest |
|---|---|---|---|---|---|---|
| Opus 5.5 | 48 | 39 → 44 | 5 | 0′ 2″ | 0′ 10″ | 0.01 / 0.16 / 2.64 s |
| Fable 5.1 | 48 | 47 → 48 | 1 | — | — | 0.01 / 0.02 / 0.04 s |
| GPT-6 Astra | 46 | 45 → 46 | 1 | — | — | 0.01 / 0.02 / 0.19 s |

A model with fewer than three repairs gets a count and no move lengths, since the median and largest of one or two repairs are those layouts' own moves.

By failing rule, counting layouts:

| Model | Rule | Failing | Repaired | Not repaired | Why not |
|---|---|---|---|---|---|
| Opus 5.5 | passageConnectivity | 7 | 3 | 4 | the soft-score floor ×3, no move of one or two items ×1 |
| Opus 5.5 | doorApproachClear | 2 | 2 | 0 | |
| Fable 5.1 | doorApproachClear | 1 | 1 | 0 | |
| GPT-6 Astra | containment | 1 | 1 | 0 | |

## Baseline, apart

| Model | Passed before → after | Hard-valid before → after | Mean soft score (hard-valid) | Median seconds per case | Repair time, median / largest |
|---|---|---|---|---|---|
| Opus 5.5 | 14 → 15 of 16 | 14 → 15 | 0.94 → 0.94 | 46.3 | 0.02 / 2.07 s |
| Fable 5.1 | 15 → 16 of 16 | 15 → 16 | 0.99 → 0.99 | 182.6 | 0.01 / 0.05 s |
| GPT-6 Astra | 16 → 16 of 16 | 16 → 16 | 0.96 → 0.96 | 126.5 | 0.01 / 0.05 s |
| Sonnet 5 | 6 → 10 of 16 | 6 → 10 | 0.93 → 0.91 | 463.8 | 0.13 / 1.21 s |
| Private Cloud Compute | 0 → 1 of 16 | 0 → 2 | — → 0.66 | 48.2 | 0.23 / 1.32 s |

Sonnet's two outcomes without a layout ran past the 20-minute limit; they were recorded as transport failures before entry 69 made a timeout the model's result, so they belong in its denominator: 6 of 16 before repair, 10 of 16 after. Opus's baseline: one of its two failures repaired. Sonnet's eight walkway failures: four repaired (median move about 0′ 4″, largest 0′ 8½″), three rejected because no move of one or two items within the limit cleared them, and one because clearing it would take the soft score under the floor. Private Cloud Compute's layouts break several rules at once (59 overlapping pairs, 43 unreachable items and 13 blocked door approaches over 14 layouts): repair made two valid, one of which passes its case, and rejected the other twelve, nearly all because clearing the first failure ran into a second.

## The answer

Opus plus repair does not reach Fable alone or Astra alone. It passes 44 of 48 pooled repeat samples (92%) against Fable's 47 of 48 (98%) and Astra's 45 of 46 (98%). Opus trailed Fable by 8 passing samples, and repair closes 5 of them, an in-sample figure; with the brief's candidates it closed 3. The sample cannot tell the rest apart: 44 of 48 against 47 of 48 is three layouts, Fisher's exact test gives p = 0.36 (0.11 for 42 of 48), and the intervals overlap; Opus alone against Fable gives p = 0.015. Opus's failures are also not independent samples: its nine fall in 7 of the 16 cases, and the four left after repair in three. Repair costs a median 0.01 s per case (mean 0.16 s, largest 2.6 s) and no mean soft score over all layouts; over hard-valid layouts 0.95 to 0.94, since the newly valid layouts score a little lower than the rest. Opus's median case still takes 50 s against Fable's 202 s and Astra's 140 s. Since repair costs nothing, the like-for-like comparison is with Fable and Astra repaired too: 48 of 48 and 46 of 46.

## Three repairs a person would question

Three repairs pass every rule and would be questioned by a person reading the plans: two among Opus's five repeat repairs and one among Sonnet's four baseline repairs. The next soft rules were meant to judge them, and Task 6 measured them again (`docs/evals/2026-09-29-task6-rules.md`).

## What repair could not fix, and why

- **Opus, repeats (four layouts).** Three walkways whose nearest clearing move would take the soft score under the floor, and one whose fix needs three items moved.
- **Opus, baseline.** One walkway.
- **Sonnet, baseline (four layouts).** Three need more than a move of one or two items within 2′ 5½″; one would fall under the floor.

## Snapping

Seven turns of 2.8° to 7° on valid layouts were refused in the first measurement. They were sofas and coffee tables turned toward a hearth: squaring them lowers `seatingFacesFocal`, which rewards the turn, and squaring the sofa alone left its table askew for `coffeeTableGap`. (The first version of this document said they were refused over `alignment` and the room's 45° steps, and that items were turned more than 8°; both were wrong.) Now a snap is kept when it adds no hard failure and the soft score stays at or above the repair floor, the one floor snaps and moves share, and a sofa and the coffee table it serves turn together as one body.

In the first fix round, when each item turned about its own center, four of the seven turns were made, in three layouts. With the pair turning about its common center those three were no longer made, since the sofa's back would cross the wall; of the other three turns, two (one sofa and its table) were made and one was refused for the same reason. Task 6 made the pair turn about the sofa's center (decisions-log entry 99). No layout is newly valid or newly passing because of a snap, and `alignment` scored every one of these turns as acceptable or better.

## Rescoring

Every recorded verdict in the ten runs is the same when this build rescores the recorded layout against the recorded case, so the difference between the paths is repair's alone. Three recorded soft scores moved on rescoring, all from `diningClearance`, whose sweeps changed in this milestone's first task; each rose, by 0.01 to 0.07. The chunk B review also judged every layout against today's case files, which add `expectedRules` and `requiredFocalPoints`: no verdict changes, before or after repair.

## The plans

The repaired plans were looked at beside their originals. Repairs of a hard failure look like the original with one piece shifted a few inches, apart from four: the three a person would question, and one more that leaves a piece where a person would not put it. The snapped plans show a sofa squared to the wall behind it and parallel to its table, with nothing else changed.
