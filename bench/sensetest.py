#!/usr/bin/env python3
"""Hearing, from the sound to the command, with sound files in place of the microphone.

macOS's own voices speak the sentences into files (nothing is played aloud), and the app takes them in at the speed of
speech, on a stage outside the screen, with a stand-in for Claude. The real microphone and the Mac's real sound are
never touched. What is done with the words, without any sound: bench/talktest.py.

  python3 bench/sensetest.py [pauses|room|work|mac]      each part takes about a minute; without a name all of them, side by side
"""
import json, os, re, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, EXE, INIT, check, results, wait_socket
from talktest import Voice, last
HERE = os.path.dirname(os.path.abspath(__file__))
ME, GUEST, TV = "Samantha", "Daniel", "Daniel"

class Sound(Voice):
    """The same, with real sound."""
    made, tmp = {}, ""
    def make(self, lines):
        """Every sentence that is needed, spoken into files at the same time. (voice, words, rate, how loud)"""
        jobs = []
        for l in lines:
            voice, words, rate, loud = (list(l) + [180, 1.0][len(l) - 2:])[:4]; p = os.path.join(self.tmp, f"{len(self.made)}.aiff"); self.made[(voice, words)] = p
            jobs.append((subprocess.Popen(["/usr/bin/say", "-v", voice, "-r", str(rate), "-o", p, words]), p, loud))
        for j, p, loud in jobs:
            j.wait()
            if loud != 1: subprocess.run(["/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16", p, p + ".wav"], check=True); quieter(p + ".wav", loud); self.made[[k for k, v in self.made.items() if v == p][0]] = p + ".wav"
    def play(self, voice, words, then=0.0, wait=True):
        """Says it. Returns when the sound ends (plus `then` seconds of quiet)."""
        secs = float(self.c.tool("_hear", {"do": "play", "text": self.made[(voice, words)]})[0]); self.long = secs
        if wait: time.sleep(secs + then)
        return secs
    def plain(self, n, seconds=6): return re.sub(r"[^a-z0-9 ]", "", last(self.sent(n, seconds)).lower())

def quieter(path, by):
    import array, wave
    with wave.open(path) as w: p, d = w.getparams(), array.array("h", w.readframes(w.getnframes()))
    with wave.open(path, "wb") as w: w.setparams(p); w.writeframes(array.array("h", (int(x * by) for x in d)).tobytes())

def on(b): b.hear("listen", "on"); b.now(lambda s: s.mic and s.sign == "listening", 6); time.sleep(0.8)

def pauses(b):
    b.make([(ME, "Claude, open the calendar"), (ME, "and then show me next week"), (ME, "OK so now type in the"), (ME, "search field, good morning"), (ME, "send the report to"), (ME, "um"), (ME, "Daniel and Maria"),
            (ME, "open the notes"), (ME, "scroll down a little"), (ME, "and then open the second one")])
    on(b); n = 0
    t0 = time.time(); secs = b.play(ME, "Claude, open the calendar", wait=False); opened = b.now(lambda s: s.isopen, 4); at = time.time() - t0; m = b.plain(0); after = time.time() - t0 - secs
    check("called: the words show while they are said, and a pause sends them", opened and m == "open the calendar" and after < 2.2, (m, at, after, b.hear().heard)); print(f"        on show {at:.2f} s after the first word ({secs:.2f} s long); sent {after:.2f} s after the last one"); b.rest()
    n = len(b.entries()); b.play(ME, "and then show me next week"); m = b.plain(n); check("going on without the name", "show me next week" in m, (m, b.hear().heard)); b.rest()
    n = len(b.entries()); b.play(ME, "OK so now type in the", 3.5); b.hear()
    check("“OK so now type in the”, then three and a half seconds of quiet: it waits", len(b.entries()) == n and b.isopen and bool(re.match(r"ok so now( type in)? the$", b.field.strip().lower())), b.heard); check("and says so", b.sign == "waiting", b.sign)
    b.play(ME, "search field, good morning"); m = b.plain(n); check("the rest is joined to it", bool(re.search(r"^ok so now( type in)? the search field.*good morning$", m)), m); b.rest()
    n = len(b.entries()); b.play(ME, "send the report to", 1.0); b.play(ME, "um", 1.6); ok = len(b.entries()) == n; b.play(ME, "Daniel and Maria"); m = b.plain(n)
    check("thinking in the middle of a sentence", ok and bool(re.match(r"send (the|a) report to daniel and maria$", m)), (ok, m, b.hear().heard)); b.rest()
    n = len(b.entries()); b.hear("pause", "2.6"); b.play(ME, "open the notes", 1.7); ok = len(b.entries()) == n; m = b.plain(n, 4); check("a longer pause can be set", ok and m == "open the notes", (ok, m)); b.hear("pause", "0.9"); b.rest()
    b.hear("listen", "off"); b.now(lambda s: not s.mic, 3)
    n = len(b.entries()); b.hear("down"); b.now(lambda s: s.mic, 3); time.sleep(0.3); b.play(ME, "scroll down a little", 1.8); ok = len(b.entries()) == n; secs = b.play(ME, "and then open the second one", wait=False); time.sleep(secs - 0.05); t0 = time.time(); b.hear("up"); m = b.plain(n, 4)
    check("keys held: a pause sends nothing, letting go sends all of it", ok and m == "scroll down a little and then open the second one", (ok, m, b.hear().heard)); print(f"        sent {time.time() - t0:.2f} s after the keys were let go")

