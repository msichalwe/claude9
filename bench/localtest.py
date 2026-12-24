#!/usr/bin/env python3
"""Checks the commands that Claude9 carries out by itself, without Claude: what is simple is done at once, the rest goes
to Claude with a word about what was tried. Also the direct Mac actions and the phrases for the memory.

Works like typedtest.py: a stand-in for Claude, a private copy of the engine, the quiet test window, and a home folder
of its own. The person's apps, files, memory, sound and pointer are left alone.
"""
import base64, json, os, statistics, subprocess, sys, tempfile, time, re

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import APP, EXE, start_target, shown
import selftest
from selftest import Client, INIT, check, wait_socket

HERE = os.path.dirname(os.path.abspath(__file__))


def main():
    tmp = os.path.realpath(tempfile.mkdtemp(prefix="c9local"))
    home, work = os.path.join(tmp, "home"), os.path.join(tmp, "home", "work")
    os.makedirs(work)
    sock, state, log = os.path.join(tmp, "s.sock"), os.path.join(tmp, "window"), os.path.join(tmp, "log")
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_LOCAL="1", CLAUDE9_PARTS="1", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"),
               CLAUDE9_FRONT=APP, CLAUDE9_HANDS="0", CLAUDE9_ASKING="sensible", CLAUDE9_CONFIRM_SECONDS="1", C9_STANDIN_LOG=log,
               CFFIXED_USER_HOME=home, CLAUDE9_MEMORY=os.path.join(tmp, "memory"), CLAUDE9_MIND_HOME=home)
    eng = subprocess.Popen([EXE, "--headless"], env=env)
    bench = c = None

    def entries(kind):
        try: return [r for r in map(json.loads, open(log)) if r["kind"] == kind]
        except OSError: return []

    def submit(text): c.tool("_submit", {"text": text})

    def news(wait=4000):
        """What Claude9 says it did by itself since the last look."""
        t = c.tool("events", {"kinds": ["agent"], "wait_ms": wait})[0]
        return [l.split("without Claude: ", 1)[1] for l in t.splitlines() if "without Claude: " in l]

    def here(text, wait=4000):
        """Types something that Claude9 should do by itself. Returns what it says it did, and how many messages Claude got."""
        n = len(entries("message"))
        submit(text)
        got = news(wait)
        return (got[-1] if got else ""), len(entries("message")) - n

    def there(text, wait=5):
        """Types something that is for Claude. Returns the text Claude got."""
        n = len(entries("message"))
        submit(text)
        t0 = time.time()
        while time.time() - t0 < wait:
            e = entries("message")
            if len(e) > n: time.sleep(0.9); return e[n]["text"]
            time.sleep(0.02)
        return ""

    def do(**args):
        n = len(entries("answer"))
        submit("steps64 " + base64.b64encode(json.dumps(args).encode()).decode())
        t0 = time.time()
        while time.time() - t0 < 12:
            e = entries("answer")
            if len(e) > n: time.sleep(0.15); return e[n]["text"], e[n]["error"]
            time.sleep(0.01)
        return "(no answer)", True

    try:
        if not wait_socket(sock, eng):
            print("engine did not start"); return 2
        c = Client(env); c.call("initialize", INIT)
        if "screen: LOCKED" in c.tool("status")[0]:
            print("The screen is locked."); return 4
        bench = start_target(lambda: c.tool("see", {"app": APP, "fresh": True})[0], extras=True, state=state)
        time.sleep(0.5); c.tool("events", {"kinds": ["agent"]})
        count = lambda: shown(state, "Count")

        said, sent = here("click bench button")
        check("“click bench button” is done without Claude", count() == 1 and sent == 0 and "done" in said, f"{count()} / {said} / {sent}")
        said, sent = here("type hello there into bench field")
        check("“type … into bench field” too", shown(state, "Field") == "hello there" and sent == 0, f"{shown(state, 'Field')!r} / {said} / {sent}")
        said, sent = here("scroll down")
        check("“scroll down” too", "done" in said and sent == 0, f"{said} / {sent}")
        said, sent = here("15% of 240")
        check("a sum is answered at once", said == "answered" and sent == 0, f"{said} / {sent}")
        before = count()
        submit("click bench button"); submit("click bench button"); submit("click bench button")
        t0 = time.time()
        while count() < before + 3 and time.time() - t0 < 5: pass
        check("three in a row are done one after the other", count() == before + 3, f"{count()} from {before}")
        news(300)

        times = []
        for _ in range(12):
            t0 = time.time(); submit("click bench button"); got = news(3000)
            m = re.search(r"done, (\d+) ms", got[-1]) if got else None
            if m: times.append(int(m[1]))
        if times: print(f"  time: a typed click without Claude, median {statistics.median(times):.0f} ms, slowest {max(times)} ms ({len(times)} runs)")
        check("every one of them was done", len(times) == 12, str(len(times)))

        t = there("what do you think of this window?")
        check("a question goes to Claude", "what do you think" in t and "<note>" not in t, t[:200])
        t = there("click bench button and then write a poem about it")
        check("more than it can do goes to Claude as a whole", "poem" in t, t[:200])
        before = count(); d0 = shown(state, "Deleted")
        said, sent = here("click delete item")
        check("“click delete item” is the person's own yes", shown(state, "Deleted") == d0 + 1 and sent == 0, f"{said} / {sent}")

        # The Mac itself.
        t, err = do(steps=[{"mac": "battery"}])
        check("a Mac action answers", not err and ("%" in t or "no battery" in t.lower()), t[:300])
        f = os.path.join(work, "note.txt")
        t, err = do(steps=[{"mac": "write", "with": {"path": f, "text": "one two"}}, {"mac": "read", "with": {"path": f}}])
        check("write a file and read it, in one call", not err and os.path.exists(f) and "one two" in t, t[:300])
        t, err = do(steps=[{"mac": "rename", "with": {"path": f, "to": "other.txt"}}])
        renamed = os.path.exists(os.path.join(work, "other.txt"))
        said, sent = here("undo that")
        time.sleep(0.4)
        check("“undo that” takes it back", renamed and os.path.exists(f) and sent == 0, f"renamed {renamed}, back {os.path.exists(f)} / {said} / {sent} / {t[:200]}")
        t, err = do(steps=[{"mac": "make coffee"}])
        check("an action that does not exist says which there are", err and "no action" in t, t[:200])
        t, err = do(steps=[{"click": "Bench Button"}, {"mac": "battery"}], say="Clicked, and the battery is fine.")
        check("steps on the screen and Mac actions mix", not err and count() == before + 1 and "has read your sentence" in t, f"{count()} from {before} / {t[:300]}")
        # Harmless even if the question were missing: there is no such app, and no such person.
        t, err = do(steps=[{"mac": "quit", "with": {"app": "C9 No Such App", "force": True}}])
        check("what loses unsaved work is asked about first", err and "approve" in t, t[:300])
        t = c.tool("mac", {"action": "help"})[0]
        check("a connected session can ask for the list of actions", "photo" in t and "reminder add" in t, t[:120])
        t, err = c.tool("mac", {"action": "contacts", "with": {"find": "zzqx-nobody"}})
        check("another program does not read contacts unasked", err and "approve" in t, t[:200])

        # The memory.
        said, sent = here("remember that my sister is called Ana")
        check("“remember that …” is kept without Claude", "Remember" in said and sent == 0, f"{said} / {sent}")
        t = there("write my sister a note")
        check("and Claude is told when it matters", "Ana" in entries("message")[-1]["about"], entries("message")[-1]["about"][:300])
        said, sent = here("when I say standup, open the notes and list what I did today")
        check("a command can be taught", "Learn a command" in said and sent == 0, f"{said} / {sent}")
        t = there("standup")
        check("and Claude gets what it stands for", "list what I did today" in t and "<note>" in t, t[:300])
        said, sent = here("forget my sister")
        check("“forget …” forgets", "Forget" in said and sent == 0, f"{said} / {sent}")
        check("nothing was written outside the test's own home", not os.path.exists(os.path.join(home, "Library", "Application Support", "Claude9", "Memory")), "")

        # Stopped.
        c.tool("_stop"); before = count()
        n = len(entries("message")); submit("click bench button"); time.sleep(0.5)
        check("after the emergency stop nothing is done", count() == before and len(entries("message")) == n, f"{count()} from {before}")
    finally:
        if c: c.close()
        if bench is not None and bench.poll() is None: bench.terminate()
        eng.terminate()
        try: eng.wait(timeout=5)
        except Exception: eng.kill()
    bad = [r for r in selftest.results if not r[1]]
    print(f"\n{len(selftest.results) - len(bad)} of {len(selftest.results)} checks passed" + ("" if not bad else "; failed: " + "; ".join(b[0] for b in bad)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
