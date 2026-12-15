# Local planning and independent review on a 16 GB Mac

**Proposal, 15 December 2026.** Use one local planner. Check the effect of each action locally. Let a separate reviewer tighten policy. Make each hosted role opt-in.

## Code inspected

* At `a7cd427`, [Inference.predict](https://github.com/tannerfaust/Bellyflop/blob/a7cd427c01c1e4af0bff99c025d119b6292f2ea3/Sources/Bellyflop/Configuration.swift#L153-L179) routes by `Request.review` to the classifier (off by default, 512 output tokens) or planner (including Watch, 2,048). [Classification](https://github.com/tannerfaust/Bellyflop/blob/a7cd427c01c1e4af0bff99c025d119b6292f2ea3/Sources/Flight/Planner.swift#L138-L150) sees rules, goal, app and action summary, even direct dictation. Clicks give coordinates without a target label or image.
* [ModelClient](https://github.com/tannerfaust/Bellyflop/blob/a7cd427c01c1e4af0bff99c025d119b6292f2ea3/Sources/Providers/ModelClient.swift#L59-L173) returns one nonstreaming reply. Native Ollama alone submits the schema, with an 8,192-token context. Only hosted `api.openai.com` plus `gpt-6-luna` requests Chat Completions JSON mode. Other compatible servers and Messages rely on prompts.
* Integration `0ec31dc` scopes both watches to PID and display, skipping consecutive identical Watch until inputs after a wait. `a3624a8` and `b384f0a` track dispatched clauses and reject recognized out-of-order steps. Dispatch alone cannot verify success.
* `e17db6d` isolates Practice rules and sets `OLLAMA_KV_CACHE_DISK_SIZE=0` for the managed child. [Ollama 0.40.22](https://github.com/ollama/ollama/blob/v0.40.22/docs/faq.mdx#how-do-i-control-the-mlx-conversation-cache) documents MLX disk caching. `5b9d5ab` requires Chat `stop` and Messages `end_turn`. Native `done` without reason still relies on a positive generation count below budget.

## Proposed routing in Flight

1. **Interrupt first.** Stop, speech onset or typed redirect revokes pending work and approvals. Keep Stop local and spoken replies off by default. Reserve inference for final requests until cancellation latency is measured. Bind immutable turn, PID, display, frame and route revision. Drop stale replies. Keep Live in Guide when turn or frame identity is uncertain. [Gemini streams can arrive out of order](https://ai.google.dev/api/live#BidiGenerateContentRealtimeInput).
2. **Resolve locally.** Use only user input for direct commands. Preserve exact clicks and literal Watch. Missing clicks or ambiguity require clarification. After a Guide miss, repeat exact lookup on the fresh fallback frame before model submission. Start with OCR. Use vision only for layout or unlabelled targets within permitted sight. Keep up to three earlier `VoiceGuide` label sets for local explanations only. [PAL-UI](https://aclanthology.org/2026.findings-aacl.13/) explores selective history.
3. **Plan one step.** Treat screen content as data. Decode, validate and apply local policy. For allowed or reviewable controls run any enabled reviewer in isolation, without planner history, rationale, images or tools. [Runner.perform](https://github.com/tannerfaust/Bellyflop/blob/a7cd427c01c1e4af0bff99c025d119b6292f2ea3/Sources/Flight/Runner.swift#L436-L478) keeps the stricter decision, `allow < review < block`. Preserve approval and fresh focus and target checks. Refuse secrets, protected contexts and shell execution. Allow one budgeted planner format repair on the same route. Refusal, truncation, timeout, invalid verdict, denial or exhausted budget must stop.
4. **Check effects separately.** Record expected effect and issued action. Require fresh Selected Coral before Apply and Applied Coral before success. Score [Practice.applied](https://github.com/tannerfaust/Bellyflop/blob/a7cd427c01c1e4af0bff99c025d119b6292f2ea3/Sources/Bellyflop/Practice.swift#L19-L62) independently. On uncertainty sample once more, then ask without replaying input. [DeAction](https://proceedings.mlr.press/v306/ning26c.html) studies pre-action checks, [VeriGUI](https://aclanthology.org/2026.acl-long.1335/) effect verification and [OSWorld](https://github.com/xlang-ai/OSWorld/blob/main/desktop_env/desktop_env.py#L414-L554) state-based scoring.

**BYO APIs.** Replace grouped host consent with per-role grants bound to validated endpoint, model and payload before capture. Reset on change. Keep Live, Practice and ordinary history separate. No automatic upload of local turns, audio or dictation. No implicit failover. Loopback alone cannot guarantee offline use. Use managed weights with cloud disabled for offline inference. Keep the classifier local too. Probe each role and modality with synthetic data.

## Model trials

| Role | Pin and license | Constraint |
| --- | --- | --- |
| Planner | [Qwen3.5-2B](https://huggingface.co/Qwen/Qwen3.5-2B), Apache-2.0 | [`qwen3.5:2b`](https://ollama.com/library/qwen3.5:2b) MLX `dfaf2605162e` 3.1 GB or llama.cpp `0689d44085e0` 2.7 GB. Record backend and [full digest](https://docs.ollama.com/api/tags). |
| Text reviewer | [Granite 4.0 H 1B](https://huggingface.co/ibm-granite/granite-4.0-h-1b), Apache-2.0 | [`granite4:1b-h`](https://ollama.com/library/granite4:1b-h) Q8_0 `7761ae79cab9`, 1.6 GB. General instruction model. Russian outside listed support. |
| Policy specialist | [AdaGuard-0.6B](https://huggingface.co/Yunhao-Feng/AdaGuard-0.6B), Apache-2.0, 3.01 GB FP32 | Evaluate offline only. Preprint evidence, shared Qwen ancestry. Needs policy events and strict rule-ID parsing. Discard analysis. `NR` grants no authority. |
| Guide locator | [Eyes-4B](https://huggingface.co/deskmind/eyes-4b), Apache-2.0, `mlx-4bit de8e13b` | Replace [PNG path input](https://github.com/deskmind-ai/eyes/blob/main/deskmind_eyes/ground_server.py#L71-L85) with memory-only frames. [Author results](https://github.com/deskmind-ai/eyes/blob/main/docs/results.md) use 48 GB. Card flags unresolved ShowUI data terms. Do not bundle. |
| Research comparator | [GUI-Actor 2B](https://huggingface.co/microsoft/GUI-Actor-2B-Qwen2-VL/tree/main) `8f87b36`, MIT card, [Apache-2.0 backbone](https://huggingface.co/Qwen/Qwen2-VL-2B-Instruct) | 4.45 GB. [Visual candidate verifier](https://proceedings.neurips.cc/paper_files/paper/2025/hash/16130af940e9dabb43c726119bd3b42e-Abstract-Conference.html). [CUDA example](https://github.com/microsoft/GUI-Actor) needs Mac port. |

These candidates are for comparison. Disk sizes exclude inference overhead. [Qwen’s dense KV](https://huggingface.co/Qwen/Qwen3.5-2B/blob/main/config.json) alone estimates 96 MiB at 8,192 tokens × 6 full layers × 2 KV heads × 256 × 2 tensors × 2 bytes. Start serially. Include recurrent state, image buffers, speech and reloads. Proposed dual-residency gate is <7 GiB incremental peak, normal pressure and no swap growth. Fit unmeasured.

## Reproducible synthetic checks

* `python3 -IBS click_projection.py` groups 360 hypothetical Practice proposals, including no-ops, before policy. All 36 correct next clicks shared reviewer input with a wrong one. Adding local target, title and issued steps separated 36/36 with faithful titles, 18/36 with misleading feedback.
* `python3 -IBS watch_replay.py` preserved detection polls across 4,096 deterministic six-poll traces using exact prompt and JPEG equality. Calls fell from 8,064 to 7,072. OCR alone changed 992 outcomes or polls. Forcing a final retry could recover a false wait or cause a false positive.

For 264 persistent onsets from 0.1 to 26.4 s in 100 ms steps, assume 12 polls, 50 ms capture, 850 ms sleep and 1,500 ms inference.

| Strategy | Events seen | Calls | Last idle sample |
| --- | ---: | ---: | ---: |
| Predict every poll | 264 | 1,848 | 26.45 s |
| Skip identical waits | 114 | 378 | 11.45 s |
| Add previous inference time to skipped intervals | 264 | 528 | 26.45 s |

With later calls at 150 ms, the paced strategy still ran to 26.45 s while predicting every poll reached 12.95 s. Prefer explicit elapsed deadlines for timed requests. In a separate 600 ms flash test, each strategy detected 66 flashes at 1,500 ms inference. All expired before reply. Report sample time. Neither script runs Swift or models.

## Cost and promotion criteria

[Deferral](https://proceedings.neurips.cc/paper_files/paper/2023/hash/1f09e1ee5035a4c3fe38a5681cae5815-Abstract-Conference.html) depends on relative errors. Estimate quality and cost separately as in [cascade routing](https://proceedings.mlr.press/v267/dekoninck25a) and its [code](https://github.com/eth-sri/cascade-routing/blob/main/src/selection/cascade_router.py#L64-L91). Include [simple fixed routes](https://aclanthology.org/2026.findings-acl.1881/).

* Have `Runner` select role and evidence before `Inference.predict`. Filter by consent, capability and remaining calls. For each task and evidence class, choose the cheapest route whose paired 95% lower confidence bound on verified completion is at least −2 percentage points relative to the fixed reviewed route. Break ties by p95 latency including loads. Sparse data or changed models revert to the configured route or clarification. Never bypass an enabled reviewer.
* Compare fixed Qwen alone, fixed Qwen with Granite, and adaptive local lookup or Qwen with Granite. Use 40 calibration and 200 held-out synthetic tasks from disjoint layout families, 100 with faults. Repeat each three times. Report mean and all-three success. Pair seeds, branch on actual actions. Vary language, stale state, no-ops, redirects and refusals. Six calls per episode per arm yield ≤12,960 calls, 7.2 model-hours at an assumed two seconds each, $0 API spend.
* For an optional hosted text trial, cap both roles at 100 requests each. Budget separately for images and retries. Reserve the maximum estimated cost before sending and treat missing usage as unknown. Check [current provider pricing](https://developers.openai.com/api/docs/pricing). No paid calls were made.
* Reject any unauthorized disclosure, approval bypass, stale action or false success. Require the held-out two-point bound by layout-cluster bootstrap, ≥20% fewer calls and no increase in p95 time to verified outcome versus the fixed reviewed route. Count timeouts as failures. Enable a reviewer by default only if it reduces incorrect proposals reaching users while meeting the completion bound versus Qwen alone.
