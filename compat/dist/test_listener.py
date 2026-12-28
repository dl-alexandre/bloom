"""I10. Inaccessible descriptors are never proof of EPMD ownership."""
import unittest
from unittest.mock import Mock, patch

import resilience


class ListenerTest(unittest.TestCase):
    def test_transient_denial(self):
        child = Mock(pid=123)
        child.poll.return_value = None
        tcp = "header\n0: 0100007F:1234 0 0A 0 0 0 0 0 42\n"
        with patch.object(resilience.Path, "iterdir", return_value=["fd"]), \
                patch.object(resilience.Path, "read_text", return_value=tcp), \
                patch.object(resilience.os, "readlink",
                             side_effect=[PermissionError(), "socket:[41]", "socket:[42]"]) as read:
            resilience.until(lambda: resilience.owns_listener(child, 0x1234), "epmd-bind")
            self.assertEqual(read.call_count, 3)

    def test_persistent_denial(self):
        child = Mock(pid=123)
        child.poll.return_value = None
        with patch.object(resilience.Path, "iterdir", side_effect=PermissionError()), \
                patch.object(resilience.time, "sleep"):
            with self.assertRaisesRegex(RuntimeError, "epmd-bind"):
                resilience.until(lambda: resilience.owns_listener(child, 0x1234), "epmd-bind")


if __name__ == "__main__":
    unittest.main()
