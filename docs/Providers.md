# Choosing a model

Choose **Models** for the regular command bar and **Live** for direct audio and screen input. Each has its own model. The optional classifier under **Models** can review control steps from either.

## Live

| | On this Mac | Gemini Live |
| --- | --- | --- |
| Setup | Apple silicon, about 3.4 GB to download, at least 3.6 GB free | Internet access and a Gemini API key with access to `gemini-4-live` |
| Model input | Gemma 4 E2B receives short audio windows and up to two images. Spoken Guide questions can include a third image and one extra local read of a detail. | Google receives continuous microphone audio and up to one changed screen image per second. |
| Replies | Text, optional macOS speech and proposed steps | Streaming audio, transcripts and proposed steps |
| Bellyflop time limit | 30 minutes per session | 9 minutes per session |

Both routes accept typed instructions during a session. Both require Screen Recording. For typed use, turn off the microphone in the sharing prompt. **⌘D** switches the microphone on or off without ending screen sharing. Live always uses Vision, even with regular screen context set to Off. Open the bar over an app with harmless content, press **⇧⌘D** and check the destination before starting. The whole pointer display is in scope. Switching apps or displays stops Live.

**Steps per task** limits proposed desktop steps across the Live session. The default is 12. Regular **Requests per session** covers classifier reviews. Live model inference and streaming have separate limits.

### On this Mac

