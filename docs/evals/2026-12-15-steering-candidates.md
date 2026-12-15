# Steering: 20261214-065629-steering-candidates

Profile run `20261214-065629-steering-candidates` on the direct path, labels `art-deco`, `classical-symmetry`, `coastal`, `eclectic-bohemian`, `farmhouse`, `industrial`, `japandi`, `mediterranean`, `mid-century-modern`, `minimalist`, `modern`, `retro`, `rustic`, `scandinavian`, `traditional`, `transitional`, `none`; noise run `20261215-070105-steering-noise` on the direct path.

Every figure is over the cases it names, each case's latest hard-valid layout per profile; a case missing one is left out of that profile's figures and listed. Readings are measured by this build. A share is the share of the profile's targets met; a miss is the mean distance outside them over each reading's scale; a distance is `ProfileFit.distance`.

## claude-code:claude-fable-5-2

### Fit to its own profile

| Profile | Cases | Share | Baseline share | Steering | Miss | Baseline miss | Miss drop |
|---|---:|---:|---:|---:|---:|---:|---:|
| Art Deco (`art-deco`) | 9 | 1.00 | 0.89 | +0.11 | 0.00 | 0.07 | +0.07 |
| Classical symmetry (`classical-symmetry`) | 10 | 0.88 | 0.67 | +0.21 | 0.09 | 0.20 | +0.10 |
| Coastal (`coastal`) | 10 | 1.00 | 0.86 | +0.14 | 0.00 | 0.07 | +0.07 |
| Eclectic and Bohemian (`eclectic-bohemian`) | 9 | 0.82 | 0.17 | +0.65 | 0.07 | 0.48 | +0.41 |
| Farmhouse (`farmhouse`) | 10 | 0.67 | 0.25 | +0.42 | 0.15 | 0.32 | +0.17 |
| Industrial (`industrial`) | 10 | 1.00 | 0.50 | +0.50 | 0.00 | 0.30 | +0.30 |
| Japandi (`japandi`) | 10 | 0.96 | 0.58 | +0.38 | 0.02 | 0.17 | +0.15 |
| Mediterranean (`mediterranean`) | 10 | 0.96 | 0.71 | +0.25 | 0.03 | 0.20 | +0.17 |
| Mid-century modern (`mid-century-modern`) | 10 | 0.58 | 0.22 | +0.36 | 0.19 | 0.32 | +0.13 |
| Minimalist (`minimalist`) | 10 | 0.95 | 0.62 | +0.33 | 0.01 | 0.09 | +0.08 |
| Modern / contemporary (`modern`) | 9 | 0.93 | 0.84 | +0.09 | 0.03 | 0.12 | +0.09 |
| Retro (sixties and seventies) (`retro`) | 10 | 0.95 | 0.57 | +0.38 | 0.01 | 0.26 | +0.25 |
| Rustic (`rustic`) | 8 | 0.95 | 0.54 | +0.41 | 0.03 | 0.20 | +0.18 |
| Scandinavian (`scandinavian`) | 10 | 0.97 | 0.54 | +0.44 | 0.03 | 0.31 | +0.29 |
| Traditional (`traditional`) | 10 | 0.86 | 0.48 | +0.38 | 0.09 | 0.37 | +0.28 |
| Transitional (`transitional`) | 9 | 0.87 | 0.79 | +0.08 | 0.05 | 0.07 | +0.02 |

### How far the layouts differ

| Profile | Cases | Distance from none | Noise cases | Noise | Distance over noise |
|---|---:|---:|---:|---:|---:|
| Art Deco (`art-deco`) | 9 | 0.23 | 8 | 0.13 | 1.73 |
| Classical symmetry (`classical-symmetry`) | 10 | 0.26 | 9 | 0.12 | 2.19 |
| Coastal (`coastal`) | 10 | 0.22 | 9 | 0.12 | 1.85 |
| Eclectic and Bohemian (`eclectic-bohemian`) | 9 | 0.38 | 8 | 0.08 | 4.67 |
| Farmhouse (`farmhouse`) | 10 | 0.26 | 9 | 0.12 | 2.21 |
| Industrial (`industrial`) | 10 | 0.20 | 9 | 0.12 | 1.67 |
| Japandi (`japandi`) | 10 | 0.26 | 9 | 0.12 | 2.20 |
| Mediterranean (`mediterranean`) | 10 | 0.20 | 9 | 0.12 | 1.70 |
| Mid-century modern (`mid-century-modern`) | 10 | 0.24 | 9 | 0.12 | 2.04 |
| Minimalist (`minimalist`) | 10 | 0.33 | 9 | 0.12 | 2.76 |
| Modern / contemporary (`modern`) | 9 | 0.24 | 8 | 0.08 | 2.97 |
| Retro (sixties and seventies) (`retro`) | 10 | 0.28 | 9 | 0.12 | 2.30 |
| Rustic (`rustic`) | 8 | 0.25 | 7 | 0.10 | 2.61 |
| Scandinavian (`scandinavian`) | 10 | 0.33 | 9 | 0.12 | 2.76 |
| Traditional (`traditional`) | 10 | 0.38 | 9 | 0.12 | 3.13 |
| Transitional (`transitional`) | 9 | 0.19 | 9 | 0.12 | 1.55 |

