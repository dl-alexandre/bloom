"""Check both Common Test launches with OTP's argument parser, without starting nodes."""
import os
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import suites


class PeerLaunch(unittest.TestCase):
    def test_installation_with_startup_diagnostics(self):
        output = "first line\nsecond line\notp-installation: /otp path 29 17.1.1\n"
        with patch.object(subprocess, "check_output", return_value=output):
            self.assertEqual(suites.otp_installation(), ["/otp path", "29", "17.1.1"])

    def test_inherited_carrier(self):
        root, _, version = suites.otp_installation()
        stock = os.path.join(root, "erts-" + version, "bin")
        with tempfile.TemporaryDirectory(prefix="peer's bin ") as directory:
            launcher = os.path.join(directory, "erlexec")
            os.symlink(os.path.join(stock, "erlexec"), launcher)
            carrier = os.path.join(directory, "carrier")
            os.mkdir(carrier)
            with patch.dict(os.environ, {"ERL_AFLAGS": "+S 1:1"}, clear=True):
                (first, control), (second, env) = suites.launchers(root, version, directory, carrier)
            self.assertEqual((first, second), ("otp", "here"))
            self.assertEqual(control["PROGNAME"], "erl")
            self.assertEqual(control["ERL_AFLAGS"], "+S 1:1")
            self.assertEqual(control["BINDIR"], stock)
            stock_args = subprocess.check_output([os.path.join(stock, "erlexec"), "-emu_args_exit"],
                                                 env=control, text=True).splitlines()
            self.assertNotIn("-proto_dist", stock_args)
            self.assertNotIn(carrier, stock_args)
            self.assertEqual(env["BINDIR"], directory)
            self.assertTrue(env["ERL_AFLAGS"].endswith("+S 1:1"))
            for _ in range(2):
                args = subprocess.check_output([launcher, "-emu_args_exit"], env=env, text=True).splitlines()
                self.assertEqual(args.count("-proto_dist"), 1)
                self.assertEqual(args[args.index("-proto_dist") + 1], "bloom")
                self.assertEqual(args[args.index("-pa") + 1], carrier)
                # OTP peer resolves the parent's progname for the next launch.
                launcher = shutil.which(args[args.index("-progname") + 1])
                self.assertEqual(launcher, os.path.join(directory, "erlexec"))


if __name__ == "__main__":
    unittest.main()
