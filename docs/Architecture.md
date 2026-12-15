# Architecture

Bellyflop is a Swift package. AppKit owns the application lifetime, global shortcut and windows. SwiftUI draws settings, the panel and the practice palette. The core can be exercised without a display or a network.

| Module | Interface | Owns |
| --- | --- | --- |
| Flight | `Runner.submit`, `proposeLive`, `approve`, `pause`, `stop`, `reset` | Commands, bounded history, model grammar, permissions to share, policy, ordered steps and cancellation |
| Desktop | `MacDesktop`, `LiveScreenSource` | Display selection, ScreenCaptureKit, Vision, drawing, focus and event injection |
| Voice | `VoiceController`, `LiveMicrophone`, `LiveSpeaker` | Authorization, audio conversion, transcription, streaming and playback |
| Providers | `ModelClient`, `GeminiLive`, Keychain adapters | HTTP and WebSocket protocols, response limits, model discovery, pull progress and key scope |
| Bellyflop | `Host`, `AppModel`, `Inference`, `LiveSession` | Window lifecycle, preferences, local engines and session coordination |

## A command bar request

1. Typed and finalized spoken requests enter the same parser. Simple explicit commands avoid inference. A few stable Apple Speech partials can start safe steps. Model output and recognized screen text never enter this parser.
2. The runner captures a generation number. A new submission cancels previous work, drops the active screen stream and resolves any waiting approval. A replacement spoken instruction revokes the prior input review at voice onset. Stale completions cannot commit another action or replace the current result.
3. Before a remote planner observation, the runner checks sharing consent and request limits. Each model step sees the current goal, recent context and an observation. For simple ordered commands it matches each performed input to the verb and named target, including the final step. Once they match, the model may answer, ask or wait. Matching an input alone cannot prove the app accepted it. After a control action, the runner marks a model answer as unverified in the bar and history. Clarifications have their own label.
4. The planner requests one JSON object. An invalid reply gets one correction attempt. An independent decoder validates types, ranges, text and action names. No action accepts scripts or shell commands. A sketch can contain up to six validated drawings. The watch loop has a separate schema that only reports visible evidence or waits. Both watches check the initial process and display on each sample. A model wait suppresses consecutive duplicate requests within that watch only.
5. Policy decides whether the action can be attempted. An optional second model sees the proposal and can tighten the decision. If manual review is required, the bar highlights the target and waits for a single approval.
6. The nonactivating panel releases key focus. The adapter checks focus and target stability before posting events. A fresh observation follows each model control step. A user pause offers a full recheck only until input starts. Once typing or other input may have begun, resumption requires editing or resubmitting the goal. An answer, clarification, annotation, repeated step or configured limit ends the loop.

## A Live session

Each confirmation creates a new [`LiveSession`](../Sources/Bellyflop/LiveSession.swift) bound to a foreground process and the display under the pointer. It checks screen access and waits for a usable frame. With speech enabled, it also waits for microphone access and an audio packet before connecting to Google. Startup audio is discarded. Starting muted skips the microphone entirely until the user switches it on.

