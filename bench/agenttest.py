#!/usr/bin/env python3
"""End-to-end check of a typed command: `Claude9 --ask` starts Claude Code headless with only Claude9's
tools, and Claude operates the quiet test window. Uses your Claude Code sign-in and a little usage.

    python3 bench/agenttest.py            # your Claude Code default model, effort low (what the bar uses)
    CLAUDE9_MODEL=haiku python3 bench/agenttest.py
"""
import os, re, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, EXE, APP
from common import start_target

def main():
    sock = os.path.join(tempfile.mkdtemp(prefix="c9agent"), "s.sock")
    # A plain environment, like an app opened from Finder has.
    env = {k: os.environ[k] for k in ("HOME", "USER", "LOGNAME", "TMPDIR", "LANG") if k in os.environ}
    env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
    env["CLAUDE9_SOCKET"] = sock
    for k in ("CLAUDE9_MODEL", "CLAUDE9_EFFORT"):
        if k in os.environ:
            env[k] = os.environ[k]
    eng = subprocess.Popen([EXE, "--headless"], env=env)
    target = None
    c = None
    try:
        t0 = time.time()
        while not os.path.exists(sock):
            if time.time() - t0 > 5:
                print("engine did not start"); return 2
            time.sleep(0.02)
        c = Client(env)
        c.call("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "agenttest", "version": "1"}})
        if "screen: LOCKED" in c.tool("status")[0]:
            print("The Mac's screen is locked: Claude9 neither reads nor acts then. Unlock it and run this again."); return 3
        target = start_target(lambda: c.tool("see", {"app": APP, "fresh": True})[0])
        time.sleep(0.5)
        prompt = "In the app named C9BenchTarget, click the button labelled Bench Button two times, then tell me the number shown after Count."
        print("command:", prompt, "\n--- what Claude wrote and did:")
        t0 = time.time()
        p = subprocess.Popen([EXE, "--ask", prompt], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        first = None
        out = []
        for line in p.stdout:
            if first is None and line.strip():
                first = time.time() - t0
            out.append(line)
            print("  " + line.rstrip())
        p.wait(timeout=240)
        total = time.time() - t0
        s = c.tool("see", {"app": APP, "fresh": True})[0]
        m = re.search(r"Count: (\d+)", s)
        count = int(m.group(1)) if m else None
        ok = p.returncode == 0 and count == 2 and "2" in "".join(out)
        print(f"--- exit {p.returncode}; test window shows Count: {count}; first output after {first if first is None else round(first, 1)} s; total {total:.1f} s")
        print("PASS" if ok else "FAIL")
        return 0 if ok else 1
    finally:
        if c: c.close()
        if target is not None and target.poll() is None:
            target.terminate()
        eng.terminate()

if __name__ == "__main__":
    sys.exit(main())
