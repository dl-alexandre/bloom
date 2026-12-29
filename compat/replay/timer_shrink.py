"""Shrink and replay closed timer histories without changing operation identities."""
import re

# Small finite domains from generate(). Only absolute arms need a positive offset.
MINIMUM = {"send": 0, "start": 0, "abs_send": 1, "abs_start": 1,
           "take": 0, "sleep": 0, "wait": 0}
CANCEL = ("cancel", "acancel", "silent")


def select(history, keep):
    # Removing an arm also removes its dependent reads, waits and cancels.
    return {k: op for k, op in history.items() if k in keep and (not op[1] or op[1] in keep)}


def replay(original, keep, delays):
    if keep is None:
        if delays is not None:
            raise ValueError("--delays requires --keep")
        return original
    if not re.fullmatch(r"-|[0-9]+(,[0-9]+)*", keep):
        raise ValueError("--keep needs a list of operation numbers or -")
    indices = [] if keep == "-" else list(map(int, keep.split(",")))
    history = select(original, set(indices))
    if list(history) != indices:
        raise ValueError("invalid, repeated, unordered or dangling operation number")
    if delays is not None:
        if not re.fullmatch(r"[0-9]+=[0-9]+(,[0-9]+=[0-9]+)*", delays):
            raise ValueError("--delays needs comma-separated operation=ms pairs")
        previous = 0
        for pair in delays.split(","):
            k, n = map(int, pair.split("="))
            if k <= previous or k not in history:
                raise ValueError("delay indices must be kept, ordered and unique")
            op, ref, old = history[k]
            if op not in MINIMUM or not MINIMUM[op] <= n < old:
                raise ValueError(f"invalid delay reduction for operation {k}")
            history[k] = (op, ref, n)
            previous = k
    return history


def replay_fields(original, history):
    keep = ",".join(map(str, history)) or "-"
    changes = [f"{k}={n}" for k, (_, _, n) in history.items() if n != original[k][2]]
    return keep, ",".join(changes) or None


def deletions(history):
    keys = list(history)
    width = len(keys)
    while width > 1:
        for start in range(0, len(keys), width):
            yield keys[start:start + width]
        width //= 2

    # Reads and unrelated arms can separate a cancellation from its retries.
    cancels = []
    by_ref = {}
    for k, (op, ref, _) in history.items():
        if op in CANCEL:
            cancels.append(k)
            by_ref.setdefault(ref, []).append(k)
    if len(cancels) > 1:
        yield cancels
        for group in by_ref.values():
            if len(group) > 1:
                yield group
        for a, b in zip(cancels, cancels[1:]):
            yield [a, b]
    for k in keys:
        yield [k]


def shorten(history):
    # Equal offsets can tie even across relative and absolute APIs. Try
    # shortening a whole group before changing one member at a time.
    groups = {}
    for k, (op, _, n) in history.items():
        if op in MINIMUM and n > MINIMUM[op]:
            offset = n + (not op.startswith("abs_"))
            groups.setdefault(offset, []).append(k)
    for offset, group in groups.items():
        if len(group) > 1:
            for delta in range(offset - 1, 0, -1):
                candidate = history.copy()
                for k in group:
                    op, ref, n = history[k]
                    candidate[k] = (op, ref, n - delta)
                yield candidate

    for k, (op, ref, old) in history.items():
        if op in MINIMUM:
            for n in range(MINIMUM[op], old):
                yield {**history, k: (op, ref, n)}


def candidates(history):
    for remove in deletions(history):
        yield select(history, history.keys() - set(remove))
    yield from shorten(history)


def minimize(history, fails):
    # Each acceptance strictly decreases (operation count, sum of delays).
    # Restart deletions even after a time change. Overlapping proposals can
    # be costly to retry. Discard the cache after each successful step.
    while True:
        rejected = set()
        for smaller in candidates(history):
            key = tuple(smaller.items())
            if key in rejected:
                continue
            if fails(smaller):
                history = smaller
                break
            rejected.add(key)
        else:
            return history
