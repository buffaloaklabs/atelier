# Eval run baseline-direct (2026-09-28)

The first real measurement of the direct path: each model gets the room description, the brief, the design rules with their thresholds, the typical furniture sizes and the plan image, and returns a complete layout in one call. Core converts and scores it. Every case is scored once per model, so one case is one sample.

## What was run

- All 16 eval cases in `Evals/cases/`, 8 fixture rooms, plan image attached.
- Four subscription models through their CLIs, at each CLI's default reasoning effort: `claude-code:claude-opus-5-5`, `claude-code:claude-sonnet-5`, `claude-code:claude-fable-5-1` and `codex:gpt-6-astra`. Private Cloud Compute (`pcc`) through the signed CLI.
- Every case has a hand-authored reference layout in `Evals/reference/` that passes it (the lowest scores 0.91 against a minimum of 0.70), so no case is out of reach.

## Budget

The milestone's cap was 100 subscription-billed calls. The ledger counts 94:

| Purpose | Calls |
|---|---|
| Two calls made by hand in chunk 1, entered with `atelier eval record-manual` | 2 |
| One `atelier models probe` per subscription model | 4 |
| Smoke run: 2 cases × 4 models | 8 |
| This baseline: 16 cases × 4 models | 64 |
| Prompt iteration: 8 cases × 2 models | 16 |

Private Cloud Compute is counted apart and not capped: 27 calls (1 probe, 2 smoke, 16 baseline, 8 iteration).

## Results

From `atelier eval summary`. Rates count only the outcomes that are the model's doing: its layouts and its unusable answers. Transport and setup errors are counted apart. The mean soft score is over hard-valid layouts only.

| Model | Path | Cases | Passed | Generated | Hard-valid | Coverage | Mean soft score | Median latency | Mean tokens in / out | Transport errors | Setup errors |
|---|---|---|---|---|---|---|---|---|---|---|---|
| claude-code:claude-fable-5-1 | direct | 16 | 15 of 16 (94%) | 16 of 16 (100%) | 15 of 16 (94%) | 16 of 16 (100%) | 0.99 | 182.6 s | 10577 / 15923 | 0 | 0 |
| claude-code:claude-opus-5-5 | direct | 16 | 14 of 16 (88%) | 16 of 16 (100%) | 14 of 16 (88%) | 16 of 16 (100%) | 0.94 | 46.3 s | 10576 / 5528 | 0 | 0 |
| claude-code:claude-sonnet-5 | direct | 16 | 6 of 14 (43%) | 14 of 14 (100%) | 6 of 14 (43%) | 14 of 14 (100%) | 0.93 | 463.8 s | 65220 / 49348 | 2 | 0 |
| codex:gpt-6-astra | direct | 16 | 16 of 16 (100%) | 16 of 16 (100%) | 16 of 16 (100%) | 16 of 16 (100%) | 0.96 | 126.5 s | 12771 / 4208 | 0 | 0 |
| pcc | direct | 16 | 0 of 16 (0%) | 14 of 16 (88%) | 0 of 16 (0%) | 14 of 16 (88%) | — | 48.2 s | 7658 / 1262 | 0 | 0 |

Sonnet's two transport errors are calls that ran past the 20-minute subprocess timeout (`living-dining-open--dinner-party-hosts` and `living-l-shaped--tv-and-reading-corner`). They were not retried: a retry is another counted call, and Sonnet's slowest successful call took 1,186 s.

By case (P passed, F failed, with the soft score; `transport` and `answer` are failures with no layout):

| Case | Fable 5.1 | Opus 5.5 | Sonnet 5 | GPT-6 Astra | pcc |
|---|---|---|---|---|---|
| bedroom-bay--bay-window-reading | P 1.00 | F 0.97 | F 0.89 | P 0.90 | F 0.39 |
| bedroom-bay--bedroom-office | P 0.92 | P 0.91 | P 0.97 | P 0.96 | F 0.32 |
| bedroom-rect--calm-guest-room | P 1.00 | P 1.00 | P 1.00 | P 1.00 | F 0.51 |
| bedroom-rect--keeping-the-bed | P 1.00 | P 0.95 | P 1.00 | P 1.00 | F 0.60 |
| dining-rect--everyday-dining | P 1.00 | P 0.87 | P 0.82 | P 0.95 | F 0.93 |
| dining-rect--keeping-the-table | F 0.99 | P 0.93 | F 0.70 | P 0.98 | F 0.54 |
| living-dining-open--dinner-party-hosts | P 1.00 | P 0.95 | transport | P 0.99 | F 0.44 |
| living-dining-open--everyday-open-plan | P 1.00 | P 0.99 | P 0.82 | P 0.98 | F 0.45 |
| living-l-shaped--fireplace-gathering | P 0.95 | P 0.80 | F 0.74 | P 0.89 | F 0.65 |
| living-l-shaped--tv-and-reading-corner | P 1.00 | P 0.99 | transport | P 0.99 | answer |
| living-narrow--game-night | P 1.00 | P 0.78 | F 0.99 | P 0.92 | F 0.62 |
| living-narrow--long-and-lean | P 1.00 | F 0.87 | F 0.89 | P 0.98 | F 0.43 |
| living-rect--family-movie-nights | P 0.99 | P 1.00 | F 0.88 | P 0.96 | F 0.74 |
| living-rect--keeping-the-sofa | P 1.00 | P 1.00 | F 0.79 | P 1.00 | F 0.72 |
| office-small--keeping-the-desk | P 1.00 | P 1.00 | F 0.80 | P 1.00 | answer |
| office-small--video-calls | P 1.00 | P 0.96 | P 0.99 | P 0.88 | F 0.38 |

