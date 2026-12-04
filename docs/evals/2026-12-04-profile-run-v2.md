# Profile run after the target revisions (2026-12-04)

This record is decisions-log entry 245's run. It covers each eval case under each shipped profile and under none, made by the planner after the target revisions of entries 276 to 281, and judged blind. Run directories are named relative to `ATELIER_DATA_DIR`, by default `~/Library/Application Support/Atelier`. Per-layout readings stay in the data directory.

## What was run

- **Build.** The signed CLI from `5952b20`, through `just eval`.
- **Planner.** `run --models claude-code:claude-fable-5-2 --profiles all --name m3-profiles-v2 --cap 918` made 80 counted calls on the direct path, with the playbook on. The run directory is `evals/20261204-125419-m3-profiles-v2`.
- **Judge.** `judge <run> --model claude-code:claude-opus-5-5 --seed 1 --cap 934` made 10 counted calls, one for each case with a valid layout under all five labels. Six cases were skipped.
- **Steering.** `eval steering <run> --noise evals/20261128-133243-m3-plain-on-2 --judge <run>/steering/judge-claude-code_claude-opus-5-5-1.json`, with no model call.
- **Ledger.** It went from 838 to 928 subscription calls.

## Validity, as written

The planner's layouts are counted before repair:

| Profile | Hard-valid | Mean soft score |
|---|---:|---:|
| none | 14 of 16 | 0.98 |
| `classical-symmetry` | 15 of 16 | 0.97 |
| `eclectic-bohemian` | 14 of 16 | 0.98 |
| `japandi` | 15 of 16 | 0.96 |
| `mid-century-modern` | 14 of 16 | 0.97 |

There are 8 invalid layouts out of 80. The run of 2026-11-29 had 3. Every steering figure leaves out the invalid layouts, and the judge skips any case that is missing one.

### Fit to its own profile

| Profile | Cases | Share | Baseline share | Steering | Miss | Baseline miss | Miss drop |
|---|---:|---:|---:|---:|---:|---:|---:|
| Classical symmetry (`classical-symmetry`) | 13 | 0.86 | 0.72 | +0.14 | 0.12 | 0.20 | +0.08 |
| Eclectic and Bohemian (`eclectic-bohemian`) | 12 | 0.83 | 0.18 | +0.65 | 0.04 | 0.47 | +0.43 |
| Japandi (`japandi`) | 13 | 0.96 | 0.57 | +0.38 | 0.02 | 0.22 | +0.20 |
| Mid-century modern (`mid-century-modern`) | 13 | 0.61 | 0.17 | +0.44 | 0.18 | 0.37 | +0.19 |

### How far the layouts differ

| Profile | Cases | Distance from none | Noise cases | Noise | Distance over noise |
|---|---:|---:|---:|---:|---:|
| Classical symmetry (`classical-symmetry`) | 13 | 0.27 | 13 | 0.16 | 1.64 |
| Eclectic and Bohemian (`eclectic-bohemian`) | 12 | 0.47 | 12 | 0.14 | 3.31 |
| Japandi (`japandi`) | 13 | 0.28 | 13 | 0.17 | 1.70 |
| Mid-century modern (`mid-century-modern`) | 13 | 0.30 | 13 | 0.14 | 2.15 |

| Case | Layouts | Pairs | Mean distance | Noise |
|---|---:|---:|---:|---:|
| bedroom-bay--bay-window-reading | 3 | 3 | 0.83 | – |
| bedroom-bay--bedroom-office | 4 | 6 | 0.39 | 0.00 |
| bedroom-rect--calm-guest-room | 5 | 10 | 0.23 | 0.38 |
| bedroom-rect--keeping-the-bed | 5 | 10 | 0.19 | 0.05 |
| dining-rect--everyday-dining | 5 | 10 | 0.13 | 0.00 |
| dining-rect--keeping-the-table | 5 | 10 | 0.12 | 0.06 |
| living-dining-open--dinner-party-hosts | 5 | 10 | 0.49 | 0.20 |
| living-dining-open--everyday-open-plan | 4 | 6 | 0.56 | 0.13 |
| living-l-shaped--fireplace-gathering | 3 | 3 | 0.70 | 0.32 |
| living-l-shaped--tv-and-reading-corner | 4 | 6 | 0.40 | 0.02 |
| living-narrow--game-night | 5 | 10 | 0.59 | 0.43 |
| living-narrow--long-and-lean | 5 | 10 | 0.46 | 0.11 |
| living-rect--family-movie-nights | 5 | 10 | 0.71 | 0.30 |
| living-rect--keeping-the-sofa | 5 | 10 | 0.41 | 0.12 |
| office-small--keeping-the-desk | 4 | 6 | 0.58 | – |
| office-small--video-calls | 5 | 10 | 0.21 | 0.05 |

## Blind judge

| Judge | Seed | Status | Cases | Correct | Share | Expected by chance | p |
|---|---:|---|---:|---:|---:|---:|---:|
| claude-code:claude-opus-5-5 | 1 | completed | 10 | 39 of 50 | 0.78 | 10.00 | 0.0000 |

Chance is a uniform random permutation per case: one correct label per case expected, and p the exact upper tail of the number of fixed points summed over the cases.

| Label | Correct | Cases |
|---|---:|---:|
| `classical-symmetry` | 8 | 10 |
| `eclectic-bohemian` | 10 | 10 |
| `japandi` | 8 | 10 |
| `mid-century-modern` | 6 | 10 |
| `none` | 7 | 10 |

## Against the run of 2026-11-29

That run used the targets before entries 276–281 and 237's mid-century version 2 (`docs/evals/2026-11-29-playbook-and-profiles.md`). Share, baseline share and miss compare each profile's own targets, so they changed meaning wherever the targets changed. The judge and the distance over noise did not.

| Profile | Steering (then → now) | Distance over noise (then → now) |
|---|---|---|
| Classical symmetry | +0.12 → +0.14 | 1.77 → 1.64 |
| Eclectic and Bohemian | +0.66 → +0.65 | 2.48 → 3.31 |
| Japandi | +0.30 → +0.38 | 1.49 → 1.70 |
| Mid-century modern | +0.23 → +0.44 | 1.59 → 2.15 |

The judge got 50 of 65 over 13 cases then (0.77), and 39 of 50 over 10 cases now (0.78). Both are far above chance.

## Findings

- **Every profile steers.** Each moves its layouts toward its own targets by more than the no-profile baseline does, and away from the no-profile layouts by more than the noise between two no-profile samples. The judge names every label above chance.
- **Classical symmetry steers modestly.** It has the smallest steering (+0.14) and the smallest distance over noise (1.64). The judge still names it in 8 of 10 cases. Entry 283 records the ruling on it.
- **Mid-century modern is the hardest for the judge** (6 of 10), and none is the next hardest (7 of 10).
- **Invalid layouts rose from 3 to 8.** In the earlier run, repair made 79 of 80 profile layouts valid (entry 199). This run was not repaired, and its effect on the judge is that six cases went unjudged.
