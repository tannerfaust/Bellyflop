# Dependencies and licenses

Bellyflop source and original artwork are distributed under the [MIT license](../LICENSE). No Skydive code, model weights or product assets are included.

- The full app builds and bundles the command-line helper from [whisper.cpp v1.9.6](https://github.com/ggml-org/whisper.cpp/tree/v1.9.6), including its ggml code. The [upstream MIT license](https://github.com/ggml-org/whisper.cpp/blob/v1.9.6/LICENSE) ships in `Contents/Resources/Whisper-LICENSE`. The helper uses upstream’s embedded [miniaudio](https://github.com/ggml-org/whisper.cpp/blob/v1.9.6/examples/miniaudio.h) under its public domain option.
- Optional multilingual [Whisper Base weights](https://huggingface.co/ggerganov/whisper.cpp) are a GGML conversion of [OpenAI Whisper](https://github.com/openai/whisper). See its [MIT license](https://github.com/openai/whisper/blob/main/LICENSE).
- The optional runtime comes from [Ollama v0.40.22](https://github.com/ollama/ollama/releases/tag/v0.40.22). It downloads separately with upstream licenses. See [Ollama’s license](https://github.com/ollama/ollama/blob/v0.40.22/LICENSE).
- The recommended [Qwen3.5 2B model](https://ollama.com/library/qwen3.5:2b) downloads separately. Each model’s own license applies. Review the terms for your chosen weights and provider.
- Local Live downloads the Apple silicon runtime from [llama.cpp b13327](https://github.com/ggml-org/llama.cpp/releases/tag/b13327). See its [MIT license](https://github.com/ggml-org/llama.cpp/blob/b13327/LICENSE) and the notices in the upstream package.
- [Gemma 4 E2B](https://huggingface.co/google/gemma-4-E2B-it) is published by Google DeepMind under [Apache 2.0](https://www.apache.org/licenses/LICENSE-2.0). The [GGUF conversion](https://huggingface.co/ggml-org/gemma-4-E2B-it-GGUF) supplies the Q4_0 model and Q8_0 audio and vision encoder. Both download separately. [LiveAssets.swift](../Sources/Bellyflop/LiveAssets.swift) pins the revision, filenames, sizes and hashes.
- Gemini Live is an optional hosted service subject to [Google’s Gemini API terms](https://aistudio.google.com/docs/terms). Bellyflop includes no Google API key.
- Apple frameworks, system fonts and system symbols are supplied by macOS. The pool illustration and the icon are drawn in Swift. The icon source is [Scripts/Icon.swift](../Scripts/Icon.swift).
