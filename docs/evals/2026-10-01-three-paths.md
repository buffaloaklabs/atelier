# Direct placement, repair and stated intent, compared (2026-10-01)

This record compares three ways of getting a layout for each of the 16 eval cases, with fresh model runs. On the direct path a model places every item. Direct plus repair is the same layouts after `LayoutRepairer`. On the intent path a model states a design intent in the relation vocabulary and the solver places it. Each path was run for Opus 5.5, Fable 5.1 and GPT-6 Astra. A fourth row, the solver on the hand-written intents (`atelier eval solve`), is the control: it shows what the solver does with an intent that is known to be good, so its failures can be told apart from the model's. The runs found a defect in the solver; it was fixed afterward (Task 12's fix round 1), and the intent path was measured again on the same recorded answers with no model call. Both measurements are given, and the recommendation rests on the second.

It gives counts and aggregates only. Notes on individual layouts are kept beside the runs in the private data directory.

## What was measured

- **Runs.** All model runs are from 2026-10-01 and used one binary, `.build/release/atelier`, built from a clean tree at `f0a9b67` before the first run and not rebuilt afterward. The rule catalog is the one at the end of Task 6b (26 soft rules), unchanged during the runs.
  - Opus: two direct runs and two intent runs, pooled per path (32 samples each), plus a 2-case intent smoke run, which is not counted below.
  - Fable and Astra: one direct run and one intent run each (16 samples).
  - Astra's intent run was made in two passes at least five hours apart, so that no more than 30 Astra calls fell in one usage window. The first pass ran 14 cases; the second, a `--resume` into the same run directory, ran the two `office-small` cases.
  - `atelier eval repair` on every direct run, and again after M2's final fix wave changed repair (decisions-log entry 184: a move that takes a soft finding of an item it moves from above 0 to 0 is refused). The direct-plus-repair figures below are the second measurement's; no count changed.
  - `atelier eval solve --seed 1` once, with the default options.
- **After the solver fix.** Task 12's three fix rounds changed the solver:
  - a wall-mounted item's free wall runs (decisions-log entry 171);
  - a gap kept between every two chairs around a table (entries 172 and 176);
  - a search that finds no valid layout retried once at four times the budget, with a repair charged the evaluations it made (entry 177), in place of fix round 1's repairing on (entry 173, reverted);
  - the budget bounding each repair inside a search, so a search spends no more than its budget (entry 181);
  - no retry for a search that ended at an item with no pose while the beam had budget left (entry 182);
  - a table sized for the chairs that go around it, at the pitch they are seated at (entry 178);
  - no layout returned that breaks a relation's sense, which a seat placed before its focal item could, judged on the layouts the solver returns (entry 180).
- **The re-solve.** `atelier eval resolve` then converted every recorded intent answer again and solved it with a release build at `7f288a4` (`intent-resolved` runs, one per intent run; Opus's two pool through `RunPooling`), and `atelier eval solve` ran the control again. No model was called; each re-solved outcome keeps its call's record. The rules did not change, so the direct and repaired rows stand. Three earlier re-solves are superseded: fix round 1's (56 of 64); fix round 2's first (59 of 64, before entry 180, with one passing layout, Astra's `dinner-party-hosts`, breaking a relation's sense); and fix round 2's final (58 of 64, whose first form of entry 180 lost a correct pass, Opus run 1's `long-and-lean`).
- **Prompts.** Every direct run recorded the template digest `b4ae6e1cca53…` and every intent run `fcd19d179fb3…`, with the same case digests within each path. The control has no prompt.
  - Runs are pooled only through `RunPooling` (`atelier eval summary`), so only Opus's two direct runs pool with each other, and its two intent runs.
  - Direct and intent runs have different prompts by design. They are set side by side in the tables, never pooled.
  - No run from before this task pools with these: the direct and intent prompts both changed in Tasks 6, 6b and 10, and three cases' checks changed in Task 6.
