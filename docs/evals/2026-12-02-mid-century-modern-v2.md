# Mid-century modern, version 2: does the new profile steer? (2026-12-02)

This record (decisions-log entry 237) measures the `mid-century-modern` profile after the owner replaced its five targets with the four the period sources support and the plain layouts miss, plus `lowness` raised to 0.7. Counts and scores only; per-layout readings stay beside the run in the data directory. Run directories are named relative to `ATELIER_DATA_DIR` (by default `~/Library/Application Support/Atelier`).

## What was run

- **Build.** A release build of `8da0d9d` through `just eval-release`, the commit that adds the readings and the profile's new targets and guidance.
- **Planner.** `claude-code:claude-fable-5-2` on the direct path, playbook on (the default since entry 235), plan images attached, one sample per case.
- **Command.** `run --models claude-code:claude-fable-5-2 --profile mid-century-modern --name m3-mcm-v2 --cap 862`, then `repair` on it, with no model call. Run directories `evals/20261203-073012-m3-mcm-v2` and `evals/20261203-073848-20261203-073012-m3-mcm-v2-repaired`.
- **Ledger.** 822 to 838 subscription calls: 16 Fable calls, no usage limit, timeout, transport or setup failure.
- **Baselines.** The no-profile `direct-repaired` layouts of `m3-plain-on-2` and of `m3-profiles-fable` (32 layouts, all hard-valid), and, for reference, that run's `mid-century-modern` layouts under the old targets. Every layout was measured again from its stored file by this build (`atelier profiles fit --profile mid-century-modern`).

## Validity

| Profile | Direct | After repair | Mean soft score after repair |
|---|---:|---:|---:|
| `mid-century-modern`, new targets | 15 of 16 | 16 of 16 | 0.97 |

The one invalid direct layout failed `passageConnectivity` once and repair cleared it.

## The targets, met counts

"k of n" counts the hard-valid layouts that meet a target over those it is measured in; a reading scopes itself and is not measured where it does not apply. The plain column pools the 32 no-profile layouts. The p-value is a one-sided Fisher exact test of new against plain, treating layouts from the same cases as independent, so it is a rough guide.

| Target | Plain (no profile) | Old profile | New profile, after repair | New profile, direct | p (new vs plain) |
|---|---:|---:|---:|---:|---:|
| `storageWalls` ≤ 1 | 1 of 14 | 1 of 6 | 2 of 4 | 2 of 3 | 0.11 |
| `casesUnderWindows` ≥ 1 | 1 of 24 | 1 of 12 | 2 of 11 | 2 of 11 | 0.23 |
| `naturalFocalZones` ≥ 1 | 4 of 16 | 2 of 8 | 6 of 8 | 5 of 7 | 0.03 |
| `diningGap` ≥ 2.0 m | 0 of 4 | 0 of 2 | 1 of 2 | 1 of 2 | 0.33 |
| `lowness` ≥ 0.7 | 3 of 22 | 11 of 11 | 12 of 12 | 11 of 11 | < 0.001 |

`casesUnderWindows` was measured again, with no model call, after it came to read the top of each case's stack (the case with what rests on it, as `windowBlocking` reads it): every count above is unchanged.

Every target is evidence by the rule of entry 223: the plain layouts meet each in at most half the layouts it is measured in.

## Fit to the profile

| Layouts | Mean share of targets met | Mean miss |
|---|---:|---:|
| Plain, `m3-plain-on-2` | 0.19 | 0.39 |
| Plain, `m3-profiles-fable` | 0.13 | 0.44 |
| Old profile | 0.39 | 0.29 |
| New profile, after repair | 0.61 | 0.18 |

Shares are over the 15 layouts per group in which at least one target is measured.

## How far the layouts move

`eval steering` reads a profile run's own no-profile outcomes, which this run, made under one profile, does not have, so it reports nothing here. The same figure was computed by hand from the readings: the mean `ProfileFit.distance`, now over the eighteen readings, between each case's new layout and its two plain layouts, against the distance between the two plain layouts of the same case.

| Layouts | Cases | Distance from plain | Plain-to-plain noise | Ratio |
|---|---:|---:|---:|---:|
| New profile, after repair | 16 | 0.28 | 0.21 | 1.3 |
| Old profile | 16 | 0.30 | 0.21 | 1.4 |

## The blind judge

Not run. The judge needs one run holding a valid layout under every profile and none for each case; this run holds only the new profile, and the other profiles' layouts are in `m3-profiles-fable`, made under a different playbook. Making that run would mean splicing two runs' records by hand, which no command makes, so no judge call was spent.

## Reading the results

- The profile now steers by the evidence rule on two targets on its own: a conversation or reading zone facing a window or fireplace (6 of 8 against 4 of 16 plain) and `lowness` (12 of 12 against 3 of 22). `lowness` at 0.7 is Japandi's value too, so it does not tell the two apart.
- Storage on one wall rises (2 of 4 against 1 of 14) but is measured in only four layouts, because the new layouts more often hold fewer than two case pieces. Too few to call.
- A low case under a window barely moves (2 of 11 against 1 of 24): the planner mostly did not place one. In the fixture rooms only a TV stand, or a sideboard, dresser or console at the low end of its height, fits under a 0.76 m sill, and some window walls leave no room.
- Dining apart from the seating is measured in only the two open-plan cases; one of the two now meets it.
- Overall the fit share rises from 0.13–0.19 plain and 0.39 under the old targets to 0.61, with no loss of validity after repair; the layouts sit a little further from plain than plain sits from itself, about as far as the old profile's did.
