#!/usr/bin/env python3
"""Functional checks for Claude9.

Starts a private copy of the engine (--headless, its own socket) and a quiet test window that stays
behind the other windows, then drives every tool against that window in background mode.
It never uses the real pointer or keyboard and never brings anything to the front.

While the Mac's screen is locked macOS shows nothing of the apps, so the checks that need the test window
are skipped; the checks of the lock itself, the protocol, typed commands and the emergency stop still run.

    python3 bench/selftest.py                  # all checks: both halves at the same time
    python3 bench/selftest.py --part window    # only the half that works in the test window
    python3 bench/selftest.py --part protocol  # only the half that does not need it
    python3 bench/selftest.py --no-open        # skip the open_app check (it starts Calculator for a moment)
    CLAUDE9_EXE=/path/to/Claude9.app/Contents/MacOS/Claude9 python3 bench/selftest.py   # another build
"""
import base64, json, os, re, secrets, select, shutil, struct, subprocess, sys, tempfile, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import ROOT, EXE, APP, VERSION, shown, start_target, target_exe


class Client:
    def __init__(self, env, extra=(), argv=None):
        self.p = subprocess.Popen(argv or [EXE, "--mcp", *extra], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env, bufsize=0)
        self.fd = self.p.stdout.fileno()
        self.buf = b""
        self.n = 0
        self.stray = []

    def send_raw(self, line):
        self.p.stdin.write(line if line.endswith(b"\n") else line + b"\n")

    def send(self, method, params=None, notify=False):
        msg = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            msg["params"] = params
        if not notify:
            self.n += 1
            msg["id"] = self.n
        self.p.stdin.write((json.dumps(msg) + "\n").encode())
        return self.n

    def recv(self, timeout=30.0):
        deadline = time.time() + timeout
        while b"\n" not in self.buf:
            left = deadline - time.time()
            if left <= 0:
                return None
            r, _, _ = select.select([self.fd], [], [], left)
            if not r:
                return None
            chunk = os.read(self.fd, 1 << 20)
            if not chunk:
                return None
            self.buf += chunk
        line, self.buf = self.buf.split(b"\n", 1)
        return json.loads(line)

    def wait_for(self, i, timeout=30.0):
        deadline = time.time() + timeout
        while True:
            m = self.recv(max(0.0, deadline - time.time()))
            if m is None:
                return None
            if m.get("id") == i:
                return m
            self.stray.append(m)

    def call(self, method, params=None, timeout=30.0):
        m = self.wait_for(self.send(method, params), timeout)
        if m is None:
            raise TimeoutError(method)
        return m

    def raw_tool(self, name, args=None, timeout=30.0):
        return self.call("tools/call", {"name": name, "arguments": args or {}}, timeout)["result"]

    def tool(self, name, args=None, timeout=30.0):
        r = self.raw_tool(name, args, timeout)
        return r["content"][0]["text"], bool(r.get("isError"))

    def close(self):
        try:
            self.p.stdin.close()
        except Exception:
            pass
        try:
            self.p.wait(timeout=2)
        except Exception:
            self.p.kill()


results = []


def check(name, ok, detail=""):
    results.append((name, bool(ok), detail))
    print(("  ok   " if ok else "  FAIL ") + name + (("   — " + str(detail)) if detail and not ok else ""), flush=True)


def wait_socket(path, proc, seconds=6):
    t0 = time.time()
    while not os.path.exists(path):
        if proc.poll() is not None or time.time() - t0 > seconds:
            return False
        time.sleep(0.02)
    return True


INIT = {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "selftest", "version": "1"}}
NOWHERE = "No Such Control 9f3"     # a label no window has: a step aimed at it can do nothing even if a guard failed


def harmless_actions(c, app):
    """One call of each action tool that must be refused before it does anything, and could do nothing anyway."""
    return [c.tool("click", {"label": NOWHERE, "app": app}), c.tool("type", {"label": NOWHERE, "text": "x", "app": app}),
            c.tool("key", {"keys": "bogus+q", "app": app}), c.tool("scroll", {"label": NOWHERE, "direction": "down", "app": app}),
            c.tool("open_app", {"name": "No Such App 9f3"})]


def locked_checks(c):
    """The Mac's screen is really locked: Claude9 must neither read nor act, and must say why."""
    st, _ = c.tool("status")
    check("locked screen: status says so", "screen: LOCKED" in st, st)
    t, err = c.tool("see", {"app": "Finder"})
    check("locked screen: see says the screen is locked (not an empty window)", err and "screen is locked" in t and "controls" not in t, t[:200])
    t0 = time.time()
    t, err = c.tool("wait", {"app": "Finder", "gone": "anything", "timeout_ms": 3000})
    check("locked screen: wait does not report text as gone, and answers at once", err and "screen is locked" in t and time.time() - t0 < 1.0, t[:200])
    t, err = c.tool("wait", {"app": "Finder", "timeout_ms": 3000})
    check("locked screen: wait for a change is refused the same way", err and "screen is locked" in t, t[:200])
    t, err = c.tool("wait", {"ms": 50})
    check("locked screen: a plain pause still works", not err and "waited" in t, t)
    t, err = c.tool("screenshot", {"app": "Finder"})
    check("locked screen: screenshot is refused", err and "screen is locked" in t, t[:200])
    replies = harmless_actions(c, "Finder")
    check("locked screen: click, type, key, scroll and open_app are all refused", all(e and "screen is locked" in t for t, e in replies), str(replies)[:500])
    time.sleep(2.5)                      # the engine's own background reading has had several turns by now
    t, _ = c.tool("events", {"since": 0})
    check("locked screen: the event feed reports the lock", "SCREEN LOCKED" in t and "the screen was locked" in t, t[:300])
    check("locked screen: no made-up window changes in the event feed", " window: " not in t, t[:600])


