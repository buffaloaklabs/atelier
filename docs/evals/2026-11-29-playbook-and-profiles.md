# The playbook, the profiles' steering and the critique loop (2026-11-29)

This record (decisions-log entry 199) answers the owner's two M3 questions with model runs: does the design playbook help, and do the design profiles steer. It also measures the critique loop once. Fable 5.2 plans on the direct path, with repair as the safety net (entry 193); Opus 5.5 critiques and judges, so the judge never labels layouts it wrote. Counts and scores only. Run directories are named relative to the data directory (`ATELIER_DATA_DIR`, by default `~/Library/Application Support/Atelier`).

## What was run

- **Build.** One release build of `c6a9851` from a clean tree, through `just eval-release`; every run records the commit in its prompt record. `c6a9851` is Task 16's last commit, `8f17ced`, plus the `--profile` filter on `eval summary` and `eval compare` (entry 198). Three code commits followed the runs, and none changed what a model was asked: `c2f974e` and `c38b0d7` change only what `eval summary` prints, and `c7121b9` lets a profile's target be met within 1e-9 of its bound (entry 200). The steering and target figures below were measured again from the recorded layouts with a build of `c7121b9`, with no model call.
- **Models.** Planner `claude-code:claude-fable-5-2`. Critic and judge `claude-code:claude-opus-5-5`. Plan images attached to every prompt.
- **Prompts.** Every planner run used the direct template `9ce35ea7c0eb`, the critique the template `04b4604b949e` and the judge the template `a1edb8bc72a8`. The `--playbook on` runs share each case's no-profile prompt with each other (the profile run and `m3-plain-on-2` record the same case digests); the `--playbook off` runs carry a different prompt per case, by design.
- **The cap.** `ATELIER_EVAL_CALL_CAP=904` on every command: the ledger's 610 subscription calls at the start plus the 294 the plan budgeted. The ledger went from 610 to 822: 212 calls, 133 Fable and 79 Opus. No call hit a usage limit, a timeout, a transport error or a setup error, so none of the calls held back for retries was used.
- **Pacing.** To stay inside the vendor's five-hour usage windows, the profile run was made in three passes (7, 8 and 1 cases, the later two by `--resume` with more cases), and the critique was made one case per command, since `eval critique` has no resume. The passes kept to at most 40 Fable and 30 Opus calls in a window but one, which took 53 Fable calls; no call reached a usage limit.

| Step | Command (each through `just eval-release`) | Run directory | Calls |
|---|---|---|---:|
| 1. Smoke | `run --models claude-code:claude-fable-5-2 --cases living-rect--family-movie-nights --playbook on --profiles all --name m3-smoke`, then `repair`, `critique … --rounds 1`, `judge … --seed 1` | `evals/20261128-032828-m3-smoke` and its derived runs | 5 Fable, 7 Opus |
| 2. Profiles | `run --models claude-code:claude-fable-5-2 --playbook on --profiles all --name m3-profiles-fable` (three passes) | `evals/20261128-033322-m3-profiles-fable` | 80 Fable |
| 3. Second plain sample, playbook on | `run … --playbook on --name m3-plain-on-2` | `evals/20261128-133243-m3-plain-on-2` | 16 Fable |
| 4. Playbook off | `run … --playbook off --name m3-plain-off-1` and `-2` | `evals/20261128-134015-m3-plain-off-1`, `evals/20261128-182335-m3-plain-off-2` | 32 Fable |
| 5. Repair | `repair` on each run of steps 2 to 4 | the four `…-repaired` runs | 0 |
| 6. Critique | `critique <profiles-repaired> --model claude-code:claude-opus-5-5 --rounds 3 --cases <one case> --name m3-profiles-fable-critiqued-<case>`, for the eight cases the plan names | eight `…-m3-profiles-fable-critiqued-<case>` runs | 59 Opus |
| 7. Judge | `judge <profiles-repaired> --model claude-code:claude-opus-5-5 --seed 1` | `steering/judge-claude-code_claude-opus-5-5-1.json` in the profiles' repaired run | 13 Opus |
| 8. Measure | `steering <profiles-repaired> --noise <plain-on-2-repaired> --judge <file>`; `summary` and `compare` of the on and off runs | — | 0 |