- **Commit records.** Only the smoke run and the first Opus direct run record `f0a9b67` in `run.json`. Documentation was edited in the tree while the runs went on, so every later run recorded no commit (a commit is recorded only from a clean tree, entry 64). The binary and the prompts were the same throughout.
- **Times.** Times are wall-clock seconds on the owner's Mac, which was in use. The re-solve reported here ran at a load average of 18 to 39 from other work (`uptime`'s one-minute figure, read before and after each run), so its solver times read high and are not compared with anything.
  - On the intent path, model time (`latencySeconds`) and solver time (`solverSeconds`) are reported apart. Solves ran one at a time at full width; the model calls overlapped at each model's concurrency of 3.
  - On `direct-repaired`, the time is the call plus the repair.
- **What a score says.** The soft score's agreement with the owner's judgment is in-sample. Spearman is 0.42 to 0.52 over the owner's first 51 ratings, which were made before the rules changed, and 0.27 to 0.23 over the layouts no rule was written for. The owner's second round of ratings, on the repeat runs, is pending.
  - So this comparison's verdicts are about validity and the rules' score, not yet about the owner's taste.
  - Every run's `report.html` opens with the rating guide, so these layouts can be rated next.

## Per model, the three paths and the control

A layout passes when it is hard-valid and meets the case's checks. The mean soft score is over the hard-valid layouts. "Seconds" is the median per case over the layouts produced: the call, plus repair or solving. The last column counts layouts, not findings: Opus's 6 layouts failing `passageConnectivity` hold 12 findings between them.

`intent, before the fix` is the run as recorded, with the solver defect of entry 170 in it. `intent, re-solved` is the same answers solved by the fixed solver.

| Model | Path | Prompt | Passed | Hard-valid | Mean soft | Median s (model + solver) | Layouts failing, by rule |
|---|---|---|---|---|---|---|---|
| Opus 5.5 | direct | `b4ae6e1c` | 24 of 32 (75%) | 24 of 32 | 0.924 | 47.2 | `passageConnectivity` 6, `doorApproachClear` 2 |
| Opus 5.5 | direct-repaired | `b4ae6e1c` | 32 of 32 (100%) | 32 of 32 | 0.907 | 47.2 | none |
| Opus 5.5 | intent, before the fix | `fcd19d17` | 22 of 32 (69%) | 22 of 32 | 0.925 | 45.4 (44.7 + 0.6) | none; 10 with no layout |
| Opus 5.5 | intent, re-solved | `fcd19d17` | 30 of 32 (94%) | 30 of 32 | 0.908 | 49.9 (49.1 + 1.1) | none; 2 with no layout |
| Fable 5.1 | direct | `b4ae6e1c` | 15 of 16 (94%) | 15 of 16 | 0.948 | 144.2 | `passageConnectivity` 1 |
| Fable 5.1 | direct-repaired | `b4ae6e1c` | 15 of 16 (94%) | 15 of 16 | 0.948 | 144.5 | `passageConnectivity` 1 |
| Fable 5.1 | intent, before the fix | `fcd19d17` | 13 of 16 (81%) | 13 of 16 | 0.921 | 90.0 (89.6 + 0.7) | none; 3 with no layout |
| Fable 5.1 | intent, re-solved | `fcd19d17` | 14 of 16 (88%) | 14 of 16 | 0.909 | 90.7 (90.1 + 0.9) | none; 2 with no layout |
| GPT-6 Astra | direct | `b4ae6e1c` | 16 of 16 (100%) | 16 of 16 | 0.929 | 142.5 | none |
| GPT-6 Astra | direct-repaired | `b4ae6e1c` | 16 of 16 (100%) | 16 of 16 | 0.929 | 142.5 | none |
| GPT-6 Astra | intent, before the fix | `fcd19d17` | 12 of 16 (75%) | 12 of 16 | 0.937 | 88.3 (87.5 + 0.7) | none; 4 with no layout |
| GPT-6 Astra | intent, re-solved | `fcd19d17` | 15 of 16 (94%) | 15 of 16 | 0.936 | 94.2 (92.8 + 1.0) | none; 1 with no layout |
| none | solver-hand-intent, before the fix | none | 16 of 16 (100%) | 16 of 16 | 0.961 | 0.8 (solver only) | none |
| none | solver-hand-intent, after the fix | none | 16 of 16 (100%) | 16 of 16 | 0.960 | 1.0 (solver only) | none |