Every failing layout from a subscription model met the case's soft minimum; each failed on a hard rule alone.

## Failures, with one example each

Counted as layouts that failed the rule, over the layouts the model produced:

- `passageConnectivity`: Sonnet 8 of 14, Opus 1 of 16, `pcc` 12 of 14. Sonnet in `living-rect--family-movie-nights`: "low media console (front) cannot be reached from door-1: the widest walkway to it from door-1 is 1′ 9½″, under 2′ 0″." Every failing finding from a subscription model (16, in 9 layouts) measured between 1′ 4½″ and 2′ 0″ (0.42–0.61 m): a walkway left just under the required 0.61 m, not a room blocked outright.
- `noOverlap`: `pcc` 13 of 14. In `living-rect--family-movie-nights`: "Media Sofa and Reading Lamp overlap by 1′ 11½″."
- `doorApproachClear`: Fable 1 of 16, `pcc` 9 of 14. Fable in `dining-rect--keeping-the-table`: "Dining chair, left side near entry stands 2′ 4½″ in front of passage-1; keep 2′ 6″ clear."
- `containment`: Opus 1 of 16, `pcc` 5 of 14. Opus in `bedroom-bay--bay-window-reading`: "Arc reading floor lamp runs 0′ 2″ outside the room," into the bay.
- `doorSwingClear`: `pcc` 6 of 14. `fireplaceClear` and `fixedFeatureClear`: `pcc` 1 of 14 each.
- Unusable answers: `pcc` 2 of 16, both a reading zone whose focal point was its own armchair, which validation rejects: "/zones/1/focalPoint: names 'armchair-1', a seat of this zone; a seat cannot face itself."

Private Cloud Compute failed every case, mostly by stacking items on each other, which matches the bake-off's 1 of 10 on placement. It remains a candidate only for parsing.

## The prompt iteration

One rule accounted for 9 of the 11 hard-failing layouts from subscription models: `passageConnectivity`, every one of them within 0.2 m of passing. The change added a fifth step to the prompt's "How to work": for every item with an access point, trace a route from each door and passage and measure every gap it passes through, each at least 0.66 m (the 0.61 m walkway plus one 0.05 m grid cell); only the last step, inside the item's grown zone, may narrow to 0.35 m. Sonnet and Opus reran Sonnet's eight failing cases, which include both of Opus's, as `direct-prompt-v2`, compared with `RunComparison`:

| Model | Pass rate | Mean soft score |
|---|---|---|
| Opus 5.5 | 6 of 8 (75%) → 5 of 8 (62%) | 0.92 → 0.95 |
| Sonnet 5 | 0 of 8 (0%) → 3 of 8 (38%) | — → 0.95 |
| pcc | 0 of 8 → 0 of 8 | — |

Sonnet now passed `living-narrow--long-and-lean`, `living-rect--family-movie-nights` and `living-rect--keeping-the-sofa`. Opus now passed `living-narrow--long-and-lean` but failed `living-l-shaped--fireplace-gathering` and `living-narrow--game-night`. Opus regressed, so the step was not kept. With one sample per case, one flip is within the noise of a rerun, so the run does not show that the step helps Sonnet either.

A second change was kept: step 1 of "How to work" now says a zone's focal point may not be one of its own seats. It targeted the two answers `pcc` lost to that validation error in the baseline, `living-l-shaped--tv-and-reading-corner` and `office-small--keeping-the-desk`. `direct-prompt-v2` ran only the second of those cases, where `pcc` produced a layout (hard-invalid); the first was not run. The sentence and the discarded step were in the same prompt, so this run does not show what the sentence changes on its own, for `pcc` or for any subscription model. The baseline above ran on the prompt without the sentence.

## Recommendation for `ModelRoles`

`ModelRoles.provisional` stays as it is (planner and critic Opus 5.5, edit parser `pcc`). GPT-6 Astra passed 16 of 16 and Fable 5.1 15 of 16, against Opus's 14 of 16, but each case is one sample and the gap is two cases, which the prompt iteration showed a rerun can move. Opus was also the fastest subscription model by a wide margin, with a 46 s median against Astra's 127 s and Fable's 183 s. The critic role was not measured here.

Before choosing a planner:

- Run each case three times per model, so pass rates carry a spread.
- Take Sonnet 5 out of the planner candidates at its default effort: it reasoned for 37,000 to 51,000 tokens per call, took a median 464 s, and twice ran past 20 minutes. Measure it at a lower effort if it is to stay in.
- Try the gap-check step again on more samples before judging it, since its one run was mixed.
