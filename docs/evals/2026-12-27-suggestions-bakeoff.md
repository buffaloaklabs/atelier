# Suggestions bake-off: can Apple's model judge a product's style?

Phase 0 of suggestions (decisions 780 to 787, 830 to 832, 855 and 856), run on 2026-12-12 and 2026-12-13 and written up on 2026-12-27 from the recorded judgments, with no new model call. The products are Amazon Berkeley Objects listings; the labels are the owner's. Counts only.

## What it shows

- **"Typical" from Private Cloud Compute's model is weak evidence.** Given the photo and the text, when it calls a product typical of a style the owner agrees 47% of the time, under the bar of 50%. That bar's rule, "Stop and ask the owner", is met.
- **"Off" is much safer.** The style the owner picked was judged off for 11 of 169 products (0.07, 0.04 to 0.11), and a style they said also fits for 15 of 142 (0.11, 0.07 to 0.17), while 1,168 of 2,816 verdicts (0.41) are off. So hiding off-style products seldom hides one the owner would put in that style. The report's command does not print these counts; they were read from the same labels and judgments.
- **The stricter prompt is better.** On the same 120 products, version 2 agrees with the owner's best fit on 74 of 114 (0.65), and version 1 on 61 of 114 (0.54). Its pooled precision of typical is 0.43, from 0.34, and the owner's pick is judged off for 11 of them, from 19. Version 2 is what `suggestions index` uses by default.
- **It is good at two styles and poor at the broad ones.** Its precision is 0.88 on mid-century modern and 0.89 on traditional, but 0.24 on modern and 0.25 on transitional. It gives those two names to plain pieces the owner puts elsewhere.
- **It beats the store's own labels.** ABO's style labels match the owner's best fit on 19 of 59 (0.32).
- **It names a product's kind well:** 157 of 176 (0.89).
- **Its speed is not the limit; its daily quota is.** A pass of 120 ran at about 1,000 products an hour with no throttle. Later indexing met the day's quota, which decision 1180's fallback judge covers.

This matches what suggestions do now (decision 870): off-style products are hidden unless asked for, and among the rest style weighs 0.2 of the ranking, less than size (0.5) or taste (0.3).

## What it does not show

- The text-only arm, the on-device arm, feature prints, the next-day repeat and the sustained throughput run were never made, so four of the six rules below read "not measured" for want of them.
- No Claude model was graded. The fallback judge (decision 1180) and the pieces' style readings from Claude have no measured agreement with the owner.
- The 55 labeled top-up products were drawn by style words, so they are clearer examples than a store's products. The pooled figures may be high for that reason; the 120-product figures above leave them out.
- Most styles have too few labels to read alone. Their intervals in the table are wide.
- The runs were judged before the owner's personal profile was added, so `owner` has no judgments.

## The report

`atelier suggestions bakeoff report --prompt-version 2 --allow-vocabulary-change`:

Written 2026-12-27. 169 products labeled by the owner. Counts, rates and 95% Wilson intervals only (decision 787).

55 of the labeled products are the top-up's, drawn by style words for the styles the labeling set barely covered (decision 856). Every rate grades them with the sample's, and each model arm's run reads with its top-up run, named after a +.

### Arms

| Arm | Judged | Best-fit agreement | Kappa | Agreement with ABO | Kind | Taste, top third |
|---|---|---|---|---|---|---|
| Arm 1: pcc, photo and text (run labeling-pcc-strict + topup-pcc-strict, prompt version 2) | 176 | 118 of 169 (0.70, 0.63 to 0.76) | 0.26 | 40 of 62 (0.65, 0.52 to 0.75) | 157 of 176 (0.89, 0.84 to 0.93) | 4 of 13 (0.31, 0.13 to 0.58) |
| Arm 4: ABO's labels | 103 | 19 of 59 (0.32, 0.22 to 0.45) | — | — | — | — |

ABO's own agreement with the owner: 19 of 59 (0.32, 0.22 to 0.45).
Arm 1's verdicts that changed a day later: —.
Attributes the owner marked right: —.