def typed_command_checks(c, c2, env, clients):
    # Nobody listens yet: Claude9 starts a run of its own. The stand-in for Claude ends at once with an error.
    c.tool("_submit", {"text": "say hello"})
    t = ""
    t0 = time.time()
    while time.time() - t0 < 6 and "is done with" not in t:
        time.sleep(0.1)
        t, _ = c.tool("events", {"since": 0, "kinds": ["agent"]})
    check("a typed command starts a Claude run, and a run that fails is reported as not completed",
          "got the typed command" in t and "done with the typed command (not completed)" in t, t[:400])
    t, err = c2.tool("listen", {"wait_ms": 500})
    check("listen: what the person types goes to no program they have not let in", err and "did not approve" in t, t[:300])
    c2.tool("_welcome")
    i = c2.send("tools/call", {"name": "listen", "arguments": {"wait_ms": 6000}})
    time.sleep(0.4)
    c.tool("_submit", {"text": "test command 123"})
    m = c2.wait_for(i, 5)
    check("listen: receives the command typed into the bar", m is not None and "test command 123" in m["result"]["content"][0]["text"], str(m)[:200])
    t, err = c2.tool("say", {"text": "still at it", "progress": True})
    check("say: a progress note", not err, t)
    t, err = c2.tool("say", {"text": "done"})
    check("say", not err, t)
    t, err = c2.tool("listen", {"wait_ms": 1000})
    check("listen: returns after its wait when nothing is typed", not err and "No command yet" in t, t)
    i = c2.send("tools/call", {"name": "listen", "arguments": {"wait_ms": 6000}})
    time.sleep(0.3)
    c2.send("notifications/cancelled", {"requestId": i, "reason": "test"}, notify=True)
    time.sleep(0.5)
    c.tool("_submit", {"text": "typed after a cancelled listen"})
    t, err = c2.tool("listen", {"wait_ms": 4000}, timeout=8)
    check("listen: a command typed after a cancelled listen goes to the next listen", not err and "typed after a cancelled listen" in t, t[:200])
    st, _ = c.tool("status")
    check("status: reports the live session", "a live Claude session" in st, st)
    ca = Client(env, ["--agent"])
    clients.append(ca)
    ca.call("initialize", dict(INIT, clientInfo={"name": "agent", "version": "1"}))
    an = [t["name"] for t in ca.call("tools/list")["result"]["tools"]]
    check("Claude9's own Claude gets its own tools", an == ["do", "see", "look", "card", "job", "remember"], str(an))
    t = c.tool("events", {"since": 0, "kinds": ["say"]})[0]
    check("events: another client learns that a command was typed, not what it says", "typed a command" in t and "test command 123" not in t, t[:300])
    t = c2.tool("events", {"since": 0, "kinds": ["say"]})[0]
    check("events: the client that takes the commands sees them", "test command 123" in t, t[:300])
    ca.close()


def batch_form_checks(c):
    """Every step of a batch is looked at before the first one runs."""
    def b(*steps, **kw):
        r = c.raw_tool("batch", dict(kw, steps=list(steps)))
        return r["content"][0]["text"], bool(r.get("isError"))
    wait = {"tool": "wait", "args": {"ms": 20}}
    out = []
    for name, step, says in [("no tool", {"args": {"ms": 1}}, "has no tool"), ("not an object", "wait", "not an object"),
                             ("unknown tool", {"tool": "clik"}, "unknown tool"), ("args not an object", {"tool": "wait", "args": [1]}, "not an object"),
                             ("nested batch", {"tool": "batch", "args": {"steps": [wait]}}, "cannot be a batch step"),
                             ("listen", {"tool": "listen"}, "cannot be a batch step")]:
        t, err = b(wait, step)
        out.append((name, err and "Nothing was run" in t and says in t and "waited" not in t, t))
    bad = [f"{n}: {t}" for n, ok, t in out if not ok]
    check("batch: a malformed step anywhere → nothing is run, and it says which step", not bad, "; ".join(bad))
    t, err = b({"tool": "wait", "ms": 20}, {"tool": "wait", "arguments": {"ms": 21}})
    check("batch: arguments beside “tool” or under “arguments” are not ignored", not err and "waited 20 ms" in t and "waited 21 ms" in t, t)
    t, err = b(wait, {"tool": "click", "args": {"id": 99999999}}, wait)
    check("batch: a step that fails keeps the results of the steps before it", err and "waited 20 ms" in t and "stopped at step 2 of 3" in t, t)


def picture(r):
    """The JPEG of a screenshot reply as (width, height, pixel(x, y) -> (r, g, b))."""
    data = base64.b64decode([x for x in r["content"] if x.get("type") == "image"][0]["data"])
    d = tempfile.mkdtemp(prefix="c9pic")
    try:
        with open(os.path.join(d, "a.jpg"), "wb") as f:
            f.write(data)
        subprocess.run(["/usr/bin/sips", "-s", "format", "bmp", os.path.join(d, "a.jpg"), "--out", os.path.join(d, "a.bmp")], capture_output=True, check=True)
        raw = open(os.path.join(d, "a.bmp"), "rb").read()
    finally:
        shutil.rmtree(d, ignore_errors=True)
    off, = struct.unpack_from("<I", raw, 10)
    w, h = struct.unpack_from("<ii", raw, 18)
    bits, = struct.unpack_from("<H", raw, 28)
    n = bits // 8
    row = (w * n + 3) // 4 * 4

    def pixel(x, y):
        x, y = min(max(int(x), 0), w - 1), min(max(int(y), 0), abs(h) - 1)
        i = off + (y if h < 0 else abs(h) - 1 - y) * row + x * n
        blue, green, red = raw[i], raw[i + 1], raw[i + 2]
        return red, green, blue
    return w, abs(h), pixel


def cancellation_check(c):
    i = c.send("tools/call", {"name": "wait", "arguments": {"ms": 4000}})
    time.sleep(0.15)
    c.send("notifications/cancelled", {"requestId": i, "reason": "test"}, notify=True)
    t0 = time.time()
    c.tool("status", timeout=3)
    dt = time.time() - t0
    late = [m for m in c.stray if m.get("id") == i]
    check("cancelled call stops and the next one runs at once", dt < 1.0 and not late, f"{dt:.2f}s, reply to cancelled call: {bool(late)}")


def hooks_guard_check(env, tmp, procs, clients):
    """The test hooks exist only in a test run."""
    sock2 = os.path.join(tmp, "plain.sock")
    env2 = {k: v for k, v in env.items() if k != "CLAUDE9_TEST"}
    env2["CLAUDE9_SOCKET"] = sock2
    eng2 = subprocess.Popen([EXE, "--headless"], env=env2)
    procs.append(eng2)
    if not wait_socket(sock2, eng2):
        check("outside a test run the test hooks do not exist", False, "the second engine did not start")
        return
    cp = Client(env2)
    clients.append(cp)
    cp.call("initialize", INIT)

    def state(text):
        return [l.strip() for l in text.split("\n") if l.strip().startswith(("emergency stop", "screen:"))]

    st0, _ = cp.tool("status")
    replies = [cp.tool(n, a) for n, a in [("_stop", {}), ("_lock", {"on": True}), ("_submit", {"text": "x"}), ("_ui", {"do": "bar"}), ("_bench_target", {})]]
    st1, _ = cp.tool("status")
    check("outside a test run the test hooks do not exist", all(e and "Unknown tool" in t for t, e in replies) and state(st0) == state(st1) and state(st0), str(replies) + str(state(st1)))
    cp.close()
    eng2.terminate()


