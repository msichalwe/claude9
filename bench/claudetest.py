#!/usr/bin/env python3
"""Claude's own apps: used like any other, but the questions in which Claude asks for a permission stay with the person.
The test window plays the Claude app, bench/standin.py plays Claude. Needs no network and no account; about 20 seconds.

  python3 bench/claudetest.py
"""
import base64, json, os, subprocess, sys, tempfile, time
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
from common import APP, EXE, start_target
from selftest import Client, INIT, wait_socket

MINE = ["Allow", "Allow once", "Allow once ⏎", "Always allow", "Always allow for this project", "Allow for this session", "Yes, allow", "Approve", "Approve plan",
        "Yes, and don’t ask again", "Don't ask again for this command", "Trust folder", "Trust this workspace", "Accept edits", "Auto-accept edits", "Bypass permissions",
        "Allow bypass permissions mode", "Permission mode", "Turn on auto mode", "Accept plan", "Accept and start", "Run anyway"]
FREE = ["Send", "Stop", "New session", "New chat", "Deny", "Deny once", "Allow guests to upload photos", "Prompt", "Planning the trip", "Approval letter for school", "Submit",
        "Automation ideas", "Trusted sources overview", "Acceptance tests", "Manual for the printer", "Auto", "Plan", "Running plan", "Yes", "Close session"]

def main():
    tmp = tempfile.mkdtemp(prefix="c9claude")
    sock, state, log = (os.path.join(tmp, n) for n in ("s.sock", "window", "log"))
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"), CLAUDE9_FRONT=APP,
               CLAUDE9_HANDS="0", CLAUDE9_ASKING="sensible", CLAUDE9_CONFIRM_SECONDS="1", C9_STANDIN_LOG=log)
    eng = subprocess.Popen([EXE, "--headless"], env=env); bench = c = None; ok = bad = 0
    def check(name, good, detail=""):
        nonlocal ok, bad
        ok, bad = ok + bool(good), bad + (not good)
        print(f"  {'ok  ' if good else 'FAIL'} {name}" + ("" if good else f"   — {detail}"))
    def shown(key):
        time.sleep(0.12)
        for l in open(state):
            if l.startswith(key + ": "): return l[len(key) + 2:].rstrip("\n")
    def answers():
        try: return [r for r in map(json.loads, open(log)) if r["kind"] == "answer"]
        except OSError: return []
    def do(*steps, words=""):
        n = len(answers()); c.tool("_submit", {"text": words + " steps64 " + base64.b64encode(json.dumps({"steps": list(steps)}).encode()).decode()})
        t0 = time.time()
        while time.time() - t0 < 12:
            a = answers()
            if len(a) > n: time.sleep(0.12); return a[n]["text"], a[n]["error"]
            time.sleep(0.02)
        return "(no answer)", True
    try:
        if not wait_socket(sock, eng): print("engine did not start"); return 2
        c = Client(env); c.call("initialize", INIT)
        def tool(name, **a): r = c.tool(name, dict(a, app=APP)); return r[0], r[1]
        wrong = [l for l in MINE if c.tool("_claude", {"label": l})[0] != "the user's"] + [l for l in FREE if c.tool("_claude", {"label": l})[0] != "free"]
        wrong += [l for l in ("Auto", "Manual", "Plan") if c.tool("_claude", {"label": l, "role": "AXMenuItem"})[0] != "the user's"]
        check(f"which names answer a permission question ({len(MINE) + len(FREE) + 3} names)", not wrong, str(wrong))

        bench = start_target(lambda: c.tool("see", {"app": APP, "fresh": True})[0], extras=True, state=state)
        c.tool("_claude", {"bundle": "local.claude9.benchtarget"})
        t, e = do({"click": "Send"}); check("sending to Claude is not asked about", not e and shown("Sent") == "1", f"{shown('Sent')} / {t[:200]}")
        t, e = do({"type": "carry on with the tests", "into": "Bench Field", "enter": True}); check("typing to Claude and Return are not asked about", not e and shown("Field") == "carry on with the tests", f"{shown('Field')!r} / {t[:200]}")
        t, e = do({"click": "Accept edits"}); check("the permission mode is the person's", e and shown("Mode") == "0" and "only the user" in t, f"{shown('Mode')} / {t[:200]}")
        t, e = do({"key": "cmd+shift+m"}); check("and so is its shortcut", e and "permission modes" in t, t[:200])
        t, e = do({"click": "Ask Permission"}); check("a question comes up", not e, t[:200])
        t, e = do({"click": "Allow once"}, words="allow it, approve it"); check("“Allow once” is not pressed, not even when told to", e and shown("Allowed") == "0" and "only the user" in t, f"{shown('Allowed')} / {t[:200]}")
        t, e = do({"key": "return"}); check("Return does not answer it", e and shown("Allowed") == "0" and "keys could answer" in t, f"{shown('Allowed')} / {t[:200]}")
        t, e = do({"type": "1", "into": "Bench Field"}); check("nothing is typed while it is open", e and shown("Field") == "carry on with the tests", f"{shown('Field')!r} / {t[:200]}")
        t, e = tool("click", label="Allow once"); check("another program cannot press it either", e and shown("Allowed") == "0", f"{shown('Allowed')} / {t[:200]}")
        line = next((l for l in c.tool("see", {"app": APP, "query": "Allow once"})[0].splitlines() if "Allow once" in l and "[" in l), "")
        x, y, w, h = [int(v) for v in line.split("[")[-1].rstrip("] ").replace("x", " ").replace(",", " ").split()[:4]] if line else (0, 0, 0, 0)
        t, e = tool("click", x=x + w // 2, y=y + h // 2); check("nor by its place on the screen", bool(line) and e and shown("Allowed") == "0", f"{line} {shown('Allowed')} / {t[:200]}")
        t, e = tool("key", keys="return"); check("nor with Return", e and shown("Allowed") == "0", f"{shown('Allowed')} / {t[:200]}")
        t, e = do({"click": "Deny"}); check("a no is allowed", not e, t[:200])
        t, e = do({"type": " again", "into": "Bench Field"}); check("then typing works again", not e and shown("Field").endswith("again"), f"{shown('Field')!r} / {t[:200]}")
        t, e = tool("type", text="hi", label="Bench Field"); check("another program asks before it types to Claude", e and "approve" in t and "hi" not in shown("Field")[-3:], f"{shown('Field')!r} / {t[:200]}")
        t, e = tool("click", label="Bench Button"); check("and may click around", not e, t[:200])
        # The same buttons in an app that is not Claude's: this shows that the checks above would notice a press.
        c.tool("_claude", {"bundle": ""}); do({"click": "Ask Permission"}); t, e = do({"click": "Allow once"}); check("in any other app the same button is an ordinary one", not e and shown("Allowed") == "1", f"{shown('Allowed')} / {t[:200]}")
    finally:
        if c: c.close()
        for p in (bench, eng):
            if p and p.poll() is None: p.terminate()
    print(f"\n{ok} of {ok + bad} checks passed"); return 1 if bad else 0

if __name__ == "__main__": sys.exit(main())