Over the three models, the intent path passes 47 of 64 before the fix and 59 of 64 (92%) re-solved; direct plus repair passes 63 of 64.

Opus's runs apart:

| Run | Passed |
|---|---|
| Direct 1 | 14 of 16 |
| Direct 2 | 10 of 16 |
| Intent 1, before the fix / re-solved | 10 / 15 of 16 |
| Intent 2, before the fix / re-solved | 12 / 15 of 16 |

Every Opus failure on the direct path was hard-invalid. Every intent-path failure was a case with no layout. The solver returns only layouts that pass the hard rules, so the intent path never fails for a hard rule: when it fails, it places nothing.

No call ended in a timeout, a transport error, a setup error or a usage limit, so every rate above is over all of its samples.

### Repair, measured out of sample

These layouts are ones repair had never seen. The earlier measurement of repair, `2026-09-29-direct-repaired.md`, was in-sample.

- **Fixed.** Repair fixed all 8 of Opus's invalid layouts: 6 walkways and 2 door approaches, moving one or two items by 0′ 1″ to 1′ 2″. It fixed none of Fable's one invalid layout, a walkway that no move of one or two items within 2′ 5½″ clears (`noMoveWithinLimit`).
- **After the final fix wave.** Re-measured with the repair that refuses a move zeroing a soft finding of an item it moves (`-repaired-final`), repair still fixes all 8 of Opus's invalid layouts and none of Fable's. One of the eight takes a different repair, two items moved instead of one, since the one-item move it took before zeroed a soft finding of the item; it still passes. Three of the eight kept repairs lower a soft finding (five findings, counted where the two scores differ at two decimals), none to 0. Every other outcome is the same.
- **Cost.** It made no snap. It took a median of 0.01 s. It lowered Opus's mean soft score over the hard-valid layouts from 0.924 (24 layouts) to 0.907 (32 layouts), because the 8 repaired layouts score lower than the 24 that needed nothing.
- **Rescoring.** No recorded verdict changed on rescoring.

### The intent path's failures

- **Conversion.** Every intent the three models stated was converted: no case failed conversion, and conversion dropped no item and no relation in any of the 64 samples.
- **No layout.** Every intent-path failure, before the fix and after, is the solver placing no layout (`solverSeconds` set and no layout). By reason:

| Reason the solver gave | Before the fix: Opus / Fable / Astra | Re-solved: Opus / Fable / Astra |
|---|---|---|
| A wall-mounted TV over a floor TV stand on the same wall: no pose for the TV | 7 / 1 / 3 | 0 / 0 / 0 |
| `living-narrow--game-night`: repair rejected the complete layout on `passageConnectivity`, or, re-solved, every repair of a complete layout moved the sofa off the point on its wall it is centered on | 2 / 0 / 1 | 0 / 0 / 1 |
| `dining-rect--everyday-dining`: repair rejected the complete layout on `passageConnectivity` | 0 / 0 / 0 | 1 / 0 / 0 |
| `living-l-shaped--fireplace-gathering`: no pose for the rug | 1 / 1 / 0 | 1 / 1 / 0 |
| No pose for a TV stand the model pinned to the wall with the door | 0 / 1 / 0 | 0 / 1 / 0 |
| All | 10 / 3 / 4 | 2 / 2 / 1 |

Two of the five re-solved failures (`game-night` and `everyday-dining`) ran their search twice, the second time at four times the budget. The other three ended at an item with no pose while the beam had budget left, and were not run again (entry 182).

- **The wall-TV defect (entries 170 and 171).** The first reason was a solver defect, not a fault in the model's intent.
  - Every intent that put a wall-mounted TV over a floor stand failed, 11 of 11. Of the 5 intents with a TV standing on its stand, 4 passed; the one failure is the TV stand with no pose, in the table above.
  - The solver built a wall-mounted item's free wall runs from the floor's blockers: every placed floor item, and every opening's approach and swing, window zone, fixed feature and fireplace area. A TV over its stand, or art over a fireplace, found no pose on its wall, though the rule engine accepts both. This broke the plan's rule that the solver turns down only what the rule engine would.
  - It was reported during the runs and fixed afterward; all 11 of those samples pass re-solved.