| Case | Layouts | Pairs | Mean distance | Noise |
|---|---:|---:|---:|---:|
| bedroom-rect--calm-guest-room | 17 | 136 | 0.16 | 0.04 |
| bedroom-rect--keeping-the-bed | 17 | 136 | 0.10 | 0.06 |
| dining-rect--everyday-dining | 16 | 120 | 0.31 | 0.00 |
| dining-rect--keeping-the-table | 16 | 120 | 0.31 | 0.40 |
| living-dining-open--dinner-party-hosts | 15 | 105 | 0.56 | 0.42 |
| living-narrow--game-night | 16 | 120 | 0.53 | – |
| living-narrow--long-and-lean | 17 | 136 | 0.54 | 0.12 |
| living-rect--family-movie-nights | 16 | 120 | 0.53 | 0.01 |
| living-rect--keeping-the-sofa | 17 | 136 | 0.39 | 0.03 |
| office-small--video-calls | 17 | 136 | 0.11 | 0.00 |

### Layouts left out

- living-rect--family-movie-nights, `art-deco`: invalid layout
- living-dining-open--dinner-party-hosts, `eclectic-bohemian`: invalid layout
- living-dining-open--dinner-party-hosts, `modern`: invalid layout
- dining-rect--everyday-dining, `rustic`: invalid layout
- dining-rect--keeping-the-table, `rustic`: invalid layout
- living-narrow--game-night, `transitional`: invalid layout
- living-narrow--game-night, `noise`: invalid layout

## Blind judge

| Judge | Seed | Status | Cases | Correct | Share | Expected by chance | p | Labels |
|---|---:|---|---:|---:|---:|---:|---:|---|
| claude-code:claude-opus-5-5 | 1 | completed | 9 | 18 of 27 | 0.67 | 9.00 | 0.0048 | `art-deco`, `classical-symmetry`, `none` (3 of 17) |
| claude-code:claude-opus-5-5 | 1 | completed | 10 | 20 of 30 | 0.67 | 10.00 | 0.0031 | `classical-symmetry`, `farmhouse`, `none` (3 of 17) |
| claude-code:claude-opus-5-5 | 1 | completed | 10 | 24 of 30 | 0.80 | 10.00 | 0.0001 | `classical-symmetry`, `industrial`, `none` (3 of 17) |
| claude-code:claude-opus-5-5 | 1 | completed | 10 | 26 of 30 | 0.87 | 10.00 | 0.0000 | `classical-symmetry`, `mediterranean`, `none` (3 of 17) |
| claude-code:claude-opus-5-5 | 1 | completed | 10 | 28 of 30 | 0.93 | 10.00 | 0.0000 | `classical-symmetry`, `minimalist`, `none` (3 of 17) |
| claude-code:claude-opus-5-5 | 1 | completed | 10 | 21 of 30 | 0.70 | 10.00 | 0.0013 | `classical-symmetry`, `traditional`, `none` (3 of 17) |
| claude-code:claude-opus-5-5 | 1 | completed | 10 | 27 of 30 | 0.90 | 10.00 | 0.0000 | `coastal`, `japandi`, `none` (3 of 17) |
| claude-code:claude-opus-5-5 | 1 | completed | 9 | 25 of 27 | 0.93 | 9.00 | 0.0000 | `eclectic-bohemian`, `modern`, `none` (3 of 17) |
| claude-code:claude-opus-5-5 | 1 | completed | 7 | 21 of 21 | 1.00 | 7.00 | 0.0000 | `eclectic-bohemian`, `rustic`, `none` (3 of 17) |
| claude-code:claude-opus-5-5 | 1 | completed | 8 | 22 of 24 | 0.92 | 8.00 | 0.0000 | `eclectic-bohemian`, `transitional`, `none` (3 of 17) |
| claude-code:claude-opus-5-5 | 1 | completed | 10 | 28 of 30 | 0.93 | 10.00 | 0.0000 | `japandi`, `scandinavian`, `none` (3 of 17) |
| claude-code:claude-opus-5-5 | 1 | completed | 10 | 24 of 30 | 0.80 | 10.00 | 0.0001 | `mid-century-modern`, `retro`, `none` (3 of 17) |

Chance is a uniform random permutation per case of the labels that result judged: one correct label per case expected, and p the exact upper tail of the number of fixed points summed over the cases, for that many labels. A subset of a run's profiles (`eval judge --profiles`) is its own result, against its own chance.

### claude-code:claude-opus-5-5, seed 1 on `art-deco`, `classical-symmetry`, `none`: where the correct labels came from

