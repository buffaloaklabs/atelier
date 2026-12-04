# Profile target revisions: the counts through the release binary (2026-12-04)

This record (decisions-log entries 276 to 281) measures the revised targets of `classical-symmetry`, `japandi` and `eclectic-bohemian`, and the new reading `focalAxisOffset`, through the built code. The research behind entry 243 counted them with a Python port of the readings; this repeats every count with `atelier profiles fit` from a release build, as its measurement plan asked. No model was called and the ledger did not move. Counts only; per-layout readings stay in the data directory. Run directories are named relative to `ATELIER_DATA_DIR` (by default `~/Library/Application Support/Atelier`).

## What was run

- **Build.** A release build of `e8d1f9a` (`swift build --configuration release --product atelier`), the branch's last code commit: the reading, the revised profiles, `general.md`'s precedence sentence and mid-century modern's guidance.
- **Plain pool, 80 layouts.** The no-profile `direct-repaired` layouts of `m3-plain-on-2`, `m3-plain-off-1`, `m3-plain-off-2` and `m3-profiles-fable` (16 each, their `-repaired` run directories under `evals/`), and the 16 eval references in `Evals/reference/`.
- **Profile layouts, 16 each.** The `japandi`, `eclectic-bohemian`, `classical-symmetry` and `mid-century-modern` `direct-repaired` layouts of `m3-profiles-fable`, made under the guidance before this branch. They show what the old guidance did, not what the revised guidance will do; entry 245's run measures that.
- **Command.** `atelier profiles fit <room> <layout> --profiles all --json` for each of the 144 layouts, with `ATELIER_PLAYBOOK_DIR` at the branch's `Playbook/`.
- **Solver.** `just eval-release solve --seed 1` with no profile (`evals/20261204-104439-profile-revisions-plain`) and with `--profile classical-symmetry` (`evals/20261204-104521-profile-revisions-classical-symmetry`), each fit read under `classical-symmetry`.
- **Load.** Another session kept the machine's load average between 50 and 400 while these ran. The counts do not depend on load; the solves' times do, and are not reported.

"k of n" counts the layouts that meet a target over those it is measured in (the reading is not `nil`).

## The research's counts, repeated

Every count below equals the research's count to the layout. The port and the built readings agree, including `focalAxisOffset`, which existed only in the port before this branch.

