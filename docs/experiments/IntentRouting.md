# When should the bar offer a command?

Type “Bring up Safari” in Review. The bar can suggest **Open Safari**. Choose the suggestion to edit the draft, or press Return on the original to ask the selected planner. Changing the draft never runs an action. This distinction matters when a model or API key is missing.

## Design

1. [Parse explicit commands](../../Sources/Flight/Command.swift) first. Arithmetic, Stop and literal typing bypass the planner. Typed content keeps its original case, punctuation and internal spacing.
2. [Rank draft suggestions](../../Sources/Flight/CommandSuggestion.swift) only for short, ordinary typed requests. Identify the app, direction, label or local search span. Compare word and adjacent-word sets with labeled examples using the Sørensen–Dice coefficient. Each class takes its best match. Require a score of at least 0.78 and a lead of at least 0.12 over the runner-up. These are heuristic similarity cutoffs, not probabilities. An unrelated example can win. Reject uncertain spans and reparse the candidate to verify the intended action and argument.
3. [Show one editable choice](../../Sources/Bellyflop/CommandBar.swift). Guide suppresses controls. Partial speech, Live replies, OCR and model output cannot fill the bar through this path. No examples are collected from the user.
4. [Run the usual checks](../../Sources/Flight/Runner.swift) on submission. The optional action classifier can block or ask for review. Its permission is separate from the planner's. A label miss in Guide can still need a model.

We used [nearest-neighbor classification](https://scikit-learn.org/stable/modules/neighbors.html#nearest-neighbors-classification) because the examples are small enough to inspect and replay. [Larson et al.](https://aclanthology.org/D19-1131/) and their [open evaluation code](https://github.com/clinc/oos-eval) informed the separate checks for unsupported requests. Bellyflop uses original synthetic requests. No corpus or model weights from that work ship in the app.

## Evidence and limits

Run `Scripts/benchmark-intents.sh` from the repository root with Swift 6 on macOS. It compiles Flight in release mode, checks arguments and refusals, and times warm draft computation. It sends no events. The timing excludes the 85 ms pause during typing, rendering, system access and inference.

Two independent sets were frozen before testing [f1b30f1](https://github.com/tannerfaust/Bellyflop/commit/f1b30f17131ced1ed85ad487ba67be4ab72d9b9a). Neither was a sample of actual usage.

| Set | Correct drafts | Wrong drafts | No draft on supported input | False offers on unrelated input |
| --- | ---: | ---: | ---: | ---: |
| Workflow | 35/58 | 0 | 23 | 0/100 |
| Variation | 13/48 | 1 | 34 | 0/72 |

The wrong draft retained “the word” in a search. A separate existing launch rule treated a condition as part of an app name. Both cases prompted fixes. The [290 rows](intents.json) now serve as regression data, including 12 direct controls. Keep future evaluation families separate.

A separate development comparison kept argument handling fixed. Exact normalized examples matched 33 of 68 paraphrases. Similarity matched 36. Both declined all 112 unrelated requests. The three gains came from two patterns. Similarity also misread repeated words and page amounts in later probes, so the bar rejects those cases. Keep this classifier advisory. Compare verified outcomes on unfamiliar tasks before expanding its role.