- **The retry.** Re-solved, 8 of the 64 searches found no valid layout within 4,000 evaluations. Five ran again at 16,000, and three of them then solved (Opus's two `game-night` intents and Astra's `dinner-party-hosts`); the other two are failures above, as are the three not run again.
  - In fix round 1, repairing more complete layouts saved none of the `game-night` solves and made them take 16 to 18 s. It is reverted.
  - A repair is now charged the evaluations it made, not one, so a solve that repairs leaves less of its budget to the climb. That is part of why Opus's mean soft score re-solved is 0.908, against 0.921 in fix round 1.
  - The budget now bounds the repairs (entry 181): every retried first search spent at most its 4,000 evaluations, where in fix round 2 the charge, added after the repairs ran, let a first search spend up to 9,255.
- **The remaining failures (5).**
  - `living-narrow--game-night` (Astra): every repair of the complete layouts the two searches reached moves the sofa off the point on its wall it is centered on, which the solver refuses. In fix round 2's final re-solve it failed because every complete layout turned the sofa from what its zone faces, which entry 180's first form discarded before the climb could mend it; that form also lost Opus run 1's `long-and-lean`, a correct pass with every relation kept, which passes again.
  - `dining-rect--everyday-dining`, Opus run 2: a walkway repair cannot clear, with the six chairs kept 0.15 m apart. Astra's intent for the case, which failed in fix round 1, now solves at a table sized for its chairs.
  - `living-l-shaped--fireplace-gathering`, Opus run 1 and Fable: the rug finds no pose. Fable's search ended there at the first search and was not run again; in fix round 2 the retry, which scores more poses per state, placed its rug and then failed a walkway repair cannot clear, so the case fails either way. Whether a rug pose exists that the rules and the senses accept is unverified; the rug generator offers its frame's center at two turns only.
  - Fable's TV stand: the model pinned the stand to the 3.5 m wall that holds the door, whose free runs beside the door's approach and swing cannot hold it. That is the model's pin, not a solver defect, on this evidence.
