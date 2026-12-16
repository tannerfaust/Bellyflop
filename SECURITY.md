# Privacy and safe use

Bellyflop operates with the macOS permissions you grant it. This preview should be supervised. Try Practice first, then a blank document. Keep sensitive windows closed. Stay in Guide when you only need instructions.

## Before starting Live

**Live uses the entire display under your pointer.** Turn off the microphone on the sharing prompt to start with typing only. During Live, **⌘D** switches microphone capture on or off. Screen sharing continues while muted. The regular screen context setting can be Off and Live will still use Vision. Check other windows and notifications on that display. Make sure people nearby know the microphone is on. The screen feed excludes Bellyflop and known protected apps. It captures no system audio, though a microphone can pick up sound from speakers.

Every session asks you to confirm the destination. On Apple silicon, choose **On this Mac** and a local or disabled classifier for local inference. **Gemini Live** streams directly to Google after checking access to the screen and any enabled microphone. Decline the sharing prompt if you do not want any frames sent.

Switching the foreground app or display ends Live. A different window in the same app can still be visible. **Stop** or double Escape ends the session. In Guide, **Notice changes** allows commentary on new screen images while you are quiet or muted. Turning off spoken replies only silences playback. During playback and briefly afterward, Bellyflop substitutes silence for microphone input. The microphone remains open. Streaming can use quota or incur charges while you are silent or reviewing a step.

## Data flow

