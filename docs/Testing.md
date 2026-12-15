# Verification

## Local checks

Run from the project root with Xcode selected.

| Command | Purpose |
| --- | --- |
| `swift test` | Swift Testing suites with simulated input, provider fixtures, rendered screens and Apple Vision OCR |
| `xcrun swift-format lint --strict -r Sources Tests` | Swift style checks |
| `Scripts/build.sh` | Release build, verified whisper.cpp source download, static speech helper, ad hoc signing and bundle verification |
| `Scripts/package.sh` | ZIP, extraction check, home-path scan, dependency audit and SHA-256 file in `.build/distribution` |
| `Scripts/test-all.sh` | All opt-in tests plus command bar, Whisper and local model checks on a Mac with a logged-in graphical session |

For the full test, install the managed Qwen3.5 2B model and Whisper Base, ensure the Samantha system voice is available, then quit the app. The script uses port 21438, temporarily writes an isolated test Keychain entry, downloads fresh test copies of the two installer assets and transcribes a generated WAV. It does not use the microphone. Allow roughly 1 GB of additional temporary disk space.

The app executable also supports dry runs and UI snapshots.

```sh
app=.build/Bellyflop.app/Contents/MacOS/Bellyflop
"$app" --preview 'Open Calculator'
"$app" --smoke-test
"$app" --check-local
"$app" --render .build/previews
```

## Preview test record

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

The default suite skips four optional tests for networking, Keychain and the external helper. Performance on the small synthetic tasks is not a benchmark of real desktop reliability. See [model measurements](Providers.md).

## Manual checks for new hardware

Use disposable content in a blank document. Avoid testing on a live inbox or checkout.

1. Grant Screen Recording. Select Text and ask for a pointer to a visible label. Test each display, a scaled display and a window moved between observations.
2. Grant Accessibility. Review a single-line typing request, approve it and compare the exact text. Check Unicode and the active keyboard layout. Repeat with a click on a harmless control.
3. While an action is pending, switch windows or move the target. Confirm the stale action stops. During a drag, test pointer takeover and double Escape. Verify the mouse button is released.
4. Try both voice engines with a physical microphone. Verify mute, silence, interruption, language handling and device disconnection.
5. For a hosted model, use a dedicated test key and synthetic screen. Decline sharing first, then start a clean session and verify the recipient before consenting. Check provider-side usage.

The preview test record does not certify live permission-gated screen recording, input injection, microphone hardware, paid API accounts, notarization or interactive use on other hardware and macOS versions. [GitHub Actions](https://github.com/tannerfaust/Bellyflop/actions) checks the default suite and packaging on hosted Intel and Apple silicon Macs.
