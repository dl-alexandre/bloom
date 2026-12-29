"""I6, I7, I13. Offline differential control for timer failure identity. Python 3.10+."""
import timer_prop


SEED = 42
# Sparse subset of the seed with all delays at their floors. All arms tie at
# tick 2. No body operation advances time, even if a dependency disappears.
BASE = {
    1: ("send", 1, 0), 3: ("abs_start", 3, 1), 4: ("abs_send", 4, 1),
    6: ("acancel", 3, 0), 7: ("cancel", 1, 0), 9: ("read", 1, 0),
    12: ("take", 0, 0), 15: ("send", 15, 0), 16: ("wait", 15, 0),
}
DEPENDENCIES = {1: {7, 9}, 3: {6}, 15: {16}}


def outcomes(keys):
    # Independent labels. The last terminal read follows a reference, the
    # first empty drain follows a slot. Both can move in the output stream.
    refs = [k for k in (1, 3, 4, 15) if k in keys]
    cancelled = {ref for op, ref in ((6, 3), (7, 1)) if op in keys}
    tick = 4 if keys & {3, 4} else 3
    result = {}
    if refs:
        result["read"] = (refs[-1], f"{{{tick},false}}")
    if cancelled:
        result["take"] = (len(refs) - len(cancelled), f"{{{tick},miss}}")
    return result


def exercise(prop):
    original = prop.generate(SEED)
    assert prop.replay(original, "1,3,4,6,7,9,12,15,16", "3=1,4=1,15=0,16=0") == BASE
    cases = {}
    for mask in range(1 << len(BASE)):
        keep = {k for bit, k in enumerate(BASE) if mask & (1 << bit)}
        want = keep.copy()
        for arm, children in DEPENDENCIES.items():
            if arm not in keep:
                want -= children
        expected = [(k, op) for k, op in BASE.items() if k in want]
        assert list(prop.select(BASE, keep).items()) == expected, (SEED, mask, expected)
        cases[frozenset(want)] = outcomes(want)

    def fault(history):
        # Pick the fault from the completed observations without consulting
        # the dependency table or the expected failure labels.
        ops = prop.complete(history)
        rows = prop.oracle(ops, False).observations
        order = range(len(history) + 1, len(ops))
        if kind == "read":
            order = reversed(order)
        for i in order:
            if ops[i][0] != kind or (kind == "take" and not rows[i].endswith(",miss}")):
                continue
            wrong = rows[i].split(",")[0] + ",99}"
            witness = prop.answer_witness(history, i, ops[i], rows[i], b",",
                                          b"," + wrong.encode() + b"]\n")
            return prop.Failure("answer " + kind, f"row {i}", witness)

    for kind in ("read", "take"):
        reductions = decoys = 0
        by_label, by_witness = {}, {}
        for keys, identities in cases.items():
            history = {k: op for k, op in BASE.items() if k in keys}
            failure = fault(history)
            context = (SEED, kind, list(history))
            assert (failure is not None) == (kind in identities), context
            if failure is None:
                continue
            target = identities[kind]
            # Require the same partition in both directions, even for pairs
            # the greedy search never visits. The witness format is opaque.
            witness = failure.witness
            assert by_label.setdefault(target, witness) == witness, (context, target, witness)
            assert by_witness.setdefault(witness, target) == target, (context, target, witness)
            # Exhaust all legal subsets independently of the reducer's edits.
            # Count shorter alternatives with the same observation but a
            # different terminal reference or drain slot.
            same = []
            for subset, labels in cases.items():
                if subset <= keys and kind in labels:
                    if labels[kind] == target:
                        same.append(subset)
                    elif labels[kind][1] == target[1]:
                        decoys += 1
            try:
                small, options, _ = prop.reduce_failure(SEED, original, history, failure, fault)
            except (Exception, SystemExit) as error:
                raise AssertionError(context) from error
            kept = frozenset(small)
            assert kept in same and not any(s < kept for s in same), (context, target, small)
            assert list(small.items()) == [(k, history[k]) for k in history if k in kept], context
            delays = [f"{k}={small[k][2]}" for k in small if k in (3, 4, 15, 16)]
            expected = "--keep " + ",".join(map(str, small))
            if delays:
                expected += " --delays " + ",".join(delays)
            assert options == expected, (context, expected, options)
            reductions += 1
        assert decoys and reductions
        print(kind, "reductions", reductions, "identities", len(by_label),
              "same-answer decoy pairs", decoys)
    print("seed", SEED, "keep masks", 1 << len(BASE), "distinct histories", len(cases))


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run with assertions enabled")
    exercise(timer_prop)
