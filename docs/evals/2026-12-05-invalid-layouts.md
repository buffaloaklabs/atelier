# Why invalid layouts rose from 3 to 8 (2026-12-05)

The profile run of 2026-12-04 (`docs/evals/2026-12-04-profile-run-v2.md`) counted 8 of its 80 planner layouts invalid before repair, where the profile run of 2026-11-28 (`docs/evals/2026-11-29-playbook-and-profiles.md`) counted 3 of 80. This record asks why, from the recorded runs alone: no model was called and the ledger did not move. Run directories are named relative to `ATELIER_DATA_DIR`, by default `~/Library/Application Support/Atelier`.

## What was compared

- **Runs.** `evals/20261128-033322-m3-profiles-fable` (3 invalid) and `evals/20261204-125419-m3-profiles-v2` (8 invalid). Both used the same planner (`claude-code:claude-fable-5-2`), the 16 cases under the four shipped profiles and none, the direct path with the playbook on, and one sample each.
- **Rules.** All 160 layouts were checked again with `atelier check <room> <layout> --json --profile <its profile>`, from a debug build of `cleanup-batch` at `ab054e5`.
- **Prompts.** Each run's recorded prompts were compared for the same case: the full text, and the rules and playbook entries they list.
- **Repair.** `atelier eval repair evals/20261204-125419-m3-profiles-v2 --name cleanup-invalid-check` from the same debug build, which rescored every layout and repaired the invalid ones into `evals/20261205-145601-cleanup-invalid-check`, with no model call.
- **Other runs.** The playbook-on direct runs between the two were counted too: `m3-plain-on-2` (0 of 16 invalid) and `m3-mcm-v2` (1 of 16).

## What changed between the runs

| | 2026-11-28 | 2026-12-04 |
|---|---:|---:|
| Invalid layouts | 3 of 80 | 8 of 80 |
| By profile: none, classical, bohemian, Japandi, mid-century | 0, 1, 1, 1, 0 | 2, 1, 2, 1, 2 |
| Hard failures, by rule (layouts) | `passageConnectivity` 2, `containment` 2 | `passageConnectivity` 5, `noOverlap` 3 |
| Mean items per layout | 12.9 | 12.6 |
| Mean floor area of the floor items, rugs left out | 4.67 m² | 4.59 m² |
| Mean prompt size | 31.3 KB | 34.4 KB |

The 8 invalid layouts of 2026-12-04, with the check's own words:

| Case | Profile | Hard failure |
|---|---|---|
| `bedroom-bay--bay-window-reading` | none | the reading chair's widest walkway from the door is 1′ 11½″, under 2′ 0″, within the measurement's ±2.5 cm |
| `bedroom-bay--bay-window-reading` | mid-century modern | the same, 1′ 11½″ |
| `bedroom-bay--bedroom-office` | Japandi | the bed's left side 1′ 2″, and the desk and its chair 1′ 10½″ |
| `living-dining-open--everyday-open-plan` | eclectic-bohemian | a dining chair's back 1′ 11″ |
| `living-l-shaped--fireplace-gathering` | eclectic-bohemian | the sofa's front reached, but its last step 0′ 11″, under 1′ 2″ |
| `living-l-shaped--fireplace-gathering` | mid-century modern | a bookshelf and a fiddle-leaf fig overlap by 0′ 2″ |
| `living-l-shaped--tv-and-reading-corner` | classical symmetry | the sofa and a side table overlap by 0′ ½″ |
| `office-small--keeping-the-desk` | none | an armchair and a floor lamp overlap by 0′ 4½″ |

Six of the eight miss by an inch or less (two walkways at 1′ 11½″, one at 1′ 11″, overlaps of ½″ and 2″, and the last step of 11″ against 1′ 2″); only Japandi's bedroom office (1′ 2″ beside the bed) and the 4½″ overlap are clear misses.

## Findings

- **The rules did not cause it.** Checked again by this build, every one of the 160 layouts keeps its recorded verdict: still 3 invalid in the earlier run, still 8 in the later one. No hard rule's threshold or measurement changed between the runs in a way that moves a verdict.
- **The profiles alone did not cause it.** The two no-profile layouts went from 0 to 2 invalid, and their prompts changed only in what every prompt shares. The rise is spread over four of the five settings, and no profile accounts for more than 2.
- **The prompt asks for more room in places.** Between the runs the prompt's rule list gained four soft rules (`sofaBackToEntry`, `seatSidesClear`, `ceilingLightCentered`, `pendantHeadClearance`), and some soft thresholds rose. `bedSideAccess` now wants 0.76 m along each side of a bed, where it wanted 0.61 m. `frontIsOpen` wants 0.76 m ahead of a bookshelf and 1.07 m ahead of a dresser, where it wanted 0.61 m and 0.91 m. The playbook's bedroom entries say the same. The layouts did follow: the median clear floor beside a bed rose from 1.15 m to 1.22 m and past its foot from 1.23 m to 1.47 m. A model that leaves more room in one place leaves less elsewhere, and both bedroom-bay cases' failures are walkways in bedrooms. This is a plausible push toward tight walkways. It is not a measured cause: the runs hold the same amount of furniture, and one sample per case cannot separate it from chance.
- **Chance explains the count as well as anything.** One sample per case and setting gives 80 draws per run. 3 of 80 against 8 of 80 has a two-sided Fisher exact p of 0.21. Pooling every playbook-on direct run before 2026-12-04 (4 of 112) against this run's 8 of 80 gives p = 0.13. Neither is evidence of a change in rate.
- **Repair makes the difference moot downstream.** Repair made all 8 valid, each by moving one item between 1″ and 11″ (four of the eight by 2″ or less), so the repaired run is 80 of 80 hard-valid, as the run of 2026-11-29 was after repair (79 of 80). Rescoring changed no verdict. The invalid layouts cost the 2026-12-04 run six judged cases, because that run was judged before repair.

## What was done

Nothing in the code or the playbook. The rules are unchanged by the rise, the prompt's new requests are the design the owner asked for (entries 272 to 281), and the count is within chance. Decision 301 records that. The next profile run should report its layouts both as written and after `eval repair`, as the 2026-11-29 run did, so a judge or a steering figure is not cut short by a near miss that repair clears. If a later run again shows 8 or more invalid layouts in 80, run each case twice to tell the rate from chance before changing the prompt.