def protocol_checks(c, init, names, env, clients):
    check(f"initialize: version {VERSION}", init["serverInfo"]["version"] == VERSION, str(init["serverInfo"]))
    check("initialize: channel capability declared", "claude/channel" in init["capabilities"].get("experimental", {}))
    c.send("notifications/initialized", notify=True)
    want = ["see", "click", "type", "key", "scroll", "wait", "screenshot", "mac", "open_app", "batch", "events", "listen", "say", "status"]
    check("tools/list: the 14 tools", names == want, str(names))
    r = c.call("nope/method")
    check("unknown method → error -32601", r.get("error", {}).get("code") == -32601)
    check("ping", c.call("ping").get("result") == {})
    c.send_raw(b'[{"jsonrpc":"2.0","id":901,"method":"ping"}]')
    m = c.recv(3)
    check("a JSON-RPC batch (an array) is rejected with -32600", m is not None and m.get("error", {}).get("code") == -32600, str(m))
    c.send_raw(b'{"jsonrpc":"2.0","id":902}')
    m = c.recv(3)
    check("a request without a method is rejected with -32600", m is not None and m.get("id") == 902 and m.get("error", {}).get("code") == -32600, str(m))
    c.send_raw(b"this is not json")
    m = c.recv(3)
    check("a line that is not JSON → parse error -32700", m is not None and m.get("error", {}).get("code") == -32700, str(m))
    cv = Client(env)
    clients.append(cv)
    v1 = cv.call("initialize", dict(INIT, protocolVersion="1999-01-01"))["result"]["protocolVersion"]
    v2 = cv.call("initialize", dict(INIT, protocolVersion="2024-11-05"))["result"]["protocolVersion"]
    check("protocol version: an unknown one is answered with one the server implements", v1 == "2025-06-18" and v2 == "2024-11-05", f"{v1}, {v2}")
    r = subprocess.run([EXE, "--headless"], env=env, capture_output=True, timeout=10)
    check("a second copy on the same socket refuses to start and leaves the first one serving",
          r.returncode == 1 and c.call("ping").get("result") == {}, f"exit {r.returncode}")


def both_halves():
    """Runs the two halves at the same time, each with its own engine; only one of them uses the test window."""
    rest = [x for x in sys.argv[1:]]
    ps = [(n, subprocess.Popen([sys.executable, os.path.abspath(__file__), "--part", n, *rest], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True))
          for n in ("protocol", "window")]
    codes, good, total, failed = [], 0, 0, []
    for n, p in ps:
        out, _ = p.communicate()
        print(f"---- {n}\n{out.rstrip()}\n", flush=True)
        codes.append(p.returncode)
        m = re.search(r"^(\d+) of (\d+) checks passed(?:; failed: (.*))?$", out, re.M)
        if m:
            good += int(m.group(1)); total += int(m.group(2))
            if m.group(3): failed.append(m.group(3))
    print(f"both halves: {good} of {total} checks passed" + ("; failed: " + "; ".join(failed) if failed else ""))
    return next((x for x in codes if x not in (0, 4)), 4 if 4 in codes else 0)


