# Pushing to main

Keep a trusted copy of this scripts directory outside the checkout. It includes
both hooks, the commit checker and its rejection fixture. In the clone, set
`git config --local core.hooksPath /absolute/path/to/scripts/hooks`.
Run `scripts/test-fast-push.py` and `scripts/test-commits.sh` from the trusted
copy to exercise the hook and history rules in disposable repositories.

Fetch origin and rebase only unpublished commits on origin/main. Inspect every
outgoing patch and message, including intermediate changes, for private
references, attribution and proof of any campaign change. Check the exact tip
and tree on the controlled runner with code generation off. Keep its uncached
development suite log, listing, source snapshot and one stock and candidate
protocol pair covering all 312 cases against OTP 29.1.2. Use the nightly run for
native release and ThreadSanitizer units and two more comparison rounds.
When more rounds are already available for this exact commit and tree, preserve
them separately and seal the first round for the push.

## Adopting a Blood release

Read the migration notes for every intervening release. Verify the installer
checksums against the published release assets. Set the workspace pin, refresh
the lock with the new compiler and preview the rewrite from the old version.
Review any suggested edits before applying them. Use a fresh store and the
locked test package for the gate. Keep historical results with their compiler.

Update the receipt version and the rejection fixtures together. Review the
new compiler identity and runner independently before installing the updated
trusted hook. Run both hook tests, including the stale compiler rejection.
Require a new receipt for the exact commit and tree even when the unit counts
are unchanged.

## Recording a reviewed tip

For each reviewed tip, create the private file printed by
`git rev-parse --git-path bloom-fast/$(git rev-parse HEAD).json`, creating
the parent directory first. Replace the example count with the independently
checked number of tests in the complete development suite.

```json
{
  "base": "<full origin/main commit>",
  "reviewed": true,
  "folder": "/absolute/path/to/controlled/run",
  "seal": "<reviewed SHA256 of SHA256SUMS>",
  "profiles": {"dev": 1}
}
```

This file is a local trust decision. Accept a manifest digest only from the
controlled runner after reviewing its verifier and inputs. Keep the sealed
directory immutable. A checksum alone cannot authenticate a runner. The hook
checks READY, the pinned manifest and its files, the receipt and every outgoing
commit. It runs the sealed verify.py with assertions enabled to reconstruct the
tree, check the logs, test list and full response pairs against receipt.json.
The runner provides correct.py and seed/measure.py. Receipt fields are commit,
tree, jit, otp, blood, generic and dev. Each count has passed, total, failed and skipped.
The generic count also has repeats set to 1. Both suites require zero failures
and zero skips.

Fetch again immediately before `git push origin HEAD:refs/heads/main`.
A changed base needs a new review. A changed tip needs fresh runner evidence.
The hook accepts one fast-forward to an existing main and checks the remote
base supplied by Git. Preserve the hook output and confirm the remote tip.
