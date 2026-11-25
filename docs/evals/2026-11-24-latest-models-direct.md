# The latest models on the direct path (2026-11-24)

This record measures direct placement, and direct placement after repair, on the newest model of each family the subscriptions reach: Opus 5.5, Sonnet 5.5, Fable 5.2 and an OpenAI model. M2's comparison (`2026-10-01-three-paths.md`) recommended Opus on direct placement with repair, against Fable 5.1 and GPT-6 Astra; Fable 5.2 and Sonnet 5.5 came out after it. Counts and aggregates only.

## What was measured

- **Runs.** Two direct runs of the 16 cases for Opus 5.5, Sonnet 5.5 and Fable 5.2 (32 samples each), and two for GPT-6 Luna (32 samples), all on 2026-11-24 from one release build at `118f5d8`, which every run records. `atelier eval repair` on each run, with no model call.
- **Prompt.** Every run recorded the template digest `b4ae6e1cca53…`, the direct prompt of M2's three-way comparison, with the same case digests, so the Opus rows here and there used one prompt. The rules are M2's, unchanged.
- **OpenAI.** GPT-6 Astra, M2's OpenAI model, is no longer served to a ChatGPT account through Codex: each of its 32 calls failed with `model_not_in_accessible_catalog` (a `setup` failure, not in any rate). `gpt-6.1-sol` failed the same way on a probe; `gpt-6-luna` answered and was run in Astra's place.
- **Calls.** 165 in the ledger, 426 to 591: 160 in the four runs, Astra's 32 failed calls among them, since each reached the service, and five probes; then 19 more on 2026-11-25 (three probes and one `gpt-reserve` run), to 610.

## Results

| Model | Passed, direct | Passed after repair | Hard-valid after repair | Mean soft score after repair | Median time per case |
|---|---|---|---|---|---|
| Fable 5.2 | 32 of 32 | 32 of 32 | 32 of 32 | 0.97 | 64 s |
| Opus 5.5 | 25 of 32 | 30 of 32 | 31 of 32 | 0.92 | 47 s |
| Sonnet 5.5 | 18 of 32 | 23 of 32 | 24 of 32 | 0.85 | 21 s |
| GPT-6 Luna | 1 of 32 | 3 of 32 | 10 of 32 | 0.66 | 19 s |
| `gpt-reserve` (one run) | 4 of 16 | 10 of 16 | 10 of 16 | 0.85 | 71 s |

- **Fable 5.2** passed every case in both runs with nothing for repair to do. The slowest call took 230 s; the 90th percentile was 129 s.
- **Opus 5.5** reads as it did in M2 on the same prompt: 25 of 32 direct against 24 of 32 then, and repair fixed 5 of its 7 failures (all 8 then). Its slowest call took 430 s.
- **Sonnet 5.5** is the fastest Claude model and the weakest of the three; repair took it from 18 to 23.
- **GPT-6 Luna** answered quickly and failed almost every case, mostly on overlapping items and blocked walkways that repair could not clear within its limits; three outcomes had no layout.
- **`gpt-reserve`**, the strongest-looking name in the account's Codex catalog (which lists `gpt-reserve`, `gpt-6-luna`, `gpt-5.6-terra` and `gpt-5.6-luna`), was run once on 2026-11-25 at the same build and prompt: 4 of 16 direct, mostly door approaches and swings, and 10 of 16 after repair, slower than Fable. Too far behind to run a second time.

Two runs per model separate Fable from Opus on direct placement (32 against 25 of 32, Fisher's exact p = 0.011), not on direct placement with repair (32 against 30, p = 0.49).

## Recommendation to the owner

M2 kept Opus as the planner because repair brought it level with the best model at a quarter to a third of that model's time (50 s against Fable 5.1's 202 s per case). Fable 5.2 has closed most of the time gap (64 s against 47 s) and needs no repair on these cases, so the recommendation is to make Fable 5.2 the planner, on direct placement with repair kept as the safety net, and Opus 5.5 the critic. M3's plan has Fable judge Opus's layouts so that no judge labels its own; with Fable planning, Opus judges. `ModelRoles.provisional` is unchanged until the owner decides.
