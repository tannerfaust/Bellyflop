"""Offline model of Runner.watchUntil, a7cd427 vs 0ec31dc. Python 3.10+.

No Swift, OCR, model, service, screen or wall clock. Milliseconds are inputs.
Only the changing OCR bytes and optional JPEG bytes of a fixed watch request
vary here. Assume consent, budget and focus checks pass unless interrupted.
"""
from itertools import product
from typing import NamedTuple

POLLS, GAP, CAPTURE = 12, 850, 50
A = (b"Progress", b"grey")
B = (b"Progress", b"amber")
V = (b"Progress", b"green")
T = (b"Complete", b"grey")
VISIBLE = {V, T}


class Run(NamedTuple):
    state: str
    polls: int
    calls: int
    sampled_ms: int
    returned_ms: int


def run(policy, observe, delay=1500, polls=POLLS, flip=None):
    """None interrupts before memo lookup. flip injects one wrong provider decision."""
    assert policy in ("always", "exact", "ocr-only", "last", "paced")
    now = calls = last_wait_ms = 0
    previous = None
    for i in range(polls):
        sampled = now + CAPTURE
        frame = observe(i, sampled)
        if frame is None:
            return Run("stopped", i + 1, calls, sampled, sampled)
        key = frame[0] if policy == "ocr-only" else frame
        skip = policy != "always" and previous == key
        if skip and not (policy == "last" and i == polls - 1):
            # A pacing alternative pays the last observed wait latency in idle
            # time after a skip, without delaying termination on the final poll.
            now = sampled + (last_wait_ms if policy == "paced" and i + 1 < polls else 0)
        else:
            calls += 1
            now = sampled + (delay(calls) if callable(delay) else delay)
            if (frame in VISIBLE) != (calls == flip):
                return Run("answered", i + 1, calls, sampled, now)
            previous, last_wait_ms = key, now - sampled
        now += GAP
    return Run("limit", polls, calls, sampled, now - GAP)


def scripted(policy, frames, flip=None):
    return run(policy, lambda i, t: frames[i], polls=len(frames), flip=flip)


def check_fixed_sequences():
    total = lost = base_calls = exact_calls = 0
    for frames in product((A, B, V, T), repeat=6):
        baseline, exact, ocr = (scripted(p, frames) for p in ("always", "exact", "ocr-only"))
        expected = next((j for j, f in enumerate(frames, 1) if f in VISIBLE), None)
        assert (baseline.state, baseline.polls) == (
            ("limit", 6) if expected is None else ("answered", expected))
        assert exact[:2] == baseline[:2] and exact.calls <= baseline.calls
        total += 1
        base_calls += baseline.calls
        exact_calls += exact.calls
        lost += ocr[:2] != baseline[:2]
    print("Six-poll traces, always calls, exact calls, OCR-only outcome/poll differences")
    print(total, base_calls, exact_calls, lost)
    assert lost > 0
    assert scripted("exact", [A, A, B, A]).calls == 3
    assert scripted("exact", [A, A, None, T])[:3] == ("stopped", 3, 1)
    assert scripted("exact", [A, V])[:3] == ("answered", 2, 2)
    assert scripted("ocr-only", [A, V]).state == "limit"
    assert scripted("exact", [(b"busy", None), (b"ready", None)]).calls == 2
    # Deliberately contradictory replies. A last retry can repair or invent success.
    print("Policy, constant wait calls, first false wait on visible, second false answer on absent")
    for p in ("always", "exact", "last", "paced"):
        stuck = scripted(p, [A] * POLLS)
        repair = scripted(p, [T] * POLLS, flip=1)
        phantom = scripted(p, [A] * POLLS, flip=2)
        print(p, stuck.calls, repair.state, phantom.state)
        assert repair.state == phantom.state == ("answered" if p in ("always", "last") else "limit")
        assert stuck.state == "limit" and stuck.polls == POLLS


def check_clock():
    # Fixed onset grid, paired across policies. No probability model or timing claims.
    onsets = range(100, 26401, 100)
    print("Delay ms, visible ms, policy, N, calls, seen, expired by reply, last idle sample ms")
    for delay, visible_ms in product((150, 1500), (None, 600)):
        baseline = []
        for p in ("always", "exact", "paced"):
            rows = []
            for start in onsets:
                def observe(i, t):
                    return V if start <= t and (visible_ms is None or t < start + visible_ms) else A

                rows.append(run(p, observe, delay))
            answered = [r for r in rows if r.state == "answered"]
            expired = sum(r.state == "answered" and visible_ms is not None
                          and r.returned_ms >= start + visible_ms for r, start in zip(rows, onsets))
            horizon = run(p, lambda i, t: A, delay).sampled_ms
            print(delay, visible_ms or "stable", p, len(rows), sum(r.calls for r in rows),
                  len(answered), expired, horizon)
            samples = [(r.state, r.sampled_ms) for r in rows]
            if p == "always":
                baseline = samples
            elif p == "paced":
                assert samples == baseline  # same sample times under constant cost only
            if visible_ms is None:
                assert len(answered) == sum(t <= horizon for t in onsets)
            elif delay >= visible_ms:
                assert expired == len(answered)


def check_variable_costs():
    # A slow first inference can inflate the pacing estimate, a fast one can shrink it.
    print("First/later model ms, last idle sample ms for always/exact/paced")
    for first, later in ((1500, 150), (150, 1500)):
        def cost(call):
            return first if call == 1 else later

        end = [run(p, lambda i, t: A, cost).sampled_ms for p in ("always", "exact", "paced")]
        print((first, later), end)
        intervals = POLLS - 1
        base = CAPTURE + intervals * (GAP + CAPTURE)
        assert end == [base + first + later * (intervals - 1),
                       base + first, base + first * intervals]


if __name__ == "__main__":
    check_fixed_sequences()
    check_clock()
    check_variable_costs()
