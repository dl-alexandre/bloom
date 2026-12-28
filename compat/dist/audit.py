"""Instrument a disposable CLI copy to audit the lifetime of each TLS handle."""
from pathlib import Path
import sys

path = Path(sys.argv[1]) / "vm/cli/main.blood"
source = path.read_text()
for start, replacement in [
    ("            .Some(rt.engine.tls_result(number, op, status, data))",
     '''            if op <= 2 && status >= 0 { std.sys.Stdio.eprintln("RESULT opened $number") }
            .Some(rt.engine.tls_result(number, op, status, data))'''),
    ("            if host.tls.remove(number) is .Some(ch) { tcp_close(ch) }",
     '''            if host.tls.remove(number) is .Some(ch) {
                tcp_close(ch)
                std.sys.Stdio.eprintln("RESULT closed $number")
            }'''),
]:
    if source.count(start) != 1:
        raise SystemExit("expected an uninstrumented CLI copy")
    source = source.replace(start, replacement)
path.write_text(source)
