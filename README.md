<p align="center"><img src="docs/images/Icon.png" width="116" alt=""></p>
<h1 align="center">Bellyflop</h1>
<p align="center">A voice and text command bar for your Mac. Bring your own models.</p>
<p align="center"><a href="https://github.com/tannerfaust/Bellyflop/releases">Download</a> · <a href="#build-on-your-mac">Build</a> · <a href="docs/Guide.md">Guide</a> · <a href="docs/Providers.md">Models</a> · <a href="docs/Testing.md">Tests</a></p>
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/Bar.png">
    <img src="docs/images/BarLight.png" width="508" alt="The Bellyflop command bar with Review mode and a local Qwen model">
  </picture>
</p>

Press **Control Option Space** from another app. Ask where a control is, watch for a label, mark up the screen or walk through an edit. Give a new instruction mid-task. Press **Esc twice** to stop.

Bellyflop is an independent, MIT-licensed alternative to [Skydive](https://openai.com/index/meet-skydive/). It runs as a native Swift app. You can use it offline after downloading weights, or connect an API. It does not require a ChatGPT account.

**Preview release.** The command bar, local models and practice task are usable today. Live capture and input depend on macOS permissions. Small models make mistakes. Read the proposed action and check its target before you approve it.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/Dark.png">
    <img src="docs/images/Start.png" width="760" alt="Start page with built-in commands and a diver silhouetted beside an orange sun">
  </picture>
</p>

## Start in a minute

1. Get the [Mac build](https://github.com/tannerfaust/Bellyflop/releases/tag/v0.1.0) or build locally. Choose `arm64` for Apple silicon or `x86_64` for Intel. The preview ZIP is ad hoc signed and has no Apple notarization. If macOS blocks it, use the source build below.
2. Launch Bellyflop and choose **Open command bar**. Type `Open Calculator`, `What is 17 times 19?` or `Note Take a break`. Use `Clear drawings` to remove the note.
3. Open **Models**. Install the suggested Qwen3.5 2B model, select a model on an existing server or save an API key to Keychain. **Test model** checks a sample reply.
4. Visit **Practice**. The model chooses a swatch and applies it in a simulated window. Try with and without an image. Your screen and microphone stay off.
5. Under **Access**, grant only the permissions you want. Choose **Text** for on-device OCR or **Vision** to add a picture. Screen context starts off. Press **⌘D** in the bar for voice.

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
| Assist | Allow common navigation while retaining review for clicks, drags, typing and other consequential inputs. |
| Voice | Live text with on-device Apple Speech or local whisper.cpp. Download multilingual Base or use your own GGML weights. |
| Screen changes | With built-in Ollama in Guide, opt in to compare labels across a spoken phrase. Ask “What just disappeared?” |
| Models | Managed Ollama, existing Ollama, LM Studio, llama.cpp, OpenAI, Anthropic and compatible Chat Completions servers. |
| Classifier | A second model and your own rules can block an action or ask for review. Built-in checks still apply. |
| Interrupt | Start a new phrase, move the mouse or type in another app to pause. Resume before any input has started, or edit your request. Stop, close or double Escape to cancel. |

<p align="center"><img src="docs/images/Review.png" width="508" alt="Review in Notes with proposed text, Cancel and Allow once"></p>

## Privacy and scope

The app keeps session context in memory. **New session** clears the transcript, counters, annotations and remote consent. Preferences persist locally. API keys use macOS Keychain. When you choose a remote provider, review what it receives in the [privacy guide](SECURITY.md). Downloads still contact the relevant registries.

Bellyflop uses a local display stream during screen tasks. Models receive selected frames, OCR and transcripts. This differs from Skydive’s continuous audiovisual inference. The assistant never has a shell tool. Desktop automation carries risk, including misleading screen content, focus changes and partially completed operations. There is no automatic rollback or guarantee of accuracy.

Read the [reference research](docs/Skydive.md), [model measurements](docs/Providers.md), [architecture](docs/Architecture.md), [experiments](docs/experiments/README.md), [test record](docs/Testing.md) and [contribution guide](CONTRIBUTING.md).

[MIT license](LICENSE) · [Third-party notices](docs/Notices.md). Independent project, unaffiliated with OpenAI.
