"""Split --stats into ordinary work and the part paid for collections."""
import re


def reductions(stats):
    # Collection points can differ between engines. Never estimate the charge
    # from heap sizes, since a collection can use only the remaining budget.
    match = re.search(r"\b(\d+) reductions, [^\n]*, (\d+) collection reductions$", stats, re.M)
    if not match:
        raise ValueError("missing reduction breakdown in --stats")
    total, collected = map(int, match.groups())
    if collected > total:
        raise ValueError("collection charge exceeds total reductions")
    return total - collected, collected
