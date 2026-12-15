# Skydive on Mac

Public product research · 14–15 December 2026

OpenAI calls the feature **Skydive**. It combines screen guidance and desktop control in a single session. This comparison draws on public documentation and a reported demonstration. It makes no claim of feature parity or independent testing of Skydive. [Launch announcement](https://openai.com/index/meet-skydive/)

## Documented behavior

| Interaction | What the user can do | Source |
| --- | --- | --- |
| Setup | Grant screen capture and control separately. Skip the microphone for typed use. Choose a global shortcut, initially ⌃Space. | [Mac setup](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) |
| Session | Open from ChatGPT, the Dock or the shortcut. Move the top-center panel to either top corner. Toggle speech and typing with ⌘D. Mute without losing the session. | [Mac controls](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) · [Dock access](https://openai.com/index/meet-skydive/) |
| Guidance | Ask for an explanation, point out a control, draw on screen, or leave a note. Change text and background colors by asking. Dismiss a drawing on hover or ask to clear it. | [Overlay examples](https://openai.com/index/meet-skydive/) · [Removing marks](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) |
| Action | Watch clicks, typing and scrolling across apps. Change instructions mid-task by voice or text. Work can begin before the speaker finishes. | [ChatGPT Learn](https://learn.chatgpt.com/docs/features/skydive) |
| Interruption | Move the mouse or type to take over. Work may resume after a pause. Stop cancels the task. Two Escape presses within one second are the emergency shortcut. | [Interrupt and steer](https://learn.chatgpt.com/docs/features/skydive) |
| Preferences | Give standing instructions and choose deliberate, balanced or fast input. Model speed is separate. The settings illustration also shows focus retention and memory reset. | [Customization](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) · [Settings illustration](https://learn.chatgpt.com/docs/features/skydive) |
| Usage | Listening consumes allowance even during silence. A halfway pause preserves the draft and requires a decision to continue. | [Usage limits](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) |

## What the sources establish

OpenAI describes a continuous desktop video feed and direct audio input. Its launch post says it pauses for review before some consequential actions, such as sending a message. It also distinguishes discarded media from textual records that may be retained after a safety flag. These statements apply to OpenAI’s product. [Implementation and privacy](https://openai.com/index/meet-skydive/)

The [system card, sections 10.1 and 10.4.2](https://deploymentsafety.openai.com/gpt-6-1-terra/introducing-skydive) names GPT-6.1 Terra and describes two stages of synchronous safety review. Fast checks refer flagged cases to a reasoning model. The public description leaves general intent routing, thresholds and prompts unspecified. A configurable classifier is an independent design choice.

Federico Viticci [reported seeing a demonstration](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/) in which Skydive kept score over a Photo Booth feed and searched a QuickTime movie for a person. The demonstration used the Fastest setting. It illustrates how much detail can matter between screen samples. It supplies no general accuracy or latency measurements.

## Engineering implications for an independent app

- **Capture narrowly.** Apple’s [ScreenCaptureKit sample](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos) demonstrates filtering a capture to exclude the app itself. For local speech, verify [on-device recognition support](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition) before requiring it.
- **Identify where inference happens.** A server on localhost can route requests to [Ollama Cloud](https://docs.ollama.com/cloud). For strictly local inference, use local weights and [disable cloud features](https://docs.ollama.com/faq) with `OLLAMA_NO_CLOUD=1` on the server. Check both the planner and any secondary reviewer.
- **Separate observations from authority.** Screen text can mislead a model. Validate proposed actions in the app, recheck focus after delays, limit steps and verify the result. A model response cannot authorize its own action. See the [computer-use guide](https://developers.openai.com/api/docs/guides/tools-computer-use) and [driver guidance](https://developers.openai.com/api/docs/guides/tools-computer-use-sdk-drivers).
- **Measure the whole interaction.** Time the first visible response, a verified edit and a stop during inference separately. A model accepting [still images](https://docs.ollama.com/capabilities/vision) and transcribed speech has different latency and context from a continuous audiovisual stream. Report results by model and hardware.

## Implementation review

The [Mac guide](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) and [interactive walkthrough](https://learn.chatgpt.com/docs/features/skydive) informed a second interaction pass. These are observable similarities and limits of this independent implementation.

| Area | Bellyflop behavior and limits |
| --- | --- |
| Entry | Dock, menu bar, configurable hotkey, top-center panel and corner snapping. The default adds Option to avoid the common input-source shortcut. |
| Typed and spoken work | The regular command bar accepts both. Apple Speech can start selected launches and clear marks on stable partials. Whisper detects speech onset to interrupt and can display interim words. Live can start with the microphone off and accept typed input throughout. ⌘D toggles the microphone. |
| Direct audiovisual input | On Apple silicon, Gemma 4 E2B receives audio windows with current and earlier screen images. Gemini 4 Live receives continuous audio and up to one changed JPEG per second. Both can miss brief events or small labels. The local path can show previews while you speak. |
| Spoken replies | Optional. Bellyflop substitutes silence for microphone samples during playback and briefly afterward to limit echoes. Turn off the speaker or type to interrupt. |
| Acting across apps | The regular command bar can follow a task into another app. Live is bound to one foreground app and display. Switching either ends the session. Guide can draw or explain. Every Live control step needs approval, including in Assist. |
| Visual guidance | Local text lookup and model annotations. Up to six marks per sketch. Hover to close, resize and recolor the latest drawing, or clear them all. An overlay can be wrong even if its coordinates are valid. |
| Watching for changes | In Live Guide, **Notice changes** allows commentary while the user is quiet. Outside Live, local OCR can watch for text. In local Guide, a spoken question can refer to labels that disappeared during the phrase. A separate bounded model loop checks conditions against new observations. It stops if the observed app or display changes. |
| Takeover | Pointer movement or keyboard input elsewhere can pause a step. For regular commands, Resume rechecks the screen before input begins. Once input may have started, edit the request. Live proposals cannot be replayed through Resume. Double Escape stops work. |
| Budget | The regular request counter covers planner and classifier calls. It gives progress notices and pauses halfway. Live has separate limits of 30 minutes locally or 9 minutes with Google. Provider usage can continue during silence. Bellyflop has no shared ChatGPT quota. |
| Privacy | Each Live session asks for confirmation. Gemini receives audio and images. Gemma runs on this Mac. A separately configured remote classifier can receive text for a control review. API keys use Keychain. |

See [model options](Providers.md), [data flow](../SECURITY.md) and the [verification record](Testing.md). A synthetic model request, a physical microphone check and a supervised desktop edit each exercise different parts of the app.
