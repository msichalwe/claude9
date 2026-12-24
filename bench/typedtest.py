#!/usr/bin/env python3
"""Checks what happens with a typed command: the Claude that is kept ready, its own small tools, follow-ups while it
works, stop, and what a command allows by itself.

A stand-in (standin.py) takes Claude's place: no account, no model, no network. It works in a private copy of the
engine and in the quiet test window, in the background; the real pointer and keyboard are not used, and the person's
own apps are neither read nor touched (CLAUDE9_FRONT makes the test window count as the app in front).
"""
import base64, json, os, re, subprocess, sys, tempfile, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import APP, EXE, start_target, shown
import selftest
from selftest import Client, INIT, check, wait_socket

HERE = os.path.dirname(os.path.abspath(__file__))

PERMITS = [     # a command, what it allows by itself, what it forbids
    ("write an email to anna do not send it but ask for a meeting next week", "", "send"),
    ("send it to Anna", "send×1", ""), ("reply to all of them with thanks", "send×25", ""),
    ("delete the screenshots on my desktop", "delete×", ""), ("don't delete anything, just look", "", "delete"),
    ("draft a reply to Tom", "", "send"), ("post it on X", "send×1", ""), ("take a selfie of me", "", ""),
    ("what is on my screen?", "", ""), ("open the third video", "", ""), ("never send anything without asking me", "", "send"),
    ("turn on dark mode", "settings×", ""), ("run the tests in the terminal", "shell×", ""),
    ("clear my trash", "delete×", ""), ("restart the mac", "power×1", ""),
    ("check outlook for context and write a follow up to the person in teams", "", ""),
]