| Label | Correct | Cases |
|---|---:|---:|
| `art-deco` | 5 | 9 |
| `classical-symmetry` | 5 | 9 |
| `none` | 8 | 9 |

- living-rect--family-movie-nights by claude-code:claude-fable-5-2: Skipped: no valid layout for art-deco (invalid layout); the judge needs one for each of the 3 profiles judged.

### claude-code:claude-opus-5-5, seed 1 on `classical-symmetry`, `farmhouse`, `none`: where the correct labels came from

| Label | Correct | Cases |
|---|---:|---:|
| `classical-symmetry` | 8 | 10 |
| `farmhouse` | 7 | 10 |
| `none` | 5 | 10 |

### claude-code:claude-opus-5-5, seed 1 on `classical-symmetry`, `industrial`, `none`: where the correct labels came from

| Label | Correct | Cases |
|---|---:|---:|
| `classical-symmetry` | 7 | 10 |
| `industrial` | 7 | 10 |
| `none` | 10 | 10 |

### claude-code:claude-opus-5-5, seed 1 on `classical-symmetry`, `mediterranean`, `none`: where the correct labels came from

| Label | Correct | Cases |
|---|---:|---:|
| `classical-symmetry` | 10 | 10 |
| `mediterranean` | 8 | 10 |
| `none` | 8 | 10 |

### claude-code:claude-opus-5-5, seed 1 on `classical-symmetry`, `minimalist`, `none`: where the correct labels came from

| Label | Correct | Cases |
|---|---:|---:|
| `classical-symmetry` | 9 | 10 |
| `minimalist` | 10 | 10 |
| `none` | 9 | 10 |

### claude-code:claude-opus-5-5, seed 1 on `classical-symmetry`, `traditional`, `none`: where the correct labels came from

| Label | Correct | Cases |
|---|---:|---:|
| `classical-symmetry` | 7 | 10 |
| `traditional` | 7 | 10 |
| `none` | 7 | 10 |

### claude-code:claude-opus-5-5, seed 1 on `coastal`, `japandi`, `none`: where the correct labels came from

| Label | Correct | Cases |
|---|---:|---:|
| `coastal` | 9 | 10 |
| `japandi` | 9 | 10 |
| `none` | 9 | 10 |

### claude-code:claude-opus-5-5, seed 1 on `eclectic-bohemian`, `modern`, `none`: where the correct labels came from

| Label | Correct | Cases |
|---|---:|---:|
| `eclectic-bohemian` | 9 | 9 |
| `modern` | 8 | 9 |
| `none` | 8 | 9 |

- living-dining-open--dinner-party-hosts by claude-code:claude-fable-5-2: Skipped: no valid layout for eclectic-bohemian (invalid layout), modern (invalid layout); the judge needs one for each of the 3 profiles judged.

### claude-code:claude-opus-5-5, seed 1 on `eclectic-bohemian`, `rustic`, `none`: where the correct labels came from

| Label | Correct | Cases |
|---|---:|---:|
| `eclectic-bohemian` | 7 | 7 |
| `rustic` | 7 | 7 |
| `none` | 7 | 7 |

- dining-rect--everyday-dining by claude-code:claude-fable-5-2: Skipped: no valid layout for rustic (invalid layout); the judge needs one for each of the 3 profiles judged.
- dining-rect--keeping-the-table by claude-code:claude-fable-5-2: Skipped: no valid layout for rustic (invalid layout); the judge needs one for each of the 3 profiles judged.
- living-dining-open--dinner-party-hosts by claude-code:claude-fable-5-2: Skipped: no valid layout for eclectic-bohemian (invalid layout); the judge needs one for each of the 3 profiles judged.

### claude-code:claude-opus-5-5, seed 1 on `eclectic-bohemian`, `transitional`, `none`: where the correct labels came from

| Label | Correct | Cases |
|---|---:|---:|
| `eclectic-bohemian` | 8 | 8 |
| `transitional` | 7 | 8 |
| `none` | 7 | 8 |

- living-dining-open--dinner-party-hosts by claude-code:claude-fable-5-2: Skipped: no valid layout for eclectic-bohemian (invalid layout); the judge needs one for each of the 3 profiles judged.
- living-narrow--game-night by claude-code:claude-fable-5-2: Skipped: no valid layout for transitional (invalid layout); the judge needs one for each of the 3 profiles judged.

### claude-code:claude-opus-5-5, seed 1 on `japandi`, `scandinavian`, `none`: where the correct labels came from

| Label | Correct | Cases |
|---|---:|---:|
| `japandi` | 9 | 10 |
| `scandinavian` | 10 | 10 |
| `none` | 9 | 10 |

### claude-code:claude-opus-5-5, seed 1 on `mid-century-modern`, `retro`, `none`: where the correct labels came from

| Label | Correct | Cases |
|---|---:|---:|
| `mid-century-modern` | 7 | 10 |
| `retro` | 8 | 10 |
| `none` | 9 | 10 |
