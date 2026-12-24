#!/usr/bin/env python3
"""Times MCP tool calls end to end (request written -> reply read) against a stdio MCP server.

    python3 bench/bench.py                         # Claude9: a private engine on its own socket (all tasks: about four minutes)
    python3 bench/bench.py --readme                # only what the README shows: about a minute
    python3 bench/bench.py --profile other.json    # another MCP server (name, cmd, env, tasks), same test window
    CLAUDE9_EXE=/path/to/Claude9 python3 bench/bench.py    # another build of Claude9 (one for tests)

Every task runs in background mode against Claude9's quiet test window ("C9BenchTarget"), which stays
behind the other windows: the real pointer and keyboard are never used and nothing comes to the front.
Each effect is checked by reading the window back through a separate Claude9 connection.
Times are wall clock on the client side, so every server pays the same pipe and JSON costs.
"""
import argparse, json, os, re, statistics, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from common import EXE as C9, APP, start_target
E = {"app": APP, "expect_app": APP}

# A task: steps (one MCP call each), and how to check that it did something.
#   counter: a label in the test window that must go up by one per run ("Count", "Pad", "Keys")
#   says:    text every reply must contain
# "{next}" in an argument becomes the value the counter must reach in that run.
CLAUDE9 = {
    "name": "Claude9",
    "tasks": {
        "ping (round trip, no work)": {"rpc": "ping"},
        "see: warm cache": {"steps": [{"tool": "see", "args": {"app": APP}}], "says": "cache hit"},
        "see: forced re-read": {"steps": [{"tool": "see", "args": {"app": APP, "fresh": True}}], "says": "read "},
        "type 11 characters (checked by read-back)": {"steps": [{"tool": "type", "args": {"label": "Bench Field", "text": "hello world", "replace": True, **E}}], "field": "hello world"},
        "scroll 3 lines": {"steps": [{"tool": "scroll", "args": {"direction": "{updown}", "amount": 3, **E}}], "says": "scrolled"},
        "events: nothing new": {"steps": [{"tool": "events", "args": {}}]},
        # "call returns": the app is idle when the call starts (150 ms pause between runs).
        "click, Accessibility press: call returns": {"steps": [{"tool": "click", "args": {"label": "Bench Button", **E}}], "counter": "Count", "says": "pressed", "gap_ms": 150},
        "click, Accessibility press: until effect is visible": {"steps": [{"tool": "batch", "args": {"app": APP, "steps": [
            {"tool": "click", "args": {"label": "Bench Button", "expect_app": APP}},
            {"tool": "wait", "args": {"text": "Count: {next}"}}]}}], "counter": "Count", "says": "appeared", "gap_ms": 150},
        "click, pointer events: call returns": {"steps": [{"tool": "click", "args": {"label": "Bench Button", "mouse": True, **E}}], "counter": "Count", "gap_ms": 150},
        "click, pointer events: until effect is visible": {"steps": [{"tool": "batch", "args": {"app": APP, "steps": [
            {"tool": "click", "args": {"label": "Bench Button", "mouse": True, "expect_app": APP}},
            {"tool": "wait", "args": {"text": "Count: {next}"}}]}}], "counter": "Count", "says": "appeared", "gap_ms": 150},
        "click a view with no Accessibility action: until effect": {"steps": [{"tool": "batch", "args": {"app": APP, "steps": [
            {"tool": "click", "args": {"label": "Click Pad", "expect_app": APP}},
            {"tool": "wait", "args": {"text": "Pad: {next}"}}]}}], "counter": "Pad", "says": "appeared", "gap_ms": 150},
        "key shortcut: call returns": {"steps": [{"tool": "key", "args": {"keys": "cmd+b", **E}}], "counter": "Keys", "gap_ms": 150},
        "key shortcut: until effect is visible": {"steps": [{"tool": "batch", "args": {"app": APP, "steps": [
            {"tool": "key", "args": {"keys": "cmd+b", "expect_app": APP}},
            {"tool": "wait", "args": {"text": "Keys: {next}"}}]}}], "counter": "Keys", "says": "appeared", "gap_ms": 150},
        # back to back, no pause: the same three steps as three calls and as one call
        "click + wait + see: 3 calls": {"steps": [
            {"tool": "click", "args": {"label": "Bench Button", **E}},
            {"tool": "wait", "args": {"app": APP, "text": "Count: {next}"}},
            {"tool": "see", "args": {"app": APP}}], "counter": "Count"},
        "click + wait + see: 1 batch call": {"steps": [{"tool": "batch", "args": {"app": APP, "steps": [
            {"tool": "click", "args": {"label": "Bench Button", "expect_app": APP}},
            {"tool": "wait", "args": {"text": "Count: {next}"}},
            {"tool": "see", "args": {}}]}}], "counter": "Count", "says": "3 steps in"},
    },
}


