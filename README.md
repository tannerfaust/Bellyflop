<p align="center"><img src="docs/images/Icon.png" width="116" alt=""></p>
<h1 align="center">Bellyflop</h1>
<p align="center">A Mac assistant that can see your screen, hear you and act in your apps.</p>
<p align="center"><a href="https://github.com/tannerfaust/Bellyflop/releases">Download</a> · <a href="#build-on-your-mac">Build</a> · <a href="docs/Guide.md">Guide</a> · <a href="docs/Providers.md">Models</a> · <a href="docs/Testing.md">Tests</a></p>
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/Bar.png">
    <img src="docs/images/BarLight.png" width="508" alt="The Bellyflop command bar with Review mode and a local Qwen model">
  </picture>
</p>

Press **Control Option Space** from another app. Ask where a control is, watch for a label, mark up the screen or walk through an edit. Give a new instruction mid-task. Press **Esc twice** to stop.

Bellyflop is an independent, MIT-licensed alternative to [Skydive](https://openai.com/index/meet-skydive/). It runs as a native Swift app. You can use it offline after downloading weights, or connect an API. It does not require a ChatGPT account.

## Live

<p><img src="docs/images/LiveBar.png" width="508" alt="Live session on Mac showing the answer to a question about a changing button"></p>

From another app, press **⌃⌥Space**, then **⇧⌘D**. Read the sharing prompt. Ask “What changed while I was talking?” or start with the microphone off and type. **⌘D** toggles the microphone during Live. **Stop** ends sharing.

- **On this Mac** runs Gemma 4 E2B on Apple silicon. It processes the sound of your voice and changing screen images together. It can answer before you finish speaking. No API key needed.
- **Gemini Live** streams to Google with your own API key. Check [setup, usage and pricing](docs/Providers.md#gemini-live) first.
- **Guide** can point things out or explain changes while you’re quiet. In Review and Assist, Live asks before each control step. Switching apps or displays ends sharing.

**Preview release.** Check the app, target and proposed action before you approve. The model can mishear speech, miss a screen change or suggest a wrong step.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/Dark.png">
    <img src="docs/images/Start.png" width="760" alt="Start page with built-in commands and a diver silhouetted beside an orange sun">
  </picture>
</p>

## Start in a minute

1. [Build from source](#build-on-your-mac) for Live. For a packaged version, check [Mac releases](https://github.com/tannerfaust/Bellyflop/releases) for supported features. Choose `arm64` for Apple silicon or `x86_64` for Intel. Preview ZIPs are ad hoc signed and lack Apple notarization.
2. Open the command bar with **⌃⌥Space**, select **Open Safari** and press Return. For a reviewed edit, click inside a blank document, bring the bar back and enter `Type Hello`. Check the destination before clicking **Allow once**. [First minute](docs/Guide.md#your-first-minute)
3. Open **Models**. Install the suggested Qwen3.5 2B model, select a model on an existing server or save an API key to Keychain. **Test model** checks a sample reply.
4. Visit **Practice**. The model chooses a swatch and applies it in a simulated window. Try with and without an image. Your screen and microphone stay off.
5. Under **Access**, grant only the permissions you want. Choose **Text** for on-device OCR or **Vision** to add a picture. Screen context starts off. Press **⌘D** in the bar for regular voice.
6. For Live, open **Live → On this Mac → Install** (3.4 GB), or set up Gemini Live. The regular planner and speech models are optional for Live. [First session](docs/Guide.md#live).

Try the [offline practice form](Scripts/Web/Form.html) in Safari after cloning the repo. Say “Put Jordan Lee in Full name and New York in City.” Bellyflop uses the labels to find those fields even if the page puts other controls between them. See [which controls work](docs/Guide.md#your-first-minute).

## Build on your Mac

Target macOS 14 or later. The interactive preview was tested on Apple silicon. Intel builds run through automated checks. [Ollama on Intel](https://docs.ollama.com/macos) uses the CPU. Use full Xcode with Swift 6 and CMake for the included whisper.cpp helper. The script verifies a pinned source archive and builds it locally. No administrator access is needed.

```sh
git clone https://github.com/tannerfaust/Bellyflop.git
cd Bellyflop
Scripts/install.sh
```

For an Apple Speech build without the C++ helper or network dependencies, run `WITH_WHISPER=0 Scripts/install.sh`. To build without installing, use `Scripts/build.sh` and open `.build/Bellyflop.app`. The install script leaves an existing copy untouched.

## What you can use

| Task | How it works |
| --- | --- |
| Guide | Explain a screen, point at a control, draw several shapes, leave a note, change its colors or size. No app control. |
| Watch | Watch for a text label locally or check a visible condition with a model. The watcher can only report what it sees. |
| Review | Check each model action before it runs. Direct launch and scrolling commands can run immediately. |
| Assist | Allow common navigation. Review model-proposed app launches unless a supported app matches the next named step. Clicks, drags and typing still need approval. |
| Full Access | Run commands, planned actions and Live steps without action prompts. Classifier blocks, data sharing prompts and usage limits still apply. Double Escape stops work. |
| Voice | Live text with on-device Apple Speech or local whisper.cpp. Download multilingual Base or use your own GGML weights. |
| Screen changes | With built-in Ollama in Guide, opt in to compare labels across a spoken phrase. Ask “What just disappeared?” |
| Models | Managed Ollama, existing Ollama, LM Studio, llama.cpp, OpenAI, Anthropic and compatible Chat Completions servers. |
| Quick commands | A small [local classifier](docs/experiments/IntentRouting.md) can suggest an editable command before you call a model. Press **⌘Return** to edit it. |
| Action checks | An optional second model and your rules can block an action or ask for review. Built-in checks still apply. |
| Interrupt | Start a new phrase, move the mouse or type in another app to pause. Resume before any input has started, or edit your request. Stop, close or double Escape to cancel. |

<p align="center"><img src="docs/images/Review.png" width="508" alt="Review in Notes with proposed text, Cancel and Allow once"></p>

## Privacy and scope

The app keeps session context in memory. **New session** clears the transcript, counters, annotations and remote consent. Preferences persist locally. API keys use macOS Keychain. When you choose a remote provider, review what it receives in the [privacy guide](SECURITY.md). Downloads still contact the relevant registries.

Live uses the entire display under the pointer, even if ordinary screen context is Off. Local Live runs repeated inference on overlapping audio windows and selected frames. Gemini Live uses a persistent network connection. Neither path guarantees every visual change will be seen. The assistant never has a shell tool. Desktop automation carries risk, including misleading screen content, focus changes and partially completed operations. There is no automatic rollback or guarantee of accuracy.

Read the [reference research](docs/Skydive.md), [model measurements](docs/Providers.md), [architecture](docs/Architecture.md), [experiments](docs/experiments/README.md), [test record](docs/Testing.md) and [contribution guide](CONTRIBUTING.md).

[MIT license](LICENSE) · [Third-party notices](docs/Notices.md). Independent project, unaffiliated with OpenAI.