### Precision of typical, per profile

| Profile | Arm 1 | Arm 4 |
|---|---|---|
| art-deco | 0 of 1 (0.00, 0.00 to 0.79) | none called typical |
| classical-symmetry | none called typical | none called typical |
| coastal | 2 of 6 (0.33, 0.10 to 0.70) | 0 of 1 (0.00, 0.00 to 0.79) |
| eclectic-bohemian | 3 of 8 (0.38, 0.14 to 0.69) | 1 of 3 (0.33, 0.06 to 0.79) |
| farmhouse | 12 of 24 (0.50, 0.31 to 0.69) | 2 of 2 (1.00, 0.34 to 1.00) |
| industrial | 1 of 5 (0.20, 0.04 to 0.62) | 2 of 8 (0.25, 0.07 to 0.59) |
| japandi | none called typical | none called typical |
| mediterranean | none called typical | none called typical |
| mid-century-modern | 21 of 24 (0.88, 0.69 to 0.96) | 5 of 6 (0.83, 0.44 to 0.97) |
| minimalist | 0 of 1 (0.00, 0.00 to 0.79) | none called typical |
| modern | 5 of 21 (0.24, 0.11 to 0.45) | 5 of 16 (0.31, 0.14 to 0.56) |
| retro | none called typical | none called typical |
| rustic | 5 of 10 (0.50, 0.24 to 0.76) | 1 of 9 (0.11, 0.02 to 0.44) |
| scandinavian | 1 of 4 (0.25, 0.05 to 0.70) | 0 of 1 (0.00, 0.00 to 0.79) |
| traditional | 8 of 9 (0.89, 0.56 to 0.98) | 1 of 2 (0.50, 0.09 to 0.91) |
| transitional | 6 of 24 (0.25, 0.12 to 0.45) | 2 of 11 (0.18, 0.05 to 0.48) |
| owner | none called typical | none called typical |

### Throughput

| Run | Calls | Judged | Median latency | 95th percentile | Sustained per hour | Errors per 100 calls | First throttle | Throttle lasted | Recovered | Hours for 10,000 |
|---|---|---|---|---|---|---|---|---|---|---|
| labeling-pcc-16 | 120 | 120 | 3.3 s | 4.3 s | 1029 | none | — | — | — | 9.7 |
| labeling-pcc-strict | 120 | 120 | 3.4 s | 3.9 s | 1025 | none | — | — | — | 9.8 |
| topup-pcc-strict | 57 | 56 | 3.7 s | 10.7 s | 249 | network 1.8 | — | — | — | 40.2 |

### What would change the plan

- **Proceed with A: not measured.** arm 1's precision of typical is at least 0.70 on 2 of 5 profiles with at least 10 labeled products, 4 needed (mid-century-modern, traditional); 10000 products take no sustained run hours against 56.
- **Drop photos: not measured.** pooled precision of typical: arm 3 —, arm 1 0.47; within 0.05.
- **Switch to B: not measured.** quality fails, throughput unknown.
- **Lean on the feed's labels: not met.** ABO's agreement with the owner 0.32; the model arms' best-fit agreement 0.70.
- **Stop and ask the owner: met.** pooled precision of typical by arm: 0.47; the bar 0.50.
- **Add C as a taste term: not measured.** feature prints put — of "would consider" in the top third; the bar 0.50.

### Also fits

Products the owner said also fit each profile beside their best fit. No metric reads them.

| Profile | Products |
|---|---|
| art-deco | 3 |
| classical-symmetry | 1 |
| coastal | 7 |
| eclectic-bohemian | 9 |
| farmhouse | 16 |
| industrial | 5 |
| japandi | 7 |
| mediterranean | 4 |
| mid-century-modern | 12 |
| minimalist | 7 |
| modern | 23 |
| retro | 1 |
| rustic | 5 |
| scandinavian | 6 |
| traditional | 13 |
| transitional | 23 |
| owner | 0 |