class Client:
    def __init__(self, cmd, env=None):
        self.p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env)
        self.id = 0
        self.rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                "clientInfo": {"name": "bench", "version": "2"}})
        self.p.stdin.write(b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        self.p.stdin.flush()

    def rpc(self, method, params=None):
        self.id += 1
        msg = {"jsonrpc": "2.0", "id": self.id, "method": method}
        if params is not None:
            msg["params"] = params
        self.p.stdin.write((json.dumps(msg) + "\n").encode())
        self.p.stdin.flush()
        while True:
            line = self.p.stdout.readline()
            if not line:
                sys.exit("server closed the connection")
            msg = json.loads(line)
            if msg.get("id") == self.id:
                if "error" in msg:
                    sys.exit(f"{method} failed: {msg['error']}")
                return msg["result"]

    def call(self, tool, args=None):
        r = self.rpc("tools/call", {"name": tool, "arguments": args or {}})
        text = " ".join(c.get("text", "") for c in r.get("content", []) if c.get("type") == "text")
        return bool(r.get("isError")), text, (r.get("_meta") or {}).get("claude9/ms")

    def close(self):
        try:
            self.p.stdin.close()
            self.p.wait(timeout=2)
        except Exception:
            self.p.kill()


def pct(xs, p):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(round(p / 100 * (len(xs) - 1))))]


