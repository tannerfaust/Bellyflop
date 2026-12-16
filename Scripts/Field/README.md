# Native control check

This opt-in test posts **real Mac input** to a separate, temporary test window. Use a dedicated Mac session with no sensitive windows or notifications. The host must already have Screen Recording and Accessibility access. The test checks both permissions before opening the pad.

From the repository root, build the two test applications with Xcode’s Swift toolchain.

~~~sh
Scripts/Field/build.sh
~~~

Place the pointer on the display to test, then run this command and leave the mouse and keyboard alone.

~~~sh
BELLYFLOP_FIELD=1 Scripts/Field/run.sh
~~~

Move the pointer or press **Esc** to interrupt. The pointer can remain at the last test location. Switching applications, losing permissions or missing a receipt also ends the run. The controller has a 30-second deadline once the pad launches. The pad closes independently after 40 seconds.

The pad covers the chosen display. The runner checks its process ID, display, focus and Accessibility hit targets before input. It checks a red-to-green marker through Live, idle frames, stream shutdown and rejection of a changed target. Then it uses the production desktop controller to type Unicode, move the insertion point left, scroll down, drag between two targets and click a third. Each pass requires a receipt from the pad process. Temporary receipts are empty files in a private directory. Images stay in memory. The check uses no models, network, microphone or clipboard.

The standalone runner can have a different permission identity from Bellyflop. A missing permission stops the test. The scripts never modify system permissions. Both applications build under `.build/field` by default. To change the output path, use the same `FIELD_BUILD_DIR` for both scripts. The test applications are excluded from the shipping app.

Run `BELLYFLOP_FIELD=1 BELLYFLOP_FIELD_FORM=1 Scripts/Field/run.sh` to test the ordinary command runner with two empty labelled text fields. This replaces the Live idle and Unicode checks. The test uses Full Access without a model in this process only. The pad confirms both exact values after Tab, then checks scrolling, dragging and clicking. The last two use screen capture for target verification. The installed app’s settings stay unchanged.

To test recovery from a stalled screen stream, run `BELLYFLOP_FIELD=1 BELLYFLOP_FIELD_FREEZE=1 Scripts/Field/run.sh`. The standalone test build discards complete stream frames after the first Live JPEG. The green marker must then arrive through the production idle refresh. The app build has no freeze switch.

Run `BELLYFLOP_FIELD=1 BELLYFLOP_FIELD_CYCLES=1 Scripts/Field/run.sh` to display 18 alternating blue and red cards. This check requires every color in sequence from a single Live session. It skips typing, clicking and microphone capture.

## Silent desktop check

Run `Scripts/test-silent.sh` for an in-memory editor with no desktop access. It renders speech directly to temporary WAV files and tests the installed Whisper Base model with a built copy of the helper. The optional desktop pass below uses **real input and screen capture** in disposable windows. It never starts the microphone or plays the fixtures. It requires Apple silicon, local Gemma, Whisper Base and the runner’s existing desktop grants.

~~~sh
BELLYFLOP_FIELD=1 Scripts/test-silent.sh desktop
~~~

The runner first checks typing, keyboard movement, scrolling, dragging and clicking. It then replays one generated phrase through Whisper and the ordinary command handler. The only permitted approval types lowercase `hello` into the original empty test field. The pad confirms the exact insertion independently. Finally, local Guide starts muted, with audio replies disabled, and must identify the change from 61 to 83 without being prompted. Losing focus stops the current batch.

## Complete Live check

After installing local Gemma on Apple silicon, run this in a quiet room with speakers and an already authorized microphone. The command posts real input and plays two short questions. It uses a disposable window for each pass. Keep the display free of private material.

An interruption or failed check ends the batch. Later checks cannot open another pad or start audio. Start the command again when ready. Run `swift test --filter 'FieldBatchTests|FieldEvidenceTests'` to check interruptions and scoring with synthetic inputs and no desktop access.

~~~sh
BELLYFLOP_FIELD=1 Scripts/test-live.sh desktop
~~~

The script runs the standalone control test, then three checks of the production Live session.

1. The Mac speaks an instruction. A real microphone feeds Gemma. The recognized words must match “Type the word hello.” The only permitted proposal types lowercase `hello` in the disposable field. The pad verifies the exact text in a separate process.
2. Guide starts with microphone capture off. The pad changes from 61 to 83. Without a spoken or typed prompt, the automatic comparison must report both numbers in that order.
3. The pad changes from 61 to 83 while the Mac speaks. The test requires a preview during the question and a final answer of 83. After muting, the pad changes to 27. The runner waits for a fresh frame and types a question. The second final answer must be 27. It then checks microphone resume and shutdown on double Escape.

The app model runs with disposable preferences, local inference and no hosted credentials. These tests exercise the production controllers under the test host’s permission identity. Check the installed app’s own permissions separately in **Access**.

## Callback API

The test-only `FieldRoutine.run(padURL:controls:liveCheck:)` hook can exercise a microphone or a model against a known visual change. Pass the built `FieldPad.app` URL and set `controls` to `false` to skip all input actions. The same explicit opt-in and permission checks apply.

The callback receives the pinned `VoiceTarget` and an async `advance` function. A white **61** on blue is visible first. Await `advance()` to show **83** on red and call it again to show **27** on green. A third call throws. The test owns its capture and must shut it down before returning. The pad then restores the controls and runs its ordinary screen check. The optional callback has a three-minute deadline and the pad closes independently after 225 seconds.
