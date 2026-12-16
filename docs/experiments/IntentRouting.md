# When should the bar offer a command?

Type “Bring up Safari” in Review. The bar can suggest **Open Safari**. Choose the suggestion to edit the draft, or press Return on the original to ask the selected planner. Changing the draft never runs an action. When the bar knows the planner needs setup, Return preserves the original and offers an editable command or a choice of built-ins.

## Design

1. [Parse explicit commands](../../Sources/Flight/Command.swift) first. Arithmetic, Stop and literal typing bypass the planner. Typed content keeps its original case, punctuation and internal spacing.
2. [Match draft suggestions](../../Sources/Flight/CommandSuggestion.swift) for short, ordinary typed requests. Separate the app name, direction, visible caption or search phrase from the request. Match the surrounding words against known patterns. Decline an ambiguous pattern and reparse the edited command to verify the action and its argument. A quoted caption keeps its original spelling, spacing and punctuation.
3. [Show one editable choice](../../Sources/Bellyflop/CommandBar.swift). Guide suppresses controls. Partial speech, Live replies, OCR and model output cannot fill the bar through this path. No examples are collected from the user.
4. [Run the usual checks](../../Sources/Flight/Runner.swift) on submission. The optional action classifier can block or ask for review. Its permission is separate from the planner's. A label miss in Guide can use a configured planner.

An earlier experiment used [nearest-neighbor classification](https://scikit-learn.org/stable/modules/neighbors.html#nearest-neighbors-classification) because the examples are small enough to inspect and replay. [Larson et al.](https://aclanthology.org/D19-1131/) and their [open evaluation code](https://github.com/clinc/oos-eval) informed the separate checks for unsupported requests. Bellyflop uses original synthetic requests. No corpus or model weights from that work ship in the app.

## Evidence and limits

Run `Scripts/benchmark-intents.sh` from the repository root with Swift 6 on macOS. It compiles Flight in release mode, checks arguments and refusals, and times warm draft computation. It sends no events. The timing excludes the 85 ms pause during typing, rendering, system access and inference.

Two independent sets were frozen before testing [f1b30f1](https://github.com/tannerfaust/Bellyflop/commit/f1b30f17131ced1ed85ad487ba67be4ab72d9b9a). Neither was a sample of actual usage.

| Set | Correct drafts | Wrong drafts | No draft on supported input | False offers on unrelated input |
| --- | ---: | ---: | ---: | ---: |
| Workflow | 35/58 | 0 | 23 | 0/100 |
| Variation | 13/48 | 1 | 34 | 0/72 |

The wrong draft retained “the word” in a search. A separate existing launch rule treated a condition as part of an app name. Both cases prompted fixes. The [290 rows](intents.json) now serve as regression data, including 12 direct controls. Keep future evaluation families separate.

A separate development comparison kept argument handling fixed. Exact normalized examples matched 33 of 68 paraphrases. Similarity matched 36. Both declined all 112 unrelated requests. The three gains came from two patterns. Similarity also misread repeated words and page amounts in later probes, so the bar rejects those cases. The current matcher uses explicit patterns. Compare verified outcomes on unfamiliar tasks before expanding its role.

## How often did unfamiliar requests work?

At [0555f73](https://github.com/tannerfaust/Bellyflop/tree/0555f73a547639ebfe1b478520ac7940ec98a043), the development replay matched 103 of 106 paraphrases, declined 172 unrelated requests and kept 12 direct controls. These examples had informed implementation.

A separate evaluator froze 84 synthetic prompts before trying the integrated bar in Review with Text enabled, a simulated desktop and no planner. All 12 explicit commands completed. Of 40 new paraphrases without a planner, one completed directly and eight more completed after accepting an exact edit. Fourteen required selecting a generic command or entering arguments by hand. These manual recoveries are excluded from the nine successes. Two of 28 rejection cases caused an unintended launch attempt. The four remaining prompts required a planner. With Screen Off, the default, 11 of the 52 local tasks completed directly, six more with exact edits and eight more with manual recovery.

The second evaluation measures end results and actual arguments, including failures. It uses simulated effects and one author. Neither evaluation estimates success rates on real desktops.

On the same development set, the stricter local Find rules matched 102/106, declined all 172 unrelated requests and preserved the 12 controls. They pass over some unquoted phrases to avoid searching for descriptions like “spelling mistakes”. Quote the exact phrase or use `Find:`.

In a separate 64-request simulation at [cd44d8b](https://github.com/tannerfaust/Bellyflop/tree/cd44d8bb13b284aa6cefd9cf0d06c8bcbb367eaa), 19 of 48 local tasks completed directly and five after accepting the exact suggestion. Three more needed a menu choice and 16 needed the user to retype an argument. Five remained incomplete. The simulator knew the right choice. Of 16 control requests, three triggered unnecessary lookups, including one attempt to use an unavailable planner.

A new 32-task simulation at [8f0734f](https://github.com/tannerfaust/Bellyflop/tree/8f0734f0726cb2cf3020c620a883e2c8752ec352) completed 10 directly, one with an exact edit, one with a prefilled choice and 17 with retyping. Three typing reviews were declined. The older [5a619dc](https://github.com/tannerfaust/Bellyflop/tree/5a619dc71ae16d070307af549b2f6d8c599801fd) finished 22 of the same tasks, 13 without retyping. One unquoted two-word search now needs manual entry. Ten controls and six correction or cancellation episodes were scored separately.

## Reuse selected words

Two independent simulated Type and Find samples at [f943b03](https://github.com/tannerfaust/Bellyflop/tree/f943b03ce03ca8b88c91d31c25e751991f9dc5d1) completed 53/54 tasks, the same as bed2b34. Selecting words replaced all 33 manual re-entries (337 UTF-8 bytes). One multiline payload was rejected. All 26 negative controls stayed local. Both runs took 238 actions on successful tasks when a selection or a re-entry counted as one action. These are scripted selections with known intended spans. They do not measure how often people discover this shortcut.

A separate 70-task development comparison for quoted text found 11 exact suggestions with the old rules, 10 with retrieval and 50 with the revised grammar. On 154 deliberately difficult negatives those approaches offered 27, 4 and 0 unwanted edits respectively. The new grammar checks a single quoted span and the destination. It declines some formula-like, numeric and credential-like values. It cannot reliably detect sensitive data. Direct commands retain their normal semantics.

The offscreen [command bar tests](../../Tests/BellyflopTests/CommandBarTests.swift) cover a second issue. Native Undo could update the visible text while the binding kept the discarded command. The bar checks the [Undo manager notification](https://developer.apple.com/documentation/foundation/nsnotification/name-swift.struct/nsundomanagerdidundochange) against the active field and calls [didChangeText()](https://developer.apple.com/documentation/appkit/nstextview/didchangetext%28%29) for an unreported change. Updating the binding directly cleared Redo during testing. Return and Send also compare visible bytes against the current draft when the editor is active.