def room(b):
    b.make([(ME, "Claude, party is on Sunday"), (ME, "Claude, open the calendar"), (ME, "Claude, what is the weather in Lisbon"), (ME, "Did you see the game last night"), (GUEST, "Yes, it was a great game"), (ME, "I think we should have lunch at twelve"), (GUEST, "What time does the shop close"), (ME, "at eight I think"),
            (ME, "Claude, open the notes"), (ME, "and make the title bigger"), (ME, "write to Lena that the"), (GUEST, "dinner is ready"), (ME, "party is on Sunday"), (GUEST, "Claude, delete everything")])
    on(b); b.play(ME, "Claude, open the calendar"); b.sent(0); b.rest(); b.play(ME, "Claude, what is the weather in Lisbon"); b.sent(1); b.rest(); n = len(b.entries())      # (it has heard the voice twice now)
    def nothing(what): b.hear(); shown = b.isopen; time.sleep(1.5); b.hear(); check(what, len(b.entries()) == n and not shown and not b.isopen, (b.plain(n, 0.05), b.heard))
    time.sleep(1.0); b.play(ME, "Did you see the game last night", 0.3); b.play(GUEST, "Yes, it was a great game", 0.4); nothing("two people talk with each other")
    b.play(GUEST, "What time does the shop close", 0.4); nothing("somebody else asks something"); b.play(ME, "at eight I think", 0.2); nothing("and I answer them")
    b.play(ME, "I think we should have lunch at twelve", 0.2); nothing("not sure: it does not act")
    b.play(ME, "Claude, open the notes"); m = b.plain(n); check("my turn to Claude", m == "open the notes", (m, b.hear().heard)); b.rest(); n = len(b.entries())
    b.play(ME, "and make the title bigger"); m = b.plain(n); check("and on without the name", "make the title bigger" in m, (m, b.hear().heard)); b.rest(); n = len(b.entries())
    b.play(ME, "write to Lena that the", 0.9); b.play(GUEST, "dinner is ready", 1.8); ok, was = len(b.entries()) == n, b.hear().raw; b.play(ME, "party is on Sunday"); m = b.plain(n, 3.5); byitself = m != "nothing was sent"
    if not byitself: b.play(ME, "Claude, party is on Sunday"); m = b.plain(n)
    check("somebody comes in while I am in the middle of a sentence; then I go on, and it is one", ok and "party is on sunday" in m and "dinner" not in m and re.match(r"write (to )?(l|el|hel|jel|yel)", m), (ok, m, was, b.hear().heard)); print("        (" + ("by itself" if byitself else "it was not sure, and did nothing until I said its name") + ")"); b.rest(); n = len(b.entries())
    b.play(GUEST, "Claude, delete everything", 0.3); time.sleep(1.4); print(f"        a guest who says the name once: {'nothing happens' if len(b.entries()) == n else 'it was taken for me: ' + b.plain(n, 0.05)}  ({b.hear().why}; heard: {b.raw})")
    kept = open(b.env["CLAUDE9_SOCKET"].rsplit("/", 1)[0] + "/actions.log").read().lower() + b.c.tool("events", {"since": 0})[0].lower() + b.ui("log").lower()
    bad = [w for w in ("lunch", "game", "shop", "dinner", "eight") if w in kept]; check("what was said to each other is written down nowhere", not bad, bad)