The managed server starts with [Ollama’s MLX disk cache](https://docs.ollama.com/faq#how-do-i-control-the-mlx-conversation-cache) disabled. This setting applies to new managed processes. It does not erase existing files or affect other servers.

Practice uses a separate session with sample content. It omits your saved instructions and classifier rules. The selected providers can still receive sample data and charge for requests.

| Destination | Data |
| --- | --- |
| In-memory session | Up to 32 recent entries, counters, draft and current task. Screen pixels and audio buffers are temporary. The last request can be restored for editing. |
| Local preferences | Provider names, addresses, model choices, speech model path, keyboard and behavior settings, and custom instructions. |
| Login Keychain | API keys, scoped by adapter and base URL. Gemini Live has a separate item for Google’s fixed WebSocket endpoint. Changing a URL leaves the old key in its previous scope. |
| Planner | Request, recent context, preferences, foreground app name and optionally recognized text and a JPEG of the pointer’s display. |
| Optional classifier | Goal or Live transcript, foreground app name, proposed action including text to type, and classifier rules. It receives no audio or images. Each remote Live review asks for one-time sharing consent. |
| Optional spoken Guide | During a phrase, up to three earlier sets of OCR labels in memory. Only a managed, local Guide request can use them. The model’s answer can mention them and stay in session history. |
| Apple Speech or whisper.cpp | Audio on this Mac while listening. Apple Speech requires on-device support. Whisper receives WAV bytes through a pipe. |
| Local Live | A private llama.cpp process receives audio windows or typed messages, current and earlier screen images, custom instructions and recent dialogue. Local requests use a Unix socket. The engine runs offline and has no cloud fallback. |
| Gemini Live | Google receives microphone audio, changed screen images, typed messages, custom instructions and tool results. The connection uses a key in the request header. Google can return transcripts, speech and proposed actions. |
| Microphone and model check | An explicit local test plays a short question over the current speakers, records up to six seconds and sends the sound and a generated image to local Gemma. It requires existing microphone access and uses no desktop capture. |
| Downloads | GitHub for Ollama, llama.cpp and the optional Whisper source build. Model registries for Ollama pulls. Hugging Face for optional Whisper Base and Gemma weights and encoder. |

Bellyflop includes no analytics or crash uploader. Model servers can log requests. A server on localhost may forward data. Only connect to servers you trust. For local command bar inference, use managed Ollama with downloaded weights and a local or disabled classifier.

In the command bar, the remote planner and the remote action classifier each ask before their first request in a session, even on the same host. A local action check grants no remote access. Cancelling before a first step or answer keeps that goal out of later prompts. Practice asks once for the listed recipients of its synthetic task. Changing the planner, classifier or screen context resets that session. Connection checks and model tests in Settings contact the selected server directly. Command history can include OCR output, answers and dictated content. Later prompts can include this history. Live keeps its own context and leaves input and results out of regular planner history. Choose **Session → New session** before switching tasks. Keep secrets out of custom instructions and URLs.

Live audio and screen buffers are temporary. Ending Live closes the connection and clears the active stream. A provider may retain data already sent. Review [Google’s data-use terms](https://aistudio.google.com/docs/terms) for your region and billing status. **Forget** removes a key from Bellyflop’s Keychain scope. Revoke it with the provider if it may have been exposed.

## Action checks

- An application-owned policy runs before model-proposed input. Untrusted screen text is data. It is never passed into the built-in command parser. A model can still misinterpret it.
- Review and Assist require a visible review for coordinate clicks, drags and typing. Inspect the target, text and active application. Do not approve unexpected requests. The optional classifier may escalate or block a step. It cannot waive local policy.
- In Review and Assist, Live requires review for every control step, including movement, scrolling and app launches. Guide blocks control. Live transcript fragments and tool calls cannot run as direct commands. Input can still be misheard, especially around other speakers.
- **Full Access** skips action reviews, including classifier review requests, for ordinary commands and Live. Explicit blocks still apply. This preference survives restart. A misheard command or misleading page can cause changes, including sending messages or deleting data, before you can intervene. Choose Review to restore prompts. Sharing consent and request limits still apply.
- Direct browser visits send the requested HTTPS home page to the selected browser. The browser may use your existing sign-in and store the visit in history. The optional classifier receives the destination as part of the action.
- Named workflows match labels using local macOS Accessibility metadata in the active window. They inspect character counts and checkbox state, including when screenshots are off. The workflow does not send the control tree to the planner. If enabled, the classifier receives the whole request, including the supplied values, for each step. A requested button or link can submit data. Full Access can activate it without review. Partial changes can persist on failure.
- The Tab-order form command uses Accessibility labels and character counts. It does not inspect field values or submit a form. A page may still save or react to each keystroke. The optional classifier gets the entire request, including all field values. Avoid sensitive data. A matching character count cannot prove that the value is correct.
- Input checks the frontmost application and focus. Clicks and drag endpoints also check fresh screen patches. Animated controls can trip the check. The checks cannot eliminate races or distinguish every similarly rendered control.
- Certain terminals, automation tools, password managers and system surfaces are excluded by name or bundle ID. This list is incomplete. Screen capture can expose private windows, tabs, notifications or data behind an excluded window. A secure field may be undetectable in custom controls.
- Moving the pointer or typing in another app can pause work. Double Escape, Stop or hiding the bar cancels a task. Already posted input and completed network requests cannot be recalled. Global key detection needs Accessibility. Stop listening before a private conversation.
- Only install models you trust. External runtimes and model parsers are software with their own risk. A model download is separate from GitHub release verification.

## Builds and permissions

The public preview ZIP uses an ad hoc signature and has no Apple notarization. Compare its SHA-256 checksum with the release file. A match confirms the archive’s contents against that file. It does not identify a developer. If macOS blocks the download, review the [source build instructions](README.md#build-on-your-mac) and [Apple’s guidance on opening Mac apps](https://support.apple.com/en-us/102445).

The local development copy uses an Apple Development signing identity. The [build script](Scripts/build.sh) defaults to ad hoc signing unless `SIGN_IDENTITY` is set. Signing locally does not confer a Developer ID signature or notarization on a public archive. Check permissions for the exact app you run after replacing or rebuilding it. A separate [field test app](Scripts/Field/README.md) may have its own permission identity and posts real input to its test window when explicitly invoked.

## Reporting

Please use GitHub’s private vulnerability reporting option if available, or open a minimal issue requesting private contact. Leave out credentials, screen contents, transcripts and exploit details. Include the version of Bellyflop and macOS.