| Target | Plain | Japandi (old guidance) | Bohemian (old) | Classical (old) | Mid-century modern | Verdict (entry 223) |
|---|---:|---:|---:|---:|---:|---|
| `focalAxisOffset` ≤ 0.15 m | 28 of 40 | 5 of 8 | 5 of 8 | 8 of 8 | 6 of 8 | held |
| `focalAxisOffset` ≤ 0.10 m | 26 of 40 | 5 of 8 | 3 of 8 | 8 of 8 | 4 of 8 | held |
| `symmetry` ≥ 0.75 (classical's old) | 22 of 40 | 3 of 8 | 2 of 8 | 7 of 8 | 2 of 8 | held |
| `symmetry` ≥ 0.85 (classical's new) | 14 of 40 | 2 of 8 | 0 of 8 | 4 of 8 | 0 of 8 | evidence |
| `symmetry` ≤ 0.6 (Japandi's dropped cap; Bohemian's) | 15 of 40 | 3 of 8 | 5 of 8 | 0 of 8 | 4 of 8 | evidence |
| `naturalFocalZones` ≥ 1 (classical's new) | 8 of 42 | 2 of 8 | 2 of 8 | 2 of 8 | 2 of 8 | evidence |
| `openFloor` ≥ 0.75 (Japandi's old) | 54 of 80 | 15 of 16 | 6 of 16 | 11 of 16 | 9 of 16 | held |
| `openFloor` ≥ 0.77 | 38 of 80 | 12 of 16 | 5 of 16 | 7 of 16 | 8 of 16 | evidence |
| `openFloor` ≥ 0.78 (Japandi's new) | 22 of 80 | 10 of 16 | 1 of 16 | 5 of 16 | 5 of 16 | evidence |
| `lowness` ≥ 0.7 (Japandi's old) | 7 of 56 | 11 of 11 | 12 of 12 | 1 of 11 | 11 of 11 | evidence |
| `lowness` ≥ 0.8 (Japandi's new) | 0 of 56 | 10 of 11 | 12 of 12 | 0 of 11 | 9 of 11 | evidence |
| `tallPieces` 0 | 41 of 80 | 16 of 16 | 8 of 16 | 8 of 16 | 15 of 16 | held by one layout |
| `lampsPerTenSquareMeters` ≤ 1.0 | 49 of 80 | 14 of 16 | 10 of 16 | 6 of 16 | 10 of 16 | held |
| `rugs` ≤ 1 | 77 of 80 | 16 of 16 | 0 of 16 | 16 of 16 | 15 of 16 | held |
| `plants` ≤ 1 | 70 of 80 | 16 of 16 | 0 of 16 | 15 of 16 | 6 of 16 | held |
| `openFloor` 0.45–0.70 (Bohemian's old) | 0 of 80 | 0 of 16 | 3 of 16 | 0 of 16 | 1 of 16 | evidence |
| `openFloor` 0.45–0.75 (Bohemian's new) | 26 of 80 | 1 of 16 | 10 of 16 | 5 of 16 | 7 of 16 | evidence |
| `openFloor` 0.45–0.78 | 58 of 80 | 6 of 16 | 15 of 16 | 11 of 16 | 11 of 16 | held |
| `rugs` ≥ 2 | 3 of 80 | 0 of 16 | 16 of 16 | 0 of 16 | 1 of 16 | evidence |
| `plants` ≥ 3 | 0 of 80 | 0 of 16 | 16 of 16 | 0 of 16 | 0 of 16 | evidence |
| `lowness` ≥ 0.5 | 43 of 56 | 11 of 11 | 12 of 12 | 11 of 11 | 11 of 11 | held |
| `seatsServed` ≥ 0.67 | 10 of 56 | 1 of 11 | 3 of 11 | 8 of 11 | 4 of 11 | evidence |
| `floated` ≤ 0.34 | 28 of 56 | 7 of 11 | 5 of 11 | 7 of 11 | 1 of 11 | evidence, at exactly half |

So, by entry 223's rule, classical symmetry's steering evidence rests on `symmetry` ≥ 0.85, `naturalFocalZones` ≥ 1 and `seatsServed` ≥ 0.67, with `focalAxisOffset` held, as entry 277 says. Japandi's rests on `openFloor` ≥ 0.78 and `lowness` ≥ 0.8. Bohemian's `openFloor` band is evidence at 0.45–0.75 and was met by the planner in 10 of 16 cases under the old guidance.

## The solver under classical symmetry

The 16 hand intents solved with seed 1, every layout hard-valid both ways. Each fit is read under the revised `classical-symmetry`.

| Solve | `symmetry` ≥ 0.85 | `focalAxisOffset` ≤ 0.15 m | `naturalFocalZones` ≥ 1 | `seatsServed` ≥ 0.67 | `floated` ≤ 0.34 | Mean share met | Mean miss | Mean soft score |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| No profile | 2 of 8 | 2 of 8 | 1 of 8 | 2 of 11 | 5 of 11 | 0.58 | 0.31 | 0.96 |
| `classical-symmetry` | 2 of 8 | 3 of 8 | 1 of 8 | 3 of 11 | 8 of 11 | 0.65 | 0.24 | 0.95 |

Each case's fit under `classical-symmetry`, with no profile, then under the profile. The mean miss is `ProfileFit.miss`, the mean of the targeted readings' capped misses. `symmetry` and `focalAxisOffset` are measured only in the eight cases with a main group. The per-case values come from the same two solves, read again by the same build's `atelier profiles fit --profile classical-symmetry --json`, with no new solve.

| Case | Mean miss | `symmetry` | `focalAxisOffset` (m) |
|---|---|---|---|
| `bay-window-reading` | 0.333 → 0.333 | — | — |
| `bedroom-office` | 0.167 → 0.167 | — | — |
| `calm-guest-room` | 0.200 → 0.000 | — | — |
| `keeping-the-bed` | 0.000 → 0.000 | — | — |
| `everyday-dining` | 0.167 → 0.167 | — | — |
| `keeping-the-table` | 0.000 → 0.000 | — | — |
| `dinner-party-hosts` | 0.550 → 0.314 | 0.53 → 0.63 | 0.55 → 0.30 |
| `everyday-open-plan` | 0.714 → 0.714 | 0.27 → 0.27 | 1.31 → 1.26 |
| `fireplace-gathering` | 0.270 → 0.282 | 0.28 → 0.03 | 0.30 → 0.41 |
| `tv-and-reading-corner` | 0.222 → 0.222 | 1.00 → 1.00 | 0.00 → 0.00 |
| `game-night` | 0.708 → 0.438 | 0.30 → 0.20 | 1.02 → 1.58 |
| `long-and-lean` | 0.250 → 0.210 | 0.87 → 1.00 | 0.06 → 0.00 |
| `family-movie-nights` | 0.571 → 0.200 | 0.25 → 0.75 | 1.51 → 0.00 |
| `keeping-the-sofa` | 0.399 → 0.401 | 0.36 → 0.38 | 0.34 → 0.36 |
| `keeping-the-desk` | 0.286 → 0.286 | — | — |
| `video-calls` | 0.125 → 0.125 | — | — |

The profile lowers the mean miss in five cases. Four have a main group: `dinner-party-hosts`, `game-night`, `long-and-lean` and `family-movie-nights`. The fifth is `calm-guest-room`, which has none. It raises the miss slightly in two: `fireplace-gathering` (0.270 to 0.282) and `keeping-the-sofa` (0.399 to 0.401). The rest are unchanged. Most of the gain comes from the other targets. The profile centers `family-movie-nights`'s group on its TV. `fireplace-gathering`, entry 248's case, does not move the right way: under the profile its group stands farther off the hearth's axis (0.41 m against 0.30 m) and its symmetry falls (0.03 against 0.28). So the focal-axis target alone does not fix the beam's path there (entries 226 and 248; the coordinator's ruling is entry 282). `game-night` trades both readings for its other targets and ends with a lower mean miss.

## The release tests

`just solver-targets` on this branch: the 16 default solves' timing checks failed only because the load average stayed between 11 and 48 (another session's work), so no time was checked; every solve placed its intent, with the same scores. The recipe stops there, so its second stage was run by hand with the same command: 46 tests in 5 suites passed, with the no-profile release digests unchanged and `LayoutImproverReleaseTests` passing under the revised `classical-symmetry` and `eclectic-bohemian`.

- **`aSymmetricProfileRaisesSymmetry` (entry 248) does not move.** It solves under a made-up profile whose only target is `symmetry` ≥ 0.75, so the new reading, which it does not target, cannot change its solve, and it still records its known issue.
- **`aClassicalProfileMirrorsTheArmchairs` (entry 226) does not move** under the revised shipped profile: both armchairs still miss a mismatch of 0.25, and it still records its two known issues.
- With the eval solve above, `fireplace-gathering`'s classical solve stands farther off the hearth's axis than the plain one, so the focal-axis target, through the bounded profile term, does not fix the beam's path in that room.
