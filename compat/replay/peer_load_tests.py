"""I6 I7 I9 I11 I13. Synthetic replay traces and stock rows, no VM or network."""
from contextlib import redirect_stdout
import json
from io import StringIO
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import peer_load as peer
import peer_load_live as live


def fixture(case="direct", arm="busy", seed=0):
    attrs = peer.inputs(case, arm, seed)
    steps = attrs["steps"]
    trace = [f"replay v1 seed={seed} external=closed advance={steps}"]
    turns = 0

    def turn(pid, ms):
        nonlocal turns
        turns += 1
        trace.append(f"turn={turns} pid={pid} budget=3 ns={ms}000000 reductions={turns} runnable=0 digest=7")

    turn(7, 1)
    now = 2 if steps == "1,1" else 3
    trace.extend([f"advance=1 ns={now}000000 next=2000000", f"expire=message pid=8 ns={now}000000"])
    if now == 3:
        trace.append("expire=message pid=7 ns=3000000")
    for pid in [8, 9, 8, 7, 8, 9] + ([9] if arm == "busy" else []) + [8, 7]:
        turn(pid, now)
    if now == 2:
        trace.extend(["advance=2 ns=3000000 next=3000000", "expire=message pid=7 ns=3000000"])
        turn(7, 3)
    trace.append(f"replay seed={seed} turns={turns} pid=7 budget=3 ns=3000000 steps={4-now} digest=7")
    failed = case == "strict"
    output = "error {peer_already_closed,[]}" if failed else "result " + peer.CASES[case][2]
    return dict(attrs, trace=trace, status=int(failed), output=output)


class Closed(unittest.TestCase):
    def test_matrix(self):
        with tempfile.TemporaryDirectory() as tmp, redirect_stdout(StringIO()):
            path = Path(tmp)
            peer.campaign(fixture, path)
            self.assertEqual(len(list(path.glob("*.json"))), 20)
            with self.assertRaises(FileExistsError):
                peer.campaign(fixture, path)

    def test_interrupted_last_repeat_has_no_completed_receipt(self):
        with tempfile.TemporaryDirectory() as tmp, redirect_stdout(StringIO()):
            path = Path(tmp)
            calls = 0

            def interrupted(*args):
                nonlocal calls
                calls += 1
                if calls == 40:
                    raise KeyboardInterrupt
                return fixture(*args)

            with self.assertRaises(KeyboardInterrupt):
                peer.campaign(interrupted, path)
            self.assertEqual(len(list(path.glob("*.json"))), 20)
            self.assertEqual((path / peer.RECEIPT).read_bytes(), b"")
            with self.assertRaises(FileExistsError):
                peer.campaign(interrupted, path)
            self.assertEqual(calls, 40)

    def test_single_replay_rejects_ambiguous_inputs_before_setup(self):
        record = fixture()
        text = json.dumps(record)
        with tempfile.TemporaryDirectory() as tmp, patch("peer_load.installation") as setup:
            path = Path(tmp) / "direct-busy-0.json"
            for data in (text.replace('"direct"', '"poll"', 1),
                         '{"seed": 42, ' + text[1:],
                         json.dumps(dict(record, status=False)),
                         json.dumps(dict(record, schedulers=True)),
                         json.dumps(dict(record, budget=37.0))):
                path.write_text(data)
                with patch("sys.argv", ["peer_load.py", "vm", "--reproduce", str(path)]):
                    with self.assertRaises(ValueError):
                        peer.main()
            setup.assert_not_called()

    def test_intervention_must_be_visible(self):
        def unchanged(case, arm, seed):
            return dict(fixture(case, "idle", seed), **peer.inputs(case, arm, seed))
        with tempfile.TemporaryDirectory() as tmp, redirect_stdout(StringIO()):
            with self.assertRaisesRegex(ValueError, "no added worker turns"):
                peer.campaign(unchanged, Path(tmp))

    def test_wrong_verdict(self):
        for case, status, output in [
            ("direct", 0, "result {ok,closed,data}"), ("poll", 0, "result {failed,data,closed}"),
            ("late_poll", 0, "result {ok,data,closed}"), ("late_direct", 0, "result {failed,data,absent}"),
            ("strict", 0, "result ok"), ("strict", 1, "error {other,[peer_already_closed]}"),
        ]:
            with self.subTest(case=case), self.assertRaises(ValueError):
                peer.check(dict(fixture(case), status=status, output=output), case, "busy", 0)

    def test_malformed_trace(self):
        for i in range(len(fixture("late_poll")["trace"])):
            r = fixture("late_poll")
            del r["trace"][i]
            with self.subTest(i=i), self.assertRaises(ValueError):
                peer.check(r, "late_poll", "busy", 0)
        for key, value in [("external", "live"), ("schedulers", 2), ("seed", True),
                           ("function", "poll_idle"), ("steps", "2"), ("budget", 38)]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                peer.check(dict(fixture(), **{key: value}), "direct", "busy", 0)

    def test_wrong_participants_or_delivery_order(self):
        for old, new in [("pid=9", "pid=8"), ("expire=message pid=7", "expire=message pid=8")]:
            r = fixture()
            r["trace"] = [line.replace(old, new) for line in r["trace"]]
            with self.assertRaises(ValueError):
                peer.check(r, "direct", "busy", 0)
        r = fixture("late_direct")
        t = r["trace"]
        t[4], t[5] = t[5], t[4]
        with self.assertRaisesRegex(ValueError, "turn before delivery"):
            peer.check(r, "late_direct", "busy", 0)

    def test_divergence_keeps_both(self):
        a, b = fixture(arm="idle"), fixture(arm="idle")
        b["trace"][1] += "0"
        with tempfile.TemporaryDirectory() as tmp, redirect_stdout(StringIO()):
            path = Path(tmp)
            records = iter((a, b))
            with self.assertRaisesRegex(ValueError, "trace line 2"):
                peer.campaign(lambda *_: next(records), path)
            self.assertEqual(len(list(path.glob("*.json"))), 2)
        with self.assertRaisesRegex(ValueError, "result or inputs"):
            peer.compare(a, dict(a, status=1))

    @patch("peer_load.call")
    def test_closed_invocation(self, call):
        call.return_value.stdout = call.return_value.stderr = b""
        for arm in peer.ARMS:
            peer.observe("vm", "work", [], "late_poll", arm, 42)
            cmd, _, env = call.call_args.args
            self.assertEqual(cmd[-6:], ["--budget", "37", "--schedulers", "1", "peer_load", "poll_" + arm])
            self.assertEqual(env, dict(HOME="work", BLEAM_REPLAY_SEED="42", BLEAM_REPLAY_TRACE="1",
                                       BLEAM_REPLAY_EXTERNAL="closed", BLEAM_ADVANCE_MS="2"))
            self.assertEqual(call.call_args.kwargs["timeout"], 30)


