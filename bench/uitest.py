#!/usr/bin/env python3
"""Test of the real menu bar app: the notch in each of its states, Claude's cursor, the question, the emergency stop.

Starts a second copy of the app on a private socket for about a minute, with a stand-in for Claude (standin.py: no
network, no account). The copy shows in the notch; for a few seconds its command field has the keyboard, so the
test waits until nobody has typed for ten seconds. Pictures of Claude9's own windows only (never the rest of the
screen) are written to the folder given as the first argument.

outsider.swift plays another program that tries to press "Allow once" and "Resume"; it only works on this copy.
"""
import os, re, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, EXE, APP, check, results
from common import ROOT, VERSION, shown, start_target

def shot(win, path):
    if not win or win == "0":
        return False
    r = subprocess.run(["/usr/sbin/screencapture", "-x", "-o", "-l", str(win), path], capture_output=True, text=True)
    return r.returncode == 0 and os.path.exists(path) and os.path.getsize(path) > 500

class Notch:
    """What the notch shows, as the app's test hook reports it."""
    def __init__(self, client):
        self.c = client
    def do(self, what, **more):
        return self.c.tool("_ui", dict(more, do=what))[0]
    def state(self):
        t = self.do("state")
        m = re.search(r"surface (\w+) size (\d+)x(\d+) .*mood (\w+) key (\w+) window (\d+) .*swimming (\w+) chosen (.*?) field \d.* line “(.*)” draft “(.*)” letters.* offered (\w+) button .* sees “(.*)”\nhit ", t, re.S)
        assert m, t
        self.surface, self.w, self.h, self.mood, self.key, self.win = m.group(1), int(m.group(2)), int(m.group(3)), m.group(4), m.group(5) == "true", m.group(6)
        self.swimming, self.chosen, self.line, self.draft = m.group(7) == "true", m.group(8), m.group(9), m.group(10)
        self.offered, self.sees = m.group(11) == "true", m.group(12)       # an answer that opened the box by itself; the words of it that are in view
        return self
    def until(self, surface, seconds=6):
        """Waits until this surface is on show; returns the ones seen on the way."""
        seen, t0 = [], time.time()
        while time.time() - t0 < seconds:
            self.state()
            if not seen or seen[-1] != self.surface: seen.append(self.surface)
            if self.surface == surface: break
            time.sleep(0.05)
        return seen
    def picture(self, path):
        time.sleep(0.5)                 # let it settle
        return shot(self.state().win, path)

def outsider_tool():
    """Compiles outsider.swift when needed (a few seconds). None: there is no Swift compiler here."""
    src, exe = os.path.join(ROOT, "bench", "outsider.swift"), os.path.join(ROOT, "build", "outsider")
    if not os.path.exists(exe) or os.path.getmtime(exe) < os.path.getmtime(src):
        os.makedirs(os.path.dirname(exe), exist_ok=True)
        try:
            r = subprocess.run(["/usr/bin/xcrun", "swiftc", "-O", "-module-cache-path", os.path.join(ROOT, "build", "modcache"), "-o", exe, src], capture_output=True, text=True)
        except OSError:
            return None
        if r.returncode != 0:
            print(r.stderr[-600:]); return None
    return exe

