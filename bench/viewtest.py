#!/usr/bin/env python3
"""The live view: pictures from it, words that only the picture has, and what a click has changed in it.

A small painted window lies in the lower left corner of the screen for about half a minute. It takes neither the
keyboard nor the pointer. Claude9 itself runs as a private copy on a stage outside the screen.
With a folder as argument it also keeps the pictures of that window.
"""
import base64, json, os, re, statistics, struct, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import APP, target_exe
from selftest import Client, EXE, INIT, check, results, wait_socket
HERE = os.path.dirname(os.path.abspath(__file__))

def size(jpeg):
    i = 2
    while i < len(jpeg):
        if jpeg[i] != 0xFF: return None
        m, n = jpeg[i + 1], struct.unpack(">H", jpeg[i + 2:i + 4])[0]
        if m in (0xC0, 0xC1, 0xC2): return struct.unpack(">HH", jpeg[i + 5:i + 9])[::-1]
        i += 2 + n

def main():
    out = sys.argv[1] if len(sys.argv) > 1 else None
    if out: os.makedirs(out, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="c9view"); sock, state = os.path.join(tmp, "s.sock"), os.path.join(tmp, "window")
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_STAGE="off", CLAUDE9_SENSES="1", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"),
               CLAUDE9_FRONT=APP, CLAUDE9_HANDS="0", CLAUDE9_ASKING="sensible", CLAUDE9_CONFIRM_SECONDS="1")
    if subprocess.run(["/usr/bin/pgrep", "-x", APP], capture_output=True).stdout.strip(): print("A test window is open already."); return 2
    page = subprocess.Popen([target_exe(), "--bench-target", "--painted", "--quiet"], env=dict(os.environ, C9_BENCH_STATE=state))
    app = c = g = None
    def hits(name):
        time.sleep(0.12)
        return int(re.search(rf"^{name}: (\d+)$", open(state).read(), re.M)[1])
    def raw(cl, name, args): return cl.call("tools/call", {"name": name, "arguments": args})["result"]
    def text(r): return "\n".join(x.get("text", "") for x in r["content"])
    def pic(r): return next((base64.b64decode(x["data"]) for x in r["content"] if x["type"] == "image"), b"")
    def do(*steps, **more):
        t0 = time.time(); r = raw(g, "do", dict(more, steps=list(steps))); return text(r), r.get("isError", False), (time.time() - t0) * 1000
    def keep(name, data):
        if out and data: open(os.path.join(out, name + ".jpg"), "wb").write(data)
    def cpu():
        t = subprocess.run(["/bin/ps", "-o", "cputime=", "-p", str(app.pid)], capture_output=True, text=True).stdout.strip()
        return sum(float(x) * 60 ** i for i, x in enumerate(reversed(t.split(":"))))
    try:
        time.sleep(0.6)
        app = subprocess.Popen([EXE], env=env, stderr=subprocess.PIPE)
        if not wait_socket(sock, app): print("Claude9 did not start"); return 2
        c = Client(env); c.call("initialize", INIT); g = Client(env, ("--agent",)); g.call("initialize", INIT)
        if "LOCKED" in c.tool("status")[0]: print("The screen is locked."); return 4
        t0 = time.time()
        while "live view: live" not in c.tool("status")[0] and time.time() - t0 < 6: time.sleep(0.05)
        check("the live view starts by itself", "live view: live" in c.tool("status")[0], c.tool("status")[0][-300:]); print(f"        after {time.time() - t0:.2f} s")
        # Pictures
        t0 = time.time(); r = raw(g, "look", {}); first = (time.time() - t0) * 1000; a = pic(r)
        keep("1-first", a); check("the first look works, however it is made", len(a) > 5000 and not r.get("isError"), text(r)[:200])
        time.sleep(1.2); ms = []
        for _ in range(12):
            t0 = time.time(); r = raw(g, "look", {}); ms.append((time.time() - t0) * 1000); time.sleep(0.03)
        b = pic(r); keep("2-live", b)
        check("later looks come from the live view", statistics.median(ms) < 45 and size(b) == size(a), f"{statistics.median(ms):.0f} ms, {size(a)} {size(b)}")
        print(f"        first {first:.0f} ms; from the live view median {statistics.median(ms):.0f} ms, slowest {max(ms):.0f} ms; {size(b)} pixels")
        r = raw(g, "look", {"at": [30, 230, 420, 60]}); p = pic(r); keep("3-part", p)
        check("a part of it in full sharpness", size(p) is not None and size(p)[0] >= 400 and "full sharpness" in text(r), text(r)[:200])
        # Words
        t0 = time.time(); t = text(raw(g, "see", {})); took = (time.time() - t0) * 1000
        check("see tells what is written in a window without names", all(w in t for w in ("Harbour Report", "Ships in port: 12", "Paint It")), t[:400]); print(f"        in {took:.0f} ms")
        t, bad, ms1 = do({"click": "Paint It"})
        check("words in the picture are clicked by name", not bad and hits("Paint It") == 1, t[:300]); print(f"        in {ms1:.0f} ms, with the look at what changed")
        check("a change that only the picture shows counts", "changed nothing" not in t, t[:300])
        t, bad, _ = do({"click": "Tiny"})
        check("a small change right there is told as what it is", hits("Tiny") == 1 and "only something small in the picture" in t, c.tool("_view", {"do": "effect"})[0] + " | " + t[:120])
        t, bad, _ = do({"click": "Dead"})
        check("a click that does nothing is told", hits("Dead") == 1 and "changed nothing that can be read." in t, c.tool("_view", {"do": "effect"})[0] + " | " + t[:120])
        t, bad, _ = do({"click": "Dead"}, say="It is done.")
        check("and then the closing sentence is held back", "Your sentence was not shown" in t, t[:300])
        t, bad, _ = do({"click": "Send Now"})
        check("a painted “Send” is asked about like a real one", bad and hits("Send Now") == 0, t[:300])
        t, bad, _ = do({"click": "Double Word"})
        check("words that are there twice are not guessed at", bad and "2 places" in t, t[:300])
        time.sleep(3.2)         # the live view has slowed down again
        t, bad, took = do({"click": "Double Word"})
        check("nor after a rest, when the live view has to speed up first", bad and "2 places" in t, t[:300]); print(f"        in {took:.0f} ms")
        time.sleep(3.2)
        t = text(raw(g, "see", {})); check("see tells the words after a rest too", "Harbour Report" in t, t[:300])
        t, bad, _ = do({"click": "Lighthouse Keeper"})
        check("words that are not there: said so", bad and "No control" in t, t[:300])
        t, bad = c.tool("wait", {"app": APP, "text": "crane is out of order", "timeout_ms": 3000}); check("wait finds words in the picture", not bad, t[:200])
        t, bad = c.tool("wait", {"app": APP, "text": "Lighthouse", "timeout_ms": 1200}); check("and does not find what is not there", bad, t[:200])
        t, bad = c.tool("click", {"app": APP, "label": "Paint It"}); check("other Claude sessions can click them as well", not bad and hits("Paint It") == 2, t[:300])
        r = raw(c, "screenshot", {"app": APP}); check("their pictures come from the live view too", size(pic(r)) == size(b), text(r)[:200])
        # What it costs
        time.sleep(3); t0, u0 = time.time(), cpu(); time.sleep(5); rest = (cpu() - u0) / (time.time() - t0) * 100
        print(f"        the app uses {rest:.1f} % of one processor core while nobody asks anything")
        # Stop
        c.tool("_lock", {"on": True}); r = raw(g, "look", {}); s1 = c.tool("status")[0]; time.sleep(1.6); s2 = c.tool("_view", {"do": "effect"})[0]; c.tool("_lock", {"on": False})
        check("a locked screen is not looked at", "live view: live" not in s1 and "locked" in text(r).lower() and not pic(r), text(r)[:200] + s1[-200:])
        check("and the live view itself ends soon", "state off" in s2 or "state starting" in s2, s2[:200])
        t0 = time.time()
        while "live view: live" not in c.tool("status")[0] and time.time() - t0 < 6: time.sleep(0.05)
        check("unlocked, it comes back by itself", "live view: live" in c.tool("status")[0])
        c.tool("_stop"); check("the emergency stop ends it at once", "live view: live" not in c.tool("status")[0])
        time.sleep(1.5); check("and it stays off", "live view: live" not in c.tool("status")[0])
        check("the app still runs", app.poll() is None)
    finally:
        for x in (c, g):
            if x: x.close()
        for p in (app, page):
            if p:
                p.terminate()
                try: p.wait(5)
                except subprocess.TimeoutExpired: p.kill()
    ok = sum(1 for r in results if r[1])
    print(f"{ok} of {len(results)} checks passed")
    return 0 if ok == len(results) else 1

if __name__ == "__main__": sys.exit(main())
