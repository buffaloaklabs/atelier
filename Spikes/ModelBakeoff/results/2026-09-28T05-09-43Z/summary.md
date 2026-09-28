# Model bake-off — 2026-09-28T05:20:16Z

10 trials per case.

| Contender | Case | Mean score | All checks passed | Errors | Median latency (s) | Mean tokens in/out/reasoning |
|---|---|---|---|---|---|---|
| pcc-default | placement | 0.65 | 1/10 | 0 | 2.37 | 615/159/0 |
| pcc-default | planReading | 1.00 | 10/10 | 0 | 1.11 | 515/36/0 |
| pcc-default | critique | 0.10 | 1/10 | 0 | 1.83 | 1403/93/0 |
| pcc-default | editParse | 1.00 | 10/10 | 0 | 1.38 | 696/67/0 |
| pcc-deep | placement | 0.00 | 0/10 | 10 | 0.00 | 0/0/0 |
| pcc-deep | planReading | 1.00 | 10/10 | 0 | 4.04 | 524/389/1 |
| pcc-deep | critique | 0.20 | 2/10 | 8 | 39.16 | 1423/4147/1 |
| pcc-deep | editParse | 1.00 | 10/10 | 0 | 2.67 | 705/317/1 |

## Pass rate per check

| Contender | Case | Check | Passed |
|---|---|---|---|
| pcc-default | placement | facesTV | 10/10 |
| pcc-default | placement | insideRoom | 9/10 |
| pcc-default | placement | viewingInRange | 1/10 |
| pcc-default | placement | centeredOnTV | 8/10 |
| pcc-default | placement | doorClear | 10/10 |
| pcc-default | placement | claimAccurate | 1/10 |
| pcc-default | planReading | doorWall | 10/10 |
| pcc-default | planReading | sofaWall | 10/10 |
| pcc-default | planReading | labels | 10/10 |
| pcc-default | critique | rule | 1/10 |
| pcc-default | editParse | kind | 10/10 |
| pcc-default | editParse | target | 9/9 |
| pcc-default | editParse | reference | 4/4 |
| pcc-default | editParse | direction | 3/3 |
| pcc-default | editParse | distance | 3/3 |
| pcc-default | editParse | degrees | 1/1 |
| pcc-default | editParse | newItemType | 1/1 |
| pcc-default | editParse | faceTarget | 1/1 |
| pcc-deep | planReading | doorWall | 10/10 |
| pcc-deep | planReading | sofaWall | 10/10 |
| pcc-deep | planReading | labels | 10/10 |
| pcc-deep | critique | rule | 2/2 |
| pcc-deep | editParse | kind | 10/10 |
| pcc-deep | editParse | target | 9/9 |
| pcc-deep | editParse | reference | 4/4 |
| pcc-deep | editParse | direction | 3/3 |
| pcc-deep | editParse | distance | 3/3 |
| pcc-deep | editParse | degrees | 1/1 |
| pcc-deep | editParse | newItemType | 1/1 |
| pcc-deep | editParse | faceTarget | 1/1 |
