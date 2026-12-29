"""I6, I7, I13. Offline reduction of an injected FIFO inversion. Python 3.10+."""
from collections import Counter
from itertools import product

import timer_prop as prop


# Both seeds permit each of these four arms at offsets 1..5, then sleep 0..6.
# They differ in clock stepping and in the original delays for replay.
ARMS = {2: "start", 3: "abs_start", 4: "abs_send", 15: "send"}
FLOOR = {2: 0, 3: 1, 4: 1, 15: 0, 17: 0}


def identity(h):
    # Independent of the model, witness and reducer. All arms start at tick 1.
    # No body operation consumes a delivery. Order by due tick then original id.
    arrivals = sorted((n + 2 - FLOOR[k], k) for k, (_, _, n) in h.items() if k in ARMS)
    sleep = h[17][2] if 17 in h else 0
    end = 1 + (sleep + 1 if sleep else 0) + max((v[2] for v in h.values()), default=0) + 2
    for slot, ((a, first), (b, second)) in enumerate(zip(arrivals, arrivals[1:])):
        if a == b:
            return slot, end, first, second


def inversion(h, scripted):
    # Locate the first tie from expiry events alone. Swap the actual two
    # Erlang observations, retaining the complete suffix for the parser.
    ops = prop.complete(h)
    model = prop.oracle(ops, scripted)
    ticks = [event[1] for event in model.events if event[0] == "message"]
    for slot, (a, b) in enumerate(zip(ticks, ticks[1:])):
        if a == b:
            i = len(ops) - len(ticks) + slot
            assert ops[i:i+2] == [("take", 0, 0)] * 2
            rows = model.observations[i:]
            rows[0], rows[1] = rows[1], rows[0]
            output = ("," + ",".join(rows) + "]\n").encode()
            witness = prop.answer_witness(h, i, ops[i], rows[1], b",", output)
            return prop.Failure("answer take", f"row {i} got {rows[0]}", witness)


def neighbors(h):
    # No dependents here. Check every deletion, every legal shorter delay
    # and every joint shortening of a full equal-offset group independently.
    groups = {}
    for k, (op, ref, n) in h.items():
        yield {j: v for j, v in h.items() if j != k}
        for shorter in range(FLOOR[k], n):
            yield {**h, k: (op, ref, shorter)}
        groups.setdefault(n - FLOOR[k], []).append(k)
    for excess, keys in groups.items():
        if len(keys) > 1:
            for shorter in range(excess):
                yield {k: (op, ref, FLOOR[k] + shorter if k in keys else n)
                       for k, (op, ref, n) in h.items()}


def exercise(seed):
    original = prop.generate(seed)
    counts = Counter()
    by_id, by_witness = {}, {}

    def check(h):
        label = identity(h)
        failure = inversion(h, bool(seed % 2))
        assert (label is None) == (failure is None), (seed, h, label, failure)
        if failure is not None:
            w = failure.witness
            assert by_id.setdefault(label, w) == w, (seed, h, label, w)
            assert by_witness.setdefault(w, label) == label, (seed, h, label, w)
        return failure

    for offsets in product(range(1, 6), repeat=4):
        if len(set(offsets)) == 4 or max(offsets) == 1:
            continue
        for sleep in (0, 3, 6):
            h = {k: (op, k, d - 1 + FLOOR[k])
                 for (k, op), d in zip(ARMS.items(), offsets, strict=True)}
            h[17] = ("sleep", 0, sleep)
            for k, (op, ref, n) in h.items():
                assert (op, ref) == original[k][:2] and n <= original[k][2]
            target = identity(h)
            context = (seed, offsets, sleep, target)
            try:
                first = check(h)
                small, options, last = prop.reduce_failure(seed, original, h, first, check)
            except (Exception, SystemExit) as error:
                raise AssertionError(context) from error
            assert identity(small) == target and first.witness == last.witness, (context, small)
            assert list(small) == sorted(small.keys() & h.keys()), (context, small)
            for k, (op, ref, n) in small.items():
                assert (op, ref) == h[k][:2] and FLOOR[k] <= n <= h[k][2], (context, small)
            for other in neighbors(small):
                assert identity(other) != target, (context, small, other)
                counts["neighbors"] += 1

            keep = ",".join(map(str, small))
            changes = ",".join(f"{k}={v[2]}" for k, v in small.items() if v != original[k])
            expected = f"--keep {keep}" + (f" --delays {changes}" if changes else "")
            assert options == expected, (context, options, expected)
            rebuilt = prop.replay(prop.generate(seed), keep, changes or None)
            assert list(rebuilt.items()) == list(small.items()), (context, rebuilt, small)
            assert check(rebuilt).witness == first.witness, context

            slot, _, a, b = target
            counts["reductions"] += 1
            if small[a][2] < h[a][2]:
                assert small[b][2] < h[b][2], context
                counts["pair shortened"] += 1
                if FLOOR[a] != FLOOR[b]:
                    counts["mixed APIs shortened"] += 1
                if small[a][2] > FLOOR[a]:
                    counts["shortened above floor"] += 1
            if slot and len(small) < len(h):
                counts["later slot after deletion"] += 1

    # Distinct labels varying only one component must remain distinguishable.
    for i, name in enumerate(("slot", "clock", "expected", "actual")):
        buckets = Counter(label[:i] + label[i+1:] for label in by_id)
        counts[name + " decoy pairs"] = sum(n * (n - 1) // 2 for n in buckets.values())
        assert counts[name + " decoy pairs"], (seed, name)
    assert counts["mixed APIs shortened"] and counts["shortened above floor"]
    assert counts["later slot after deletion"]
    print("seed", seed, "identities", len(by_id), dict(counts))


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run with assertions enabled")
    for seed in (16, 17):
        exercise(seed)
