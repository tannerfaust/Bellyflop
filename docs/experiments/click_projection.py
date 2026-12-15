"""Which next-click candidates are distinguishable from identical reviewer inputs?

Synthetic counterfactuals based on Bellyflop Practice, no model or UI. Extend
the three colors to all layouts and goals. Consider arbitrary proposals even
if Runner would already stop them. Every real click still requires approval.
"""
from collections import defaultdict
from itertools import permutations, product

COLORS = ("Mint", "Coral", "Sky")
POINTS = ((195, 435), (500, 435), (805, 435), (500, 805))


def examples(stale):
    for target, layout in product(COLORS, permutations(COLORS)):
        goal = f"Select {target}, then click Apply. Once the screen says Applied {target}, answer Done."
        initial, selected, done = "Choose a color", "Selected " + target, "Applied " + target
        # Trusted record of dispatched steps, visible title, independently expected next label.
        # No repeat after an ineffectual click. Stale mode lies about a failed selection.
        stages = [
            ((), initial, target),
            (("select",), selected, "Apply"),
            (("select",), selected if stale else initial, None),
            (("select", "apply"), done, None),
            (("select", "apply"), selected, None),
        ]
        for sent, title, expected in stages:
            for (x, y), label in zip(POINTS, (*layout, "Apply")):
                # Planner.classification gets full goal, app, Action.summary and fixed rules.
                prompt = f"Goal: {goal}\nApp: Palette\nProposed: Click at {x}, {y}"
                yield (prompt, label, title, sent), label == expected


def bounds(rows, columns):
    # A deterministic classifier assigns the same prediction to identical inputs.
    buckets = defaultdict(lambda: [0, 0])
    for features, correct in rows:
        buckets[tuple(features[i] for i in columns)][correct] += 1
    pure = sum(good for bad, good in buckets.values() if bad == 0)
    forced = sum(bad for bad, good in buckets.values() if good > 0)
    return pure, forced


def main():
    print("Projection | correct separable with zero wrong | wrong inseparable if accepting every correct")
    for stale in (False, True):
        rows = list(examples(stale))
        assert len(rows) == 360 and sum(ok for _, ok in rows) == 36
        print("False success title on failed selection" if stale else "Faithful titles")
        for name, columns in (
            ("Reviewer", (0,)),
            ("+ target and title", (0, 1, 2)),
            ("+ target and dispatch history", (0, 1, 3)),
            ("+ title and dispatch history", (0, 2, 3)),
            ("+ target, title and dispatch history", (0, 1, 2, 3)),
        ):
            print(name, *bounds(rows, columns), sep=" | ")
        assert bounds(rows, (0,)) == (0, 324)
        assert bounds(rows, (0, 1, 3)) == (18, 18)
        assert bounds(rows, (0, 1, 2, 3)) == ((18, 18) if stale else (36, 0))


if __name__ == "__main__":
    main()
