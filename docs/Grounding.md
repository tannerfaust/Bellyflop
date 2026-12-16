# OCR label resolution

[`LabelMap`](../Sources/Flight/Command.swift) returns only full-line matches when any exist. Matching ignores case, diacritics and selected edge punctuation. `Résumé` and `RESUME!` collide. The ellipsis in `Resume…` matters. Click requires a unique full match and approval.

With no full match, Guide looks for a prefix at the start of the line or any [Foundation word](https://developer.apple.com/documentation/foundation/nsstring/enumerationoptions/bywords). `File` finds `New File` and skips `Profile`. Queries starting with a symbol can match anywhere. Multiple candidates stop locally. A miss can invoke the Guide planner under existing sharing consent.

Prefixes still match `File` in `Files` and `Ready` in `Not ready`. Word segmentation [varies by script](https://www.unicode.org/reports/tr29/#Word_Boundaries). Each match points at the OCR line centre.

## Synthetic replay

Run `swift test -j 2 --filter LabelResolutionTests`. For the baseline, add only [the test file](../Tests/FlightTests/LabelResolutionTests.swift) to `a7cd427`. Each check compares the ordered centres or requires zero candidates. Swift 6.4.2 on Apple silicon produced these results.

| Correct candidate lists | Base | Updated |
| --- | ---: | ---: |
| Guide, no target | 2/16 | 16/16 |
| Guide, partial match | 20/20 | 20/20 |
| Guide, four distractors in both orders | 0/8 | 8/8 |
| Guide, duplicates and full matches | 3/3 | 3/3 |
| Click lookup, same cases | 47/47 | 47/47 |

A separate simulated Guide test reached the sharing prompt for `Point to File` on `Profile` alone. The baseline marked `Profile`. These tests use supplied text and simulated actions. OCR accuracy and actual click positions remain unmeasured.

## Changes after approval

Clicks must still belong to the observation that was approved. For a single left click at an exact text-only OCR centre, the final pixel check covers the original line box as well as the centre. Repeated centres or boxes clipped at the strip edge stop the click. [Synthetic regressions](../Tests/DesktopTests/OCRClickTests.swift) cover both ends of a long label and an identical second observation.

In 152 synthetic trials including deliberate edge cases, missed changes fell from 69 to 28. Unnecessary stops rose from 0 to 8. The 28 ordinary cases included 14 changed labels and 14 unchanged ones, all handled correctly. Faint changes, additions beyond the box and coordinates away from the text centre can still escape detection. A merged box can stop a valid click.

## Proposed visual checks

* Compare line centres with [Vision range boxes](https://developer.apple.com/documentation/vision/recognizing-text-in-images) on rendered menus. Measure point hits separately for text and icons. On [ScreenSpot](https://aclanthology.org/2024.acl-long.505/), [ShowUI, table 2](https://openaccess.thecvf.com/content/CVPR2025/papers/Lin_ShowUI_One_Vision-Language-Action_Model_for_GUI_Visual_Agent_CVPR_2025_paper.pdf) reports 76.3% for desktop text and 61.1% for icons.
* For icon guidance, evaluate [Eyes-4B](https://github.com/deskmind-ai/eyes) with in-memory images. Its MLX server expects a local PNG path. Its [model card](https://huggingface.co/deskmind/eyes-4b) lists Apache-2.0 weights and flags [unconfirmed training data terms](https://github.com/showlab/ShowUI/issues/104). No model was installed or tested here.