def stock(wins=300):
    return [(b"2", mode, str(i).encode(), b"ok" if i <= wins else b"failed", b"data", b"closed")
            for mode in (b"direct", b"poll") for i in range(1, 301)]


class Stock(unittest.TestCase):
    def test_threshold_and_order(self):
        for wins in (224, 225, 300):
            self.assertEqual(live.verdict(stock(wins), b"poll")[2], wins >= 225)
        rows = stock()
        rows[0] = (*rows[0][:4], b"closed", b"data")
        self.assertFalse(live.verdict(rows, b"direct")[2])
        self.assertTrue(live.verdict(rows, b"poll")[2])

    def test_indices_and_fields(self):
        rows = stock()
        for bad, n in [(rows[1:], 2), (rows, 1), (rows[:1] + rows[:-1], 2),
                       ([(*rows[0][:-1], b"bad")] + rows[1:], 2)]:
            with self.assertRaises(ValueError):
                live.validate(bad, n)

    @patch("peer_load_live.call", side_effect=AssertionError("unexpected launch"))
    @patch("peer_load_live.installation", side_effect=AssertionError("unexpected launch"))
    def test_offline_reports_every_cell_and_retains_failure(self, installation, call):
        with tempfile.TemporaryDirectory() as tmp, redirect_stdout(StringIO()) as output:
            for n in live.ONLINE:
                for label in ("stock", "stock-unloaded"):
                    wins = 224 if (label, n) == ("stock", 1) else 300
                    path = Path(tmp) / f"{label}-{n}.tsv"
                    lines = [b"\t".join((str(n).encode(), *row[1:])) for row in stock(wins)]
                    path.write_bytes(b"\n".join([live.HEADER, *lines]))
            with patch("sys.argv", ["peer_load_live.py", "--loaded", tmp, "--records", tmp]):
                self.assertEqual(live.main(), 1)
            self.assertEqual(len(output.getvalue().splitlines()), 12)

    def test_single_source_change(self):
        src = (live.HERE / "closed_peer.erl").read_text()
        self.assertEqual(live.unloaded(src), src.replace("lists:seq(1, N)", "lists:seq(1, 0)"))
        with self.assertRaises(ValueError):
            live.unloaded(src + live.LOAD)

    @patch("peer_load_live.installation", return_value=(Path("/stock"), "29", "test"))
    @patch("peer_load_live.call")
    def test_stock_only_and_exclusive(self, call, installation):
        call.return_value.stdout = b"\r\n".join(b"{peer," + b",".join(row) + b"}" for row in stock())
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "stock-unloaded-2.tsv"
            live.collect(path, 2)
            self.assertEqual(live.read(path, 2), stock())
            with self.assertRaises(FileExistsError):
                live.collect(path, 2)
            installation.assert_called_once()
            self.assertEqual(call.call_count, 2)
            cmd, _, env = call.call_args.args
            self.assertEqual(cmd[:4], [Path("/stock/bin/erl"), "+S", "2:2", "-noshell"])
            self.assertEqual(cmd[-3:], ["-s", "closed_peer", "run"])
            self.assertEqual(list(env), ["HOME"])
            self.assertEqual(call.call_args.kwargs["timeout"], 180)


if __name__ == "__main__":
    unittest.main()
