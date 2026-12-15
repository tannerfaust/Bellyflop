# Reliable guidance, correction and control

The first test is a change of mind. Ask for a pointer to Coral. Request a click, then say “Click Sky” while Coral is awaiting review. Even if the old approval arrives, only Sky and Apply should receive clicks. The palette must end on Sky. That single task checks guidance, speech, cancellation, review and the effect of the action.

Run `swift test --filter redirectBetweenGuidanceAndApproval`. The test drives real command handlers with simulated speech events, no microphone or API. [The test](../../Tests/BellyflopTests/RedirectTests.swift) checks the palette independently of the assistant’s reply. [The export tests](../../Tests/FlightTests/InteractionTests.swift) also cover a disk-full response. Arbitrary desktop results still need human verification.

## What to build next

Use [Skydive’s documented interactions](../Skydive.md) as a reference. Keep the common actions local. Give each model the evidence needed for its job, and keep approval and input in the app.

| Priority and owners | Experiment | Evidence required before expanding control |
| --- | --- | --- |
| 1 · Voice, interaction and QA | Interrupt during playback and while waiting for review. Deliver delayed replies in different orders. | No stale review or action. Stop stays local. Measure speech onset to silence separately from cancellation. Test keyboard and VoiceOver access. [Streaming](Streaming.md) |
| 2 · Vision and desktop | Vary languages, scaling, word boundaries, duplicate labels and icons. Compare OCR centres with range boxes. | Measure correct and wrong targets separately. Ambiguous clicks must stop. [Grounding](../Grounding.md) |
| 3 · Providers and ML | Compare fixed local planning with local lookup, a planner and an independent reviewer. Repeat on user-selected API routes with sample data after consent. | Track verified outcomes, calls, memory, time and cost. No implicit upload or fallback. Check refusals, incomplete replies and endpoint changes. [Routing](Routing.md) and [provider checks](../Providers.md#complete-replies) |
| 4 · QA and product | Vary layouts and timing, hold out task families and inject failures. | Score final state separately from disallowed intermediate actions. Report both mean success and the fraction passing all three trials. [OSWorld](https://arxiv.org/abs/2404.07972), [ToolSandbox](https://arxiv.org/abs/2408.04682) and [τ-bench](https://arxiv.org/abs/2406.12045) inform these measures. |

## Local intent classification

[Replay 290 typed requests](IntentRouting.md) to compare exact commands, editable suggestions, argument preservation and refusals. The run uses synthetic inputs and no models or system events.

## Run the small experiments

From the repository root, use Python 3.10 or later. The scripts need no packages, network, API key or device permissions.

| Command | Synthetic result and decision |
| --- | --- |
| `python3 -IBS docs/experiments/click_projection.py` | All 36 correct proposals had the same reviewer inputs as at least one wrong proposal across the tested states. Check target and effect locally. A second text model alone cannot resolve identical inputs. |
| `python3 -IBS docs/experiments/watch_replay.py` | With fixed observations, skipping identical waits saved 992 of 8,064 simulated calls. At a fixed number of polls the watch can also end sooner. Measure coverage at equal elapsed time before adding timed watches. |
| `python3 -IBS docs/experiments/streaming_replay.py` | In the simulated playback overlap, all five packets of a 300 ms utterance were muted. Evaluate echo cancellation before relying on spoken interruption. |

These replays isolate assumptions. They measure neither real model quality nor microphone or desktop latency. Keep model, hardware and provider results in a separate [test record](../Testing.md).