[`LiveScreenSource`](../Sources/Desktop/LiveScreenSource.swift) checks the scope before and after each read. It watches workspace changes, screen geometry and capture failures independently of model requests. ScreenCaptureKit excludes Bellyflop and known protected apps, hides the cursor and leaves system audio off. The Live feed produces only changed JPEGs up to 896 pixels on the long edge. A persistent stream signals changes. On the test Mac, a video sample could repeat old pixels after the window changed. Each read therefore gets a [current image](https://developer.apple.com/documentation/screencapturekit/scscreenshotmanager/captureimage(contentfilter:configuration:completionhandler:)) through the same display filter. The app merges events during capture and checks again after two quiet seconds. It drops duplicate JPEGs and late replies after Stop. The desktop controller uses separate filtered images for action review and final target verification.

[`LiveMicrophone`](../Sources/Voice/LiveMicrophone.swift) converts native audio to mono 16 kHz PCM16 in 60 ms packets. It keeps the latest four packets if the main actor falls behind. The Live models receive the sound directly. Apple Speech and whisper.cpp serve the regular command bar.

| | On this Mac | Gemini Live |
| --- | --- | --- |
| Model | Gemma 4 E2B in a private llama.cpp process | Gemini 4 Live over one [Google Live WebSocket](https://aistudio.google.com/api-reference/live/bidi-generate-content) |
| Frames | Poll at intervals of at least 400 ms. Submit the latest image and, if different, the image at speech onset. A final Guide request can also use one intervening image. | Send at most one changed frame per second. |
| Audio | Keep up to 360 ms of lead-in. Request previews during speech. Complete a window after 600 ms of quiet or 24 seconds of audio. | Send audio continuously, including silence. Read input and output transcript fragments, interruptions and tool calls. |
| Backlog | One active request and one replaceable window. A final cancels the preceding preview. A new turn invalidates stale results. | Bound the send queue to 14 packets and the receive queue to 128 events. Overflow ends the session. |
| Duration | Up to 30 minutes | Up to 9 minutes |

The [local runtime](../Sources/Bellyflop/LocalLive.swift) starts offline with one inference slot. Its HTTP endpoint is a Unix socket inside a private temporary directory. The system curl client reads requests from a pipe. [`LivePrompt`](../Sources/Bellyflop/LivePrompt.swift) combines the images with WAV audio or typed text. Previews start only on voiced input. If the image changes during inference, the bar drops the preview but still honors a recognized Stop from the same utterance. Only completed or typed turns can propose desktop steps. Guide can compare changed frames during silence at most once per four seconds. If a newer image arrives, Guide drops the outdated comparison and retains the earlier reference for the next one.

In local Guide, [LiveWindows](../Sources/Bellyflop/LiveWindow.swift) keeps one intermediate image during a spoken question. With three samples, Gemma selects the start, middle, latest image or whole sequence. For a single-image answer [LocalLive](../Sources/Bellyflop/LocalLive.swift) rereads that image with the transcript. Only a reply or clarification can come back from that read. The draft answer stays out of history. Previews, typed requests, Review and Assist never submit the intermediate image. A new request or Stop cancels both passes.

The [Google adapter](../Sources/Providers/GeminiLive.swift) waits for a setup acknowledgement and accepts one outstanding `propose_step` call. It rejects duplicate call IDs and discards replies to cancelled calls. When the transcript arrives late, the app waits up to 1.5 seconds within the turn before declining the proposal. An interruption stops playback and withdraws a pending proposal. A disconnect ends sharing. There is no automatic reconnect or history replay.

[`LiveRequest`](../Sources/Bellyflop/LiveRequest.swift) rejects a proposal during any queued or unfinished typed send, or when speech overlaps a typed goal. While a typed send is pending, the session ignores incoming playback and output captions. It still checks input transcripts for Stop. Google can send [interruption followed by turn completion](https://ai.google.dev/api/live#BidiGenerateContentServerContent) and deliver transcripts independently. The two events close one turn. A typed send caught between them leaves the next proposal without a reliable goal. New speech that changes the instruction withdraws an outstanding review. Captions can scroll while the classifier receives the full request, limited to 8,000 UTF-8 bytes. Overlong requests cannot authorize control.

[Realtime input streams and speech transcripts can arrive out of order](https://aistudio.google.com/api-reference/live#BidiGenerateContentServerContent). A completed send is a local observation. It cannot establish which input produced a later call. Review the actual step and target after a correction. Use Guide for observation alone.

Spoken replies are optional. Local answers use macOS speech synthesis. Google returns 24 kHz PCM. During playback and for roughly 260 ms afterward, the session substitutes silence for captured sound to limit feedback. Typing a replacement or switching off the speaker interrupts playback.

## Live control

Both routes pass validated action objects to [`Runner.proposeLive`](../Sources/Flight/Runner.swift). A recognized phrase never enters the direct-command parser. Guide blocks control. Review and Assist require approval for every Live control step. The optional classifier can veto a step. It receives text only. Sharing with a remote classifier requires a separate confirmation for each proposal.

The runner verifies the target process and display. For positional input it compares the local request image or the last JPEG successfully sent to Google with a fresh observation. The desktop adapter checks focus and applicable targets again before input. These checks cannot establish which pixels a remote model relied on. The user must still inspect each proposal. Live input and results stay out of regular planner history.

For Live drawings, Bellyflop compares each mark with fresh pixels before showing it. A pointer has one reference point. Shapes with two endpoints also check the midpoint. A mismatch rejects the whole drawing. These samples can miss changes elsewhere in a large shape.

## Extending the app

- To add an inference backend, implement the `Reasoner` interface or add an adapter to Providers. A `Request` has a system prompt, user prompt, optional JPEG, optional-use schema and review flag. Return a `Reply` with text and reported tokens. Never give an adapter control of the desktop.
- To test a new workflow, implement `Computer` with a synthetic observation and action recorder. The bundled Practice palette is an example. It has no access to a real computer adapter. Its target lookup and click handling share the same hit regions. The desktop adapter uses the nearest OCR label for review.
- New actions require explicit policy, parser validation, a planner description, an execution path and negative tests. Coordinates run from 0 to 1000 on each axis from the top left. Positive scroll values go down.
- The command bar holds the current observation and a reference for target validation. Vision runs on overlapping strips to preserve small labels. The fast pass runs first. If it yields no text, a second pass tries automatic language detection. Both waits and the number of outstanding Vision requests are bounded. Intel prefers an available CPU and gives the first fast request up to 20 seconds to allow for detector startup. The image-backed Practice task recognizes its generated palette through the same code. [Apple Vision](https://developer.apple.com/documentation/vision/vnrecognizetextrequest) · [Compute devices](https://developer.apple.com/documentation/vision/vnrequest/supportedcomputestagedevices)
- The Apple speech adapter uses partial text and silence to segment commands. Whisper segments PCM, requests a preview only when the decoder is free, and cancels unfinished previews when it submits a complete phrase. Neither uploads audio to the planner.
- Optional Guide sampling begins at speech onset, takes up to twelve local observations and retains at most three earlier sets of labels. It strips coordinates and omits labels that remain visible. Only the current observation supplies positions. Changing the foreground app or pointer display invalidates earlier context. Mute, cancel, a new command and a failed observation discard the pending samples.