Choose **Live → On this Mac → Install**. The installer fetches [llama.cpp b13327](https://github.com/ggml-org/llama.cpp/releases/tag/b13327) and two [Gemma 4 E2B files](https://huggingface.co/ggml-org/gemma-4-E2B-it-GGUF). It checks the byte counts and SHA-256 hashes in [LiveAssets.swift](../Sources/Bellyflop/LiveAssets.swift) before installing under `~/Library/Application Support/Bellyflop/Live`. Use **Verify** to check the installed files and replace damaged ones. The executable also accepts `--install-live` and `--repair-live`.

The model and its audio and vision encoder run offline. No Ollama server, speech model or API key is required. To keep control reviews local, turn off the classifier or choose a local classifier that does its own inference. **Share once** sends the transcript, app name, rules and proposed action to a remote classifier even with **On this Mac** selected.

**Test microphone and model** needs an existing microphone grant. It plays a short question through the current audio output and pairs the recorded sound with a generated picture of a blue button. Use speakers in a quiet room. This checks the local audio and image path. It does not read the desktop or post input. See the [Gemma model card](https://huggingface.co/google/gemma-4-E2B-it) for supported inputs.

### Gemini Live

1. Check [Google’s API terms](https://aistudio.google.com/docs/terms) and [model pricing](https://aistudio.google.com/docs/models/gemini-4-live#pricing). Google restricts API use to adults developing for professional or business purposes. It requires paid services when making clients available to users in the EEA, Switzerland or the UK.
2. Create a key for your project in [Google AI Studio](https://aistudio.google.com/apikey). In **Live → Gemini Live**, paste the key and choose **Save**. **Forget** deletes Bellyflop’s local copy. Manage the key itself in [Google AI Studio](https://aistudio.google.com/docs/api-key).
3. Read the sharing prompt and choose **Stream to Google**. Google receives audio, screen frames, your typed messages, custom instructions and the status of proposed steps. Listening can consume quota or incur charges during silence.

In Guide, **Notice changes** enables proactive video on Google and can increase usage. Switching off **Speak replies aloud** silences playback. Google still generates audio. Use **Stop** to end sharing. Network problems or provider limits may end a session early. Start a new session to reconnect. See Google’s [audio and video formats](https://aistudio.google.com/docs/live-api/capabilities) and [session management](https://aistudio.google.com/docs/live-api/session-management).

## Command bar connections

Start with `qwen3.5:2b` on a Mac with limited memory. Give it OCR text for labelled controls, and use a vision model when the layout matters. Check the proposed target before approving any click. Even a valid JSON action can point at the wrong place.

| Provider | Base URL example | Behaviour |
| --- | --- | --- |
| Managed Ollama | `http://127.0.0.1:21438` | Separate runtime and models. Cloud inference disabled. |
| Existing Ollama | `http://127.0.0.1:11434` | Loopback only. Supports listing, download progress, vision and JSON Schema. |
| LM Studio or llama.cpp | `http://127.0.0.1:1234/v1` or `http://127.0.0.1:8080/v1` | Start the model server first. Check the configured port, model ID and image support. |
| OpenAI | `https://api.openai.com/v1` | Chat Completions. For `gpt-6-luna`, requests with a schema use JSON mode. Reasoning effort is set to none. |
| Anthropic | `https://api.anthropic.com/v1` | Messages, version `2026-10-21`. Use a workspace-scoped developer key. |
| Compatible server | `https://example.org/v1` | Requires Chat Completions with `max_tokens`. Model discovery uses `GET /models`. |

The planner needs an instruction-following chat model. A separate classifier only needs text. Both should return a single JSON object. The application validates the response. Model listings may include incompatible embedding, audio or text-only models.

Bellyflop stores each key in macOS Keychain under the provider and a hash of the full base URL. Changing the path or port selects a separate credential. The client rejects redirects and requires HTTPS outside loopback. A loopback address only describes the connection to the server on your Mac. Check whether your server forwards requests or keeps logs. Downloading a model contacts its registry.

Native Ollama rejects cloud tags and checks for remote aliases through `/api/show` before sending prompts or screenshots. For a separately managed daemon, [disable cloud features](https://docs.ollama.com/faq#how-do-i-disable-ollamas-cloud-features) as well. Cancelling a pull disconnects the request. Ollama manages partial files and may keep downloading if another client requested the same layers.

## Complete replies

Bellyflop checks the following before interpreting planner actions or classifier verdicts. A non-null provider error, including one returned with HTTP 200, stops the request. A reported output count above the requested limit also fails. A token limit cannot cap provider charges.

| Protocol | Accepted finish |
| --- | --- |
| [Ollama chat](https://docs.ollama.com/api/chat) | `done` is true and `done_reason` is `stop`. If the reason is absent, the generation count must be positive and below the output limit. |
| [Chat Completions](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create) | Exactly one choice with `finish_reason` set to `stop`. Servers that omit it fail the check. |
| [Anthropic Messages](https://platform.claude.com/docs/en/build-with-claude/handling-stop-reasons) | `stop_reason` is `end_turn` and the response has usable text. |

Run `swift test --filter InteropTests` to exercise local response fixtures. Test a server with sample data before sharing screen context.

## Faster replies on compatible servers

If a model spends its whole reply thinking, open **Models**, choose **Planner** or **Classifier**, and change **Reasoning**. LM Studio and OpenAI compatible connections have separate settings for each role.

| Setting | When to use it |
| --- | --- |
| Automatic | Start here. Bellyflop asks local Qwen3 models to skip extra reasoning. Other compatible models use their server settings. |
| Disabled | Try this when replies end early or take too long. The server receives `reasoning_effort: "none"`. |
| Server default | Use this if the server rejects the setting or you prefer its own reasoning policy. Bellyflop omits the option. |

Run **Test model** after changing the setting. The test uses the same reply limit as a live request, 2,048 tokens for the planner and 512 for the classifier. It sends a sample text request without your screen or session history.

Support depends on the server and model. [Ollama](https://docs.ollama.com/api/openai-compatibility), [llama.cpp](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md) and [vLLM](https://docs.vllm.ai/en/latest/features/reasoning_outputs/) describe how they interpret this option. A model that always reasons may still do some work before replying. [Qwen3.5 2B](https://huggingface.co/Qwen/Qwen3.5-2B#thinking-mode) can get stuck in a reasoning loop, and the model authors recommend controlling the mode through the server.

## Synthetic screen test

On 14 December 2026 we compared two local models on one M2 Pro with 16 GB memory and Ollama 0.40.22. This small test informed the default model choice. It measures one prediction at a time, with no live screen capture, OCR processing, mouse input or cloud requests.

We rendered a white 1000 × 700 JPEG at quality 0.8 with three 170 × 60 buttons and a 100 × 100 orange square. Positions use Bellyflop’s 0–1000 coordinates from the top left. The buttons were Reports at (150, 120), Cancel at (630, 875) and Export at (850, 875). The square was centred at (360, 500).

Each trial used the guide prompt from `Planner.request`, an empty history, no preferences, the action schema and the same JPEG. We asked “Point to the center of the [target].” In the second pass we supplied the exact three button centres as synthetic OCR text. We timed `ModelClient.complete` with a monotonic clock, including the metadata check. Native settings used temperature 0, 8,192 context tokens, a 160-token generation limit and `think: false`. A hit means the pointer fell inside the target.

| Target | Supplied OCR | Qwen3.5 2B pointer | Hit | Elapsed |
| --- | --- | --- | --- | --- |
| Export button | No | (850, 790) | No | 7.55 s |
| Reports button | No | (150, 80) | Yes | 2.45 s |
| Orange square | No | (300, 450) | No | 0.74 s |
| Export button | Yes | (900, 875) | Yes | 2.40 s |
| Reports button | Yes | (150, 120) | Yes | 0.56 s |
| Orange square | Yes | (420, 420) | No | 0.49 s |

`qwen3.5:2b` used MLX with MXFP8 weights and returned six valid pointers in 20–21 output tokens each. It missed the unlabelled square twice. `qwen3-vl:2b` used GGUF Q4_K_M weights and exhausted the 160-token limit in all six trials. At a 1,024-token limit, a retry on Export with OCR hit the centre in 8.10 seconds using 654 output tokens. Reports without OCR still exceeded the limit after 11.62 seconds.

The engines and quantizations differed. First-use loading, prompt caching and concurrent work can affect timing. These single trials on a simple layout cannot predict performance on other screens, tasks or hardware.

## Local adapter checks

On 15 December we used Ollama’s local compatibility endpoints with the same Qwen3.5 2B weights and synthetic OCR for two buttons. The target was Export at (744, 233). With server-default thinking, one Chat Completions request exhausted 2,048 output tokens. With the automatic reasoning option the adapter found the exact target in 3.8 seconds and returned 21 output tokens. Native Ollama remains the recommended route for this model.

We also exercised the Messages adapter against [Ollama’s compatible endpoint](https://docs.ollama.com/api/anthropic-compatibility). One run found the target in 32 seconds, another exhausted its token budget. These results describe a local compatibility server. They say nothing about the performance of Claude or hosted OpenAI models.

## Verification and references

Run `swift test --filter ProvidersTests` for protocol and request checks. Use `BELLYFLOP_TEST_KEYCHAIN=1 swift test --filter ProvidersTests` to include a temporary synthetic credential at a random .invalid address. The test deletes its item. Fixtures cannot verify a hosted account, model access or streaming latency. The measurements above concern local command bar models. See the [verification record](Testing.md) for separate checks.

- Ollama documents [chat parameters](https://docs.ollama.com/api/chat), [structured outputs](https://docs.ollama.com/capabilities/structured-outputs), [model listing](https://docs.ollama.com/api/tags) and [pull events](https://github.com/ollama/ollama/blob/main/docs/api.md#pull-a-model).
- [OpenAI Chat Completions](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create) and [GPT-6 Luna](https://developers.openai.com/api/docs/models/gpt-6-luna) describe response formats, token limits and reasoning effort.
- Anthropic documents [authentication](https://platform.claude.com/docs/en/api/overview), [Messages](https://platform.claude.com/docs/en/api/messages/create) and [vision input](https://platform.claude.com/docs/en/build-with-claude/vision).
- [LM Studio](https://lmstudio.ai/docs/developer/openai-compat/chat-completions) and [llama.cpp](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md) describe local Chat Completions servers.
