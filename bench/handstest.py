#!/usr/bin/env python3
"""Checks working in view: the real pointer glides to a control and presses it, the real keyboard types.

It uses only its own test window, which comes to the front for about twenty seconds. It starts when nobody has touched
the Mac for a minute (--now: at once) and ends when the person comes back. A stand-in takes Claude's place: no account.
"""
import base64, ctypes, json, os, statistics, subprocess, sys, tempfile, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import APP, EXE, shown, target_exe
import selftest
from selftest import Client, INIT, check, wait_socket

HERE = os.path.dirname(os.path.abspath(__file__))
cg = ctypes.CDLL("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")
cg.CGEventSourceSecondsSinceLastEventType.restype = ctypes.c_double
cg.CGEventSourceSecondsSinceLastEventType.argtypes = [ctypes.c_int32, ctypes.c_uint32]
def idle(): return cg.CGEventSourceSecondsSinceLastEventType(1, 0xFFFFFFFF)


def main():
    if "--now" not in sys.argv:
        t0 = time.time()
        while idle() < 60:
            if time.time() - t0 > 3 * 3600: print("Nobody left the Mac alone for a minute."); return 3
            time.sleep(1)
    tmp = tempfile.mkdtemp(prefix="c9hands")
    sock, state, log = os.path.join(tmp, "s.sock"), os.path.join(tmp, "window"), os.path.join(tmp, "log")
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"),
               CLAUDE9_HANDS="1", CLAUDE9_ASKING="sensible", CLAUDE9_CONFIRM_SECONDS="1", C9_STANDIN_LOG=log)
    env.pop("CLAUDE9_FRONT", None)
    if subprocess.run(["/usr/bin/pgrep", "-x", APP], capture_output=True).stdout.strip():
        print("A test window is open already."); return 4
    app = subprocess.Popen([EXE], env=env, stderr=subprocess.DEVNULL)
    bench = c = None

    def entries(kind):
        try: return [r for r in map(json.loads, open(log)) if r["kind"] == kind]
        except OSError: return []

    def do(words="", timeout=20, **args):
        t = c.tool("status")[0]
        if f"frontmost app: {APP}" not in t: raise KeyboardInterrupt("another app is in front")
        n = len(entries("answer"))
        c.tool("_submit", {"text": words + " steps64 " + base64.b64encode(json.dumps(args).encode()).decode()})
        t0 = time.time()
        while time.time() - t0 < timeout and len(entries("answer")) <= n: time.sleep(0.004)
        e = entries("answer")
        time.sleep(0.1)
        return (e[n]["text"], e[n]["error"]) if len(e) > n else ("(no answer)", True)

    try:
        if not wait_socket(sock, app): print("the app did not start"); return 2
        c = Client(env); c.call("initialize", INIT)
        bench = subprocess.Popen([target_exe(), "--bench-target", "--extras"], env=dict(os.environ, C9_BENCH_STATE=state))
        t0 = time.time()
        while f"frontmost app: {APP}" not in c.tool("status")[0]:
            if time.time() - t0 > 6: print("the test window did not come to the front"); return 2
            time.sleep(0.05)
        time.sleep(0.4)
        started = time.time()
        num = lambda l: shown(state, l)
        n = num("Count")
        t, err = do(steps=[{"click": "Bench Button"}], say="Clicked.")
        check("a real click on a button", not err and num("Count") == n + 1, f"{num('Count')} / {t[:300]}")
        t, err = do(steps=[{"click": "Bench Button"}, {"click": "Bench Button"}, {"click": "Bench Button"}])
        check("three in one go", not err and num("Count") == n + 4, f"{num('Count')} / {t[:300]}")
        t, err = do(steps=[{"type": "hello wörld 🙂", "into": "Bench Field", "replace": True}])
        check("types into a field, accents and pictures too", not err and num("Field") == "hello wörld 🙂", f"{num('Field')!r} / {t[:300]}")
        t, err = do(steps=[{"type": " and more", "into": "Bench Field"}])
        check("typing again goes on at the end", not err and num("Field") == "hello wörld 🙂 and more", f"{num('Field')!r} / {t[:300]}")
        long = "The quick brown fox jumps over the lazy dog. " * 12
        t1 = time.time(); t, err = do(steps=[{"type": long, "into": "Bench Field", "replace": True}]); dt = time.time() - t1
        check("a long text arrives whole", not err and num("Field") == long.strip() or num("Field") == long, f"{len(num('Field') or '')} of {len(long)} / {t[:200]}")
        print(f"  note {len(long)} characters typed in {dt * 1000:.0f} ms, stand-in included")
        k = num("Keys")
        t, err = do(steps=[{"key": "cmd+b"}])
        check("a shortcut", not err and num("Keys") == k + 1, f"{num('Keys')} / {t[:300]}")
        t, err = do(steps=[{"menu": "Test > Key Bump"}])
        check("a menu item", not err and num("Keys") == k + 2, f"{num('Keys')} / {t[:300]}")
        p = num("Pad")
        t, err = do(steps=[{"click": "Click Pad"}])
        check("a click on something that only takes real clicks", not err and num("Pad") == p + 1, f"{num('Pad')} / {t[:300]}")
        d = num("Deleted")
        t, err = do(words="delete that item", steps=[{"click": "Delete Item"}])
        check("“delete that item” is a yes for one deletion", not err and num("Deleted") == d + 1, f"{num('Deleted')} / {t[:300]}")
        t, err = do(words="press the first one", steps=[{"click": "Delete Item"}])
        check("a deletion nobody spoke of is asked about, and no answer is a no", err and num("Deleted") == d + 1 and "approve" in t, f"{num('Deleted')} / {t[:300]}")
        t, err = do(steps=[{"scroll": "down", "at": "Wheel Pad"}])
        check("the wheel over one part", not err, t[:300])
        ms = []
        for _ in range(8):
            n = num("Count"); t1 = time.time(); t, err = do(steps=[{"click": "Bench Button"}]); ms.append((time.time() - t1) * 1000)
            if err or num("Count") != n + 1: check("one of eight more clicks", False, t[:300]); break
        else: check("eight more clicks, one by one", True)
        print(f"  note one real click end to end, stand-in included: median {statistics.median(ms) - 100:.0f} ms")
        print(f"  note the whole check used the pointer for {time.time() - started:.0f} s")
    except KeyboardInterrupt as e:
        print(f"Ended early: {e}. The person comes first."); return 5
    finally:
        if bench: bench.terminate(); bench.wait()
        try:
            if c: c.close()
        except Exception: pass
        app.terminate()
        try: app.wait(3)
        except subprocess.TimeoutExpired: app.kill()
    bad = [r for r in selftest.results if not r[1]]
    print(f"\n{len(selftest.results) - len(bad)} of {len(selftest.results)} checks passed" + ("" if not bad else "; failed: " + "; ".join(b[0] for b in bad)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
