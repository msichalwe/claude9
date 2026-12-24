#!/usr/bin/env python3
"""The first launch: Nine asks once, gets to know the person after a yes, says what came of it, and leaves it after a no.
A private copy outside the visible screen, a stand-in for Claude, and a home folder with invented contents.
With names as arguments it runs only these parts: yes no order stop forget trouble. With --pictures <folder> it saves pictures."""
import json, os, re, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, EXE, INIT, check, results, wait_socket
HERE = os.path.dirname(os.path.abspath(__file__))

class Copy:
    """One copy of the app with a home folder of its own. `start` and `quit` can follow each other: what it knows stays."""
    def __init__(self, name):
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix="c9first")); self.home = os.path.join(self.tmp, "home"); self.name = name; self.app = None
        self.how, self.log = os.path.join(self.tmp, "how"), os.path.join(self.tmp, "log")
        p = os.path.join(self.home, ".claude", "projects", "-Users-sam-tidepool"); os.makedirs(os.path.join(p, "memory")); self.says("ok")
        with open(os.path.join(self.home, ".claude", "CLAUDE.md"), "w") as f: f.write("FACT work: I work as a marine biologist\nFACT likes: I like short answers\nFACT tools: I write my code with Swift\n")
        with open(os.path.join(p, "memory", "style.md"), "w") as f: f.write("FACT habits: I test before I ship\nFACT projects: I am building the tide app Tidepool\n")
        with open(os.path.join(p, "a.jsonl"), "w") as f:
            for i, t in enumerate(["make the tide chart smoother", "ship it on friday, looks good", "no, the blue one please"]):
                f.write(json.dumps({"type": "user", "cwd": "/Users/sam/tidepool", "timestamp": time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(time.time() - 86400 * (i + 1))), "message": {"role": "user", "content": t}}, separators=(",", ":")) + "\n")
    def says(self, how): open(self.how, "w").write(how)
    def start(self):
        sock = os.path.join(self.tmp, "s.sock")
        if os.path.exists(sock): os.remove(sock)
        env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_STAGE="off", CLAUDE9_PARTS="1", CLAUDE9_FIRST="1", CLAUDE9_LOCAL="own", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"),
                   CFFIXED_USER_HOME=self.home, CLAUDE9_MIND_HOME=self.home, CLAUDE9_MEMORY=os.path.join(self.tmp, "memory"), C9_STANDIN_LOG=self.log, C9_STANDIN_LEARN=self.how)
        self.app = subprocess.Popen([EXE], env=env, stderr=subprocess.DEVNULL); assert wait_socket(sock, self.app), "Claude9 did not start"
        self.c = Client(env); self.c.call("initialize", INIT); return self
    def quit(self):
        if self.app: self.c.close(); self.app.terminate(); self.app.wait(5); self.app = None
    def first(self, **a): return self.c.tool("_first", a or {"do": "state"})[0]
    def ui(self, what, text=""): return self.c.tool("_ui", {"do": what, "text": text})[0]
    @property
    def offer(self): t = self.ui("state"); return re.search(r"\noffer “(.*?)”", t).group(1) if "surface offer" in t else ""
    @property
    def asked(self): return [r for r in map(json.loads, open(self.log) if os.path.exists(self.log) else []) if r["kind"] == "learned"]
    @property
    def facts(self):
        d = os.path.join(self.tmp, "memory"); return "\n".join(open(os.path.join(d, f), encoding="utf-8").read() for f in sorted(os.listdir(d)) if f.endswith(".md")) if os.path.isdir(d) else ""
    def until(self, test, seconds=8):
        t0 = time.time()
        while time.time() - t0 < seconds:
            if test(): return True
            time.sleep(0.05)
        return False
    def ok(self, what, good, seen=""): check(f"{self.name}: {what}", good, seen)
    def pic(self, name):
        if PICTURES: time.sleep(0.6); self.ui("picture", os.path.join(PICTURES, name + ".png"))
    def send(self, text): self.c.tool("_submit", {"text": text})