- **Optional items left out.** Before the fix, the solver left out optional items 9 times over 7 cases (Opus 3, Fable 6, Astra 0), and once in the control. Seven of the nine were wall pieces (art, mirrors): six over low furniture pinned to the same wall, one over the fireplace on its wall. Re-solved, it leaves out 3 (Opus 1, a rug; Fable 2, an armchair and a side table), and none is a wall piece or a dining chair. The control leaves out 1: the rug in `dinner-party-hosts`, as before the fix.
- **Times.** Solver times on the intent path:
  - Before the fix: median 0.66 s, 90th percentile 2.2 s, at most 5.4 s, over 66 solves (the smoke run included). Control: median 0.8 s, at most 4.9 s (`dinner-party-hosts`).
  - Re-solved, at the load given above: median 0.97 s, 90th percentile 3.3 s, at most 10.7 s (Astra's `dinner-party-hosts`, retried), over 66 solves (the median of an even count is the mean of the middle two, as `EvalMetrics` takes it). Control: median 1.0 s, at most 5.7 s.
  - The model's own time is the larger part of every intent-path case.
  - Fable's and Astra's intent calls took a median of 90 s and 88 s, against 144 s and 143 s on the direct path. Opus's took 45 s on the intent path and 47 s on the direct path.

## Per case

Each cell is passes of samples, then the best soft score among the passing layouts, rounded. "Reference" is the soft score of the case's hand-authored reference layout. "Before" is the intent run as recorded; "after" is the re-solved run, and the control's run after the fix.

`direct-repaired` is left out of the table. It passes every case for Opus and Astra, and every case but `living-rect--keeping-the-sofa` for Fable.

| Case | Reference | Opus direct | Opus intent before | Opus intent after | Fable direct | Fable intent before | Fable intent after | Astra direct | Astra intent before | Astra intent after | Hand intent before | Hand intent after |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `bedroom-bay--bay-window-reading` | 0.98 | 1/2, 0.88 | 2/2, 0.97 | 2/2, 0.97 | 1/1, 0.94 | 1/1, 0.99 | 1/1, 0.99 | 1/1, 0.93 | 1/1, 0.94 | 1/1, 0.94 | 1/1, 1.00 | 1/1, 1.00 |
| `bedroom-bay--bedroom-office` | 0.93 | 1/2, 0.96 | 2/2, 0.95 | 2/2, 0.95 | 1/1, 1.00 | 1/1, 0.95 | 1/1, 0.95 | 1/1, 0.96 | 1/1, 0.96 | 1/1, 0.96 | 1/1, 1.00 | 1/1, 1.00 |
| `bedroom-rect--calm-guest-room` | 0.94 | 2/2, 0.98 | 2/2, 0.99 | 2/2, 0.99 | 1/1, 0.86 | 1/1, 0.85 | 1/1, 0.85 | 1/1, 0.97 | 1/1, 1.00 | 1/1, 1.00 | 1/1, 0.99 | 1/1, 0.99 |
| `bedroom-rect--keeping-the-bed` | 0.94 | 2/2, 0.95 | 2/2, 0.95 | 2/2, 0.95 | 1/1, 0.93 | 1/1, 0.91 | 1/1, 0.91 | 1/1, 0.96 | 1/1, 0.96 | 1/1, 0.96 | 1/1, 0.96 | 1/1, 0.96 |
| `dining-rect--everyday-dining` | 0.87 | 1/2, 0.80 | 2/2, 0.97 | 1/2, 0.85 | 1/1, 0.96 | 1/1, 1.00 | 1/1, 0.93 | 1/1, 0.86 | 1/1, 0.94 | 1/1, 0.92 | 1/1, 0.91 | 1/1, 0.91 |
| `dining-rect--keeping-the-table` | 0.87 | 1/2, 0.88 | 2/2, 0.97 | 2/2, 0.93 | 1/1, 0.96 | 1/1, 0.85 | 1/1, 0.89 | 1/1, 0.94 | 1/1, 0.94 | 1/1, 0.94 | 1/1, 1.00 | 1/1, 0.94 |
| `living-dining-open--dinner-party-hosts` | 0.90 | 0/2 | 2/2, 0.97 | 2/2, 0.86 | 1/1, 0.97 | 1/1, 0.85 | 1/1, 0.85 | 1/1, 0.93 | 1/1, 0.90 | 1/1, 0.99 | 1/1, 0.94 | 1/1, 0.97 |
| `living-dining-open--everyday-open-plan` | 0.90 | 2/2, 0.97 | 0/2 | 2/2, 0.85 | 1/1, 0.93 | 0/1 | 1/1, 0.84 | 1/1, 0.87 | 1/1, 0.93 | 1/1, 0.93 | 1/1, 0.95 | 1/1, 0.95 |
| `living-l-shaped--fireplace-gathering` | 0.91 | 1/2, 0.93 | 1/2, 0.87 | 1/2, 0.87 | 1/1, 0.90 | 0/1 | 0/1 | 1/1, 0.74 | 1/1, 0.76 | 1/1, 0.76 | 1/1, 0.87 | 1/1, 0.87 |
| `living-l-shaped--tv-and-reading-corner` | 0.79 | 1/2, 0.89 | 0/2 | 2/2, 0.92 | 1/1, 1.00 | 0/1 | 0/1 | 1/1, 0.97 | 0/1 | 1/1, 0.82 | 1/1, 0.96 | 1/1, 0.96 |
| `living-narrow--game-night` | 0.84 | 2/2, 0.84 | 0/2 | 2/2, 0.85 | 1/1, 0.84 | 1/1, 0.97 | 1/1, 0.97 | 1/1, 0.95 | 0/1 | 0/1 | 1/1, 0.92 | 1/1, 0.92 |
| `living-narrow--long-and-lean` | 0.94 | 2/2, 0.94 | 0/2 | 2/2, 0.99 | 1/1, 0.93 | 1/1, 0.81 | 1/1, 0.81 | 1/1, 0.91 | 0/1 | 1/1, 0.92 | 1/1, 0.98 | 1/1, 0.98 |
| `living-rect--family-movie-nights` | 0.91 | 2/2, 1.00 | 1/2, 0.99 | 2/2, 0.99 | 1/1, 1.00 | 1/1, 0.94 | 1/1, 0.94 | 1/1, 1.00 | 0/1 | 1/1, 1.00 | 1/1, 1.00 | 1/1, 1.00 |
| `living-rect--keeping-the-sofa` | 0.91 | 2/2, 0.91 | 2/2, 0.87 | 2/2, 0.87 | 0/1 | 1/1, 0.92 | 1/1, 0.86 | 1/1, 0.92 | 1/1, 0.94 | 1/1, 0.94 | 1/1, 0.94 | 1/1, 0.94 |
| `office-small--keeping-the-desk` | 0.98 | 2/2, 0.99 | 2/2, 0.93 | 2/2, 0.93 | 1/1, 1.00 | 1/1, 1.00 | 1/1, 1.00 | 1/1, 1.00 | 1/1, 1.00 | 1/1, 1.00 | 1/1, 1.00 | 1/1, 1.00 |
| `office-small--video-calls` | 0.98 | 2/2, 0.97 | 2/2, 0.95 | 2/2, 0.95 | 1/1, 1.00 | 1/1, 0.95 | 1/1, 0.95 | 1/1, 0.95 | 1/1, 0.99 | 1/1, 0.99 | 1/1, 0.95 | 1/1, 0.95 |

## Where each path is ahead, and where it falls behind

- **Direct plus repair** is the most reliable path for every model: 32 of 32 for Opus, 16 of 16 for Astra, 15 of 16 for Fable.
  - For Opus it costs nothing in time, and about 0.02 in the mean soft score of the layouts it saves.
  - It is the only path on which Opus, the fastest model (a median of 47 s per case against Fable's 144 s and Astra's 143 s), reaches the slower models.
- **The intent path, re-solved, is ahead of the direct path alone for Opus** (30 of 32 against 24 of 32), at about the same time per case (a median of 49.9 s against 47.2 s, under load). It is behind direct plus repair for every model (59 of 64 against 63 of 64 in all).
- **Where the intent path is ahead.** Opus passes `dinner-party-hosts` and `keeping-the-table` 4 of 4 re-solved, against 1 of 4 directly. Its best scores match or beat the direct path's in the bedrooms.
- **Where it is behind.**
  - `living-l-shaped--fireplace-gathering`: one of three intent samples from Opus and Fable solves, against two of three directly.
  - `living-narrow--game-night` for Astra, `everyday-dining` for one Opus run, and Fable's pinned TV stand.
  - Every intent-path miss is a case with no layout at all. The direct path's misses are invalid layouts that repair usually saves.
- **Soft scores are close.** Over the hard-valid layouts, the re-solved intent path's mean soft score is within 0.04 of the direct path's for every model (Opus 0.908 against 0.924, Fable 0.909 against 0.948, Astra 0.936 against 0.929).
  - The control reaches 0.961 before the fix and 0.960 after it; `everyday-dining` seats all six chairs again (0.913, against 0.908 before the fix).
  - Against the reference layouts: in 14 of the 16 cases the control's layout scores at or above the reference, before the fix and after.
- **The control passes all 16 cases**, before the fix and after, so every intent-path failure here comes from the model's intent, the room, or the limits of the solver's repair, not from a case the solver cannot do with a good intent.

## Two plans side by side

The brief asks for two plans side by side for three cases, described in words. This task's rules keep descriptions of individual recorded layouts out of the repo, which may become public. The three comparisons are written up in the private notes beside the runs:

- Opus's repaired direct layout and its intent layout for `dinner-party-hosts`
- Opus's direct and intent layouts for `everyday-dining`
- Astra's direct and intent layouts for `fireplace-gathering`

What they show is summarized below in counts.

## What the intent path gets wrong that the scores do not show

- **Fewer pieces.** The intent path's layouts are sparser: a mean of 7.6 to 8.8 items per layout before the fix (7.5 to 9.3 re-solved), against 10.4 to 11.4 on the direct path and 10.4 in the reference layouts.
  - The cause is what the models write: a mean of 8.4 items per proposal from Opus, 9.4 from Fable and 7.3 from Astra, where the direct prompt gets 10 to 11. Conversion dropped nothing, and the solver leaves out at most half an item per layout.
  - The 16 hand-written intents average 7.8 items (8.0 with the cases' kept items).
  - No rule rewards a fuller room, by design (decisions-log entry 1), so a sparse layout loses nothing in its score.
- **Packed dining chairs.** Before the fix, in 5 of the 13 intent layouts with dining chairs, two chairs side by side stand less than 5 cm apart. That happens in none of the 16 direct layouts and in 1 of the 4 control layouts, so the packing was the solver's, not the models'.
  - The rules pass a row of touching chairs.
  - Measured over every pair of chairs, side by side or across a table's corner, by the distance between their footprints: fix round 1 removed the side-by-side pairs but left 3 of 14 re-solved layouts and 1 of 4 control layouts with two chairs touching at a corner.
  - The solver now keeps 0.15 m between every two chairs around a table, on any side (entries 172 and 176), and sizes the table for them (entry 178). Re-solved, 0 of 15 intent layouts with dining chairs and 0 of 4 control layouts have two chairs closer than 5 cm.
  - The cost: a table whose range cannot seat its chairs at the gap seats fewer, and one Opus `everyday-dining` intent fails a walkway.
- **Solved but not as stated.** A wall-mounted TV that is not pinned to its stand's wall can be satisfied by hanging it on the opposite wall from its stand.
  - This was seen with a hand-edited intent while the defect was investigated, not in a recorded layout.
  - Every rule passes it, since `centeredOn` is a sideways sense.
  - No recorded layout shows it: in every recorded intent layout with a TV and a stand, the TV stands within 0.1 m of the stand's center.
- **Left-out items do not count against a layout.** An optional item the solver leaves out lowers neither the score nor the pass rate. It shows only in the record's issues and in `solverDroppedItems`.

## Calls used

| | Calls |
|---|---|
| Budget for the task | 140 |
| Smoke run (Opus, intent) | 2 |
| Opus: direct ×2, intent ×2 | 64 |
| Fable: direct, intent | 32 |
| Astra: direct, intent (the intent run in passes of 14 and 2 calls, so 30 Astra calls in the first window) | 32 |
| Transport retries | 0 |
| Total used | 130 |

The ledger went from 296 to 426 of 450 subscription calls. No run stopped at the budget or at a usage limit. Repair, the control and the re-solves made no call.

## For the owner to decide

This recommendation is made on the re-solved intent numbers. Before the fix they pointed the same way, more strongly; had the re-solve brought the intent path level with direct plus repair, the path question would have reopened, but not the planner question, which does not depend on the intent path.

- **Which model plans.** Opus stays the planner (`ModelRoles.provisional`), on direct placement with repair. It passes all 32 samples after repair, three times faster than Fable or Astra, which pass 15 and 16 of 16 on their own.
- **Which path M3 builds on.** Direct placement plus repair, on validity: 63 of 64 samples across the three models, against 59 of 64 for the intent path re-solved.
- **The intent path is still worth keeping.**
  - Re-solved, Opus's intents pass more often than its direct layouts (30 against 24 of 32) at about the same time per case, and the solver on good intents passes every case.
  - Its remaining failures are one walkway repair cannot clear, one search whose repairs all moved a sofa off the point it is centered on, two rugs with no pose, and one stand the model pinned.
  - A search that backs off a blocking item is the next thing to try for the walkway and for `game-night`'s repairs.
- **Taste is not yet measured.** The verdicts above are about validity and the rules' score. The owner's second round of ratings will say whether the paths differ in what the scores do not see, such as the intent path's sparser rooms.
