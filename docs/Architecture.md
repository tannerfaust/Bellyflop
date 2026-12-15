# Architecture

Bellyflop is a Swift package. AppKit owns the application lifetime, global shortcut and windows. SwiftUI draws settings, the panel and the practice palette. The core can be exercised without a display or a network.

| Module | Interface | Owns |
| --- | --- | --- |
| Flight | `Runner.submit`, `approve`, `pause`, `stop`, `reset` | Commands, bounded history, model grammar, permissions to share, policy, ordered steps and cancellation |
| Desktop | `MacDesktop` conforms to `Computer` | Display selection, ScreenCaptureKit, Vision, drawing, focus and event injection |
| Voice | `VoiceController` | Authorization, microphone, levels, turn boundaries and transcription |
| Providers | `ModelClient`, `ModelKeychain` | Endpoint validation, provider payloads, response limits, model discovery, pull progress and key scope |
| Bellyflop | `Host`, `AppModel`, `Inference` | Window lifecycle, preferences, local runtime and user-facing routes |

## A request

1. Typed and finalized spoken requests enter the same parser. Simple explicit commands avoid inference. A few stable Apple Speech partials can start safe steps. Model output and recognized screen text never enter this parser.
2. The runner captures a generation number. A new submission cancels previous work, drops the active screen stream and resolves any waiting approval. A replacement spoken instruction revokes the prior input review at voice onset. Stale completions cannot commit another action or replace the current result.
3. Before a remote planner observation, the runner checks sharing consent and request limits. Each model step sees the current goal, recent context and an observation. For simple ordered commands it matches each performed input to the verb and named target, including the final step. Once they match, the model may answer, ask or wait. Matching an input alone cannot prove the app accepted it. After a control action, the runner marks a model answer as unverified in the bar and history. Clarifications have their own label.
4. The planner requests one JSON object. An invalid reply gets one correction attempt. An independent decoder validates types, ranges, text and action names. No action accepts scripts or shell commands. A sketch can contain up to six validated drawings. The watch loop has a separate schema that only reports visible evidence or waits. Both watches check the initial process and display on each sample. A model wait suppresses consecutive duplicate requests within that watch only.
5. Policy decides whether the action can be attempted. An optional second model sees the proposal and can tighten the decision. If manual review is required, the bar highlights the target and waits for a single approval.
6. The nonactivating panel releases key focus. The adapter checks focus and target stability before posting events. A fresh observation follows each model control step. A user pause offers a full recheck only until input starts. Once typing or other input may have begun, resumption requires editing or resubmitting the goal. An answer, clarification, annotation, repeated step or configured limit ends the loop.

## Extending the app

- To add an inference backend, implement the `Reasoner` interface or add an adapter to Providers. A `Request` has a system prompt, user prompt, optional JPEG, optional-use schema and review flag. Return a `Reply` with text and reported tokens. Never give an adapter control of the desktop.
- To test a new workflow, implement `Computer` with a synthetic observation and action recorder. The bundled Practice palette is an example. It has no access to a real computer adapter. Its target lookup and click handling share the same hit regions. The desktop adapter uses the nearest OCR label for review.
- New actions require explicit policy, parser validation, a planner description, an execution path and negative tests. Coordinates run from 0 to 1000 on each axis from the top left. Positive scroll values go down.
- The local stream retains only the latest complete frame plus a task reference for target validation. Vision runs on overlapping strips to preserve small labels. The fast pass runs first. If it yields no text, a second pass tries automatic language detection. Both waits and the number of outstanding Vision requests are bounded. The image-backed Practice task recognizes its generated palette through the same code. [Apple Vision](https://developer.apple.com/documentation/vision/vnrecognizetextrequest) · [Compute devices](https://developer.apple.com/documentation/vision/vnrequest/supportedcomputestagedevices)
- The Apple speech adapter uses partial text and silence to segment commands. Whisper segments PCM, requests a preview only when the decoder is free, and cancels unfinished previews when it submits a complete phrase. Neither uploads audio to the planner.
- Optional Guide sampling begins at speech onset, takes up to twelve local observations and retains at most three earlier sets of labels. It strips coordinates and omits labels that remain visible. Only the current observation supplies positions. Changing the foreground app or pointer display invalidates earlier context. Mute, cancel, a new command and a failed observation discard the pending samples.