def fill(v, subs):
    if isinstance(v, str):
        for k, s in subs.items():
            v = v.replace(k, s)
        return v
    if isinstance(v, list):
        return [fill(x, subs) for x in v]
    if isinstance(v, dict):
        return {k: fill(x, subs) for k, x in v.items()}
    return v


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--profile", help="JSON profile of another MCP server (name, cmd, env, tasks)")
    ap.add_argument("-n", type=int, default=100)
    ap.add_argument("--only", help="run only tasks whose name contains this (several: separated by |)")
    ap.add_argument("--readme", action="store_true", help="only the four tasks in the README, about a minute")
    ap.add_argument("--json", help="also write raw results here")
    a = ap.parse_args()
    prof = json.load(open(a.profile)) if a.profile else CLAUDE9
    only = [x.strip().lower() for x in (a.only or ("see: warm cache|type 11|key shortcut: until|pointer events: until" if a.readme else "")).split("|") if x.strip()]

    env = dict(os.environ)
    sock = os.path.join(tempfile.mkdtemp(prefix="c9bench"), "s.sock")
    env["CLAUDE9_SOCKET"] = sock
    engine = subprocess.Popen([C9, "--headless"], env=env)
    t0 = time.time()
    while not os.path.exists(sock):
        if time.time() - t0 > 5:
            sys.exit("The private engine did not start (it cannot open its socket inside a sandbox).")
        time.sleep(0.02)
    target = None
    clients = []
    try:
        ref = Client([C9, "--mcp"], env)          # reads the test window back
        clients.append(ref)
        err, st, _ = ref.call("status")
        if "accessibility permission: granted" not in st:
            sys.exit("Claude9 has no Accessibility permission here; nothing was run.")
        if "screen: LOCKED" in st:
            sys.exit("The Mac's screen is locked: Claude9 neither reads nor acts then, so there is nothing to time. Unlock it and run this again.")
        target = start_target(lambda: ref.call("see", {"app": APP, "fresh": True})[1])
        time.sleep(0.5)

        def window():
            return ref.call("see", {"app": APP, "fresh": True})[1]

        def counter(name):
            m = re.search(name + r": (\d+)", window())
            return int(m.group(1)) if m else None

        if a.profile:
            cmd = [os.path.expanduser(x) for x in prof["cmd"]]
            c = Client(cmd, dict(os.environ, **prof.get("env", {})))
            clients.append(c)
        else:
            c = Client([C9, "--mcp"], env)
            clients.append(c)
            c.call("see", {"app": APP})

        rows, raw = [], {}
        for name, task in prof["tasks"].items():
            if only and not any(x in name.lower() for x in only):
                continue
            cname = task.get("counter")
            base = counter(cname) if cname else None
            times, inapp, fails, first_err = [], [], 0, ""
            runs = a.n + 10
            done_runs = 0
            for i in range(runs):
                subs = {"{next}": str((base or 0) + i + 1), "{updown}": "down" if i % 2 == 0 else "up"}
                steps = fill(task.get("steps", []), subs)
                bad, ms_in = False, 0.0
                if task.get("gap_ms"):
                    time.sleep(task["gap_ms"] / 1000)
                t0 = time.perf_counter()
                if "rpc" in task:
                    c.rpc(task["rpc"])
                for step in steps:
                    err, text, ms = c.call(step["tool"], step.get("args"))
                    ms_in += ms or 0.0
                    if err or ("says" in task and task["says"] not in text):
                        bad, first_err = True, first_err or text[:160].replace("\n", " ")
                        break
                dt = (time.perf_counter() - t0) * 1000
                done_runs += 1
                if bad:
                    fails += 1
                    if fails >= 3:
                        break
                elif i >= 10:          # the first 10 are warm-up
                    times.append(dt)
                    inapp.append(ms_in)
            # the effect, read back
            effect = ""
            if cname:
                time.sleep(0.25)
                got = (counter(cname) or 0) - (base or 0)
                effect = f"{got}/{done_runs}"
            elif "field" in task:
                m = re.search(r'TextField "Bench Field"(?: ="([^"]*)")?', window())
                effect = "value ok" if m and (m.group(1) or "") == task["field"] else f"value {m.group(1) if m else None!r}"
            raw[name] = times
            rows.append((name, times, inapp, fails, first_err, effect))

        print(f"\n{prof['name']} — {a.n} timed runs per task after 10 warm-up runs; times in ms, measured at the client\n")
        print(f"| {'task':56} | {'median':>8} | {'p95':>8} | {'min':>8} | {'in-app median':>13} | {'effect seen':>11} | failed |")
        print(f"|{'-' * 58}|{'-' * 10}|{'-' * 10}|{'-' * 10}|{'-' * 15}|{'-' * 13}|--------|")
        for name, times, inapp, fails, err, effect in rows:
            if not times:
                print(f"| {name:56} | {'-':>8} | {'-':>8} | {'-':>8} | {'-':>13} | {effect:>11} | {fails} | {err}")
                continue
            ia = f"{statistics.median(inapp):.3f}" if any(inapp) else "-"
            print(f"| {name:56} | {statistics.median(times):8.3f} | {pct(times, 95):8.3f} | {min(times):8.3f} | {ia:>13} | {effect:>11} | {fails} |" + (f" {err}" if fails else ""))
        if a.json:
            json.dump({"name": prof["name"], "n": a.n, "ms": raw}, open(a.json, "w"))
    finally:
        for cl in clients:
            cl.close()
        if target is not None and target.poll() is None:
            target.terminate()
        if engine:
            engine.terminate()


if __name__ == "__main__":
    main()