def main():
    part = sys.argv[sys.argv.index("--part") + 1] if "--part" in sys.argv else None
    if part is None:
        return both_halves()
    window = part == "window"
    do_open = "--no-open" not in sys.argv
    tmp = tempfile.mkdtemp(prefix="c9test")
    sock, state = os.path.join(tmp, "s.sock"), os.path.join(tmp, "window")
    # CLAUDE9_CLAUDE: if a typed command ever falls through to "run it here", it starts this instead of Claude.
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_CLAUDE="/usr/bin/false", CLAUDE9_TEST="1")
    eng = subprocess.Popen([EXE, "--headless"], env=env)
    bench = None
    procs = []
    calc_pid = None
    clients = []
    skipped = False
    try:
        if not wait_socket(sock, eng):
            print("engine did not start (no socket). Outside a sandbox?")
            return 2
        c = Client(env)
        clients.append(c)

        init = c.call("initialize", INIT)["result"]
        names = [t["name"] for t in c.call("tools/list")["result"]["tools"]]
        if window:
            c.send("notifications/initialized", notify=True)
        else:
            protocol_checks(c, init, names, env, clients)
        st, _ = c.tool("status")
        if "accessibility permission: granted" not in st:
            print(st)
            print("No Accessibility permission in this context: the remaining checks cannot run.")
            return 3
        t, err = c.tool("_bench_target", {"quiet": True})
        check("no tool starts a program for a test", err and "Unknown tool" in t, t)
        locked = "screen: LOCKED" in st
        c2 = Client(env)
        clients.append(c2)
        c2.call("initialize", dict(INIT, clientInfo={"name": "second", "version": "1"}))

        if window and locked:
            print("The Mac's screen is locked: the checks that need the test window are skipped.")
            return 4
        if not window:
            target = "Finder"
            if locked:
                print("\n  The Mac's screen is locked: checking what Claude9 does then.\n")
                skipped = True
                locked_checks(c)
            cancellation_check(c)
            batch_form_checks(c)
            typed_command_checks(c, c2, env, clients)
            hooks_guard_check(env, tmp, procs, clients)
        else:
            target = APP
            # ---- test window
            bench = start_target(lambda: c.tool("see", {"app": APP, "fresh": True})[0], extras=True, state=state)
            time.sleep(0.3)

            def see(**kw):
                return c.tool("see", dict(app=APP, **kw))[0]

            def num(label):
                m = re.search(label + r": (\d+)", see(fresh=True))
                return int(m.group(1)) if m else None

            def until(fn, want, timeout=1.5):
                t0 = time.time()
                v = fn()
                while v != want and time.time() - t0 < timeout:
                    time.sleep(0.03)
                    v = fn()
                return v

            def act(name, **kw):
                kw.setdefault("app", APP)
                kw.setdefault("expect_app", APP)
                return c.tool(name, kw)

            def field():
                m = re.search(r'TextField "Bench Field"(?: ="([^"]*)")?', see(fresh=True))
                return (m.group(1) or "") if m else None

            def cid(role, label, text=None):
                m = re.search(r'^(\d+) ' + role + ' "' + re.escape(label) + '"', text if text is not None else see(fresh=True), re.M)
                return int(m.group(1)) if m else None

            def rows(text=None):
                """[(id, row number, value)] for the rows that are listed, top to bottom."""
                found = re.findall(r'^(\d+) CheckBox "Row (\d+)"(?: ="([^"]*)")?', text if text is not None else see(fresh=True), re.M)
                return [(int(i), int(n), v or "0") for i, n, v in found]

            def frame(role, label, text=None):
                """(x, y, width, height) of a control as it is listed."""
                m = re.search(r'^\d+ ' + role + ' "' + re.escape(label) + r'"[^\n]*? \[(-?\d+),(-?\d+) (\d+)x(\d+)\]', text if text is not None else see(fresh=True), re.M)
                return tuple(map(int, m.groups())) if m else None

            def middle(f):
                return (f[0] + f[2] // 2, f[1] + f[3] // 2) if f else (-5000, -5000)

            def tops():
                """{row number: y} for the rows that are listed."""
                return {int(n): int(y) for n, y in re.findall(r'^\d+ CheckBox "Row (\d+)"[^\n]*? \[-?\d+,(-?\d+) ', see(fresh=True), re.M)}

            def moved(before):
                """How far up the list went since `before` (None: no row is in both)."""
                time.sleep(0.15)
                now = tops()
                d = [before[n] - now[n] for n in before if n in now]
                return round(sum(d) / len(d), 1) if d else None

            def top_row():
                r = rows()
                return min(n for _, n, _ in r) if r else None

            s = see()
            head = s.split("\n")[0]
            check("see: lists the window's controls", all(x in s for x in ["Bench Button", "Bench Field", "Click Pad", "Delete Item", "Count: 0"]), head)
            check("see: works while the app is in the background", "(in the background)" in head, head)
            sec = [l for l in s.split("\n") if "SecureTextField" in l]
            check("see: password field listed without its value", len(sec) == 1 and '="' not in sec[0] and "sesame" not in s and "•" not in s
                  and "Secret chars: 10" in s, str(sec))
            s2, _ = c.tool("see")
            check("see: the selected app stays selected", s2.startswith("app: " + APP), s2.split("\n")[0])
            check("see: second read is a cache hit", "cache hit" in s2.split("\n")[0], s2.split("\n")[0])
            q = see(query="bench button")
            check("see: query filter", "Bench Button" in q and "Row 1" not in q, q[:200])
            check("see: lists only what is on screen (Row 100 is scrolled out of view)", '"Row 1"' in s and '"Row 100"' not in s)

            # ---- click
            t, err = act("click", label="Bench Button")
            check("click by label (Accessibility press)", not err and t.startswith("pressed") and until(lambda: num("Count"), 1) == 1, t)
            t, err = act("click", label="Bench Button", mouse=True)
            check("click with pointer events delivered in the background", not err and until(lambda: num("Count"), 2) == 2, t + " / Count=" + str(num("Count")))
            t, err = act("click", label="Click Pad")
            check("click a view with no Accessibility action (background pointer events)", not err and "in the background" in t and until(lambda: num("Pad"), 1) == 1, t + " / Pad=" + str(num("Pad")))
            x, y = middle(frame("Button", "Bench Button"))
            t, err = act("click", x=x, y=y)
            check("click at a point inside the selected app", not err and until(lambda: num("Count"), 3) == 3, t + " / Count=" + str(num("Count")))
            t, err = act("click", label="Click Pad", count=2)
            check("double-click arrives as one double click, not as two single ones", not err and until(lambda: num("Pad"), 3) == 3 and num("Double") == 1,
                  t + f" / Pad={num('Pad')} Double={num('Double')}")

            # ---- which control is meant
            t, err = act("click", label="Twin")
            twins = [int(i) for i in re.findall(r'^(\d+) Button "Twin" \[', t, re.M)]
            check("two controls with one name: nothing is clicked and both are listed", err and "2 controls" in t and len(twins) == 2 and num("Twin A") == 0 and num("Twin B") == 0, t)
            if len(twins) == 2:
                t, err = act("click", id=twins[1])
                check("…and one of them can be clicked by its id", not err and until(lambda: num("Twin A") + num("Twin B"), 1) == 1, t)
            t, err = act("click", label="ench Butto")
            check("part of a word is not a control's name", err and "No control labelled" in t, t)
            named = cid("Button", "Label One")
            act("click", label="Rename")
            time.sleep(0.15)
            t, err = act("click", id=named)
            check("an id whose control has another name by now is refused", named is not None and err and "Label Two" in t and "Label One" in t and num("Named") == 0, t)
            t, err = act("click", id=named)                        # num() above has read the window again
            check("…and is good again once the window was read again", not err and until(lambda: num("Named"), 1) == 1, t)
            act("click", label="Show Panel")
            time.sleep(0.25)
            x, y = middle(frame("Button", "Under"))
            t, err = act("click", label="Under", mouse=True)
            check("a pointer click on a control under the app's own panel is refused", err and "covered by another window" in t and num("Under") == 0 and num("Panel") == 0, t)
            t, err = act("click", x=x, y=y)
            check("a click at a point goes to the panel that is on top there", not err and until(lambda: num("Panel"), 1) == 1 and num("Under") == 0, t + f" / Panel={num('Panel')} Under={num('Under')}")
            act("click", label="Show Panel")                       # takes it away again

            # ---- type
            tok = "qz" + secrets.token_hex(4)          # appears nowhere else, so its absence from the logs means something
            said = []                                  # every reply to a step that carried it
            t, err = act("type", label="Bench Field", text=tok)
            said.append(t)
            check("type into a field", not err and until(field, tok) == tok, t + " / field=" + repr(field()))
            t, err = act("type", label="Bench Field", text="hello world", replace=True)
            check("type with replace, eleven characters", not err and until(field, "hello world") == "hello world", t + " / field=" + repr(field()))
            t, err = act("type", label="Bench Field", text="abc", replace=True)
            check("type with replace", not err and until(field, "abc") == "abc", t + " / field=" + repr(field()))
            t, err = act("type", text="def")
            check("type into the focused control adds at the cursor", not err and until(field, "abcdef") == "abcdef", t + " / field=" + repr(field()))
            t, err = act("type", label="Bench Field", text="é✓", replace=True)
            check("type non-ASCII text", not err and until(field, "é✓") == "é✓", t + " / field=" + repr(field()))
            t, err = act("type", label="Bench Field", text="a\x1bb")
            check("type refuses control characters", err and "control character U+1B" in t and field() == "é✓", t)
            n0 = num("Count")
            t, err = act("type", label="Bench Button", text="x")
            check("type aimed at a button is refused (it would press it)", err and "not a text control" in t and num("Count") == n0, t)
            t, err = act("type", label="Bench Secret", text=tok)
            said.append(t)
            check("type into a password field is refused", err and "this is a password field" in t, t)
            act("click", label="Bench Secret")                     # focus it, then try one key at a time
            t, err = act("key", keys="a")
            check("single keys into a focused password field are refused", err and "focus is in a password field" in t, t)
            t, err = act("key", keys="cmd+v")
            check("paste into a focused password field is refused", err and "focus is in a password field" in t, t)
            t, err = act("click", label="Paste")
            check("a Paste button is refused while a password field has the keyboard", err and "focus is in a password field" in t and num("Pastes") == 0, t)
            t, err = act("type", text=tok)
            said.append(t)
            check("type into the focused password field is refused", err and "this is a password field" in t, t)
            time.sleep(0.15)
            check("the password field holds exactly what it held before", num("Secret chars") == 10, "Secret chars: " + str(num("Secret chars")))
            # The cursor is in the password field now. Typing into the other field by name must add to what it holds.
            act("type", label="Bench Field", text="abc", replace=True)
            act("click", label="Bench Secret")
            t, err = act("type", label="Bench Field", text="def")
            check("type without replace adds to the field when Claude9 itself puts the cursor there", not err and until(field, "abcdef") == "abcdef", t + " / field=" + repr(field()))
            act("type", label="Bench Field", text="abc", replace=True)
            act("click", label="Bench Secret")
            act("click", label="Bench Field")
            t, err = act("type", text="def")
            check("click a field, then type without naming it: the text goes at its end", not err and until(field, "abcdef") == "abcdef", t + " / field=" + repr(field()))
            t, err = act("type", label="Bench Notes", text=tok + "\nsecond line")
            said.append(t)
            notes = [l for l in see(fresh=True).split("\n") if '"Bench Notes"' in l]
            check("type two lines into a multi-line field", not err and len(notes) == 1 and tok in notes[0] and "second line" in notes[0], t + str(notes))
            act("click", label="Focus Risky")                      # the keyboard focus is on "Delete Item" now
            time.sleep(0.15)
            t, err = act("type", label="Bench Field", text="zz", replace=True, enter=True)
            check("type with Return into a named field presses it there, not on the button that has the focus", not err and until(field, "zz") == "zz" and num("Deleted") == 0, t + " / field=" + repr(field()))
            act("click", label="Bench Field")
            t, _ = c2.tool("events", {"since": 0, "kinds": ["act", "ask"]})
            check("the event feed says how much was typed, never what", "typed 11 characters into" in t and tok not in t and "hello world" not in t, t[:300])
            check("no reply repeats the typed text", not any(tok in x for x in said), str(said)[:300])
            time.sleep(0.2)
            with open(os.path.join(os.path.dirname(sock), "actions.log"), "rb") as f:
                f.seek(0, 2)
                f.seek(max(0, f.tell() - 200_000))
                logged = f.read().decode("utf-8", "replace")
            check("the action log says how much was typed, never what", "typed 11 characters into" in logged and tok not in logged)

            # ---- key
            t, err = act("key", keys="cmd+b")
            check("key shortcut delivered to the background app", not err and until(lambda: num("Keys"), 1) == 1, t + " / Keys=" + str(num("Keys")))
            t, err = act("key", keys="cmd+b", repeat=3)
            check("key with repeat", not err and until(lambda: num("Keys"), 4) == 4, t + " / Keys=" + str(num("Keys")))
            t, err = act("key", keys="bogus+q")
            check("malformed shortcut is rejected, nothing sent", err and num("Keys") == 4, t)
            t, err = act("key", keys="ctrl+space")
            check("Claude9's own shortcuts are never pressed by Claude", err and "own shortcuts" in t, t)
            t, err = act("key", keys="cmd+b", repeat=1e300)
            check("key: a huge repeat count is capped at 100", not err and "×100" in t and until(lambda: num("Keys"), 104, 5) == 104, t + " / Keys=" + str(num("Keys")))

            # ---- keys that would press a risky control
            act("click", label="Focus Risky")                      # puts the keyboard focus on "Delete Item" without pressing it
            time.sleep(0.15)
            t1, e1 = act("key", keys="space")
            t2, e2 = act("key", keys="return")
            check("Space on a focused Delete button asks first (nobody to ask → not pressed)", e1 and "did not approve" in t1 and num("Deleted") == 0, t1)
            check("Return on a focused Delete button asks first", e2 and "did not approve" in t2 and num("Deleted") == 0, t2)
            t, err = act("type", text="x")
            check("type with the focus on a button is refused", err and "not in a text control" in t and num("Deleted") == 0, t)
            act("click", label="Focus Hop")                        # pressing "Hop" moves the focus to "Delete Item"
            time.sleep(0.15)
            t, err = act("key", keys="space", repeat=2)
            check("a repeated Space is judged anew before each press", err and "Stopped after 1 of 2" in t and num("Hops") == 1 and num("Deleted") == 0, t + f" / Hops={num('Hops')} Deleted={num('Deleted')}")
            act("click", label="Bench Field")

            # ---- scroll
            t, err = act("scroll")
            check("scroll without a direction is refused", err and "needs direction" in t, t)
            at = tops()
            t, err = act("scroll", direction="down", amount=2)
            d = moved(at)
            check("scroll goes as far as asked: 2 lines are 80 points", not err and d is not None and abs(d - 80) <= 3, f"{t} / moved {d}")
            at = tops()
            t, err = act("scroll", direction="down", pages=0.5)
            d = moved(at)
            check("half a page is 45% of what is visible (137 points)", not err and d is not None and abs(d - 137) <= 4, f"{t} / moved {d}")
            act("scroll", direction="up", pages=20)
            time.sleep(0.15)
            # A row whose old id is still held, scrolled to where "Delete Item" is: the click must not land on that.
            s = see(fresh=True)
            row1, danger = cid("CheckBox", "Row 1", s), frame("Button", "Delete Item", s)
            far = middle(frame("CheckBox", "Row 1", s))[1] - middle(danger)[1]
            act("scroll", direction="down", pages=far / (0.9 * 305))
            time.sleep(0.15)
            t, err = act("click", id=row1, mouse=True)
            check("a pointer click on a row that now lies under “Delete Item” is refused", row1 is not None and 14 < far < 200 and err and "scrolled out of view" in t and num("Deleted") == 0, f"{far} points: {t}")
            act("scroll", direction="up", pages=20)
            time.sleep(0.15)
            t, err = act("scroll", label="Wheel Pad", direction="down", amount=2)
            check("scrolling something that cannot be scrolled in the background says so at once", err and "Could not scroll" in t and "Wheel: none" in see(fresh=True), t)
            r0 = top_row()
            first = next((i for i, n, _ in rows() if n == r0), None)
            t, err = act("scroll", direction="down", amount=10)
            r1 = until(top_row, -1, 0.4)
            check("scroll down (Accessibility scroll bar)", not err and r0 is not None and r1 is not None and r1 > r0, f"{t} / top row {r0} → {r1}")
            # The row that was on top is out of view now, and other controls sit where it would be.
            before = (num("Count"), num("Deleted"), num("Pad"), field())
            t, err = act("click", id=first, mouse=True)
            check("a pointer click on a control that scrolled out of view is refused", first is not None and err and "scrolled out of view" in t
                  and (num("Count"), num("Deleted"), num("Pad"), field()) == before, t)
            listed = rows()
            mid = listed[len(listed) // 2] if listed else None
            if mid:
                t, err = act("click", id=mid[0], mouse=True)
                now = until(lambda: next((v for _, n, v in rows() if n == mid[1]), None), "1" if mid[2] == "0" else "0")
                check("a pointer click on a row that is in view still lands on it", not err and now is not None and now != mid[2], f"{t} / Row {mid[1]}: {mid[2]!r} → {now!r}")
            else:
                check("a pointer click on a row that is in view still lands on it", False, "no rows listed")
            t, err = act("scroll", direction="up", pages=1)
            r2 = until(top_row, -1, 0.4)
            check("scroll up by a page", not err and r2 is not None and r1 is not None and r2 < r1, f"{t} / top row {r1} → {r2}")
            act("scroll", direction="up", pages=8)

            # ---- safety
            t, err = act("click", label="Delete Item")
            check("delete needs the person's approval (nobody to ask → not done)", err and "did not approve" in t and num("Deleted") == 0, t)
            n0 = num("Count")
            t, err = c.tool("click", {"label": "Bench Button", "app": APP, "expect_app": "Safari"})
            check("expect_app mismatch → nothing happens", err and "Not done" in t and num("Count") == n0, t)
            t, err = c.tool("click", {"id": 99999999})
            check("unknown id → error", err and "Unknown id" in t, t)
            # Claude's own apps may be operated like any other; what stays the person's there is checked against a
            # stand-in by claudetest.py. No test acts on the real Claude app.
            own = "local.claude9.test"
            stand_in = subprocess.Popen([EXE, "--bench-target", "--quiet"])      # a window of an app with Claude9's own identity
            procs.append(stand_in)
            t0 = time.time()
            t, err = c.tool("see", {"app": own})
            while "No running app" in t and time.time() - t0 < 5:
                time.sleep(0.05)
                t, err = c.tool("see", {"app": own})
            far = {"x": -5000, "y": -5000, "app": own}
            replies = [(t, err), c.tool("click", far), c.tool("type", dict(far, text="x")), c.tool("scroll", dict(far, direction="down")),
                       c.tool("key", {"keys": "f12", "app": own}), c.tool("screenshot", {"app": own}), c.tool("wait", {"app": own, "text": "x", "timeout_ms": 100})]
            check("Claude9 itself can be neither read nor operated through Claude9", all(e and "own windows" in r for r, e in replies), str(replies)[:900])
            stand_in.terminate()
            t, err = c.tool("open_app", {"name": "Passwords"})
            check("open_app refuses a password manager without starting it", err and ("holds passwords" in t or "Could not find" in t), t)
            t, err = c.tool("open_app", {"name": "../../../usr/bin/yes"})
            check("open_app takes installed app names, not paths", err and "Could not find" in t, t)
            c.tool("see", {"app": APP})        # select the test window again

            ghost = cid("CheckBox", "Ghost")
            act("click", label="Hide Ghost")                       # takes the Ghost checkbox out of the window
            time.sleep(0.2)
            t, err = act("click", id=ghost)
            check("a control that is gone is refused by its old id", ghost is not None and err and "no longer exists" in t, t)
            act("click", label="Hide Ghost")                       # puts it back
            time.sleep(0.2)

            # ---- a locked screen (a stand-in for it): no reading, no acting, and it says why
            held = (num("Count"), field())
            c.tool("_lock", {"on": True})
            replies = [act("click", label="Bench Button"), act("type", label="Bench Field", text="x"), act("key", keys="cmd+b"),
                       act("scroll", direction="down"), c.tool("open_app", {"name": "Calculator"})]
            check("screen locked → click, type, key, scroll and open_app are all refused", all(e and "screen is locked" in t for t, e in replies), str(replies)[:400])
            t, err = c.tool("see", {"app": APP})
            check("screen locked → see says so instead of listing anything", err and "screen is locked" in t and "Bench" not in t, t[:200])
            t0 = time.time()
            t, err = c.tool("wait", {"app": APP, "gone": "Bench Button", "timeout_ms": 3000})
            check("screen locked → wait says so at once and reports nothing as gone", err and "screen is locked" in t and time.time() - t0 < 1.0, t[:200])
            t, err = c.tool("wait", {"ms": 30})
            check("screen locked → a plain pause still works", not err and "waited" in t, t)
            t, err = c.tool("screenshot", {"app": APP})
            check("screen locked → screenshot is refused", err and "screen is locked" in t, t[:200])
            st, _ = c.tool("status")
            ev, _ = c.tool("events", {"since": 0})
            check("screen locked → status and events say so", "screen: LOCKED" in st and "SCREEN LOCKED" in ev, st)
            c.tool("_lock", {"on": False})
            check("screen unlocked → nothing was done while it was locked", (num("Count"), field()) == held, f"{held} → Count {num('Count')}, field {field()!r}")
            t, err = act("click", label="Bench Button")
            check("screen unlocked → acting works again", not err and until(lambda: num("Count"), held[0] + 1) == held[0] + 1, t)

            # ---- the selected app quits
            ghost_exe = os.path.join(tmp, "C9Ghost")
            shutil.copy(target_exe(), ghost_exe)
            gp = subprocess.Popen([ghost_exe, "--bench-target", "--quiet"])
            procs.append(gp)
            seen = False
            t0 = time.time()
            while time.time() - t0 < 6 and not seen:
                t, err = c.tool("see", {"app": "C9Ghost"})
                seen = not err and "Bench Button" in t
                if not seen:
                    time.sleep(0.05)
            gp.kill()
            gp.wait()
            time.sleep(0.3)
            t1, e1 = c.tool("see")
            t2, e2 = c.tool("click", {"label": "Bench Button"})
            check("the selected app quit → the next step is refused, not sent to another app", seen and e1 and "no longer running" in t1 and e2 and "no longer running" in t2, f"seen={seen} / {t1} / {t2}")
            t, err = c.tool("see", {"app": APP})
            check("naming an app again recovers", not err and t.startswith("app: " + APP), t.split("\n")[0])

            # ---- wait and batch
            n0 = num("Count")
            r = c.raw_tool("batch", {"app": APP, "steps": [
                {"tool": "click", "args": {"label": "Bench Button", "expect_app": APP}},
                {"tool": "wait", "args": {"text": f"Count: {n0 + 1}"}},
                {"tool": "see", "args": {"query": "Count"}}]})
            t = r["content"][0]["text"]
            check("batch: click, wait for text, see", not r.get("isError") and "appeared" in t and f"Count: {n0 + 1}" in t and "3 steps in" in t, t)
            act("click", label="Bench Button")
            t, err = c.tool("wait", {"app": APP})
            check("wait: notices the change after an action", not err and "changed after" in t, t)
            t0 = time.time()
            t, err = c.tool("wait", {"app": APP, "text": "never-there", "timeout_ms": 300})
            check("wait: times out when the text never appears", err and "Timed out" in t and time.time() - t0 < 1.5, t)
            f = frame("Button", "Bench Button")
            size = f"{f[2]}x{f[3]}"
            t, err = c.tool("wait", {"app": APP, "text": size, "timeout_ms": 300})
            check("wait: matches what controls say, not the positions printed in the listing", err and "Timed out" in t, f"{size}: {t}")
            t, err = c.tool("wait", {"app": APP, "text": "bench button", "timeout_ms": 300})
            check("wait: the match ignores case", not err and "appeared" in t, t)
            check("see: a long text is shown by its start only", "needle-9f3" not in see(fresh=True))
            t, err = c.tool("wait", {"app": APP, "text": "needle-9f3-middle", "timeout_ms": 1500})
            check("wait: finds text in the middle of a long document", not err and "appeared" in t, t)
            t, err = c.tool("wait", {"app": APP, "gone": "needle-9f3-middle", "timeout_ms": 300})
            check("wait: does not call that text gone either", err and "Timed out" in t, t)
            n0 = num("Count")
            r = c.raw_tool("batch", {"app": APP, "steps": [
                {"tool": "click", "args": {"label": "Bench Button", "expect_app": APP}},
                {"tool": "click", "args": {"label": "No Such Control", "expect_app": APP}},
                {"tool": "click", "args": {"label": "Bench Button", "expect_app": APP}}]})
            t = r["content"][0]["text"]
            check("batch: stops at the first failure", bool(r.get("isError")) and "stopped at step 2" in t and until(lambda: num("Count"), n0 + 1) == n0 + 1, t)

            # ---- numbers far out of range
            outcomes = []
            t, err = c.tool("click", {"x": 1e300, "y": 5, "app": APP})
            outcomes.append(("click x=1e300", err and "screen coordinates" in t, t))
            t, err = c.tool("click", {"x": "12", "y": 5, "app": APP})
            outcomes.append(("click x as text", err and "screen coordinates" in t, t))
            t, err = c.tool("see", {"app": APP, "max_nodes": -1e300})
            outcomes.append(("see max_nodes=-1e300", not err, t[:120]))
            t, err = c.tool("see", {"app": APP, "max_nodes": 1e300})
            outcomes.append(("see max_nodes=1e300", not err and "Bench Button" in t, t[:120]))
            t, err = c.tool("wait", {"app": APP, "text": "never-there", "timeout_ms": -1e300})
            outcomes.append(("wait timeout_ms=-1e300", err and "Timed out" in t, t))
            t, err = c.tool("wait", {"ms": -1e300})
            outcomes.append(("wait ms=-1e300", not err, t))
            t, err = c.tool("events", {"wait_ms": -1e300, "since": 1e300})
            outcomes.append(("events since=1e300", not err, t[:120]))
            t, err = act("scroll", direction="down", amount=1e300, pages=-1e300)
            outcomes.append(("scroll amount=1e300", not err, t))
            act("scroll", direction="up", pages=8)
            i = c.send("tools/call", {"name": "wait", "arguments": {"ms": 1e300}})
            time.sleep(0.2)
            c.send("notifications/cancelled", {"requestId": i, "reason": "test"}, notify=True)
            alive = eng.poll() is None and c.call("ping", timeout=5).get("result") == {}
            bad = [f"{n}: {d}" for n, ok, d in outcomes if not ok]
            check("numbers far out of range are capped or refused, and the engine keeps running", alive and not bad, "; ".join(bad) or "engine died")

            # ---- events
            t, _ = c.tool("events", {"since": 0})
            check("events: lists Claude9's own actions", " act: " in t and "Bench Button" in t, t[:300])
            t, _ = c.tool("events")
            check("events: nothing new on the second call", "(nothing new)" in t, t[:200])
            c.tool("events", {"since": 10 ** 12})
            act("click", label="Bench Button")
            t, _ = c.tool("events")
            check("events: a cursor from the future does not hide what happens next", "Bench Button" in t, t[:300])
            t0 = time.time()
            i = c.send("tools/call", {"name": "events", "arguments": {"wait_ms": 3000, "kinds": ["act"]}})
            time.sleep(0.3)
            c2.tool("click", {"label": "Bench Button", "app": APP, "expect_app": APP})
            m = c.wait_for(i, 4)
            dt = time.time() - t0
            check("events: a waiting call returns as soon as something happens", m is not None and "Bench Button" in m["result"]["content"][0]["text"] and dt < 2.5, f"{dt:.2f}s")

            # ---- Claude9's own runs
            ca = Client(env, ["--agent"])
            clients.append(ca)
            ca.call("initialize", dict(INIT, clientInfo={"name": "agent", "version": "1"}))
            t, err = ca.tool("see", {"app": APP, "find": "bench"})
            check("its see finds by words and leaves out positions", not err and "Bench Button" in t and "Click Pad" not in t and not re.search(r"\[\d+,\d+ \d+x\d+\]", t), t[:300])
            t, err = ca.tool("status")
            check("looking at another app does not select it: its steps follow the app in front", "selected app: none" in t, t)
            ca.close()

            # ---- screenshot of the test window (needs Screen Recording; skipped without it)
            r = c.raw_tool("screenshot", {"app": APP, "max_width": 4096})
            t = r["content"][0]["text"]
            if r.get("isError") and "Screen Recording" in t:
                print("  skip screenshot (no Screen Recording permission here)")
            else:
                for width in (4096, 600):
                    r = c.raw_tool("screenshot", {"app": APP, "max_width": width})
                    t = r["content"][0]["text"]
                    m = re.search(r"\((-?\d+) \+ px × ([\d.]+), (-?\d+) \+ py × ([\d.]+)\)", t)
                    ok, why = False, t
                    if m and not r.get("isError"):
                        w, h, pixel = picture(r)
                        x, y, pw, ph = frame("Image", "Click Pad")
                        ox, k, oy = int(m.group(1)), float(m.group(2)), int(m.group(3))

                        def blue(sx, sy):
                            red, green, b = pixel((sx - ox) / k, (sy - oy) / k)
                            return b > 150 and red < 110 and b - green > 60
                        e = 3 if width == 4096 else 5             # points: a scaled-down picture is blurred at the edges
                        inside = [blue(x + e, y + e), blue(x + pw - e, y + e), blue(x + e, y + ph - e), blue(x + pw - e, y + ph - e)]
                        outside = [blue(x - e, y + ph / 2), blue(x + pw + e, y + ph / 2), blue(x + pw / 2, y - e), blue(x + pw / 2, y + ph + e)]
                        ok = all(inside) and not any(outside)
                        why = f"{t} / picture {w}x{h}, inside {inside}, outside {outside}"
                    check(f"screenshot of a background window, at most {width} px wide: its numbers lead back to the right place on screen", ok, why)

            # ---- open_app (starts Calculator in the background, then ends the copy it started)
            if do_open:
                t, err = c.tool("see", {"app": "Calculator"})
                if not err:
                    print("  skip open_app (Calculator is already running; not touching it)")
                else:
                    front_before = re.search(r"frontmost app: (.*)", c.tool("status")[0]).group(1)
                    # The app the batch is for is not running yet: its first step opens it.
                    r = c.raw_tool("batch", {"app": "Calculator", "steps": [{"tool": "open_app", "args": {"name": "Calculator"}}]})
                    t, err = r["content"][0]["text"], bool(r.get("isError"))
                    front_after = re.search(r"frontmost app: (.*)", c.tool("status")[0]).group(1)
                    s, e2 = c.tool("see")
                    check("open_app: opens in the background and selects it", not err and "background" in t and s.startswith("app: Calculator") and front_after != "Calculator", f"{t} / front {front_before} → {front_after}")
                    out = subprocess.run(["pgrep", "-x", "Calculator"], capture_output=True, text=True).stdout.split()
                    if len(out) == 1:
                        calc_pid = int(out[0])
                c.tool("see", {"app": APP})

        # ---- emergency stop, last: only a person can lift it, so it stays on until this engine exits
        marker = os.path.expanduser("~/Library/Application Support/Claude9/stopped")
        had_marker = os.path.exists(marker)
        before = (num("Count"), field()) if window else None
        if window:
            check("the test window's own note agrees with what Claude9 reads", (shown(state, "Count"), shown(state, "Field")) == before, f"{shown(state, 'Count')}, {shown(state, 'Field')!r} / {before}")
        c2.tool("_welcome")
        i = c2.send("tools/call", {"name": "listen", "arguments": {"wait_ms": 8000}})
        time.sleep(0.3)
        c.tool("_stop")
        t0 = time.time()
        m = c2.wait_for(i, 3)
        check("emergency stop wakes a waiting listen at once", m is not None and time.time() - t0 < 1.0 and "Emergency stop" in m["result"]["content"][0]["text"], str(m)[:200])
        replies = harmless_actions(c, target)
        if window:
            replies += [act("click", label="Bench Button"), act("type", label="Bench Field", text="x"), act("key", keys="cmd+b"), act("scroll", direction="down")]
        check("after the stop every action is refused", all(e and "Emergency stop" in t for t, e in replies), str(replies)[:300])
        st, _ = c.tool("status")
        check("after the stop: status shows it", "ENGAGED" in st, st)
        check("and tells nothing about the screen or the user", not any(w in st for w in ("frontmost app", "idle for", "typing", "kept warm")), st)
        reads = [c.tool("see", {"app": target}), c.tool("see", {"app": target, "fresh": True}), c.tool("screenshot", {"app": target}),
                 c.tool("wait", {"app": target, "gone": "anything", "timeout_ms": 300}), c.tool("batch", {"app": target, "steps": [{"tool": "see", "args": {}}]})]
        check("after the stop nothing is read either", all(e and "Emergency stop" in t and "Bench" not in t for t, e in reads), str(reads)[:400])
        t, _ = c.tool("events", {"since": 0})
        check("after the stop: events tells only about the stop", "EMERGENCY STOP" in t and "front app" not in t and all(re.match(r"\d+ \S+ stop: ", l) or l == "(nothing new)" for l in t.split("\n")[1:]), t[:400])
        if window:
            check("after the stop: nothing was done", (shown(state, "Count"), shown(state, "Field")) == before)
        check("there is no tool that lifts the stop", not any(n in names for n in ("resume", "unstop")))
        check("a test run's stop does not touch the real app's stop state", os.path.exists(marker) == had_marker)
    finally:
        for cl in clients:
            cl.close()
        for p in [bench] + procs:
            if p is not None and p.poll() is None:
                p.terminate()
        if calc_pid:
            try:
                os.kill(calc_pid, 15)
            except Exception:
                pass
        eng.terminate()
        try:
            eng.wait(timeout=2)
        except Exception:
            eng.kill()
        shutil.rmtree(tmp, ignore_errors=True)

    bad = [r for r in results if not r[1]]
    print(f"\n{len(results) - len(bad)} of {len(results)} checks passed" + ("" if not bad else "; failed: " + "; ".join(b[0] for b in bad)))
    if skipped:
        print("The screen is locked, so the checks that need the test window did not run. Run this again after unlocking the Mac.")
    return 1 if bad else (4 if skipped else 0)


if __name__ == "__main__":
    sys.exit(main())
