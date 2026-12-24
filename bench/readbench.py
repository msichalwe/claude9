#!/usr/bin/env python3
"""Read-only timing of `see` on real apps (the frontmost one plus any named on the command line).
Prints sizes and times only, never what the windows contain.

    python3 bench/readbench.py Finder "Google Chrome" ChatGPT
"""
import os, re, statistics, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bench import Client, C9, pct

def main():
    apps = ["frontmost"] + [a for a in sys.argv[1:] if not a.startswith("-")]
    n = 60
    env = dict(os.environ)
    sock = os.path.join(tempfile.mkdtemp(prefix="c9read"), "s.sock")
    env["CLAUDE9_SOCKET"] = sock
    engine = subprocess.Popen([C9, "--headless"], env=env)
    t0 = time.time()
    while not os.path.exists(sock):
        if time.time() - t0 > 5:
            sys.exit("The private engine did not start.")
        time.sleep(0.02)
    c = None
    try:
        c = Client([C9, "--mcp"], env)
        if "screen: LOCKED" in c.call("status")[1]:
            sys.exit("The Mac's screen is locked: Claude9 does not read apps then. Unlock it and run this again.")
        print(f"\n`see` on real apps, read-only — {n} runs each; times in ms, measured at the client\n")
        print(f"| {'app':28} | {'controls':>8} | {'reply KB':>8} | {'re-read median':>14} | {'re-read p95':>11} | {'warm median':>11} | {'warm p95':>8} |")
        print(f"|{'-'*30}|{'-'*10}|{'-'*10}|{'-'*16}|{'-'*13}|{'-'*13}|{'-'*10}|")
        for app in apps:
            err, text, _ = c.call("see", {"app": app, "fresh": True})
            if err:
                print(f"| {app:28} | not running or not readable |")
                continue
            head = text.split("\n")[0]
            name = re.search(r"app: (.*?)(?: \(in the background\))? \|", head).group(1)
            where = "in front" if "(in the background)" not in head else "in background"
            controls = int(re.search(r"\| (\d+) controls", head).group(1))
            fresh, warm = [], []
            for i in range(n + 5):
                t0 = time.perf_counter(); c.call("see", {"fresh": True}); dt = (time.perf_counter() - t0) * 1000
                if i >= 5: fresh.append(dt)
            hits = 0
            for i in range(n * 5):
                t0 = time.perf_counter(); e, t, _ = c.call("see"); dt = (time.perf_counter() - t0) * 1000
                if "cache hit" in t[:200]:       # a change in the app between two calls forces a re-read: not a warm read
                    warm.append(dt); hits += 1
                if hits >= n: break
            w = (f"{statistics.median(warm):11.3f} | {pct(warm, 95):8.3f}" if warm else f"{'-':>11} | {'-':>8}")
            print(f"| {(name + ', ' + where)[:28]:28} | {controls:8d} | {len(text.encode())/1024:8.1f} | {statistics.median(fresh):14.1f} | {pct(fresh, 95):11.1f} | {w} |")
    finally:
        if c: c.close()
        if engine: engine.terminate()

if __name__ == "__main__":
    main()
