#!/usr/bin/env python3
"""For the tests: another program that is connected to Claude9, a process of its own. One call a line on standard input
({"tool": …, "args": {…}}), one answer a line ([text, whether it is an error]). With --agent it says that it is Claude9's own Claude."""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, INIT

c = Client(dict(os.environ), tuple(a for a in sys.argv[1:] if a == "--agent")); c.call("initialize", INIT)
print("ready", flush=True)
for line in sys.stdin:
    m = json.loads(line); print(json.dumps(c.tool(m["tool"], m.get("args") or {}, timeout=60)), flush=True)
c.close()
