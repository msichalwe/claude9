#!/usr/bin/env python3
"""Opens every widget of the pet once, on invented data and without putting it on the screen (about half a minute).

Each has to come up, say something in words (for Copy and VoiceOver), have a sensible size, and rest once it is closed.
Then: which words bring which widget, and that "open calendar" is still the app.
"""
import os, re, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, EXE, INIT, check, results, wait_socket

def main():
    tmp = tempfile.mkdtemp(prefix="c9wid"); sock = os.path.join(tmp, "s.sock"); home = os.path.join(tmp, "home"); os.makedirs(home)
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_CLAUDE="/usr/bin/false", CFFIXED_USER_HOME=home, CLAUDE9_LOCAL="1")
    app = subprocess.Popen([EXE, "--headless"], env=env); c = None
    try:
        if not wait_socket(sock, app): print("Claude9 did not start"); return 2
        c = Client(env); c.call("initialize", INIT)
        names = c.tool("_widget", {})[0].split()
        check("there are 50 widgets, the card about somebody or something, the open tasks, the plans and what Nine is doing, each with a name of its own", len(names) == 54 and len(set(names)) == 54 and {"about", "pending", "plans", "activity"} <= set(names), len(names))
        slow = []
        for n in names:
            t, bad = c.tool("_widget", {"name": n}, timeout=20)
            m = re.match(r"shown (\w+) in (\d+) ms, closed (\w+), (\d+)x(\d+)\ntrouble (.*)\nsays (.*)", t, re.S)
            ok = not bad and m and m.group(1) == "true" and m.group(3) == "true" and 150 <= int(m.group(4)) <= 460 and 60 <= int(m.group(5)) <= 760 and m.group(6) == "none" and len(m.group(7).strip()) > 2
            check(n, ok, t[:300])
            if m: slow.append((int(m.group(2)), n))
            if app.poll() is not None: check("Claude9 is still running", False, n); return 1
        slow.sort(reverse=True)
        print(f"  note opening one: median {slow[len(slow) // 2][0]} ms, slowest {slow[0][1]} {slow[0][0]} ms, {slow[1][1]} {slow[1][0]} ms")
        # Pinned ones are there again after the next start.
        pin = lambda do, **a: c.tool("_widget", dict({"do": do}, **a))[0]
        pin("pin", name="weather", **{"with": {"city": "Lisbon"}}); pin("pin", name="note", **{"with": {"name": "Shopping", "text": "oat milk"}}); pin("pin", name="mirror"); pin("pin", name="clock", at=[300, 500]); was = pin("cards")
        now = pin("restart"); shown = re.findall(r"^(gallery\S+): ", now.split("\nkept")[0], re.M)
        check("pinned widgets come back after a restart, but not the camera", sorted(shown) == ["gallery.clock", "gallery.note.shopping", "gallery.weather"] and now.split("\nkept")[0].count("pinned by the user") == 3, now[:700])
        check("with what they showed, where they stood", "Lisbon" in now and "moved by the user" in next((l for l in now.split("\n") if l.startswith("gallery.clock")), ""), now[:700])
        check("and nothing is done a second time", now.count("oat milk") == was.count("oat milk") and '"text"' not in now, (was[-300:], now[-300:]))
        pin("close", name="gallery.weather"); now = pin("restart"); check("one that was closed stays closed", "gallery.weather" not in now and "gallery.clock" in now, now[:500])
        for n in ("gallery.clock", "gallery.note.shopping"): pin("close", name=n)
        guess = lambda t: c.tool("_guess", {"text": t})[0]
        for text, want in [("weather", "Weather"), ("what's the weather like today", "Weather"), ("show my agenda", "Agenda"), ("how is my mac", "How is my Mac?"), ("battery", "Battery"), ("show me the battery widget", "Battery"),
                           ("roll a die", "Dice"), ("to-do", "To-do"), ("what is playing", "Now playing"), ("exchange rates", "Currency"), ("my ip", "Wi-Fi"), ("calculator", "Calculator")]:
            check(f"“{text}” brings {want}", f"Show the widget {want}" in guess(text), guess(text)[:160])
        for text in ("open calendar", "open the weather app", "what time is it", "write a note to Anna", "close the calculator", "start a timer for 5 minutes", "weather in Lisbon next week"):
            check(f"“{text}” is not a widget", "Show the widget" not in guess(text), guess(text)[:160])
    finally:
        if c: c.close()
        app.terminate(); app.wait(5)
    good = sum(1 for r in results if r[1]); print(f"{good} of {len(results)} checks passed")
    return 0 if good == len(results) else 1

if __name__ == "__main__": sys.exit(main())
