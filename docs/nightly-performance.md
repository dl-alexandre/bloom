# Nightly performance

Compare retired user instructions in Bloom and stock OTP 29.1.2 on the same host. Verify interpreter mode in both VMs. Choose a host with enough available memory to build without swapping. Allow one heavy job at a time. Only wall-clock measurements require quiet cores and low I/O pressure. Keep the workload and scheduler count fixed across the pair. Save both binary identities, the counter configuration and the raw observations. Use the [fixed sample](../bench/vm/nightly-48.tsv) at one and four schedulers for **96 case and scheduler combinations**.

Run `python3 scripts/nightly-sample.py` to check the manifest and print its IDs. The external runner must isolate each case, check the expected answer and scheduler count, and count work in the same region across all participating VM threads. Exclude unrelated processes, setup and warm-up. Repeat matched runs. A lower reproducible count is a win for that case. Report increases separately. Missing, unstable, multiplexed or unattributable counts are inconclusive. Do not divide a batch total among its cases. Counts cannot explain waiting time.

## Where to start

The JIT-off table for `1d2d988edc6e` flagged **19 distinct cases**. Eighteen crossed their limits at both scheduler counts. Only `G31.03c` crossed at four alone. Each of the 37 rows has one primary investigation group. Profiles suggest where to look. Confirm a cause by isolating the operation and measuring a change against the same input.

| Suspected cause | Case families | 1 scheduler | 4 schedulers | Total | First check |
| --- | --- | ---: | ---: | ---: | --- |
| Map lookup and key ordering | G12, G18 | 6 | 6 | 12 | Count slot probes, repeat reads and key comparisons separately from value comparisons. |
| Map construction and copying | G15, G16 | 4 | 4 | 8 | Count repeated key and value copies during insertion. Distinguish map copies from binary construction. |
| Boxed and structural equality | G04, G21 | 3 | 3 | 6 | Separate identity hits from deep comparisons and measure dispatch around each test. |
| Interpreter dispatch and register access | G06, G13 | 3 | 3 | 6 | Count disjoint instruction sequences after existing specializations. |
| Client processing and waiting | G25, G28, G31 | 2 | 3 | 5 | Split active client work inside and outside calls from waiting and server work. |
| **Total** | | **18** | **19** | **37** | |

Start with **map lookup and key ordering**. G12.03c spent 17–18% of instruction samples on lookups. G18.08c spent about 12% on ordering and lookup combined. Measure the surrounding interpreter work too. Improving only a sampled function may leave most of the gap.

## How the sample was fixed

The two flag columns in the manifest record the original timing classification. Keep the same cases after an improvement. The 19 flagged IDs cover 11 families. For each of the other 26 families, take the case with the largest added time divided by its limit across either scheduler count, breaking ties by ascending ID. Include three paired controls, G12.03p, G15.03p and G18.08p. This covers all 37 families in 48 cases. The manifest contains opaque identifiers only.

At a milestone, run the complete JIT-off timing table against stock OTP 29.1.2 with its shipping JIT. Require 480 matching answers per scheduler count and **zero likely dealbreakers at both counts** for M5 completion and release. A nightly count reduction cannot clear a timing miss.