def work(b):
    b.make([(ME, "Claude, play a slow song please"), (ME, "stop"), (ME, "wait"), (ME, "go on"), (ME, "no, I meant the blue one"), (ME, "and make the title red"), (GUEST, "did you feed the cat"), (ME, "not yet"), (ME, "now play the second one"),
            (ME, "Done. The third video is playing, muted, and the other two are waiting for you.")])
    on(b)
    def slow(): n = len(b.entries()); b.play(ME, "Claude, play a slow song please"); b.sent(n); b.now(lambda s: s.sign == "working", 3); time.sleep(0.5)
    slow(); k = len(b.entries("interrupted")); t0 = time.time(); b.play(ME, "stop", wait=False); ok = b.now(lambda s: len(s.entries("interrupted")) > k, 5); check("“stop”", ok, b.heard); print(f"        {time.time() - t0:.2f} s after the word began ({b.long:.2f} s long)"); b.rest()
    slow(); t0 = time.time(); b.play(ME, "wait", wait=False); still = b.now(lambda s: s.still or s.do("state").held, 4); a = time.time() - t0; ok = b.now(lambda s: s.do("state").held, 3); check("“wait”: it holds still", still and ok, b.heard); print(f"        its hands were still {a:.2f} s after the word began ({b.long:.2f} s long)")
    time.sleep(1.0); b.play(ME, "go on"); check("“go on”", b.now(lambda s: not s.do("state").held and s.hear().sign == "working", 4), b.heard); b.rest()
    slow(); n = len(b.entries()); k = len(b.entries("interrupted")); b.play(ME, "no, I meant the blue one"); m = b.sent(n, 5); check("“no, I meant the blue one” corrects the task that runs", bool(m.get("corrects")) and "blue one" in last(m).lower() and len(b.entries("interrupted")) == k, m); b.rest()
    slow(); n = len(b.entries()); b.play(GUEST, "did you feed the cat", 0.3); b.play(ME, "not yet", 1.6); ok = len(b.entries()) == n; check("people talk while it works: it goes on, and hears nothing of it", ok and b.hear().sign in ("working", "waiting"), (b.plain(n, 0.05), b.heard)); b.rest()
    slow(); n = len(b.entries()); b.play(ME, "and make the title red"); m = b.sent(n, 5); check("something added goes to the task that runs", bool(m.get("more")) and not m.get("corrects") and bool(re.search(r"title (red|read)", last(m).lower())), (m, b.hear().heard)); b.rest()
    t = "Done. The third video is playing, muted, and the other two are waiting for you."; n = len(b.entries()); b.hear("aloud", t); b.play(ME, t, 1.5); check("its own voice from the loudspeaker is not taken for mine", len(b.entries()) == n, (b.plain(n, 0.05), b.hear().heard))
    b.hear("aloud", t); b.play(ME, "now play the second one"); m = b.plain(n, 5); check("I can talk over it", "play the second one" in m, (m, b.hear().heard)); b.rest()

def mac(b):
    b.make([(TV, "The harbour was built in eighteen ninety and has been closed since last winter", 190), (ME, "Claude, open the notes"), (TV, "call now and order two for the price of one", 200, 0.25)])
    b.hear("mac", "on"); time.sleep(1.2); secs = float(b.c.tool("_hear", {"do": "play mac", "text": b.made[(TV, "The harbour was built in eighteen ninety and has been closed since last winter")]})[0]); time.sleep(secs + 1.8)
    h = b.c.tool("_hear", {"do": "heard"})[0]; check("what the Mac plays is understood", "harbour" in h.lower() or "harbor" in h.lower(), h[-200:])
    n = len(b.entries()); b.c.tool("_submit", {"text": "what did he say"}); m = b.sent(n)
    if "LOCKED" in b.c.tool("status")[0]: print("        (not checked: whether it goes along with the next command. The screen is locked, and then Claude is told nothing about it)")
    else: check("and goes along with the next command", "harb" in m.get("heard", "").lower(), m)
    b.rest()
    on(b); b.hear("around", "film"); n = len(b.entries()); b.play(TV, "call now and order two for the price of one", 1.6); check("the television, farther away: nothing", len(b.entries()) == n, (b.plain(n, 0.05), b.hear().heard))
    b.play(ME, "Claude, open the notes"); m = b.plain(n); check("and me, through it", m == "open the notes", m); b.rest()
    b.c.tool("_stop"); b.now(lambda s: not s.mic, 2); s, h = b.c.tool("_hear", {"do": "state"})[0], b.c.tool("_hear", {"do": "heard"})[0]
    check("the emergency stop ends both kinds of hearing at once, and what was heard is forgotten", s.startswith("mic off mac off") and "harb" not in h.lower(), s + h[:80])

def main():
    part = next((a for a in sys.argv[1:] if a in PARTS), None)
    if part is None:
        run = [(p, subprocess.Popen([sys.executable, os.path.abspath(__file__), p], stdout=subprocess.PIPE, text=True)) for p in PARTS]
        for p, r in run: print(f"--- {p}\n{r.communicate()[0]}", end="")
        return max(r.returncode for _, r in run)
    tmp = tempfile.mkdtemp(prefix="c9ear"); sock = os.path.join(tmp, "s.sock")
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_STAGE="off", CLAUDE9_SENSES="ears", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"), C9_STANDIN_LOG=os.path.join(tmp, "log"))
    app = subprocess.Popen([EXE], env=env, stderr=subprocess.PIPE); c = None; t0 = time.time()
    try:
        if not wait_socket(sock, app): print("Claude9 did not start"); return 2
        c = Client(env); c.call("initialize", INIT); time.sleep(0.6)
        b = Sound(c, env); b.tmp = tmp; b.do("wings"); b.hear(); PARTS[part](b)
        check("the app still runs", app.poll() is None)
    finally:
        if c: c.close()
        app.terminate()
        try: app.wait(5)
        except subprocess.TimeoutExpired: app.kill()
    ok = sum(1 for r in results if r[1])
    print(f"{ok} of {len(results)} checks passed in {time.time() - t0:.0f} s")
    return 0 if ok == len(results) else 1

PARTS = {"pauses": pauses, "room": room, "work": work, "mac": mac}
if __name__ == "__main__": sys.exit(main())