def yes(t):
    t.start(); t0 = time.time()
    t.ok("the question comes by itself", t.until(lambda: t.offer.startswith("Shall I get to know you")), t.offer or t.first()); t.ok("within five seconds", time.time() - t0 < 5, round(time.time() - t0, 1)); t.pic("first-1-ask")
    time.sleep(1); t.ok("nothing is read before the yes", not t.asked and "marine" not in t.facts, len(t.asked))
    t.says("slow 1"); t.ui("offer", "yes"); t0 = time.time()
    t.ok("after the yes it reads", t.until(lambda: t.asked), t.first()); t.ok("and the small card shows how far it is", t.until(lambda: "Getting to know you" in t.ui("card", "learn"), 3), t.ui("card", "learn"))
    t.ok("then it says what came of it", t.until(lambda: t.offer.startswith("I know "), 15), t.offer or t.first()); took = time.time() - t0; t.ok(f"in under ten seconds here ({took:.1f} s)", took < 10); t.pic("first-2-know")
    t.ok("the card is gone again", t.until(lambda: t.ui("card", "learn") == "no card", 3), t.ui("card", "learn"))
    t.ok("the facts are kept as plain text", all(w in t.facts for w in ("marine biologist", "short answers", "Tidepool")), t.facts[:300])
    t.ok("what was typed to Claude Code was read too", any("smoother" in r["text"] for r in t.asked), [r["chars"] for r in t.asked])
    t.ui("offer", "yes"); t.ok("“Show me” shows them on a card", t.until(lambda: "marine biologist" in t.ui("card", "memory.facts"), 4), t.ui("card", "memory.facts"))
    n = len(t.asked); s = t.first(); t.ok("it remembers the yes", "yes true" in s and "looks true" in s and "claudecode" in s, s)
    t.quit(); t.says("ok"); t.start(); time.sleep(4); t.ok("after a restart it neither asks nor reads again", not t.offer and len(t.asked) == n and "yes true" in t.first(), (t.offer, len(t.asked) - n))
    t.first(do="later", secs=4000); t.ok("an hour later: a brief every morning?", t.until(lambda: "brief every morning" in t.first() or "plan" in t.first(), 4), t.first())
    t.send("learn me"); t.ok("“learn me” looks again and says so", t.until(lambda: "Nothing new" in t.ui("log") or "I know" in t.ui("log"), 12), t.ui("log")[-300:])

def no(t):
    t.start(); t.until(lambda: t.offer); t.ui("offer", "close"); time.sleep(1); t.ok("the x: gone, and nothing is read", not t.offer and not t.asked and "yes false" in t.first(), t.first())
    t.first(do="later", secs=7200); time.sleep(0.5); t.ok("not again on the same day", "up -" in t.first(), t.first())
    t.first(do="later", secs=93600); t.ok("once more on another day", t.until(lambda: "up ask" in t.first(), 9), t.first())
    t.ui("offer", "bring first.ask"); t.ok("it is the same question", t.until(lambda: t.offer.startswith("Shall I get to know you")), t.offer); t.ui("offer", "close"); time.sleep(0.5)
    for d in range(4): t.first(do="later", secs=93600)
    t.ok("and never after that", "up -" in t.first() and not t.asked, t.first())
    t.quit(); t.start(); time.sleep(3.5); t.ok("not after a restart either", not t.offer and "up -" in t.first(), t.first())
    t.send("learn me"); t.ok("“learn me” still does it", t.until(lambda: "yes true" in t.first(), 4), t.first()); t.ok("and learns", t.until(lambda: "marine biologist" in t.facts, 10), t.first())

def order(t):
    t.start(); t.until(lambda: t.offer); t.send("learn me"); t.ok("“learn me” before an answer: the question goes, and it begins", t.until(lambda: "marine biologist" in t.facts, 12) and "yes true" in t.first() and "looks false" in t.first(), t.first())
    t.ok("it says what came of it", t.until(lambda: t.offer.startswith("I know"), 6), t.offer); t.ui("offer", "close"); t.first(do="later", secs=11000)
    t.ok("and asks later whether it may keep an eye on things", t.until(lambda: "up looks" in t.first(), 4), t.first()); t.ui("offer", "bring first.looks"); t.until(lambda: t.offer); t.pic("first-3-looks"); t.ui("offer", "yes")
    t.ok("a yes to that is kept", t.until(lambda: "looks true" in t.first(), 3), t.first())

