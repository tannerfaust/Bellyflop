# Verification

## Local checks

Run from the project root with Xcode selected.

| Command | Purpose |
| --- | --- |
| `swift test` | Swift Testing suites with simulated input, provider fixtures, rendered screens and Apple Vision OCR |
| `xcrun swift-format lint --strict -r Sources Tests` | Swift style checks |
| `Scripts/build.sh` | Release build, verified whisper.cpp source download, static speech helper, ad hoc signing and bundle verification |
| `Scripts/package.sh` | ZIP, extraction check, home-path scan, dependency audit and SHA-256 file in `.build/distribution` |
| `Scripts/test-silent.sh` | Generate speech into temporary WAV files and replay five commands through Whisper, review and a simulated editor. Requires a built helper and Whisper Base. No microphone, audio playback, screen capture or real app input. |
| `BELLYFLOP_FIELD=1 Scripts/test-silent.sh desktop` | [Real disposable pad](../Scripts/Field/README.md#silent-desktop-check) with generated Whisper input and muted local screen observation. Posts input and captures the display. |
| `Scripts/test-all.sh` | Command bar, Whisper, temporary installer downloads, Keychain and local planner checks in a logged-in session |
| `Scripts/test-live.sh model` | Local Gemma on generated audio, changing images and a spoken action, without desktop or microphone access |
| `Scripts/test-live.sh microphone` | Plays a question through speakers, captures it with a real microphone and pairs it with a generated image |
| `BELLYFLOP_FIELD=1 Scripts/test-live.sh desktop` | **Real desktop input, screen capture and microphone** in a separate disposable pad. [Read setup and safety notes first](../Scripts/Field/README.md). |

For `Scripts/test-all.sh`, install the managed Qwen3.5 2B model and Whisper Base, ensure the Samantha system voice is available, then quit the app. The script uses port 21438, temporarily writes an isolated test Keychain entry, downloads fresh test copies of the two installer assets and transcribes a generated WAV. It does not use the microphone. Allow roughly 1 GB of additional temporary disk space.

The app executable also supports dry runs and UI snapshots.

```sh
app=.build/Bellyflop.app/Contents/MacOS/Bellyflop
"$app" --preview 'Open Calculator'
"$app" --smoke-test
"$app" --check-local
"$app" --render .build/previews
```

## Live test setup

For local Live tests, install the model on Apple silicon via **Live → Install**. The CLI offers `--install-live` and `--repair-live`. Run each command separately. The hardware checks require an existing microphone grant on the test host and audible output through speakers. For desktop tests, keep the display free of sensitive content and leave the pointer still. The tests never change permissions.

For additional installer coverage, set `BELLYFLOP_RUNTIME_FIXTURE` to a local copy of the pinned [llama.cpp macOS arm64 archive](https://github.com/ggml-org/llama.cpp/releases/download/b13327/llama-b13327-bin-macos-arm64.tar.gz) when running `swift test`. The test verifies the archive, extracts it in a temporary directory and checks the runtime manifest.

## Live reliability checks · 15 December 2026

[LiveProofTests](../Tests/BellyflopTests/LiveProofTests.swift) ran offline with Gemma 4 E2B on Apple silicon. The test uses synthesized English speech and generated JPEGs. No microphone, display capture or paid API was involved.

With the opt-ins for the two temporary downloads, pinned runtime, Keychain, Whisper and local Gemma enabled, one serial run passed 318 of 322 checks. The acoustic test and three [desktop tests](../Scripts/Field/README.md) stayed disabled. Earlier hardware observations below cover an older build.

- **Question and current image.** Starting from gray 52, identical audio in each pair asked for the latest number, color or word. One blue 27 image appeared under two different questions. All six answers matched (64, OX, blue, UP, red, 27) with empty history. This small check borrows the [paired image idea from VQA v2](https://arxiv.org/abs/1612.00837). It does not measure general accuracy.
- **A change that disappeared.** The timed replay showed 61, switched to 83 at 480 ms, then returned to 61 at 960 ms, before the first preview. Local Guide identified 83 at the end of the question. The replay feeds JPEGs directly to the stream. Physical capture can miss a change this short.
- **Choosing a moment.** In one trial the model selected the right image six times but read the wrong number twice. Rereading the selected image alone gave ten correct time selections and ten exact answers across six number, two color and two word questions. The combined reads took 3.50–3.75 s per question in that run, excluding model startup. These cases use generated cards, a synthetic voice and empty dialogue history.
- **Drawing targets.** In a [rendered test](../Tests/DesktopTests/LiveScreenTests.swift) a button label changed from Drop to Erase. A pointer, surrounding box, line and grouped drawing were rejected. A pointer at a separate unchanged button passed. No real display or input events were used.
- **Speech in progress.** The original replay started a preview after the supplied speech ended. With [the scheduling fix](../Sources/Bellyflop/LocalStream.swift), one rerun produced two callbacks during speech, one with no answer and one naming 83. The final answer was 83. The test checks early delivery separately from final content.
- **Interruptions.** Synthetic tests exercise [late predictions](../Tests/BellyflopTests/LiveCorrectionTests.swift), [Google turn boundaries](../Tests/BellyflopTests/LiveRequestTests.swift) and [microphone readiness](../Tests/BellyflopTests/LiveStatusTests.swift). The last installed-app edit attempt lost focus before a verified approval. The [desktop batch](../Tests/BellyflopTests/FieldBatchTests.swift) now stops after an interruption. A fresh physical run remains outstanding.

## 0.2.0 · Live

The 15 December 2026 run used an M2 Pro Mac with 16 GB, macOS 27.0.1, Xcode 27.2 and Swift 6.4.2. Results are observations on this hardware. Speech came from synthesized English prompts. Accuracy and timing vary with the model, room, display and device.

| Path | Observation |
| --- | --- |
| Swift Testing | 220 checks across separate runs including opt-ins. Flight 69, Desktop 45, Voice 40, Providers 27 and app 39. The first 214 ran together in debug and optimized builds. Two model checks, one acoustic test and three Live field tests ran separately. |
| Local model | Four combinations of two audio questions and two images returned the matching color or number. A 7.92 s replay produced four early updates. The final answer used the changed number, 83. |
| Physical microphone | A speaker played a question about a blue button. The mic supplied 53 full 60 ms packets. The local model recognized the question and answered blue. |
| Desktop control | The separate pad received the exact Unicode string, a left keypress, a scroll, a drag and a click. A stale red frame failed validation after the marker turned green. Idle frames and capture shutdown were checked. A repeat missed a change to the colored card. Independent image and video reads sometimes showed different colors under identical settings. The stream now signals changes and the image API supplies the pixels. A separate exercise checks 18 alternating cards. With the stream deliberately frozen after the first JPEG, the new path recovered the green marker and rejected the prior red target. |
| Spoken edit | A live spoken instruction produced one typing proposal. The test approved only a matching request for the literal word `hello` in the pinned pad. The pad confirmed receipt. |
| Silent observation | Guide started muted. It identified the change to 83 on the real display without a typed or spoken question. |
| Live voice and display | The pad changed from 61 to 83 during speech. The app returned an update before the voice stopped, then answered 83. A typed question while muted, microphone resume and double Escape were checked. |
| Installed app | Separately verified a locally development-signed installation with all three grants active. The bar displayed 83 during the spoken question and after it finished. For the spoken edit, the field was empty before **Allow once** and contained `hello` afterward. Muting and double Escape worked. |
| Repeatability | On a separate acoustic run the answer was blue but one expected transcript match failed. A spoken edit also failed to produce its exact proposal in one run. The checks refused unexpected input and stopped on focus changes. Keep the room quiet and inspect every review. |
| Hosted transport | A local WebSocket fixture exercised the Gemini Live protocol, including interleaved microphone packets and JPEGs, transcripts, audio, tool results, cancellation and failure. No billable Google session was used. |

The hardware runner uses production capture, inference, review and input code with temporary preferences. The runner and the installed app have independent macOS permission identities. A pass in one does not establish grants in the other. Check **Access** in the installed copy.

## 0.1.0 · Original preview

Test host on 14–15 December 2026 was an Apple silicon Mac with 16 GB memory, macOS 27.0.1, Xcode 27.2 and Swift 6.4.2.

| Coverage | Result |
| --- | --- |
| Flight | 63 tests cover commands, steps, consent, grammar, cancellation, request budgets, read-only watching, grouped marks and speech interruptions. |
| Desktop | 27 tests cover screen geometry, OCR, changed targets, Unicode, cross-display checks and resizable annotations. |
| Voice | 25 tests include interim and final recognition of a synthesized English sentence by the signed Whisper helper, segmentation, cancellation and simulated Apple recognition. |
| Providers | 16 tests cover reasoning settings, request formats, download progress, redirect rejection, authentication scope, cloud aliases and Keychain. |
| App | 15 tests cover routing, per-role settings, speech target changes, opt-in defaults, practice isolation, real OCR of a rendered palette, download lifecycle and both temporary installer downloads. |
| Running app | Verified bar snapping to three positions, opened Calculator, confirmed the review named Calculator, cancelled typing with two Esc presses, placed and cleared a note, discovered and tested the installed model and completed image-backed Practice. |
| Local inference | Qwen3.5 2B returned the target at (755, 820) for a synthetic Export label. The same model acting as planner and classifier completed the two-click palette task with text, then with Apple Vision OCR and the rendered image. |
| Further checks | Synthetic English and Russian audio transcribed through the bundled helper. Local Qwen identified Save from a Russian request, drew two pointers at distinct coordinates and waited for a simulated download status to change before reporting completion. A separate Guide test recovered “Downloading 35%” after the label changed to “Download complete”. |
| Delivery | Local release package, independent source build, signature and unpacked app checks. |

The 0.1.0 default suite skipped four optional tests for networking, Keychain and the external helper. Performance on the small synthetic tasks is not a benchmark of real desktop reliability. See [model measurements](Providers.md).

## Manual checks for new hardware

Use disposable content in a blank document. Avoid testing on a live inbox or checkout.

1. Grant Screen Recording. Select Text and ask for a pointer to a visible label. Test each display, a scaled display and a window moved between observations.
2. Grant Accessibility. Review a single-line typing request, approve it and compare the exact text. Check Unicode and the active keyboard layout. Repeat with a click on a harmless control.
3. While an action is pending, switch windows or move the target. Confirm the stale action stops. During a drag, test pointer takeover and double Escape. Verify the mouse button is released.
4. Try both voice engines with a physical microphone. Verify mute, silence, interruption, language handling and device disconnection.
5. For a hosted model, use a dedicated test key and synthetic screen. Decline sharing first, then start a clean session and verify the recipient before consenting. Check provider-side usage.

These results do not certify paid API accounts, notarization or interactive use on other hardware and macOS versions. [GitHub Actions](https://github.com/tannerfaust/Bellyflop/actions) checks the default suite and packaging on hosted Intel and Apple silicon Macs.

## Command bar and offline web forms

Run `BELLYFLOP_WEB_TEST=1 WEB_CASE=all Scripts/Web/run.sh` in an isolated Mac desktop session with existing Accessibility and event permissions. This opt-in test activates two temporary applications and posts real text to a local WebKit page. Leave the keyboard and pointer idle during each case. The page has no network resources or submission endpoint. The command bar runs in preview mode with its own preferences. The host checks the pad identity before submitting.

The ten cases cover a dynamic draft editor with initially hidden fields, ordinary focus, reactivation, immediate Send and approval while the panel owns focus, a four-step form, duplicate labels, occupied fields, review cards, replacement during approval and the final speech callback. The pad verifies the two field values, unchanged optional field, checkbox and button. Set `WEB_CASE=voice WEB_CLASSIFIER=1` instead to include the installed managed classifier. Quit other instances using its port first. This checks the speech callback with a transcript and does not record the microphone. A WebKit pass does not establish compatibility with Safari or Chromium browser chrome, sandboxed frames or custom controls.
