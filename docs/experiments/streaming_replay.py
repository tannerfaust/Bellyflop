"""Offline policy simulation of the Live path at ab96a64. Python 3.9+, no devices.

Synthetic levels and already-delivered frame IDs only. No Swift execution, model,
wall clock, or network. Optional argument is the Sources directory from ab96a64.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from hashlib import sha256
from pathlib import Path
import sys


# Short SHA-256 fingerprints of the inspected release commit ab96a64.
SNAPSHOT = {
    "Bellyflop/LiveSession.swift": "92282cfff466ac19",
    "Bellyflop/LiveWindow.swift": "b1b67e3d9d88d7df",
    "Bellyflop/LocalStream.swift": "7b5287608a23e0ac",
    "Voice/LiveMicrophone.swift": "6c40ad078ca801e0",
    "Voice/LiveSpeaker.swift": "3afc6f323d364f3a",
    "Providers/GeminiLive.swift": "920f45c49b13a4f7",
}
PACKET = 60  # ms, 960 samples at 16 kHz
TAIL = 260   # ms from the last packet observed during playback


def check(label, result, expected):
    if result != expected:
        raise AssertionError(f"{label} expected {expected}, got {result}")
    print(f"{label}  {result}")


@dataclass
class Trace:
    passed: int = 0
    onset: int | None = None
    windows: list = field(default_factory=list)
    recent: tuple = ()  # Proposed bounded local history of changes, outside source.


def replay(start, length, playing_through=0, frames=None):
    """One contiguous burst in ms. Packets arrive at their end time, no jitter."""
    if any(ms % PACKET for ms in (start, length, playing_through)):
        raise ValueError("Fixture times must align to packet boundaries")
    if length > 22000:
        raise ValueError("This replay excludes the 24 second cap")
    result = Trace()
    latest, first = "A", None
    muted_until = count = quiet = last_preview = 0
    for t in range(PACKET, start + length + 10 * PACKET + 1, PACKET):
        latest = (frames or {}).get(t, latest)
        if t <= playing_through:  # LiveSession.handle
            muted_until = t + TAIL
        # Levels 0.8 and 0 always straddle LiveWindows' clamped 0.27...0.57 threshold.
        active = start < t <= start + length and t >= muted_until
        result.passed += int(active)
        if result.onset is None:
            count = count + 1 if active else 0
            if count < 2:
                continue
            result.onset = t
            first = latest
        else:
            count += 1
        if result.recent[-1:] != (latest,):
            result.recent = (*result.recent, latest)[-3:]
        quiet = 0 if active else quiet + 1
        final = quiet >= 10
        preview = count - last_preview >= (25 if last_preview else 18) and quiet < 4
        if (final or preview) and result.passed >= 3:
            images = (latest,) if first == latest else (first, latest)
            result.windows.append(("final" if final else "preview", t, images))
            last_preview = count
        if final:
            break
    return result


def playback():
    # Speech overlaps a 1200 ms reply, or begins just after the last playing packet.
    for start, through, expected in [
        (600, 0, (5, 720, 1500)),
        (600, 1200, (0, None, None)),
        (1200, 1200, (1, None, None)),
        (1260, 1200, (2, 1560, None)),
        (1320, 1200, (3, 1560, 2220)),
    ]:
        trace = replay(start, 300, through)
        end = trace.windows[-1][1] if trace.windows else None
        check(f"burst @{start} playback through {through}, passed/onset/final",
              (trace.passed, trace.onset, end), expected)


def local():
    # Two distinct changes are delivered between the first and last screen.
    trace = replay(0, 1200, frames={480: "B", 960: "A"})
    check("local windows", trace.windows,
          [("preview", 1080, ("A",)), ("final", 1800, ("A",))])
    check("proposed three-change history", trace.recent, ("A", "B", "A"))
    changed = replay(0, 1200, frames={480: "B"})
    check("persistent change control", changed.windows[-1][2], ("A", "B"))

    # Start on packet 1 with no lead-in. Every snapshot includes the audio so
    # far. Assume each request completes before the next arrives, without reuse.
    windows = replay(0, 12000).windows
    check("12 s speech, requests/total PCM ms/final PCM ms",
          (len(windows), sum(t for _, t, _ in windows), windows[-1][1]), (9, 63240, 12600))

    # One running preview. LocalStream holds the final until predict returns.
    (_, preview, _), (_, final, _) = trace.windows
    for service, expected in [(500, 0), (720, 0), (2000, 1280)]:
        wait = max(0, preview + service - final)
        check(f"assumed preview {service} ms, extra final wait (ms)", wait, expected)


def cloud(*events):
    """Valid new A call, unchanged target. Each poll occurs within the 1.5 s wait."""
    sent_jpeg = "image A"
    history_input = ""
    waiting_image = None
    turn_has_input = False
    outbox = []
    for event in events:
        if event == "submit B":
            waiting_image = None  # withdraw() only knows proposals received already
            history_input = "request B"
            turn_has_input = True
            outbox.append(history_input)
        elif event == "capture B":
            outbox.append("image B")  # sender suspended, sentJPEG stays A
        elif event == "call A":
            waiting_image = sent_jpeg
        elif event in ("request A", "request B"):  # one transcript fragment
            history_input = (history_input if turn_has_input else "") + event
            turn_has_input = True
        elif event == "complete":
            turn_has_input = False
        elif event == "cancel A":
            waiting_image = None
        elif event == "poll":
            if waiting_image and turn_has_input and history_input:
                return history_input, waiting_image, len(outbox)
        else:
            raise ValueError(event)
    return None


def proposals():
    check("matched context, unsent inputs",
          cloud("request A", "call A", "poll"), ("request A", "image A", 0))
    check("late A after redirect, unsent inputs",
          cloud("request A", "submit B", "capture B", "call A", "poll"),
          ("request B", "image A", 2))
    check("redirect withdraws a known call", cloud("call A", "submit B", "poll"), None)
    waiting = ("call A", "poll", "complete")
    check("transcript after completion during wait",
          cloud(*waiting, "request B", "poll"), ("request B", "image A", 0))
    check("cancel during wait", cloud(*waiting, "cancel A", "request B", "poll"), None)


def main():
    if len(sys.argv) > 2:
        raise SystemExit("Run python3 streaming_replay.py [Sources]")
    if len(sys.argv) == 2:
        for name, digest in SNAPSHOT.items():
            source = Path(sys.argv[1]) / name
            if not source.is_file() or not sha256(source.read_bytes()).hexdigest().startswith(digest):
                raise SystemExit(f"Missing or changed {name}. Use the Sources directory from ab96a64.")
        print("Six ab96a64 source fingerprints match")
    playback()
    local()
    proposals()


if __name__ == "__main__":
    main()