def stop(t):
    t.start(); t.until(lambda: t.offer); t.says("slow 6"); t.ui("offer", "yes"); t.until(lambda: t.asked)
    t.send("stop learning"); t0 = time.time(); t.ok("“stop learning” ends it at once", t.until(lambda: t.ui("card", "learn") == "no card" and "at -" in t.first(), 4), (t.ui("card", "learn"), t.first())); t.ok("without asking Claude", not [r for r in map(json.loads, open(t.log)) if r["kind"] == "message"])
    n = len(t.asked); t.says("ok"); t.first(do="later", secs=93600); time.sleep(3.5); t.ok("and nothing begins by itself any more", len(t.asked) == n and "off true" in t.first() and "up -" in t.first(), t.first())
    t.send("learn me"); t.ok("until they say “learn me”", t.until(lambda: "marine biologist" in t.facts, 12), t.first())

def forget(t):
    t.start(); t.until(lambda: t.offer); t.ui("offer", "yes"); t.until(lambda: "marine biologist" in t.facts, 12); t.until(lambda: t.offer.startswith("I know"), 5)
    t.first(do="mac", name="Sam Tester", account="sam", browser="Safari"); t.ok("what the Mac tells everybody is noted", "Sam Tester" in t.facts and "Safari" in t.facts, t.facts[:300])
    t.send("forget everything about me"); t.ok("it asks first", t.until(lambda: "orget everything" in t.ui("card", "memory.forget"), 4), t.ui("card", "memory.forget")); t.ui("choose", "memory.forget|Forget everything")
    t.ok("then everything is gone", t.until(lambda: "marine" not in t.facts and "Tester" not in t.facts, 4), t.facts[:300])
    n = len(t.asked); t.first(do="later", secs=93600); time.sleep(3.5); t.ok("nothing is asked and nothing is read any more", "over true" in t.first() and "up -" in t.first() and len(t.asked) == n, t.first())
    t.quit(); t.start(); time.sleep(3.5); t.ok("not after a restart either", not t.offer and len(t.asked) == n and "Tester" not in t.facts, (t.offer, t.first()))

def trouble(t):
    t.start(); t.first(do="signed", yes=False); t.until(lambda: not t.offer, 2)
    t.says("limit"); t.first(do="signed", yes=True); t.until(lambda: t.offer); t.ui("offer", "yes"); t.ok("the limit is used up: it waits", t.until(lambda: "bad 1" in t.first(), 12), t.first())
    n = len(t.asked); time.sleep(1); t.ok("and does not try again at once", len(t.asked) == n, len(t.asked) - n)
    t.says("ok"); t.first(do="later", secs=4000); t.ok("later it goes on by itself", t.until(lambda: "marine biologist" in t.facts, 12), t.first())
    u = Copy("dead"); ALL.append(u); u.says("dead"); u.start(); u.until(lambda: u.offer); u.ui("offer", "yes"); u.until(lambda: "bad 1" in u.first(), 12)
    for i in range(12): u.first(do="later", secs=29000); u.until(lambda: "at -" in u.first(), 6); time.sleep(0.1)
    u.ok("it never works: ten times, then one word about it", u.until(lambda: "off true" in u.first(), 6) and "could not get further" in u.ui("log"), (u.first(), u.ui("log")[-200:])); u.ok("not more than ten", len({r["pid"] for r in u.asked}) <= 40, len(u.asked))
    v = Copy("locked"); ALL.append(v); v.start(); v.until(lambda: v.offer); v.says("slow 5"); v.ui("offer", "yes"); v.until(lambda: v.asked); v.c.tool("_stop", {"on": True}); time.sleep(1); n = len(v.asked)
    v.ok("the emergency stop ends it", v.until(lambda: "at -" in v.first(), 4), v.first()); v.says("ok"); v.c.tool("_stop", {"on": False}); time.sleep(3.5); v.ok("it does not begin again at once", len(v.asked) == n, len(v.asked) - n)
    v.first(do="later", secs=2000); v.ok("but later", v.until(lambda: "marine biologist" in v.facts, 12), v.first())

PICTURES = None; ALL = []
def main():
    global PICTURES
    a = sys.argv[1:]
    if "--pictures" in a: i = a.index("--pictures"); PICTURES = a[i + 1]; os.makedirs(PICTURES, exist_ok=True); del a[i:i + 2]
    for f in [f for f in (yes, no, order, stop, forget, trouble) if not a or f.__name__ in a]:
        t = Copy(f.__name__); ALL.append(t)
        try: f(t)
        except Exception as e: t.ok("runs to the end", False, repr(e))
        finally:
            for x in ALL: x.quit()
    good = sum(1 for r in results if r[1]); print(f"{good}/{len(results)} passed"); return 0 if good == len(results) else 1

if __name__ == "__main__": sys.exit(main())
