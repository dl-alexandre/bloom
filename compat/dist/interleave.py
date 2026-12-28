"""I3. In a disposable source copy, force kernel exit just after the name load."""
from pathlib import Path
path = Path('vm/atoms.blood')
text = path.read_text()
for load in ('x.node.load(.Acquire)', 'x.identity.load(.Acquire)'):
    if text.count(load) == 1:
        path.write_text(text.replace(load, 'let before = '+load+'; name_node(x, NONODE, 0); before'))
        break
else:
    raise SystemExit('expected exactly one local identity load')
