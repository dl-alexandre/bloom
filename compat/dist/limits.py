"""Documentation and cleanup checks. Run from the workspace root."""
from pathlib import Path
import unittest


class Limits(unittest.TestCase):
    def test_entry_point(self):
        for path in ('README.md', 'compat/dist/README.md'):
            text = ' '.join(Path(path).read_text().split())
            for term in ('32-bit frame length', 'Partial frames accumulate as chunks',
                         'sender can still see `ok`', 'unbounded', '`!` returns the message',
                         'decode rejection', '`nodedown`', '`noconnection`',
                         'unrelated links and monitors',
                         '14 decoded heap words per ETF byte',
                         'received atoms remain in the atom table for the life of the VM'):
                self.assertIn(term, text, (path, term))
        text = ' '.join(Path('README.md').read_text().split())
        for term in ('IPv4 loopback', 'same OTP release', 'one server leaf',
                     'no client certificates', 'tests only'):
            self.assertIn(term, text, term)

    def test_host_error(self):
        cli = Path('vm/cli/main.blood').read_text()
        for name in ('finish_boot', 'finish_run'):
            block = cli.split('let status = ' + name + '(', 1)[1].split('    status\n', 1)[0]
            error, success = block.split('fail e', 1)
            for path in (error, success):
                self.assertRegex(path, r'rt\.engine\.let_go\(\)\s+close_tls\(move host\)')

    def test_wake_after_request(self):
        sched = Path('vm/cli/schedulers.blood').read_text()
        self.assertRegex(sched, r'serve\(mut rt, mut host, move r, true\)\?\s+rt\.engine\.let_go\(\)\s+rouse\(mut rt\)')

    def test_last_writes(self):
        sched = Path('vm/cli/schedulers.blood').read_text()
        flush, attend = sched.split('fn flush_output(', 1)[1].split('fn attend(', 1)
        take, write = flush.split('engine.let_go()', 1)
        for field in ('output', 'log'):
            self.assertIn('replace(mut engine.core.common[0].' + field, take)
        self.assertNotIn('Stdio.', take)
        self.assertNotIn('engine.hold()', write)
        self.assertNotIn('write_output(', take)
        self.assertIn('write_output(output)?', write)
        cli = Path('vm/cli/main.blood').read_text()
        output = cli.split('fn write_output(', 1)[1].split('\n}', 1)[0]
        self.assertIn('Stdio.write_out_or_broken_pipe(bytes)?', output)
        self.assertIn('Stdio.write_err_bytes(log)?', write)
        for outcome in ('.Halted((status', '.Over(e)'):
            self.assertIn('flush_output(mut rt.engine, mut host)?',
                          attend.split('return ' + outcome, 1)[0].strip().splitlines()[-1])


if __name__ == '__main__':
    unittest.main()
