# Interruptible speech on a 16 GB Mac

Keep captions on by default. Stop and double Escape must work locally. On redirect, cancel playback, approval and inference.

## Source baseline

**v0.1.0 (a7cd427)** uses on-device Apple Speech or [whisper.cpp](https://github.com/ggml-org/whisper.cpp) with [Whisper weights](https://github.com/openai/whisper#license) (both MIT). `WhisperSegmenter` starts on six active frames out of eight (20 ms each) and ends after 720 ms of quiet. `WhisperCLI` launches per clip. Optional `VoiceGuide` keeps up to three earlier OCR samples without coordinates.

**[Live at ab96a64](https://github.com/tannerfaust/Bellyflop/tree/ab96a6407d079f7c78d96a613d04af3003e1109c), 15 December 2026.** `LiveSession.handle` sends silence during playback and for 260 ms after the last packet marked playing. `LiveWindows` uses 60 ms packets. Two voiced packets trigger onset, three permit output and ten quiet ones end speech. `LocalStream` cancels on new turns. A final can still queue behind its own preview. `ScreenFeed` deduplicates JPEGs. Local speech windows keep only onset and latest images.

## Synthetic results

Run `python3 -IBS streaming_replay.py` beside [the fixture](streaming_replay.py). Optionally pass a path to the `Sources` directory from commit `ab96a64` to check baseline file fingerprints. This simulation assumes aligned packets, delivered frames and idle monitoring off. No app, device or model tests.

| Input | Result |
| --- | --- |
| 300 ms above threshold | 5/5 voiced packets pass without playback, 0/5 during playback, 1/5 immediately afterwards. |
| 1,200 ms speech | Preview at 1,080 ms, final at 1,800 ms. A hypothetical 2,000 ms preview adds 1,280 ms of waiting. A 500 ms preview adds zero. |
| 12 s speech, all previews serviced | Nine overlapping requests carry 63.24 s of PCM. Final alone carries 12.60 s. |
| A at onset, B at 480 ms, A at 960 ms | Both requests see only A. A three-frame history retains B. |
| Google sender stalled after A, typed B queued, late A proposal | `sentJPEG` freezes A but `turnHasInput` admits B’s text. Flight checks still follow. |

The queued redirect is a baseline case. [The new Swift checks](../../Tests/BellyflopTests/LiveRequestTests.swift) reject calls during a pending text send, expire a waiting call at a turn boundary and separate typed goals from late speech. Sending text does not prove that a subsequent provider call belongs to it. Check the proposed step and target before approval.

## Changes since the baseline

[LocalStream](../../Sources/Bellyflop/LocalStream.swift) skips queued previews once speech goes quiet. A final cancels the pending preview without starting another turn. [Correction tests](../../Tests/BellyflopTests/LiveCorrectionTests.swift) hold a prediction open, change the screen or goal and release the old result. [Freshness tests](../../Tests/BellyflopTests/LiveFreshnessTests.swift) check the same race for silent commentary. The local client can cancel a request before the [server notices the disconnect](https://github.com/ggml-org/llama.cpp/blob/b13327/tools/server/server-queue.cpp#L521-L531). Measure answer latency separately from client cancellation.

## Brief changes during speech

The [online video evaluation paper](https://arxiv.org/abs/2501.05510) separates recall of a previous event from understanding the current screen. The [local replay](../Testing.md#live-reliability-checks--15-december-2026) tests this distinction on generated cards. It is independent of the paper’s benchmark.

Guide now keeps the starting view, one intervening change and the current view for the duration of a spoken question. It can remember B in A → B → A even if the first preview arrives after the return to A. The final request orders images, a short description of their sequence and original speech following the [Gemma input guidance](https://huggingface.co/google/gemma-4-E2B-it#4-modality-order). The model chooses a moment or a comparison. A detail read gets the chosen image and question only, with no authority to control the Mac. It adds latency. The selected moment itself can still be wrong.

## Changing-screen timing, 16 December 2026

The local Gemma replay in `LiveProofTests.updatesDuringOngoingSpeech` feeds generated audio and two synthetic screens through the stream and the panel. Times start at the first audio packet. The screen changes at 1.98 s and speech ends at 7.32 s. The first unambiguous answer must arrive during speech and stay correct.

| Same question | First text | First correct | Final answer | Wait after speech |
| --- | ---: | ---: | ---: | ---: |
| Previous prompt, one run | 6.74 s | 10.08 s | 10.08 s | 2.76 s |
| Labeled frames and answer-only previews, three runs | 4.47–4.50 s | 5.30–5.32 s | 10.28–10.36 s | 2.95–3.04 s |

The initial preview still mentioned both values. All three improved runs later identified the current value without reverting. The final response took slightly longer. These repeats measure one fixture on one Mac. They do not establish microphone latency, general accuracy or a typical response time.

## Proposed experiment

1. **Interrupt locally.** Enable [AVAudioEngine voice processing](https://developer.apple.com/videos/play/wwdc2019/510/) before starting shared input and playback, including [synthesized buffers](https://developer.apple.com/documentation/avfaudio/avspeechsynthesizer/write%28_%3Atobuffercallback%3A%29). Compare [WebRTC APM](https://webrtc.googlesource.com/src/+/refs/heads/main/api/audio/audio_processing.h) ([BSD](https://webrtc.googlesource.com/src/+/refs/heads/main/LICENSE)) with paired 10 ms render and capture blocks. Before packetization, feed echo-cancelled audio to [Silero VAD](https://github.com/snakers4/silero-vad) (MIT) in [512 samples at 16 kHz](https://github.com/snakers4/silero-vad/blob/v6.2/src/silero_vad/utils_vad.py#L55). Test cancelling playback after three consecutive positives (96 ms). Keep pre-roll. At silence run [Smart Turn v3.2](https://github.com/pipecat-ai/smart-turn) (BSD-2-Clause) on the last eight seconds, left-padded. Discard the verdict if speech resumes.
2. **Compare recognizers.** For English, Russian and Ukrainian compare Whisper against [Nemotron 3.5 ASR](https://huggingface.co/nvidia/nemotron-3.5-asr-streaming-0.6b) with [cached streaming](https://arxiv.org/abs/2312.17279) via [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0). The [multilingual Core ML export](https://huggingface.co/FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML) (OpenMDW 1.1) offers 560 and 1,120 ms chunks. English-only [Parakeet EOU](https://huggingface.co/nvidia/parakeet_realtime_eou_120m-v1) (NVIDIA Open Model License) detects endings with [160 or 320 ms chunks](https://huggingface.co/FluidInference/parakeet-realtime-eou-120m-coreml). Chunk lengths exclude compute.
3. **Load one planner.** Compare finalized text plus OCR via [Qwen3.5 2B](https://huggingface.co/Qwen/Qwen3.5-2B) against one final WAV plus frames via [Gemma 4 E2B](https://huggingface.co/google/gemma-4-E2B-it) (both Apache 2.0). `LiveAssets` lists 3.40 GB on disk for Gemma weights and projector. Defer [MiniCPM-o 4.5](https://arxiv.org/abs/2604.27393). Its [Apache 2.0 model card](https://huggingface.co/openbmb/MiniCPM-o-4_5) recommends M4 Max with ≥24 GB for full-duplex audiovisual streaming.
4. **Check the screen.** Keep up to three [timestamped](https://developer.apple.com/documentation/screencapturekit/scstreamframeinfo/displaytime) local changes per utterance for [past-event questions](https://arxiv.org/abs/2501.05510). Use only fresh coordinates. Clear history on scope change. [Gemini Live](https://ai.google.dev/api/live#BidiGenerateContentRealtimeInput) cannot guarantee cross-stream ordering. Keep it advisory. For control, bind one final request and image to a single turn. Recheck the target through Flight. Require separate API consent.

Compare previews on and off over 30 overlapping stops and 30 playback-only controls per route. Record time from speech onset to audible silence, endpoint to final reply, command errors, dropped packets and peak memory. Reject duplex on any missed stop, echo-triggered step or p95 cutoff over 250 ms. Block control if a stale proposal reaches review. These are proposed thresholds.
