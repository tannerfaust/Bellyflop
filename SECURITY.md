# Privacy and safe use

Bellyflop operates with the macOS permissions you grant it. This preview should be supervised. Try Practice first, then a blank document. Keep sensitive windows closed. Stay in Guide when you only need instructions.

## Data flow

| Destination | Data |
| --- | --- |
| In-memory session | Up to 32 recent entries, counters, draft and current task. Screen pixels and audio buffers are temporary. The last request can be restored for editing. |
| Local preferences | Provider names, addresses, model choices, speech model path, keyboard and behavior settings, and custom instructions. |
| Login Keychain | API keys, scoped by adapter and base URL. Changing the URL leaves the old key in its previous scope. |
| Planner | Request, recent context, preferences, foreground app name and optionally recognized text and a JPEG of the pointer’s display. |
| Optional classifier | Goal, foreground app name, proposed action including text to type, and classifier rules. It receives no image. |
| Optional spoken Guide | During a phrase, up to three earlier sets of OCR labels in memory. Only a managed, local Guide request can use them. The model’s answer can mention them and stay in session history. |
| Apple Speech or whisper.cpp | Audio on this Mac while listening. Apple Speech requires on-device support. Whisper receives WAV bytes through a pipe. |
| Downloads | GitHub for the pinned Ollama runtime, the model registry for Ollama pulls and Hugging Face for optional Whisper Base. Building with Whisper downloads its pinned source archive. |

Bellyflop includes no analytics or crash uploader. Model servers can log requests. A server on localhost may forward data. Only connect to servers you trust. Hosted providers have their own retention and billing policies. Use the managed Ollama option with downloaded local models and a local or disabled classifier for local inference.

The managed server starts with [Ollama’s MLX disk cache](https://docs.ollama.com/faq#how-do-i-control-the-mlx-conversation-cache) disabled. This setting applies to new managed processes. It does not erase existing files or affect other servers.

Practice uses a separate session with sample content. It omits your saved instructions and classifier rules. The selected providers can still receive sample data and charge for requests.

Bellyflop asks before sharing a session with remote model servers. Changing the planner, classifier or screen context resets that session. Deliberate connection checks and model tests in Settings contact the selected server directly. History can include OCR output, answers and dictated content. A later prompt can include that history. Reset it before switching tasks. Use **Session → New session**. Do not put secrets into custom instructions or URLs.

## Action checks

- An application-owned policy runs before model-proposed input. Untrusted screen text is data. It is never passed into the built-in command parser. A model can still misinterpret it.
- All coordinate clicks, drags and typing require a visible review. Inspect the target, text and active application. Do not approve unexpected requests. The optional classifier may escalate or block a step. It cannot waive local policy.
- Input checks the frontmost application and focus. Clicks and drag endpoints also check fresh screen patches. Animated controls can trip the check. The checks cannot eliminate races or distinguish every similarly rendered control.
- Certain terminals, automation tools, password managers and system surfaces are excluded by name or bundle ID. This list is incomplete. Screen capture can expose private windows, tabs, notifications or data behind an excluded window. A secure field may be undetectable in custom controls.
- Moving the pointer or typing in another app can pause work. Double Escape, Stop or hiding the bar cancels a task. Already posted input and completed network requests cannot be recalled. Global key detection needs Accessibility. Stop listening before a private conversation.
- Only install models you trust. External runtimes and model parsers are software with their own risk. A model download is separate from GitHub release verification.

## Reporting

Please use GitHub’s private vulnerability reporting option if available, or open a minimal issue requesting private contact. Leave out credentials, screen contents, transcripts and exploit details. Include the version of Bellyflop and macOS.