def main():
    tmp = tempfile.mkdtemp(prefix="c9typed")
    sock, state, log = os.path.join(tmp, "s.sock"), os.path.join(tmp, "window"), os.path.join(tmp, "log")
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"), CLAUDE9_FRONT=APP,
               CLAUDE9_HANDS="0", CLAUDE9_ASKING="sensible", CLAUDE9_CONFIRM_SECONDS="1", C9_STANDIN_LOG=log)
    eng = subprocess.Popen([EXE, "--headless"], env=env)
    bench = None
    c = None

    def entries(kind=None):
        try: rows = [json.loads(l) for l in open(log)]
        except OSError: return []
        return [r for r in rows if kind is None or r["kind"] == kind]

    def submit(text): c.tool("_submit", {"text": text})

    def wait_for(kind, n, timeout=10):
        """The nth entry of that kind."""
        t0 = time.time()
        while time.time() - t0 < timeout:
            e = entries(kind)
            if len(e) >= n: return e[n - 1]
            time.sleep(0.01)
        return None

    def do(timeout=15, words="", **args):
        """Types a command that makes the stand-in call `do`, and returns the answer Claude gets."""
        n = len(entries("answer"))
        submit(words + " steps64 " + base64.b64encode(json.dumps(args).encode()).decode())
        a = wait_for("answer", n + 1, timeout)
        time.sleep(0.12)            # the turn ends
        return (a["text"], a["error"]) if a else ("(no answer)", True)

    try:
        if not wait_socket(sock, eng):
            print("engine did not start"); return 2
        c = Client(env); c.call("initialize", INIT)
        bad = []
        for text, yes, no in PERMITS:
            t = c.tool("_permit", {"text": text})[0]
            m = re.match(r"yes: (.*) \| no: (.*)$", t)
            y, n = m.group(1).split(), m.group(2).split()
            ok = n == no.split() and len(y) == len(yes.split()) and all(any(a.startswith(b) for a in y) for b in yes.split())
            if not ok: bad.append(f"“{text}” → {t}")
        check("what a typed command allows and forbids by itself", not bad, "; ".join(bad))
        if "screen: LOCKED" in c.tool("status")[0]:
            print("The screen is locked."); return 4
        bench = start_target(lambda: c.tool("see", {"app": APP, "fresh": True})[0], extras=True, state=state)
        time.sleep(0.4)
        count = lambda: shown(state, "Count")

        t, err = do(steps=[{"click": "Bench Button"}, {"click": "Bench Button"}], say="Pressed it twice.")
        check("a typed command: both steps are done and the sentence is shown", not err and count() == 2 and "has read your sentence" in t, f"{count()} / {t[:300]}")
        names = (entries("tools") or [{}])[0].get("names")
        check("Claude's own tools", names == ["do", "see", "look", "card", "job", "remember"], str(names))
        m = entries("message")[0]
        check("the command comes with what is on the screen", m["has_button"] and m["now_lines"] > 5, str({k: v for k, v in m.items() if k != "text"}))
        args = entries("start")[0]["args"] if "auth" not in entries("start")[0]["args"] else entries("start")[1]["args"]
        check("it runs with Opus, low effort, only Claude9's tools", "opus" in args and "low" in args and "--strict-mcp-config" in args, str(args)[:200])

        t, err = do(steps=[{"click": "Bench Button"}])
        check("without a sentence the answer tells what changed, not the whole list", not err and "New or changed" in t and "Count: 3" in t and len(t) < 900, t[:600])
        check("the second command goes to the same Claude", len({e["pid"] for e in entries("message")}) == 1 and len(entries("message")) == 2)

        t, err = do(steps=[{"type": "hello there", "into": "Bench Field", "replace": True}])
        check("type into a field by its name", not err and shown(state, "Field") == "hello there", f"{shown(state, 'Field')!r} / {t[:200]}")
        t, err = do(steps=[{"type": " again", "into": "Bench Field"}])
        check("typing again adds to it", not err and shown(state, "Field") == "hello there again", repr(shown(state, "Field")))
        t, err = do(steps=[{"scroll": "down", "pages": 0.5}])
        check("scroll", not err and "New or changed" in t or "In front now" in t, t[:200])

        before = count()
        t, err = do(steps=[{"click": "Bench Button"}, {"clik": "Bench Button"}])
        check("a step it does not know: nothing is done", err and "Nothing was done" in t and count() == before, t[:200])
        t, err = do(steps=[{"click": "Bench Button"}, {"click": "No Such Button"}, {"click": "Bench Button"}])
        check("a step that fails ends the rest and says which", err and count() == before + 1 and "1 of 3 steps done" in t and "Step 2" in t and "In front now" in t, f"{count()} / {t[:300]}")
        t, err = do(steps=[{"click": "No Such Button"}], say="All done!")
        check("the sentence is held back when a step failed", err and "was not shown" in t, t[:300])
        t, err = do(steps=[{"click": [20, 20]}])
        check("a point needs a picture first", err and "picture" in t, t[:200])
        t, err = do(steps=[{"wait": 30}], look=True)
        if "Picture of" in t:
            check("look gives a picture and its size", "<picture>" in t, t[:200])
        else: print("  skip pictures (no Screen Recording permission here)")

        # Deleting: allowed by the command itself, refused when it says not to.
        gone = lambda: shown(state, "Deleted")
        d0 = gone()
        t, err = do(steps=[{"click": "Delete Item"}], words="delete that item")
        check("“delete that item” is a yes for one deletion", not err and gone() == d0 + 1, f"{gone()} / {t[:200]}")
        t, err = do(steps=[{"click": "Delete Item"}], words="look at the list, do not delete anything")
        check("“do not delete anything” is a no", err and gone() == d0 + 1 and "approve" in t, f"{gone()} / {t[:200]}")
        t, err = do(steps=[{"click": "Delete Item"}], words="press the first one")
        check("a deletion nobody spoke of is asked about", err and gone() == d0 + 1, f"{gone()} / {t[:200]}")

        # A follow-up while it works.
        before = count()
        n = len(entries("answer"))
        submit("steps " + json.dumps({"steps": [{"wait": 400}] * 12 + [{"click": "Bench Button"}]}))
        time.sleep(0.9)
        t0 = time.time()
        submit("steps " + json.dumps({"steps": [{"click": "Bench Button"}, {"click": "Bench Button"}], "say": "Changed course."}))
        a = wait_for("answer", n + 1, 6); dt = time.time() - t0
        b = wait_for("answer", n + 2, 6)
        mid = entries("read mid-turn")
        check("a follow-up ends the step it is at", a and "something new" in a["text"] and dt < 0.6, f"{dt:.2f} s / {a and a['text'][:200]}")
        check("and Claude reads it in the same turn and does it", b and mid and count() == before + 2, f"{count()} from {before} / {b and b['text'][:200]}")
        time.sleep(0.2)
        check("still the same Claude", len({e["pid"] for e in entries("message")}) == 1)

        # Begun while Claude is still writing: the first step is done long before the call is there, none is done twice, and a
        # call that is never finished leaves nothing running.
        def slow(steps, words, timeout=20, **more):
            n = len(entries("answer")); w = len(entries("written"))
            submit(f"{words} steps64 " + base64.b64encode(json.dumps(dict(steps=steps, **more)).encode()).decode())
            return n, w
        before = count(); t0 = time.time()
        n, w = slow([{"click": "Bench Button"}] * 6, "pace 0.06", say="All six.")
        first = None
        while time.time() - t0 < 10 and first is None:
            if count() > before: first = time.time() - t0
            time.sleep(0.01)
        done = wait_for("written", w + 1, 10); a = wait_for("answer", n + 1, 10); time.sleep(0.15)
        whole = done["secs"] if done else 0
        check("the first step is done while the call is still being written", first is not None and done and first < whole * 0.6, f"first click after {first and round(first, 2)} s, written in {whole} s")
        check("each step is done once, and the sentence is shown", a and not a["error"] and count() == before + 6 and "has read your sentence" in a["text"], f"{count() - before} of 6 / {a and a['text'][:200]}")
        check("the answer comes right after the writing", a and done and a["at"] - done["at"] < 1.3, f"{a and done and round(a['at'] - done['at'], 2)} s")
        before = count(); n, w = slow([{"click": "Bench Button"}, {"click": "No Such Thing At All"}, {"click": "Bench Button"}], "pace 0.05")
        a = wait_for("answer", n + 1, 20); time.sleep(0.15)
        check("a step that fails early ends the rest as well", a and a["error"] and count() == before + 1 and "Step 2" in a["text"], f"{count() - before} / {a and a['text'][:200]}")
        before = count(); submit("pace 0.05 cut 9 steps64 " + base64.b64encode(json.dumps({"steps": [{"click": "Bench Button"}] * 8}).encode()).decode()); time.sleep(1.6)
        some = count() - before
        t, err = do(steps=[{"click": "Bench Button"}])
        check("a call that is cut off leaves nothing running", not err and some <= 2 and count() == before + some + 1, f"{some} done before the cut, {count() - before} in all / {t[:150]}")

        # Stop.
        before = count()
        submit("steps " + json.dumps({"steps": [{"wait": 400}] * 12 + [{"click": "Bench Button"}]}))
        time.sleep(0.6)
        t0 = time.time(); submit("/stop")
        i = wait_for("interrupted", 1, 5)
        check("/stop ends the step and the turn at once", i and i["at"] - t0 < 0.8 and count() == before, f"{i and round(i['at'] - t0, 2)}")
        time.sleep(0.2)
        t, err = do(steps=[{"click": "Bench Button"}])
        check("after /stop the next command goes to the same Claude", not err and count() == before + 1 and len({e["pid"] for e in entries("message")}) == 1, t[:200])

        # It breaks down: said, and the next command gets a new one that knows what was before.
        submit("crash"); time.sleep(0.8)
        t, err = do(steps=[{"click": "Bench Button"}])
        last = entries("message")[-1]
        check("after a breakdown a new Claude takes the next command and is told what was before", not err and len({e["pid"] for e in entries("message")}) == 2 and last["earlier"], t[:200])
        submit("/new"); time.sleep(0.5)
        t, err = do(steps=[{"click": "Bench Button"}])
        last = entries("message")[-1]
        check("/new begins with a clean head", not err and not last["earlier"] and len({e["pid"] for e in entries("message")}) == 3, t[:200])

        # Speed of what Claude9 adds to a step.
        ms = []
        for _ in range(8):
            t0 = time.time(); do(steps=[{"click": "Bench Button"}]); ms.append((time.time() - t0 - 0.12) * 1000)
        print(f"  note one click step end to end, stand-in included: median {sorted(ms)[4]:.0f} ms")

        c.tool("_stop"); time.sleep(0.5)
        pids = {e["pid"] for e in entries("message")}
        alive = [p for p in pids if subprocess.run(["/bin/ps", "-p", str(p), "-o", "pid="], capture_output=True).stdout.strip()]
        check("the emergency stop ends Claude", not alive, str(alive))
        n = len(entries("message")); submit("steps " + json.dumps({"steps": [{"click": "Bench Button"}]})); time.sleep(0.6)
        check("after the emergency stop a typed command is not carried out", len(entries("message")) == n)
    finally:
        if c: c.close()
        if bench is not None and bench.poll() is None: bench.terminate()
        eng.terminate()
        try: eng.wait(timeout=3)
        except Exception: eng.kill()
    bad = [r for r in selftest.results if not r[1]]
    print(f"\n{len(selftest.results) - len(bad)} of {len(selftest.results)} checks passed" + ("" if not bad else "; failed: " + "; ".join(b[0] for b in bad)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
