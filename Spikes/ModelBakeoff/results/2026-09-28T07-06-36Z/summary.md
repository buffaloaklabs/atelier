# Model bake-off — 2026-09-28T07:11:47Z

10 trials per case.

| Contender | Case | Mean score | All checks passed | Errors | Median latency (s) | Mean tokens in/out/reasoning |
|---|---|---|---|---|---|---|
| pcc-default | placement | 0.58 | 1/10 | 0 | 2.44 | 615/167/0 |
| pcc-default | planReading | 1.00 | 10/10 | 0 | 1.10 | 515/36/0 |
| pcc-default | critique | 0.10 | 1/10 | 0 | 1.95 | 1403/138/0 |
| pcc-default | editParse | 1.00 | 10/10 | 0 | 1.40 | 696/67/0 |
| claude-code-opus-5-5 | placement | 1.00 | 10/10 | 0 | 6.06 | 1610/487/208 |
| claude-code-opus-5-5 | planReading | 1.00 | 10/10 | 0 | 3.56 | 1605/123/4 |
| claude-code-opus-5-5 | critique | 1.00 | 10/10 | 0 | 6.82 | 2298/494/247 |
| claude-code-opus-5-5 | editParse | 0.95 | 9/10 | 0 | 4.22 | 1679/263/36 |
| claude-code-sonnet-5 | placement | 1.00 | 10/10 | 0 | 10.43 | 1648/1055/815 |
| claude-code-sonnet-5 | planReading | 1.00 | 10/10 | 0 | 3.25 | 1643/126/7 |
| claude-code-sonnet-5 | critique | 1.00 | 10/10 | 0 | 13.83 | 2336/1378/1170 |
| claude-code-sonnet-5 | editParse | 1.00 | 10/10 | 0 | 3.77 | 1717/250/22 |
| codex-gpt-6-astra | placement | 1.00 | 10/10 | 0 | 8.88 | 6162/160/77 |
| codex-gpt-6-astra | planReading | 1.00 | 10/10 | 0 | 4.66 | 6342/33/0 |
| codex-gpt-6-astra | critique | 1.00 | 10/10 | 0 | 8.40 | 6733/150/61 |
| codex-gpt-6-astra | editParse | 0.95 | 9/10 | 0 | 5.71 | 6215/89/34 |

## Pass rate per check

| Contender | Case | Check | Passed |
|---|---|---|---|
| pcc-default | placement | facesTV | 9/10 |
| pcc-default | placement | insideRoom | 9/10 |
| pcc-default | placement | viewingInRange | 1/10 |
| pcc-default | placement | centeredOnTV | 6/10 |
| pcc-default | placement | doorClear | 9/10 |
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
| claude-code-opus-5-5 | placement | facesTV | 10/10 |
| claude-code-opus-5-5 | placement | insideRoom | 10/10 |
| claude-code-opus-5-5 | placement | viewingInRange | 10/10 |
| claude-code-opus-5-5 | placement | centeredOnTV | 10/10 |
| claude-code-opus-5-5 | placement | doorClear | 10/10 |
| claude-code-opus-5-5 | placement | claimAccurate | 10/10 |
| claude-code-opus-5-5 | planReading | doorWall | 10/10 |
| claude-code-opus-5-5 | planReading | sofaWall | 10/10 |
| claude-code-opus-5-5 | planReading | labels | 10/10 |
| claude-code-opus-5-5 | critique | rule | 10/10 |
| claude-code-opus-5-5 | editParse | kind | 9/10 |
| claude-code-opus-5-5 | editParse | target | 9/9 |
| claude-code-opus-5-5 | editParse | degrees | 1/1 |
| claude-code-opus-5-5 | editParse | reference | 4/4 |
| claude-code-opus-5-5 | editParse | direction | 3/3 |
| claude-code-opus-5-5 | editParse | distance | 3/3 |
| claude-code-opus-5-5 | editParse | newItemType | 1/1 |
| claude-code-opus-5-5 | editParse | faceTarget | 1/1 |
| claude-code-sonnet-5 | placement | facesTV | 10/10 |
| claude-code-sonnet-5 | placement | insideRoom | 10/10 |
| claude-code-sonnet-5 | placement | viewingInRange | 10/10 |
| claude-code-sonnet-5 | placement | centeredOnTV | 10/10 |
| claude-code-sonnet-5 | placement | doorClear | 10/10 |
| claude-code-sonnet-5 | placement | claimAccurate | 10/10 |
| claude-code-sonnet-5 | planReading | doorWall | 10/10 |
| claude-code-sonnet-5 | planReading | sofaWall | 10/10 |
| claude-code-sonnet-5 | planReading | labels | 10/10 |
| claude-code-sonnet-5 | critique | rule | 10/10 |
| claude-code-sonnet-5 | editParse | kind | 10/10 |
| claude-code-sonnet-5 | editParse | target | 9/9 |
| claude-code-sonnet-5 | editParse | reference | 4/4 |
| claude-code-sonnet-5 | editParse | direction | 3/3 |
| claude-code-sonnet-5 | editParse | distance | 3/3 |
| claude-code-sonnet-5 | editParse | degrees | 1/1 |
| claude-code-sonnet-5 | editParse | newItemType | 1/1 |
| claude-code-sonnet-5 | editParse | faceTarget | 1/1 |
| codex-gpt-6-astra | placement | facesTV | 10/10 |
| codex-gpt-6-astra | placement | insideRoom | 10/10 |
| codex-gpt-6-astra | placement | viewingInRange | 10/10 |
| codex-gpt-6-astra | placement | centeredOnTV | 10/10 |
| codex-gpt-6-astra | placement | doorClear | 10/10 |
| codex-gpt-6-astra | placement | claimAccurate | 10/10 |
| codex-gpt-6-astra | planReading | doorWall | 10/10 |
| codex-gpt-6-astra | planReading | sofaWall | 10/10 |
| codex-gpt-6-astra | planReading | labels | 10/10 |
| codex-gpt-6-astra | critique | rule | 10/10 |
| codex-gpt-6-astra | editParse | kind | 9/10 |
| codex-gpt-6-astra | editParse | target | 9/9 |
| codex-gpt-6-astra | editParse | reference | 4/4 |
| codex-gpt-6-astra | editParse | direction | 3/3 |
| codex-gpt-6-astra | editParse | distance | 3/3 |
| codex-gpt-6-astra | editParse | degrees | 1/1 |
| codex-gpt-6-astra | editParse | newItemType | 1/1 |
| codex-gpt-6-astra | editParse | faceTarget | 1/1 |