def main():
    out = sys.argv[1] if len(sys.argv) > 1 else tempfile.mkdtemp(prefix="c9ui")
    os.makedirs(out, exist_ok=True)
    sock = os.path.join(tempfile.mkdtemp(prefix="c9uit"), "s.sock")
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_CLAUDE=os.path.join(os.path.dirname(os.path.abspath(__file__)), "standin.py"), CLAUDE9_CONFIRM_SECONDS="6")
    tool = outsider_tool()
    app = subprocess.Popen([EXE], env=env, stderr=subprocess.PIPE)
    target = None
    clients = []
    state = os.path.join(os.path.dirname(sock), "window")
    def outsider(*a):
        r = subprocess.run([tool, str(app.pid), *a], capture_output=True, text=True, timeout=10)
        return r.stdout.strip()
    try:
        t0 = time.time()
        while not os.path.exists(sock):
            if app.poll() is not None:
                print("the app exited at launch:", app.stderr.read().decode()[-800:]); return 2
            if time.time() - t0 > 8:
                print("the app did not open its socket"); return 2
            time.sleep(0.05)
        c = Client(env); clients.append(c)
        c.call("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "uitest", "version": "1"}})
        st, _ = c.tool("status")
        bar_key = re.search(r"command bar: (.*)", st).group(1)
        check("the app launches and answers", "Claude9 " + VERSION in st, st)
        if "screen: LOCKED" in st:
            print("The Mac's screen is locked: the panels cannot be looked at and Claude9 does not act. Unlock it and run this again.")
            return 3
        stop_key = re.search(r"emergency stop: .*? — (.*)", st)
        check("status names the emergency stop key, or says plainly that there is none", stop_key is not None and ("⌘" in stop_key.group(1) or "NOT registered" in stop_key.group(1)), st)
        print("       stop key:", stop_key.group(1) if stop_key else "?")
        check("command bar hotkey registered", "⌃" in bar_key, bar_key)
        print("       hotkey:", bar_key)
        check("Accessibility available to this copy", "accessibility permission: granted" in st)

        n = Notch(c)
        pic = lambda name: os.path.join(out, name + ".png")
        time.sleep(0.6)
        n.state()
        check("at rest the notch is only as tall as the menu bar", n.surface == "rest" and n.h <= 40 and n.w < 300 and n.picture(pic("rest")), f"{n.surface} {n.w}x{n.h}")
        n.do("glance")
        check("hovering opens the small card", n.until("glance")[-1] == "glance" and n.picture(pic("glance")))
        n.do("glance", text="off")
        check("and it closes again", n.until("rest")[-1] == "rest", n.surface)
        n.do("bar", text="UI test: this text is an answer from Claude.")
        check("an answer opens the box with it, without taking the keyboard", n.until("command")[-1] == "command" and n.offered and not n.key and n.picture(pic("answer")) and "UI test" in n.sees, f"{n.surface} key {n.key} sees {n.sees!r}")
        n.do("hide")

        # the command field: takes the keyboard, gives it back
        for _ in range(60):
            m = re.search(r"user: (?:idle for (\d+) s|typing)", c.tool("status")[0])
            if m and m.group(1) and int(m.group(1)) >= 10: break
            time.sleep(1)
        else:
            print("Someone is using the Mac; the keyboard checks were not run. Try again when nobody is typing."); return 3
        n.do("open", text="half a comm")
        opened = n.until("command")
        check("the command field opens and has the keyboard", n.surface == "command" and n.key and n.picture(pic("command")), f"{opened} key {n.key}")
        n.do("close"); n.until("rest")
        check("closing gives the keyboard back", n.surface == "rest" and not n.key, f"{n.surface} key {n.key}")

        # a whole command, with the stand-in for Claude
        n.do("typed", text="find a funny short and play it muted")
        check("a sent command shows as working, without the keyboard", n.until("run")[-1] == "run" and not n.key, f"{n.surface} key {n.key}")
        time.sleep(1.6); n.picture(pic("working"))
        seen = n.until("command", 10)
        check("the answer follows, and it is the new one", seen[-1] == "command" and set(seen) <= {"run", "rest", "command"} and n.offered and not n.key and n.picture(pic("result")) and "third video is playing" in n.state().sees and "UI test" not in n.sees, f"{seen} sees {n.sees!r}")
        n.do("hide")
        n.do("typed", text="silent"); n.until("run"); seen = n.until("command", 8)
        check("a command that ends without an answer says so instead of vanishing", seen[-1] == "command" and n.offered and n.picture(pic("silent")) and n.sees.strip() and "third video" not in n.sees, f"{seen} sees {n.sees!r}")
        n.do("hide")
        n.do("typed", text="long"); n.until("run"); n.until("command", 10)
        check("a very long answer begins at its first line and stays inside the card", n.surface == "command" and 150 < n.h <= 450 and n.picture(pic("long")) and n.sees.startswith("This answer is long"), f"{n.w}x{n.h} sees {n.sees[:80]!r}")
        n.do("hide")
        n.do("typed", text="please fail"); n.until("run"); n.until("result", 8)
        n.picture(pic("failed"))
        check("a failed command is shown as failed", n.state().surface == "result" and n.mood == "sorry", f"{n.surface} mood {n.mood}")
        n.do("hide")

        target = start_target(lambda: c.tool("see", {"app": APP, "fresh": True})[0], state=state)
        time.sleep(0.5)
        def num(label):
            return shown(state, label)
        m = re.search(r'Button "Bench Button"[^\n]*? \[(-?\d+),(-?\d+) (\d+)x(\d+)\]', c.tool("see", {"app": APP})[0])
        x, y, w, h = map(int, m.groups())
        owner = n.do("top", x=x + w / 2, y=y + h / 2)
        n.until("rest", 5)
        t, err = c.tool("click", {"label": "Bench Button", "app": APP, "expect_app": APP})
        time.sleep(0.15); n.state()
        check("click works in the real app too", not err and num("Count") == 1, t)
        check("a step from another Claude session shows as one line under the notch", n.surface == "run" and n.h <= 64 and n.w < 300 and "Bench Button" in n.line and n.picture(pic("step")), f"{n.surface} {n.w}x{n.h} {n.line}")
        check("the pet swims out to a control only when that can be seen", n.swimming == (owner == APP), f"in front there: {owner}; swimming {n.swimming}")

        # a longer run: the card folds into that line, opens under the pointer, and keeps the steps in the conversation
        n.do("typed", text="slow"); n.until("run")
        c.tool("click", {"label": "Bench Button", "app": APP, "expect_app": APP})
        n.picture(pic("run"))
        seen = n.until("rest", 7)
        check("after a moment the line folds into the notch, where only the pet is busy", seen == ["run", "rest"] and n.mood == "busy" and n.w < 300 and n.h <= 40, f"{seen} {n.mood} {n.w}x{n.h}")
        n.do("glance")
        check("the pointer on it opens the card again", n.until("working", 2)[-1] == "working", n.surface)
        n.do("glance", text="off"); n.until("command", 10)
        check("and its answer opens the box", n.surface == "command" and n.offered, n.surface)
        check("the conversation keeps the steps", "·  Clicking “Bench Button”" in n.do("log") and n.do("log").count("Bench Button") == 1, n.do("log")[-300:])
        n.do("hide"); n.until("rest", 5)
        t, _ = c.tool("_ui", {"do": "companion", "x": 420, "y": 300, "text": "click Bench Button"})
        check("Claude's cursor overlay renders", shot(re.search(r"window (\d+)", t).group(1), os.path.join(out, "cursor.png")), t)

        # confirmation panel: nobody answers it, so it must end in "not approved"
        c2 = Client(env); clients.append(c2)
        c2.call("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "uitest2", "version": "1"}})
        i = c2.send("tools/call", {"name": "click", "arguments": {"label": "Delete Item", "app": APP, "expect_app": APP}})
        time.sleep(1.2)
        t, _ = c.tool("_ui", {"do": "confirm"})
        check("the question is showing while the click waits", n.state().surface == "question" and shot(re.search(r"window (\d+)", t).group(1), os.path.join(out, "confirm.png")), t)
        n.do("open"); time.sleep(0.2); n.state()
        check("nothing can cover or close a waiting question", n.surface == "question" and not n.key, f"{n.surface} key {n.key}")
        n.do("close"); n.do("hide"); time.sleep(0.2)
        check("not even closing everything else", n.state().surface == "question", n.surface)
        if tool:
            tried = [outsider("ax", "Allow"), outsider("click", "Allow")]
            time.sleep(0.2)
            check("another program cannot press Allow, and the card says who tried", all("Allow" in x and "no button" not in x for x in tried) and n.state().surface == "question" and num("Deleted") == 0
                  and n.picture(pic("refused")), str(tried))
        t0 = time.time()
        t, err = c.tool("see", {"app": APP})
        check("reading still works while a confirmation is pending", not err and time.time() - t0 < 1.0)
        m = c2.wait_for(i, 8)
        txt = m["result"]["content"][0]["text"] if m else ""
        check("unanswered confirmation → action not performed", m is not None and "did not approve" in txt and num("Deleted") == 0, txt)

        check("after the question the notch goes back to rest", n.until("rest", 5)[-1] == "rest", n.surface)

        # a question that comes up while a command is being typed
        n.do("open", text="half a comm"); n.until("command"); time.sleep(0.3)
        i = c2.send("tools/call", {"name": "click", "arguments": {"label": "Delete Item", "app": APP, "expect_app": APP}})
        n.until("question", 3)
        check("a question leaves the keyboard with the person who is typing", n.surface == "question" and n.key and n.draft == "half a comm", f"{n.surface} key {n.key} draft {n.draft!r}")
        if tool:
            time.sleep(0.7)
            outsider("keys", "x", "y", "return", "space"); time.sleep(0.15); n.state()
            check("what is typed then goes on into the command; Return neither answers nor sends", n.surface == "question" and n.draft == "half a commxy " and n.key and num("Deleted") == 0, f"{n.surface} draft {n.draft!r}")
            n.do("hotkey"); time.sleep(0.45); n.state(); first = n.chosen
            n.picture(pic("question-keys"))
            outsider("keys", "right"); time.sleep(0.1); second = n.state().chosen
            outsider("keys", "return"); time.sleep(0.15)
            check("the shortcut lets the keyboard answer: it starts on Don’t allow, and a program's Return cannot allow", first == "Don’t allow" and second.startswith("Allow") and n.state().surface == "question" and num("Deleted") == 0, f"{first} → {second}, {n.surface}")
            outsider("keys", "left", "return")
        m = c2.wait_for(i, 8)
        check("the answer is no", m is not None and "did not approve" in m["result"]["content"][0]["text"] and num("Deleted") == 0, str(m)[:200])
        n.until("command", 3); time.sleep(0.2); n.state()
        check("afterwards the unfinished command is back, with the keyboard", n.surface == "command" and n.key and n.draft.startswith("half a comm") and n.picture(pic("draft")), f"{n.surface} key {n.key} draft {n.draft!r}")
        n.do("open", text=""); n.do("close"); n.until("rest", 3)

        # emergency stop (engaged by the test; only a person can lift it, so it stays on until this copy exits)
        c3 = Client(env); clients.append(c3)
        c3.call("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "uitest3", "version": "1"}})
        i = c2.send("tools/call", {"name": "listen", "arguments": {"wait_ms": 8000}})
        k = c3.send("tools/call", {"name": "click", "arguments": {"label": "Delete Item", "app": APP, "expect_app": APP}})
        n.until("question", 3)
        c.tool("_stop")
        t0 = time.time()
        m = c2.wait_for(i, 3)
        check("emergency stop wakes a waiting listen at once", m is not None and time.time() - t0 < 1.0 and "Emergency stop" in m["result"]["content"][0]["text"], str(m)[:200])
        m = c3.wait_for(k, 3)
        check("and answers a waiting question with no", m is not None and m["result"].get("isError") and time.time() - t0 < 1.5 and num("Deleted") == 0, str(m)[:300])
        n.until("result", 3); n.picture(pic("stopped"))
        check("the notch says it is stopped", n.state().surface == "result" and n.mood == "stopped", f"{n.surface} mood {n.mood}")
        n0 = num("Count")
        t, err = c.tool("click", {"label": "Bench Button", "app": APP, "expect_app": APP})
        check("after the stop, actions are refused", err and "Emergency stop" in t and num("Count") == n0, t)
        t, err = c.tool("see", {"app": APP})
        check("and so is reading", err and "Emergency stop" in t and "Bench" not in t, t[:200])
        if tool:
            time.sleep(0.4)
            tried = [outsider("ax", "Resume"), outsider("click", "Resume")]
            time.sleep(0.2)
            check("another program cannot press Resume", all("Resume" in x and "no button" not in x for x in tried) and "ENGAGED" in c.tool("status")[0] and n.state().mood == "stopped"
                  and n.picture(pic("resume-refused")), str(tried))
        st, _ = c.tool("status")
        check("status shows the stop", "ENGAGED" in st)
        check("there is no tool that lifts the stop", not any(n in [x["name"] for x in c.call("tools/list")["result"]["tools"]] for n in ("resume", "unstop")))
        c.tool("_ui", {"do": "hide"})
    finally:
        for cl in clients:
            cl.close()
        if target is not None and target.poll() is None:
            target.terminate()
        app.terminate()
        if tool is None: print("(no Swift compiler here: the checks with another program pressing the buttons were left out)")
        try: app.wait(timeout=3)
        except Exception: app.kill()
    bad = [r for r in results if not r[1]]
    print(f"\n{len(results) - len(bad)} of {len(results)} checks passed" + ("" if not bad else "; failed: " + "; ".join(b[0] for b in bad)))
    print("pictures:", out)
    return 1 if bad else 0

if __name__ == "__main__":
    sys.exit(main())
