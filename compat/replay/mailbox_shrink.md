# Shrinking selective receives

This opt-in companion to [mailbox_prop](mailbox_prop.md) uses its unmodified
guest, stock check, two closed Bloom executions, clock checks and oracle
(I6, I7, I13). Run the synthetic suite with Python 3.9+ from the repository
root. No Erlang or Bloom installation is needed for the tests.

```sh
python3 -B compat/replay/mailbox_prop_test.py -v
python3 -B compat/replay/mailbox_shrink_test.py -v
python3 -B compat/replay/receive_origin_test.py
python3 -B compat/replay/mailbox_identity_test.py -v
```

For a live run use the same pinned vm-cli and OTP 29.1.2 emu as mailbox_prop.
The default histories are the original generator's. The second command
selects a separate family with seed-dependent sender and tag assignments.

```sh
python3 -B compat/replay/mailbox_shrink.py ./vm-cli --seed 42 --budget 1
python3 -B compat/replay/mailbox_shrink.py ./vm-cli --selective --seed 0 --count 16 --budget 37
```

The selective family holds two equal tags across a zero-time miss, a timed
miss and a blocked wake. The second clause must then win. The next batch
has three senders competing for a two-clause receive. A sender query reaches
back to the wake's saved message. The remaining queries and drain depend on
both observed merges. The synthetic test enumerates all three FIFO merges
of the first batch crossed with all six orders of the second, and challenges
every observation with a corrupted row. Live runs may see a subset.

## Retaining a counterexample

Save stderr, the probe sources, OTP installation and vm-cli. The original
and minimized commands include literal JSON, seed, budget and an `--expect`
digest covering those inputs, failure kind and full reported diagnostic.
Each command bypasses generation and reduction and requires the diagnostic
to recur in two independent trials. Look for `reproduced` on stderr. A
confirmed bug still exits unsuccessfully. A mismatch also fails and gives
no confirmation. Remove `--expect` and its value to shrink the literal case
again. The digest covers neither executable versions nor unreported output.

Each proposed edit runs through mailbox_prop.trial. In addition to deleting
operations and sends, the reducer tries merging adjacent batches, simplifying
queries and lowering sender IDs or tags individually or across all uses.
Each accepted edit decreases the operation count or, at equal length, the
sum of arguments. Edits restart the search. The result is a local minimum
under these transformations for a repeatable oracle.

Across edits the failure kind must stay fixed. For receive errors the
reducer also compares row sizes and, for two singleton rows, clause matches
and which triple fields disagree. The diagnostic must repeat exactly on
the unchanged original, each accepted candidate and the final case. These
checks cannot establish a common root cause. Stock errors, timeouts and
unstable confirmations abort reduction. Keep the original command.

Both reducers keep the original failing receive when dropping earlier steps.
Two identical queries can produce the same diagnostic, even with the same
step number and message serial after a deletion. A shorter history must
still fail at the surviving occurrence of the original query. The regression
also exercises a rename and two occurrences of the same query object.

The identity test sends several messages with the same sender and tag.
Only their serials distinguish them. A synthetic receiver takes the younger
of the last two. Deleting a receive before or after that fault can yield
the same JSON. The test checks which receive survives, replays the commands
for both histories and requires confirmation to fail if the reported
serial belongs to an already consumed message.