The critique's bound was 128 calls; it used 59, because most rounds kept no revision and so ended the candidate's reviews. The judge's bound was 16; it was asked 13 cases, for the reason given in the judge's section.

## Does the playbook help

The two `--playbook off` runs, pooled, against the no-profile outcomes of the `--playbook on` runs (the profile run's `none` and `m3-plain-on-2`, pooled with `eval summary --profile none`). Each side is 16 cases twice. The prompts differ by design, so the two sides are set apart, never pooled together. Soft scores are over the hard-valid layouts: 30 of 32 without the playbook before repair, all 32 otherwise.

| | Playbook off | Playbook on, no profile |
|---|---:|---:|
| Passed, direct | 30 of 32 (94%) | 32 of 32 (100%) |
| Hard-valid, direct | 30 of 32 | 32 of 32 |
| Passed, after repair | 32 of 32 | 32 of 32 |
| Mean soft score, direct | 0.983 | 0.979 |
| Mean soft score, after repair | 0.978 | 0.979 |
| Lowest soft score, direct | 0.926 | 0.867 |
| Lowest soft score, after repair | 0.828 | 0.867 |
| Hard failures, direct | `doorApproachClear` ×1, `passageConnectivity` ×1 | none |
| Failing soft findings, direct, every layout | 5: `doorwayUncrowded` ×3, `frontIsOpen` ×1, `coffeeTableGap` ×1 | 3: `doorwayUncrowded` ×3 |
| Hard failures, after repair | none | none |
| Failing soft findings, after repair | 4: `doorwayUncrowded` ×3, `frontIsOpen` ×1 | 3: `doorwayUncrowded` ×3 |
| Median latency | 63.8 s | 71.1 s |
| Mean tokens in / out | 12,898 / 8,898 | 14,628 / 8,302 |

- **No measurable effect on validity.** Two invalid layouts of 32 without the playbook and none with it is p = 0.49 (Fisher, two-sided). Each side is 16 cases run twice, and the test treats the 32 layouts as independent, so the p-value is a rough guide. Repair cleared both, each by moving one item about two inches, so after repair the two sides are equal.
- **The soft score does not move.** 0.983 against 0.979 over the valid layouts as written, 0.978 against 0.979 after repair, where the two repaired layouts without the playbook count too. Both sides fail `doorwayUncrowded` three times, two of them in `keeping-the-table` on each side, and the side without the playbook fails two more soft findings.
- **The playbook costs about 13% more input tokens per case.** The median latency is 11% higher with it, but that is an unadjusted difference of medians between runs made at different hours on a shared, loaded machine, so it does not measure the playbook's time alone.
- Fable 5.2 is near the ceiling on these cases with or without the playbook (32 of 32 after repair in entry 192, on M2's prompt), which leaves the playbook little room to show an effect on pass rates.

## Do the profiles steer

The profile run's 80 layouts, each case under each of the four shipped profiles and under none, measured by `eval steering` on the direct path (the layouts as the model wrote them, before repair). Three layouts are invalid and left out of every steering figure: classical symmetry's `fireplace-gathering`, Bohemian's `keeping-the-table` and Japandi's `bedroom-office`. The noise is the distance between the run's no-profile layout and `m3-plain-on-2`'s for the same case.

### Fit to its own profile

| Profile | Cases | Share | Baseline share | Steering | Miss | Baseline miss | Miss drop |
|---|---:|---:|---:|---:|---:|---:|---:|
| Classical symmetry | 15 | 0.92 | 0.80 | +0.12 | 0.06 | 0.15 | +0.09 |
| Eclectic and Bohemian | 15 | 0.79 | 0.13 | +0.66 | 0.05 | 0.50 | +0.44 |
| Japandi | 15 | 0.91 | 0.62 | +0.30 | 0.05 | 0.23 | +0.17 |
| Mid-century modern | 16 | 0.99 | 0.76 | +0.23 | 0.01 | 0.15 | +0.14 |

The baseline is the same cases' no-profile layouts measured against the profile.

### How far the layouts differ

| Profile | Cases | Distance from none | Noise | Distance over noise |
|---|---:|---:|---:|---:|
| Classical symmetry | 15 | 0.38 | 0.21 | 1.77 |
| Eclectic and Bohemian | 15 | 0.53 | 0.22 | 2.48 |
| Japandi | 15 | 0.36 | 0.24 | 1.49 |
| Mid-century modern | 16 | 0.36 | 0.23 | 1.59 |

Per case, the mean distance over every pair of its five layouts exceeds the noise between its two no-profile samples in 13 of 16 cases. The three where it does not are `keeping-the-table` (0.37 against 0.38), `fireplace-gathering` (0.39 against 0.42) and `family-movie-nights` (0.45 against 0.76), whose two no-profile samples happen to differ more than any profile does.

### The blind judge

Opus 5.5 saw each case's five layouts blind (canonical item IDs, no rationale or style, a seeded shuffled order, with their plans) and assigned the five labels.

| Judge | Seed | Cases | Correct | Share | Expected by chance | p |
|---|---:|---:|---:|---:|---:|---:|
| `claude-code:claude-opus-5-5` | 1 | 13 | 50 of 65 | 0.77 | 13 | < 0.0001 |

| Label | Correct of 13 |
|---|---:|
| Eclectic and Bohemian | 13 |
| Japandi | 12 |
| Mid-century modern | 10 |
| Classical symmetry | 8 |
| None | 7 |

Chance is a uniform random permutation per case, one correct label per case expected, and p is the exact upper tail of the sum of fixed points (`Steering.pValue`). Unlike the Fisher tests below, it needs no assumption that layouts are independent: each case is one permutation, and only the 13 cases' permutations are taken as independent. Six cases were labeled in full, six had three of five correct and one had two. The judge covers 13 of the brief's 16 cases. The other three each have one invalid layout as the model wrote it (classical symmetry's `fireplace-gathering`, Bohemian's `keeping-the-table` and Japandi's `bedroom-office`); the judge needs a valid layout under every label, and `eval judge` reads the run's own path, the layouts as written, not the repaired ones. The coordinator accepted 13 cases rather than judging those three from their repaired layouts.

### Which targets count as evidence

By the ledger ruling of Task 5, a target counts as evidence of steering only when the plain layouts miss it in at least half of the layouts it is measured in; the rest are reported as held. Plain layouts here are the 32 hard-valid no-profile layouts of the `--playbook on` runs. Each cell gives the layouts that meet the target over those it is measured in, read with the 1e-9 tolerance of `c7121b9`: one classical layout's `symmetry` of 0.75, stored as 0.7499999999999998, read as a miss before it (5 of 7). Evidence by the ruling is not yet a significant difference, so the bullets give Fisher's exact test (two-sided) for the targets that matter. Each test counts a profile's layouts, one per case it is measured in, against the plain side's layouts, two per case from its two runs, and treats every layout as independent. They are not: the plain side counts each case twice, and both sides come from the same 16 cases, so these p-values are a rough guide, not a test of steering.

| Profile | Target | Evidence or held | Under the profile | No profile |
|---|---|---|---|---|
| Classical symmetry | `seatsServed` at least 0.67 | evidence | 7 of 10 | 5 of 22 |
| | `floated` at most 0.34 | evidence | 7 of 10 | 10 of 22 |
| | `symmetry` at least 0.75 | evidence | 6 of 7 | 8 of 16 |
| | `rugs` exactly 1 | held | 15 of 15 | 24 of 32 |
| | `tallPiecesAgainstWalls` exactly 1 | held | 7 of 7 | 17 of 17 |
| | `rugsOffDirections` exactly 0 | held | 15 of 15 | 32 of 32 |
| | `angledPieces` exactly 0 | held | 15 of 15 | 32 of 32 |
| Eclectic and Bohemian | `rugs` at least 2 | evidence | 15 of 15 | 1 of 32 |
| | `rugsOffDirections` at least 1 | evidence | 15 of 15 | 0 of 32 |
| | `plants` at least 3 | evidence | 15 of 15 | 0 of 32 |
| | `angledPieces` at least 0.15 | evidence | 10 of 15 | 0 of 32 |
| | `symmetry` at most 0.6 | evidence | 5 of 8 | 6 of 16 |
| | `openFloor` 0.45 to 0.70 | evidence | 3 of 15 | 0 of 32 |
| | `lowness` at least 0.5 | held | 12 of 12 | 19 of 22 |
| Japandi | `lowness` at least 0.7 | evidence | 11 of 11 | 3 of 22 |
| | `tallPieces` exactly 0 | evidence | 15 of 15 | 15 of 32 |
| | `symmetry` at most 0.6 | evidence | 3 of 8 | 6 of 16 |
| | `openFloor` at least 0.75 | held | 14 of 15 | 23 of 32 |
| | `lampsPerTenSquareMeters` at most 1 | held | 13 of 15 | 19 of 32 |
| | `rugs` at most 1 | held | 15 of 15 | 31 of 32 |
| | `plants` at most 1 | held | 15 of 15 | 27 of 32 |
| Mid-century modern | `floated` at least 0.5 | held | 10 of 11 | 12 of 22 |
| | `lowness` at least 0.6 | held | 11 of 11 | 12 of 22 |
| | `plants` 1 to 2 | held | 16 of 16 | 22 of 32 |
| | `openFloor` at least 0.65 | held | 16 of 16 | 32 of 32 |
| | `tallPieces` at most 1 | held | 16 of 16 | 29 of 32 |

- **Bohemian steers the most.** Its four count and angle targets go from 0 or 1 of 32 plain layouts to 10 to 15 of 15. Its `openFloor` band is met in only 3 of 15 (against 0 of 32, p = 0.03): the layouts fill the room less than the band asks. Its `symmetry` cap, 5 of 8 against 6 of 16, does not separate (p = 0.39).
- **Japandi steers on what it is about:** `lowness` 11 of 11 against 3 of 22 (p < 0.001), and no tall piece in any of its 15 layouts against 15 of 32 plain (p < 0.001). Its `symmetry` cap is met exactly as often as plain (3 of 8 against 6 of 16).
- **Classical symmetry steers on `seatsServed`:** 7 of 10 against 5 of 22 (p = 0.02). Its other two evidence targets do not separate from plain at this sample: `floated` 7 of 10 against 10 of 22 (p = 0.27) and `symmetry` 6 of 7 against 8 of 16 (p = 0.18). It is also the profile the judge labeled least often (8 of 13).
- **Mid-century modern has no evidence target.** Its targets are all held: every plain layout meets `openFloor`, and `floated` and `lowness` are met by 12 of 22 plain layouts, just over the half that would make them evidence. `lowness` does differ (11 of 11 against 12 of 22, p = 0.01), though the ruling holds it. Its layouts sit 1.59 times the noise from the plain ones and the judge named them in 10 of 13 cases, on one seed and with no interval on the distance ratio: the judge and the distance suggest the profile steers, and its targets do not show it.

### The model beside the solver

Task 6 measured the solver within each profile on the hand-written intents (`docs/evals/2026-11-26-solver-under-profiles.md`). The solver cannot change which items an intent holds, so the counts do not move there; the model chooses its items, so they do here.

| Profile | Model share, profile / none | Solver share, profile / none | Model distance from none | Solver distance from none |
|---|---|---|---:|---:|
| Classical symmetry | 0.92 / 0.80 | 0.67 / 0.65 | 0.38 | 0.06 |
| Eclectic and Bohemian | 0.79 / 0.13 | 0.21 / 0.08 | 0.53 | 0.22 |
| Japandi | 0.91 / 0.62 | 0.86 / 0.77 | 0.36 | 0.22 |
| Mid-century modern | 0.99 / 0.76 | 0.67 / 0.60 | 0.36 | 0.18 |

The two noise figures differ in kind: the model's noise is two samples of the same prompt, 0.21 to 0.24; the solver's was two seeds, 0.08.

### What steering costs

| Profile | Passed, direct | Hard-valid, direct | Passed, after repair | Soft score | Soft score without deferrals | Median latency | Mean tokens out |
|---|---:|---:|---:|---:|---:|---:|---:|
| None | 16 of 16 | 16 of 16 | 16 of 16 | 0.983 | 0.983 | 71.9 s | 8,640 |
| Classical symmetry | 15 of 16 | 15 of 16 | 15 of 16 | 0.959 | 0.957 | 58.7 s | 9,139 |
| Eclectic and Bohemian | 15 of 16 | 15 of 16 | 16 of 16 | 0.985 | 0.955 | 129.9 s | 13,820 |
| Japandi | 15 of 16 | 15 of 16 | 16 of 16 | 0.971 | 0.969 | 68.9 s | 7,812 |
| Mid-century modern | 16 of 16 | 16 of 16 | 16 of 16 | 0.974 | 0.974 | 77.9 s | 10,762 |

Soft scores are over the hard-valid layouts. Bohemian's layouts defer 56 findings in all (the other profiles 3 to 7), which lifts its score with deferrals 0.030 over its score without them. Repair cleared two of the three invalid layouts; it rejected classical symmetry's `fireplace-gathering`, which fails `passageConnectivity` five times and `containment` once. Bohemian takes about 1.8 times the median time and 1.6 times the output tokens of no profile.

## The critique loop

Opus 5.5 critiqued each of the eight cases the plan names, over the repaired profile run's candidates (the latest hard-valid repaired layout of each profile), with up to three rounds. Every case had five candidates but `fireplace-gathering`, which had four.

| Case | Calls | Rounds | Revisions proposed | Refused | Reviews whose revision was kept | Plain score before and after each kept revision | Chosen | Chosen layout's soft score | Choice rationale, characters |
|---|---:|---:|---:|---:|---:|---|---|---:|---:|
| `living-rect--family-movie-nights` | 6 | 1 | 0 | 0 | 0 | — | mid-century modern | 1.000 | 402 |
| `living-l-shaped--fireplace-gathering` | 7 | 3 | 3 | 0 | 3 | 0.915 → 0.971, 0.971 → 0.937, 0.937 → 0.971 | mid-century modern | 1.000 | 550 |
| `bedroom-rect--calm-guest-room` | 7 | 2 | 2 | 0 | 0 | — | Japandi | 0.986 | 436 |
| `bedroom-bay--bedroom-office` | 8 | 3 | 7 | 0 | 2 | 0.888 → 0.873, 0.873 → 0.944 | classical symmetry | 1.000 | 458 |
| `office-small--video-calls` | 6 | 1 | 0 | 0 | 0 | — | Japandi | 1.000 | 484 |
| `office-small--keeping-the-desk` | 8 | 3 | 6 | 0 | 3 | 0.864 → 0.912, 0.912 → 0.912, 0.912 → 0.915 | none | 1.000 | 497 |
| `dining-rect--everyday-dining` | 8 | 2 | 10 | 0 | 1 | 0.956 → 0.957 | Japandi | 1.000 | 503 |
| `living-dining-open--dinner-party-hosts` | 9 | 3 | 28 | 0 | 3 | 0.926 → 0.975, 0.960 → 0.962, 0.962 → 0.996 | mid-century modern | 0.996 | 503 |

- **The validator refused no edit.** All 56 proposed edits applied. Twelve reviews' revisions were kept; two revisions that applied were dropped: in `calm-guest-room` a 2-edit revision whose layout scored 0.745 against the 0.95 floor, and in `everyday-dining` a 9-edit revision that left a dining chair unreachable, which repair could not clear. Together they hold 11 of the 56 edits.
- **Kept revisions can lower the score.** Two of the 12 kept revisions lowered the candidate's plain score (0.971 to 0.937, 0.888 to 0.873), which the loop allows within 0.95 of the score before. In `fireplace-gathering` the next round moved the same candidate back to 0.971.
- **The choice went to three profiles and none:** mid-century modern three times, Japandi three, classical symmetry once and no profile once; Bohemian was never chosen. Every chosen layout passes its case, at a soft score of 0.986 or more.
- Whether the choices are good waits for the owner's ratings of the critiqued runs.

## What the plans show that the numbers do not

The plans of one case under each of the five settings, four profiles and no profile, were opened side by side. What follows names kinds of difference and how many profiles show each; the per-layout description, with the case and its counts, is in a private notes file beside the profile run (`evals/20261128-033322-m3-profiles-fable/notes-2026-11-29-plans.md`), not in git, as entries 91, 113 and 122 keep eval documents.

- **One profile nearly coincides with no profile:** mid-century modern places the same groups in the same parts of the room, which is what its held targets predict, since they measure what the plain layout already does.
- **One profile differs in counts and angles:** Bohemian adds a rug, plants and pieces off the room's directions. These are its evidence targets, and the judge named Bohemian in all 13 cases it saw.
- **One profile differs in orientation and piece count:** Japandi turns the main group to another wall and holds fewer items.
- **One profile misses what its summary asks for:** classical symmetry places no seating on the focal feature's axis, which none of its targets measures.

## Known issues carried forward

- **Task 6: Japandi's `dinner-party-hosts` from the solver** scored 0.730 against 0.969 with no profile. That was the search taking a different path, not the profile's term trading score for fit. The model's Japandi layout for the same case scores 1.00.
- **The classical mirror test** stays a known issue in `living-l-shaped`. Separately, the model's classical layout for that room's `fireplace-gathering` is the one invalid layout repair could not clear.
- **The intent path's open failures** are unchanged by these runs, which used the direct path only: Astra's `game-night`, and the two `fireplace-gathering` rugs with no pose.

## Recommendations for the owner

- **Which profiles ship.** Eclectic and Bohemian and Japandi steer on their evidence targets, and the judge names them in 13 and 12 of 13 cases: ship both. Classical symmetry steers measurably on `seatsServed` alone, is the profile the judge labels least often (8 of 13) and has the only layout repair cannot clear: ship it once it has a target for the focal axis, below. The judge (10 of 13) and the distance suggest mid-century modern steers, but none of its targets shows it: change its targets before it ships.
- **Targets to change.**
  - Mid-century modern: every plain layout already meets `openFloor` at least 0.65 and 29 of 32 meet `tallPieces` at most 1, so both measure nothing here. `floated` at least 0.5 and `lowness` at least 0.6 sit just under the evidence line (plain layouts meet them in 12 of 22); raising either would make it a target plain layouts miss.
  - Japandi: its `symmetry` cap is met no more often under the profile than without one (3 of 8 against 6 of 16), so it does not steer; drop it or tighten it.
  - Eclectic and Bohemian: the `openFloor` band of 0.45 to 0.70 is met in 3 of 15 profile layouts and no plain one. The model leaves more floor open than the band allows; widen it upward or drop it.
  - Classical symmetry: nothing measures whether a group stands on a focal point's axis, which its summary asks for and its plans miss. Its `floated` and `symmetry` targets need more layouts than these runs hold to show an effect.
- **`ModelRoles`.** Keep Fable 5.2 as planner, on direct placement with repair: it passed 79 of 80 profile layouts and all 64 plain ones after repair. Keep Opus 5.5 as critic and judge. The judge's 50 of 65 shows Opus can tell the profiles apart blind, so it can label for the critic's choice. The critique loop refused nothing and chose a passing layout in all eight cases, but two of the 12 revisions it kept lowered the score; whether it improves on the candidates is for the owner's ratings.
- **The playbook.** For Fable 5.2, at the ceiling on these cases, these runs show no measurable effect on validity or score, at about 13% more input tokens and a median latency 11% higher, unadjusted. The recommendation: run plain direct runs with the playbook off, and profile runs with it on, since a profile's guidance travels in the playbook's sections and `--profile` needs `--playbook on`. The default stays the owner's call. A weaker planner, such as Sonnet 5.5, is where an effect could show.
