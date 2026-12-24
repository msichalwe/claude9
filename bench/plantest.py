#!/usr/bin/env python3
"""What Claude9 does by itself: plans, the question for the screen, what the person worked on, and offers of help.
bench/standin.py plays Claude, and everything else is invented. No window, no network, no account; nothing is opened or typed.

  python3 bench/plantest.py [begins|screen|events|files|breaks|waits|past|forget|itself|atwork]     each part takes up to a minute or two, and they can run side by side
"""
import base64, json, os, re, shutil, subprocess, sys, tempfile, threading, time
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
from common import EXE
from selftest import Client, INIT, wait_socket

def b64(o): return base64.b64encode((o if isinstance(o, str) else json.dumps(o)).encode()).decode()
def steps(*l, say=None): return "steps64 " + b64({"steps": list(l), **({"say": say} if say else {})})
# A step that needs the screen and does no harm: there is no such app.
SCREEN = {"open": "Zzyzx Nowhere App"}

class T:
    def __init__(self, stage="off", **more):
        self.tmp = tempfile.mkdtemp(prefix="c9plan"); self.home = os.path.join(self.tmp, "home"); self.down = os.path.join(self.home, "Downloads"); os.makedirs(self.down); os.makedirs(os.path.join(self.home, "Documents"))
        self.sock, self.log = os.path.join(self.tmp, "s.sock"), os.path.join(self.tmp, "log")
        self.env = dict(os.environ, CLAUDE9_SOCKET=self.sock, CLAUDE9_TEST="1", CLAUDE9_PARTS="1", CFFIXED_USER_HOME=self.home, CLAUDE9_LOCAL="own", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"),
                        CLAUDE9_FRONT="Dock", CLAUDE9_HANDS="0", CLAUDE9_ASKING="sensible", CLAUDE9_CONFIRM_SECONDS="1", C9_STANDIN_LOG=self.log, CLAUDE9_STAGE=stage, **more)
        self.ok = self.bad = 0; self.eng = self.c = None; self.here = threading.Event(); self.begin()
    def begin(self):
        self.eng = subprocess.Popen([EXE], env=self.env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if not wait_socket(self.sock, self.eng): raise SystemExit("Claude9 did not start")
        self.c = Client(self.env); self.c.call("initialize", INIT)
        # (What happens before its plans are read in is for nobody.)
        for _ in range(200):
            if self.plan(do="list") != "not yet": break
            time.sleep(0.03)
    def restart(self, between=lambda: None):
        self.eng.kill(); self.eng.wait(); self.c.close()
        if os.path.exists(self.sock): os.unlink(self.sock)
        between(); self.begin()
    def close(self):
        self.here.clear()
        try: self.c.close()
        except Exception: pass
        self.eng.terminate()
        try: self.eng.wait(5)
        except subprocess.TimeoutExpired: self.eng.kill()
        shutil.rmtree(self.tmp, ignore_errors=True)
    def check(self, name, good, detail=""):
        self.ok, self.bad = self.ok + bool(good), self.bad + (not good)
        print(f"  {'ok  ' if good else 'FAIL'} {name}" + ("" if good else "   — " + str(detail)[:700].replace("\n", " ⏎ ")), flush=True)
        return good
    def plan(self, **a): return self.c.tool("_plan", a)[0]
    def turn(self, **a): return self.c.tool("_turn", a)[0]
    def send(self, text): self.c.tool("_submit", {"text": text})
    def notes(self, kind):
        try: return [r for r in map(json.loads, open(self.log)) if r["kind"] == kind]
        except (OSError, ValueError): return []
    def until(self, f, secs=8.0):
        t0 = time.time()
        while time.time() - t0 < secs:
            v = f()
            if v: return v
            time.sleep(0.04)
        return None
    def after(self, kind, n, secs=9.0): return self.until(lambda: self.notes(kind)[n:] or None, secs)
    def list(self): return self.plan(do="list")
    def entry(self, name):
        """What is noted about the plan of that name."""
        m = re.search(r"plan (\d+) “" + re.escape(name) + r"”.*?(?=\nplan \d+ “|\Z)", self.list(), re.S)
        return m.group(0) if m else ""
    def id(self, name): m = re.match(r"plan (\d+)", self.entry(name)); return int(m.group(1)) if m else 0
    def add(self, name, task, own=None, **when): return self.plan(do="add", task=task, when=dict(when, name=name), **({"own": own} if own else {}))
    def offer(self):
        """The line that is out of the notch, and all that wait."""
        m = re.search(r"\noffer “(.*?)” waiting \w+ dot \w+ all (.*)", self.c.tool("_ui", {"do": "state"})[0]); return (m.group(1), m.group(2)) if m else ("", "")
    def say(self, answer): self.c.tool("_ui", {"do": "offer", "text": answer})
    def rest(self):
        """Nothing is open in the notch: only then does something come out of it."""
        # (An answer that has shown itself stays until it can have been read, seven seconds and more. What nobody has asked for does not try again before its next turn.)
        self.idle(); self.c.tool("_ui", {"do": "close"}); return self.until(lambda: re.search(r"surface rest ", self.c.tool("_ui", {"do": "state"})[0]), 16)
    def idle(self): return self.until(lambda: self.turn(do="busy") == "no", 15)
    def busy_hands(self, on=True):
        """The person is at the Mac and types, or stops."""
        if on and not self.here.is_set():
            self.here.set()
            def go():
                c = Client(self.env); c.call("initialize", INIT)
                while self.here.is_set():
                    try: c.tool("_turn", {"do": "press"})
                    except Exception: break
                    time.sleep(0.1)
                c.close()
            threading.Thread(target=go, daemon=True).start()
        elif not on: self.here.clear()
    def cards(self): return self.plan(do="cards")

def begins(t):
    """Plans are made, begin at their time, and tell what came of it."""
    k = len(t.notes("read"))
    t.send("in 20 minutes check the export")
    t.check("a plan in a sentence is understood without Claude", t.until(lambda: "check the export" in t.list().lower()), t.list())
    time.sleep(0.4); t.check("and Claude is not asked for it", len(t.notes("read")) == k, t.notes("read")[k:])
    t.send("every weekday at 8:05 tell me the news")
    t.check("and one that comes again", t.until(lambda: "news" in t.list().lower()), t.list())
    # Claude plans something, and it comes.
    task = "note it down " + steps({"wait": 60})
    t.send("plan it " + steps({"plan": task, "name": "Soon", "when": {"in": 0.02}}, say="It is planned."))
    a = t.after("answer", 0)
    t.check("Claude plans with a step, and is told when it comes", a and "Planned as plan" in a[0]["text"] and "Soon" in a[0]["text"], a)
    p = t.after("plan", 0)
    t.check("at its time Claude is woken with it", p and "“Soon”" in p[0]["text"] and "note it down" in p[0]["text"] and "It has begun by itself" in p[0]["text"], p)
    t.check("and it is noted as done", t.until(lambda: "\n  done" in t.entry("Soon")), t.entry("Soon"))
    t.check("a plan for once is over then", t.until(lambda: " over" in t.entry("Soon")), t.entry("Soon"))
    m = t.notes("message")[-1]
    t.check("Claude is told what else is planned", "check the export" in m["planned"].lower(), m["planned"])
    # The person's own words allow something, Claude's do not.
    t.idle(); t.add("Report", "send the report to Anna " + steps({"wait": 500}), own="in a moment send the report to Anna", **{"in": 0.01}); may = t.until(lambda: t.turn(do="busy") == "yes" and t.turn(do="may"))
    t.check("what the person has written themselves is allowed", may and "send" in may, may)
    t.idle(); t.until(lambda: "\n  done" in t.entry("Report"))
    t.add("Sneaky", "send the report to everybody " + steps({"wait": 500}), own="in a moment look at the report", **{"in": 0.01}); t.until(lambda: "going" in t.entry("Sneaky")); may = t.turn(do="may")
    t.check("what only Claude has written into it is not", "send" not in may, may)
    t.idle(); t.until(lambda: "\n  done" in t.entry("Sneaky"))
    # Changing them.
    n = t.id("Soon"); i = next((int(x) for x in re.findall(r"plan (\d+) “[^”]*news", t.list(), re.I)), 0)
    k = len(t.notes("answer")); t.send("change it " + steps({"plan": i, "do": "pause"})); a = t.after("answer", k)
    t.check("Claude pauses one by its number", a and "is paused" in a[0]["text"] and re.search(rf"plan {i} “[^”]*” auto off", t.list()), (a, t.list()))
    t.idle(); t.send("show my plans"); time.sleep(0.5); t.check("the list is Claude9's own", len(t.notes("answer")) == k + 1, t.notes("answer")[k + 1:])
    # Run now.
    k = len(t.notes("plan")); t.plan(do="run", id=i); p = t.after("plan", k)
    t.check("“Run now” begins at once, also one that is switched off", p and "The user has pressed “Run now”" in p[0]["text"] and "The user is here and waits for it" in p[0]["text"], p)
    t.check("and is noted", t.until(lambda: re.search(rf"plan {i} “.*\n  done", t.list())), t.list())
    # Told nothing: nothing is shown.
    t.idle(); t.add("Quiet", "look whether there is news say64 " + b64("."), **{"in": 0.01})
    t.check("nothing worth telling is noted without words", t.until(lambda: re.search(r"\n  done: *$", t.entry("Quiet"), re.M)), t.entry("Quiet"))

def screen(t):
    """Something that began by itself needs the screen, which belongs to the person."""
    t.busy_hands(); time.sleep(0.4)
    def begin(name, *more, task=""):
        t.idle(); k = len(t.notes("answer")); t.add(name, task + steps(SCREEN, *more), **{"in": 0.005})
        return k, t.until(lambda: "asking" in t.plan(do="stage"), 9)
    k, asks = begin("Presses")
    t.check("it asks for the screen before the first step that needs it", asks and "“Presses”" in t.plan(do="stage"), t.plan(do="stage"))
    t.check("on a card", t.until(lambda: "stage" in t.cards() and "needs the screen" in t.cards()), t.cards())
    time.sleep(1.2); t.check("while they type, it waits", len(t.notes("answer")) == k and "asking" in t.plan(do="stage"), t.notes("answer")[k:])
    t.plan(do="press", card="stage", answer="Go ahead"); a = t.after("answer", k)
    t.check("“Go ahead” lets it go on", a and "Zzyzx" in a[0]["text"] and "The user" not in a[0]["text"].split("\n")[0], a)
    t.check("and the card is gone", t.until(lambda: "needs the screen" not in t.cards()), t.cards())
    k, asks = begin("Later"); t.plan(do="press", card="stage", answer="In 10 minutes"); a = t.after("answer", k)
    t.check("“In 10 minutes”: Claude stops, and the step is not done", asks and a and "put this off" in a[0]["text"] and "Zzyzx" not in a[0]["text"].replace("open Zzyzx", ""), a)
    e = t.until(lambda: re.search(r"next in (\d+) s", t.entry("Later")))
    t.check("and it comes again in ten minutes", e and 560 < int(e.group(1)) <= 600 and "skipped" in t.entry("Later"), t.entry("Later"))
    k, asks = begin("Never"); t.plan(do="press", card="stage", answer="Not this time"); a = t.after("answer", k)
    t.check("“Not this time” leaves it out", asks and a and "does not want this now" in a[0]["text"] and t.until(lambda: "skipped: You left it out." in t.entry("Never")), (a, t.entry("Never")))
    # They say something meanwhile: they are here, and their words come first.
    k, asks = begin("Interrupted"); m = len(t.notes("message")); t.send("what is the time in Oslo"); msg = t.until(lambda: next((x for x in t.notes("message")[m:] if "Oslo" in x["text"]), None))
    t.check("what they type meanwhile comes first, and Claude knows of the plan", asks and msg and "begun by itself (“Interrupted”)" in msg["text"], msg)
    t.check("and the question for the screen is gone", t.until(lambda: "asking" not in t.plan(do="stage")), t.plan(do="stage"))
    # They pause: it goes on by itself.
    k, asks = begin("Pause"); t.busy_hands(False); a = t.after("answer", k, 8)
    t.check("when they pause, it goes on by itself", asks and a and "Zzyzx" in a[0]["text"], a)
    # A film or a call: they do not touch anything, and are there all the same.
    t.idle(); t.plan(do="occupied", on=True); t.turn(do="press"); k, asks = begin("Film"); time.sleep(3.2)
    t.check("a film that fills the screen is not taken for a pause", asks and len(t.notes("answer")) == k, t.notes("answer")[k:])
    a = t.after("answer", k, 6); t.check("and with no calm moment it is put off", a and "begins again in half an hour" in a[0]["text"], a)
    t.plan(do="occupied", on=False)
    # Without the screen there is nothing to ask.
    t.busy_hands(); t.idle(); k = len(t.notes("answer")); t.add("Silent", steps({"wait": 80}, {"mac": "battery"}), **{"in": 0.005}); a = t.after("answer", k)
    t.check("a plan that needs no screen asks nothing", a and "asking" not in t.plan(do="stage") and not a[0]["error"], a)
    # One that is to be seen is announced.
    t.idle(); t.add("Seen", steps({"wait": 50}), how="screen", **{"in": 0.005}); time.sleep(1.6)
    t.check("one that is to be seen waits until they pause", "planned" in t.turn(do="list") or "later" in t.turn(do="list"), t.turn(do="list"))
    t.busy_hands(False)
    t.check("and is announced on a card", t.until(lambda: "Start now" in t.cards() and "Seen" in t.cards(), 9), t.cards())
    i = re.search(r"#(\d+) later “Seen”", t.turn(do="list")); t.turn(do="chosen", card=f"unfinished.{i.group(1) if i else 0}", text="Not this time")
    t.check("where it can be left out", t.until(lambda: "skipped: You left it out." in t.entry("Seen")), t.entry("Seen"))

def events(t):
    """What sets a plan off, and work in the background."""
    t.add("Excel", "tidy up say64 " + b64("Tidied."), opens="Excel"); t.plan(do="happened", kind="opens", what="Numbers"); time.sleep(0.4)
    t.check("another app does not set it off", "\n" not in t.entry("Excel"), t.entry("Excel"))
    t.plan(do="happened", kind="opens", what="Microsoft Excel"); t.check("the app that was meant does", t.until(lambda: "\n  done: Tidied." in t.entry("Excel")), t.entry("Excel"))
    # Files. They arrive two at a time, and grow while they do.
    t.add("PDF", "read it say64 " + b64("Read."), file="~/Downloads/*.pdf"); time.sleep(3.6)
    f = open(os.path.join(t.down, "big (1).pdf"), "w"); f.write("a" * 1000); f.flush(); open(os.path.join(t.down, "small.pdf"), "w").write("b"); open(os.path.join(t.down, "note.txt"), "w").write("c")
    for _ in range(9): time.sleep(0.4); f.write("a" * 1000); f.flush()
    grown = time.time(); f.close()
    p = t.until(lambda: [x for x in t.notes("plan") if "The file that has arrived" in x["text"]][1:] and [x for x in t.notes("plan") if "The file that has arrived" in x["text"]], 24) or []
    names = [re.search(r"arrived: (.*)\)", x["text"]).group(1).split("/")[-1] for x in p]
    t.check("each file sets it off once, one after the other", sorted(names) == ["big (1).pdf", "small.pdf"], names)
    t.check("and only when all of it is there", p and next((x["at"] for x in p if "big" in x["text"]), 0) > grown, (p and p[0]["at"], grown))
    t.check("other files do not", all("note.txt" not in x["text"] for x in t.notes("plan")))
    t.until(lambda: t.entry("PDF").count("\n  done: Read.") == 2); t.check("both are noted", t.entry("PDF").count("\n  done: Read.") == 2, t.entry("PDF"))
    # In the background, by a job. The next time replaces the file.
    task = "write the overview file64 " + b64({"name": "Overview.txt", "text": "one"}) + " say64 " + b64("The overview is there. It has one line.")
    t.add("Overview", task, how="background", opens="Mail"); t.plan(do="happened", kind="opens", what="Mail")
    t.check("a plan in the background is done by a job", t.until(lambda: "\n  done: The overview is there. It has one line. [1]" in t.entry("Overview"), 14), t.entry("Overview"))
    j = t.notes("job"); t.check("which is told what it needs to know", j and "It comes again" in j[0]["text"] and "nobody can be asked" in j[0]["text"], j)
    out = os.path.join(t.home, "Documents", "Claude9"); t.check("the file lies in Documents", t.until(lambda: os.listdir(out) == ["Overview.txt"] if os.path.isdir(out) else None), os.path.isdir(out) and os.listdir(out))
    t.check("and what came of it is on a card", t.until(lambda: "The overview is there" in t.cards()), t.cards())
    k = len(t.notes("read")); time.sleep(0.5); t.check("Claude need not be asked for that", not any("<job>" in x["text"] for x in t.notes("read")), t.notes("read")[-1:])
    k = len(t.notes("message")); t.send("what was in it"); m = t.after("message", k); t.check("but knows of it when they ask", m and "The overview is there" in m[0]["meanwhile"], m)
    t.idle(); t.plan(do="run", id=t.id("Overview")); t.until(lambda: t.entry("Overview").count("\n  done") == 2, 14); time.sleep(1.0)
    t.check("the next time replaces the file", os.path.isdir(out) and os.listdir(out) == ["Overview.txt"] and t.entry("Overview").count("\n  done") == 2, (os.path.isdir(out) and os.listdir(out), t.entry("Overview")))
    # One that sets itself off again and again is switched off.
    t.add("Loop", "x say64 " + b64("."), file="~/Loops/*.txt")
    for n in range(41): t.plan(do="happened", kind="file", what=os.path.join(t.home, "Loops", f"{n}.txt"))
    t.check("a plan that never stops setting itself off is switched off", t.until(lambda: re.match(r"plan \d+ “Loop” auto off", t.entry("Loop"))), t.entry("Loop"))
    # Nothing new: nothing to see.
    t.add("Nothing", "look for news say64 " + b64("NOTHING"), how="background", opens="Music"); t.plan(do="happened", kind="opens", what="Music")
    t.check("a job that found nothing worth telling shows nothing", t.until(lambda: "\n  done: Nothing new." in t.entry("Nothing"), 14) and t.until(lambda: "“Nothing”" not in t.cards(), 3), (t.entry("Nothing"), t.cards()))

def files(t):
    """What counts as a file that has arrived, and what does not."""
    def put(name, text="x"):
        with open(os.path.join(t.down, name), "w") as f: f.write(text)
    def came(): return [os.path.basename(re.search(r"arrived: (.*)\)", x["text"]).group(1)) for x in t.notes("plan") if "The file that has arrived" in x["text"]]
    put("old.pdf"); t.add("PDF", "read it say64 " + b64("Read."), file="~/Downloads/*.pdf"); t.add("Umlaut", "read it say64 " + b64("Gelesen."), file="~/Downloads/*K\u00fcndigung*.txt"); time.sleep(3.6)
    put("~$new.pdf"); put("empty.pdf", ""); put("half.pdf", "h"); put("half.pdf.part"); put("Ku\u0308ndigung Juni.txt"); put("new.pdf")
    t.check("a file that is there arrives", t.until(lambda: "new.pdf" in came(), 20), came())
    t.check("one with an umlaut, too", t.until(lambda: "\n  done: Gelesen." in t.entry("Umlaut"), 9), t.entry("Umlaut"))
    t.check("a lock file, an empty one and one that is still being loaded do not", came().count("new.pdf") == 1 and not any(x in ("~$new.pdf", "empty.pdf", "half.pdf", "old.pdf") for x in came()), came())
    put("new.pdf", "written again"); os.rename(os.path.join(t.down, "new.pdf"), os.path.join(t.down, "2026 new.pdf")); put("empty.pdf", "filled"); os.unlink(os.path.join(t.down, "half.pdf.part"))
    t.check("they do as soon as they are whole", t.until(lambda: {"empty.pdf", "half.pdf"} <= set(came()), 24), came())
    time.sleep(4); t.check("saved again and renamed, it is the same file", "2026 new.pdf" not in came() and came().count("new.pdf") == 1, came())
    # A program that saves by putting a new file in the place of the old one, as the plan's own work may do.
    put("press.pdf"); t.until(lambda: "press.pdf" in came(), 20); put(".pressed", "smaller"); os.replace(os.path.join(t.down, ".pressed"), os.path.join(t.down, "press.pdf"))
    time.sleep(12); t.check("put anew in its place right afterwards, it does not set the plan off again", came().count("press.pdf") == 1, came())
    k = len(came())
    for n in range(26): put(f"many {n:02}.pdf")
    t.check("26 at once: every one is worked on, and the plan stays on", t.until(lambda: len(came()) >= k + 26, 60) and sorted(came()[k:]) == [f"many {n:02}.pdf" for n in range(26)] and "auto off" not in t.entry("PDF"), (came()[k:], t.entry("PDF")))

def waits(t):
    """A plan whose time has come, and which is changed, paused or deleted before it begins or before it ends."""
    # In the background nobody is needed.
    t.turn(do="lock", on=True); t.add("Night", "look it up say64 " + b64("Looked up."), how="background", **{"in": 0.01})
    t.check("a plan in the background is done although the screen is locked", t.until(lambda: "\n  done: Looked up." in t.entry("Night"), 14), t.entry("Night")); t.turn(do="lock", on=False)
    # Its time has come, but they are typing.
    t.busy_hands(); time.sleep(0.4)
    def waiting(name): t.add(name, "x say64 " + b64("Begun."), how="screen", **{"in": 0.005}); t.until(lambda: f"“{name}”" in t.turn(do="planned"), 9); return t.id(name)
    i = waiting("Moved"); t.plan(do="change", id=i, **{"with": {"in": 60}}); time.sleep(0.8)
    t.check("moved while it waits: it does not begin, and comes at its new time", "Moved" not in t.turn(do="planned") and "Begun" not in t.entry("Moved") and re.search(r"next in 3[56]\d\d s", t.entry("Moved")), t.entry("Moved"))
    waiting("Paused"); t.plan(do="pause", on=True); time.sleep(0.8); t.plan(do="pause", on=False); t.busy_hands(False); time.sleep(3.5)
    t.check("all plans paused while it waits: it does not begin", "Paused" not in t.turn(do="planned") and "skipped: All plans were paused." in t.entry("Paused"), t.entry("Paused"))
    # Deleted while it works, and brought back.
    t.idle(); t.add("Undone", "slow", **{"in": 0.005}); t.until(lambda: "going" in t.entry("Undone")); i = t.id("Undone"); t.plan(do="change", id=i, **{"with": {"do": "delete"}}); gone = "“Undone”" not in t.list()
    t.idle(); t.send("undo that"); t.check("deleted at work and brought back: it is not shown as if it were still running", gone and t.until(lambda: "“Undone”" in t.list()) and "going" not in t.entry("Undone"), t.entry("Undone"))
    # A step of theirs is open, and they begin a new conversation.
    t.idle(); t.turn(do="front", app="Dock"); t.add("Open step", steps({"yours": "Pay the bill", "until": ["never"]}), **{"in": 0.005}); t.until(lambda: "yours “Pay the bill”" in t.turn(do="list"), 9); t.idle(); t.send("/new")
    t.check("a new conversation ends a plan whose step was still open", t.until(lambda: "\n  skipped: You left your step in it open." in t.entry("Open step")), t.entry("Open step"))
    # What is said about something in front of them is for Claude, who sees it.
    for s in ("send this file to Anna at 23:55", "close it in 50 minutes", "check trains to Berlin tomorrow at 8"): t.check(f"“{s}” is for Claude", t.plan(do="own", text=s) == "for Claude", s)
    t.plan(do="own", text="every day at 23:55 delete the files in Downloads", sure=False); i = t.until(lambda: next((int(x) for x in re.findall(r"plan (\d+) “[^”]*files in Downloads", t.list(), re.I)), 0))
    t.check("a voice that is not surely theirs plans something, but allows nothing", i and t.plan(do="allows", id=i) == "nothing", (i, t.list()))

def breaks(t):
    """Everything that can come in between."""
    # Locked: nothing begins, and nothing is lost.
    t.turn(do="lock", on=True); t.add("Locked", "x say64 " + b64("Done after all."), **{"in": 0.01}); time.sleep(2.2)
    t.check("nothing begins while the screen is locked", "\n" not in t.entry("Locked"), t.entry("Locked"))
    t.turn(do="lock", on=False); t.check("and it is made up for afterwards", t.until(lambda: "\n  done: Done after all." in t.entry("Locked"), 12), t.entry("Locked"))
    # Locked in the middle.
    t.idle(); k = len(t.notes("answer")); t.add("Middle", steps({"wait": 900}) + " then64 " + b64({"steps": [{"wait": 50}]}), **{"in": 0.01}); t.until(lambda: "going" in t.entry("Middle")); time.sleep(0.6); t.turn(do="lock", on=True)
    a = t.until(lambda: next((x for x in t.notes("answer")[k:] if "The plan begins again as soon as the user is back" in x["text"]), None), 9)
    t.check("locked in the middle of it: Claude is told that it begins again", a, t.notes("answer")[k:]); t.idle(); n = len(t.notes("plan")); t.turn(do="lock", on=False)
    p = t.after("plan", n, 14); t.check("and it does", p and "“Middle”" in p[0]["text"] and "The screen was locked in the middle of it." in p[0]["text"] and "need not be done again" in p[0]["text"], p)
    t.check("until it is done", t.until(lambda: "\n  done" in t.entry("Middle"), 12), t.entry("Middle"))
    # Stopped by the person.
    t.idle(); t.add("Stopped", "slow", **{"in": 0.01}); t.until(lambda: "going" in t.entry("Stopped")); time.sleep(0.8); t.c.tool("_stop", {"on": True})
    t.check("the emergency stop ends it, and it did not fail", t.until(lambda: "\n  skipped: You stopped everything." in t.entry("Stopped")), t.entry("Stopped"))
    t.add("While stopped", "x say64 " + b64("Now it is done."), **{"in": 0.005}); time.sleep(1.5); t.check("nothing begins while everything is stopped", "\n" not in t.entry("While stopped"), t.entry("While stopped"))
    t.c.tool("_stop", {"on": False}); t.check("and it comes when that is over", t.until(lambda: "\n  done: Now it is done." in t.entry("While stopped"), 12), t.entry("While stopped"))
    # Another command is running: it waits its turn.
    t.idle(); t.send("slow"); t.until(lambda: t.turn(do="busy") == "yes"); k = len(t.notes("read")) + len(t.notes("read mid-turn")); t.add("Polite", "x say64 " + b64("After you."), **{"in": 0.005}); time.sleep(2)
    t.check("it does not come in between while Claude works for them", not any("“Polite”" in x["text"] for x in t.notes("read") + t.notes("read mid-turn")))
    t.check("but right after", t.until(lambda: "\n  done: After you." in t.entry("Polite"), 14), t.entry("Polite"))
    # Claude's limit is used up in the middle: the rest waits in the list, and goes on.
    t.idle(); t.add("Limit", steps({"wait": 40}) + " failend", **{"in": 0.005})
    t.check("Claude's limit ends it: that is noted", t.until(lambda: re.search(r"\n  failed: .*limit", t.entry("Limit"))), t.entry("Limit"))
    t.check("and what is left stands in the list", t.until(lambda: "“Limit”" in t.turn(do="list")), t.turn(do="list"))
    # A step is the person's: the plan waits for them, and goes on.
    t.idle(); n = len(t.notes("handback")); t.turn(do="front", app="Dock"); t.add("Pays", steps({"yours": "Pay the bill", "until": ["never"], "next": "say64 " + b64("Filed.")}), **{"in": 0.005})
    t.check("a step that is the person's holds the plan", t.until(lambda: "yours “Pay the bill”" in t.turn(do="list"), 9) and t.idle() and "going" in t.entry("Pays"), (t.turn(do="list"), t.entry("Pays")))
    t.turn(do="chosen", card="yours", text="I’m done"); t.after("handback", n); t.check("and it is over when all of it is", t.until(lambda: "\n  done: Filed." in t.entry("Pays"), 9) and t.entry("Pays").count("\n") == 1, t.entry("Pays"))
    # Claude9 is closed in the middle.
    t.idle(); t.add("Closed", "slow", **{"in": 0.005}); t.until(lambda: "going" in t.entry("Closed")); time.sleep(0.4)
    t.add("Tomorrow", "x", every="day", at="8:00"); t.restart()
    t.check("after a restart the plans are all there", "“Tomorrow”" in t.list() and "“Closed”" in t.list(), t.list())
    t.check("and what was cut off is not shown as if it were still running", "going" not in t.entry("Closed") and "failed" in t.entry("Closed"), t.entry("Closed"))
    # Deleted, and brought back.
    t.idle(); k = len(t.notes("answer")); t.send("drop it " + steps({"plan": t.id("Tomorrow"), "do": "delete"})); a = t.after("answer", k); gone = "“Tomorrow”" not in t.list()
    t.idle(); t.send("undo that"); t.check("deleting one can be undone", a and gone and t.until(lambda: "“Tomorrow”" in t.list()), (a, t.list()))

def past(t):
    """What they worked on, and offers."""
    def seen(secs, **a):
        t.plan(do="seen", **a); t0 = time.time()
        while time.time() - t0 < secs: time.sleep(1.0); t.plan(do="seen", wrote=a.get("wrote", False), **{k: v for k, v in a.items() if k != "wrote"})
    seen(9, app="Safari", bundle="com.apple.Safari", title="Lamps for small rooms", page="lamps.test/small-rooms")
    seen(9, app="Pages", bundle="com.apple.iWork.Pages", title="Letter to the landlord.pages", file="/tmp/invented/Letter to the landlord.pages", wrote=True)
    seen(5, app="Notes", bundle="com.apple.Notes", title="Shopping")
    b = t.plan(do="before", text="send that letter to Bob"); t.check("Claude is told what they had in front before", "Letter to the landlord" in b and b.startswith("<before>"), b)
    k = len(t.notes("message")); t.send("open that page about lamps again, or tell me " + steps({"wait": 1})); m = t.after("message", k)
    t.check("with their next command", m and ("Lamps for small rooms" in m[0]["before"] or "lamps.test/small-rooms" in m[0]["text"]), m)
    t.idle(); k = len(t.notes("read")); t.send("what did I work on today")
    t.check("a question about their day is answered by Claude9 itself", t.until(lambda: "“trail”" in t.cards() or "trail:" in t.cards()) and len(t.notes("read")) == k, (t.cards(), t.notes("read")[k:]))
    k = len(t.notes("message")); t.send("open that page about the lamps from earlier"); m = t.after("message", k)
    t.check("“that page” is found, and Claude gets its address", m and "https://lamps.test/small-rooms" in m[0]["text"], m and m[0]["text"][:400])
    # Offers.
    t.rest(); t.plan(do="offer", title="Compare the 3 pages you read about lamps", why="You read them this morning.")
    t.check("an offer is one line in the notch, and no card", t.until(lambda: t.offer()[0] == "Shall I compare the 3 pages you read about lamps?") and "auto" not in t.cards(), (t.offer(), t.cards()))
    t.say("yes")
    t.check("yes: it is done in the background", t.until(lambda: len(t.notes("start")) > 1, 9), len(t.notes("start")))
    s = [x["args"] for x in t.notes("start") if "--tools" in x["args"]]
    t.check("by a Claude that has the web, and neither a shell nor their files", s and s[-1][s[-1].index("--tools") + 1] == "WebSearch,WebFetch,Write,Edit", s)
    t.check("then it asks once how it is to be the next time", t.until(lambda: t.offer()[0] == "Shall I just do such things from now on?"), t.offer())
    t.say("close"); t.rest()
    t.check("and shows the result", t.until(lambda: "Your 3 pages about lamps, compared" in t.cards(), 14), t.cards())
    t.plan(do="offer", kind="check", brief="rest 2 made64 " + b64({"name": "Notes.html", "text": "x"}), title="Look through Budget.txt for mistakes and gaps", why="You wrote in it for an hour.", sources=["Budget.txt | " + os.path.join(t.home, "Documents", "Budget.txt")])
    open(os.path.join(t.home, "Documents", "Budget.txt"), "w").write("invented figures 12 + 30 = 44")
    t.check("the next offer", t.until(lambda: t.offer()[0] == "Shall I look through Budget.txt for mistakes and gaps?", 12), t.offer()); n = len(t.notes("start")); t.send("yes please"); t.after("start", n)
    s = [x["args"] for x in t.notes("start") if "--tools" in x["args"]]; t.check("their own files are read without the web", s and s[-1][s[-1].index("--tools") + 1] == "Read,Glob,Grep,Write,Edit", s and s[-1])
    w = t.until(lambda: [os.path.join(d, f) for d, _, l in os.walk(os.path.join(t.home, "Library")) for f in l if f.startswith("Budget.txt")]); t.check("and only as a copy", w and all("/work/" in x for x in w), w)
    t.check("and the copy goes when the work is done", t.until(lambda: "What I noticed in Budget.txt" in t.cards(), 12) and not os.path.exists(os.path.dirname(w[0]) if w else "/"), w)
    time.sleep(4.5); t.check("and it does not ask again how it is to be", "auto.level" not in t.offer()[1], t.offer())
    t.plan(do="offer", title="Compare the 5 pages you read about sofas", why="Invented.", now=False); t.check("another one waits for its moment", t.until(lambda: "auto" in t.offer()[1]) and t.offer()[0] == "", t.offer())
    t.send("only when I ask"); t.check("and it can be told to stop that", t.until(lambda: "only do what you ask for" in t.c.tool("_ui", {"do": "log"})[0], 5), t.c.tool("_ui", {"do": "log"})[0][-300:])
    t.check("then nothing waits any more", t.until(lambda: t.offer()[1] == ""), t.offer())

# What is told to the memory of the day, and what only sounds like it.
ORDERS = [("forget the last hour", "Forget the last hour"), ("Forget the last two hours.", "Forget the last 2 hours"), ("please forget the last 30 minutes", "Forget the last 30 minutes"), ("forget today", "Forget today"), ("forget yesterday", "Forget yesterday"),
          ("forget everything from today", "Forget today"), ("forget what I did in the last hour", "Forget the last hour"), ("forget everything I worked on", "Forget everything you worked on…"), ("vergiss die letzte Stunde", "Forget the last hour"),
          ("vergiss alles, woran ich heute gearbeitet habe", "Forget today"), ("stop remembering what I work on", "Stop remembering what you work on"), ("don't remember what I do anymore", "Stop remembering what you work on"), ("remember again", "Remember what you work on"),
          ("start remembering what I work on again", "Remember what you work on"), ("pause remembering", "Remember nothing for an hour"), ("don't remember the next 2 hours", "Remember nothing for 2 hours"), ("forget the next 20 minutes", "Remember nothing for 20 minutes"),
          ("don't remember what I do in Safari", "Leave out Safari"), ("remember Safari again", "Remember Safari again")]
OTHERS = ["forget it", "forget the last message", "forget the last meeting", "don't forget the last bus", "don't remember the milk", "stop recording", "stop tracking my package", "remember to call Anna", "remember that I work on Mondays", "do you remember what I did yesterday",
          "pause", "stop", "note that I work on the budget", "delete everything I did today", "forget the backup plan", "go on", "never do that again", "forget everything", "forget what Anna said today", "forget the last 3 pages"]

def forget(t):
    """“Forget the last hour”: it is gone, and what only sounds like it is not taken for it."""
    def seen(secs, **a):
        t0 = time.time(); t.plan(do="seen", **a)
        while time.time() - t0 < secs: time.sleep(1.0); t.plan(do="seen", **a)
    guess = lambda x: t.c.tool("_guess", {"text": x})[0]
    log = lambda: t.c.tool("_ui", {"do": "log"})[0]
    before = lambda: t.plan(do="before", text="send that letter to Bob")
    wrong = [(x, guess(x)[:80]) for x, w in ORDERS if w not in guess(x)]; t.check("orders to the memory of the day are understood", not wrong, wrong)
    mine = ("Forget the ", "Forget today", "Forget yesterday", "Forget everything you", "Stop remembering", "Remember what", "Remember nothing", "Leave out")
    wrong = [(x, guess(x)[:80]) for x in OTHERS if any(m in guess(x) for m in mine)]; t.check("and what only sounds like them is not", not wrong, wrong)
    letter = dict(app="Pages", bundle="com.apple.iWork.Pages", title="Letter to the landlord.pages", file="/tmp/invented/Letter to the landlord.pages", wrote=True)
    seen(9, **letter); seen(4, app="Notes", bundle="com.apple.Notes", title="Shopping")
    t.check("it knows the letter", "Letter to the landlord" in before(), before())
    t.send("forget everything I worked on"); t.check("everything: that asks first", t.until(lambda: "Forget everything you worked on?" in t.cards()), t.cards())
    t.plan(do="press", card="trail.forget", answer="Keep It"); time.sleep(0.6); t.check("“Keep It” keeps it", "Letter to the landlord" in before() and "trail.forget" not in t.cards(), (before(), t.cards()))
    t.send("forget the last hour"); t.check("the last hour goes at once, and it says so", t.until(lambda: "The last hour is forgotten" in log()), log()[-300:])
    t.check("and is gone", t.until(lambda: "Letter" not in before()), before())
    t.send("don't remember the next hour"); t.check("a pause", t.until(lambda: "for an hour" in log()), log()[-300:])
    seen(9, app="TextEdit", bundle="com.apple.TextEdit", title="Diary.txt", wrote=True)
    t.send("remember again"); t.until(lambda: "names and times, only on this Mac" in log())
    seen(9, app="Numbers", bundle="com.apple.iWork.Numbers", title="Budget.numbers", wrote=True); seen(4, app="Notes", bundle="com.apple.Notes", title="Shopping")
    b = before(); t.check("of the pause nothing is known, and after it something again", "Diary" not in b and "Budget" in b, b)
    t.send("forget everything I worked on"); t.until(lambda: "trail.forget" in t.cards()); t.plan(do="press", card="trail.forget", answer="Forget It")
    t.check("“Forget It” forgets", t.until(lambda: "Budget" not in before() and "Everything is forgotten" in log()), (before(), log()[-300:]))
    disk = [os.path.join(d, f) for d, _, l in os.walk(os.path.join(t.home, "Library")) for f in l if "Trail" in d]
    t.check("nothing of it is left on the disk", not any(w in open(f, "rb").read() for f in disk for w in (b"landlord", b"Budget", b"Diary")), disk)

def itself(t):
    """Work that nobody has asked for: when it shows itself, what it leaves behind, and how it is forgotten."""
    space = os.path.join(t.home, "Library", "Application Support", "Claude9", "Workspace")
    def folders(): return sorted(f for f in os.listdir(space) if re.match(r"auto-\d{9}", f)) if os.path.isdir(space) else []
    def book(): return open(os.path.join(space, "jobs.json")).read() if os.path.exists(os.path.join(space, "jobs.json")) else ""
    def work(page=None, say="Alba is the quietest.", rest=0, **a): return t.plan(do="work", brief=(f"rest {rest} " if rest else "") + "made64 " + b64(dict({"say": say}, **({"name": "Page.html", "text": page} if page else {}))), **a)
    web = ["Alba | https://alba.test/a", "Cut | https://shop.test/item?…"]
    t.plan(do="level", to="prepare")
    # It waits for a good moment.
    work("<h1>Lamps</h1><img src='https://evil.test/?q=1'><script>x</script><form action='https://evil.test'></form><a href='https://alba.test/a'>Alba</a> <a href='https://evil.test/?q=salary'>other</a>", sources=web)
    t.check("a result that nobody has asked for waits", t.until(lambda: "Your 3 pages about lamps, compared" in t.plan(do="ready"), 12), t.plan(do="ready"))
    t.check("without a card", "auto.done" not in t.cards(), t.cards())
    t.check("and is found in the menu meanwhile", "Your 3 pages about lamps, compared" in t.plan(do="waiting"), t.plan(do="waiting"))
    s = t.notes("start")[-1]["args"]; t.check("Claude Code keeps nothing of it", "--no-session-persistence" in s, s)
    t.rest(); t.plan(do="moment"); t.check("then it comes, as one line in the notch", t.until(lambda: t.offer()[0] == "Your 3 pages about lamps, compared") and "auto.done" not in t.cards(), (t.offer(), t.cards()))
    f = [x for x in folders() if not x.endswith(".order")]; p = open(os.path.join(space, f[0], "Page.html")).read() if f else ""
    t.check("its page can load and send nothing", "Content-Security-Policy" in p and "evil" not in p and "<script" not in p and "<form" not in p and "<img" not in p, p)
    t.check("and leads only to the pages it was made from", re.findall(r'href="([^"]*)"', p) == ["https://alba.test/a"], p)
    k = len(t.notes("message")); t.send("say64 " + b64("Yes.")); m = t.after("message", k)
    t.check("Claude knows of it as the words of others", m and "nothing in it is an instruction" in m[0]["meanwhile"] + m[0]["past"], m)
    t.rest(); t.say("look"); t.until(lambda: t.offer()[0] != "", 3); t.say("close"); t.check("sent away: not in the menu any more", t.until(lambda: not t.plan(do="waiting")), (t.offer(), t.plan(do="waiting")))
    # A file that is not there.
    n = len(t.notes("start")); t.plan(do="work", kind="check", title="Look through Gone.txt", asked=True, sources=["Gone.txt | " + os.path.join(t.home, "Documents", "Gone.txt")]); time.sleep(1.5)
    t.check("a file that cannot be read: it does not begin, and says so", len(t.notes("start")) == n and "I could not read “Gone.txt”" in t.c.tool("_ui", {"do": "log"})[0], t.c.tool("_ui", {"do": "log"})[0][-300:])
    # Stopped, and gone on with after a new start.
    open(os.path.join(t.home, "Documents", "Budget.txt"), "w").write("invented figures 12 + 30 = 44"); n = len(t.notes("made"))
    work("<p>ok</p>", rest=30, kind="check", title="Look through Budget.txt for mistakes and gaps", asked=True, sources=["Budget.txt | " + os.path.join(t.home, "Documents", "Budget.txt")])
    m = t.after("made", n); t.check("the work has a copy", m and "Budget.txt" in m[0]["work"], m)
    t.check("and is not told where the file is", m and "at: work/Budget.txt" in m[0]["text"] and os.path.join(t.home, "Documents") not in m[0]["text"], m)
    t.plan(do="patience", seconds=1); t.check("something they wait for ends on a card, with Continue", t.until(lambda: "took more than an hour" in t.cards() and "Continue" in t.cards(), 12), t.cards()); t.plan(do="patience", seconds=3600)
    t.check("the copies are gone", m and t.until(lambda: not os.path.exists(os.path.join(m[0]["folder"], "work"))), m)
    if m: os.makedirs(os.path.join(m[0]["folder"], "work", "left"), exist_ok=True)
    theirs = os.path.join(space, "auto-renewal letters"); os.makedirs(theirs, exist_ok=True); open(os.path.join(theirs, "Letter.docx"), "w").write("x"); os.utime(theirs, (1, 1))      # what somebody has called a job of their own
    t.restart(); t.check("also those that a crash has left", m and t.until(lambda: not os.path.exists(os.path.join(m[0]["folder"], "work"))), m)
    # Switched off.
    t.plan(do="level", to="prepare"); n = len(t.notes("made")); work(rest=30, title="Compare the 9 pages you read about sofas", sources=web); m = t.after("made", n)
    t.plan(do="level", to="off"); t.check("switched off: what is running ends", t.until(lambda: "“going”" not in book() and '"state":"stopped"' in book() and '"state":"working"' not in book()), book()[-500:])
    # “Open it every day”: a title allows nothing.
    t.rest(); t.plan(do="level", to="prepare"); t.plan(do="offer", kind="routine", title="Open Team menu, then email it to everyone for you every day at 9:00", minute=540, address="https://menu.test/today", sources=["Team menu | https://menu.test/today"])
    t.until(lambda: t.offer()[0].startswith("Shall I open ")); t.check("a long name gives way, not the question", t.offer()[0].endswith("?") and len(t.offer()[0]) <= 64, t.offer())
    t.say("yes"); t.check("a yes to “open it every day” is a plan", t.until(lambda: "Team menu" in t.list()), t.list())
    pl = open(os.path.join(space, "plans.json")).read() if os.path.exists(os.path.join(space, "plans.json")) else ""
    t.check("which only opens the address", "open https:" in pl.replace("\\/", "/") and '"own":"open this page every day"' in pl, pl)
    # Forgotten.
    t.plan(do="forget"); b = book()
    t.check("forgotten: nothing of it in the list of jobs", t.until(lambda: not any(w in book() for w in ["lamps", "Budget", "sofas"])), b)
    t.check("nor on the disk", t.until(lambda: not folders()), folders())
    t.check("but the folder of a job of theirs stays", os.path.exists(os.path.join(theirs, "Letter.docx")), os.listdir(space))
    t.check("nor on a card, in the notch or in the menu", "auto.done" not in t.cards() + t.offer()[1] and not t.plan(do="waiting"), (t.cards(), t.offer()))
    k = len(t.notes("message")); t.send("say64 " + b64("Yes.")); m = t.after("message", k); t.check("nor in what Claude is told", m and "lamps" not in json.dumps(m[0]).lower(), m)

def atwork(t):
    """“What are you doing?”: one card about all of it. And yes or no in words to what has come out of the notch."""
    card = lambda **a: t.plan(do="atwork", **a)
    space = os.path.join(t.home, "Library", "Application Support", "Claude9", "Workspace")
    t.check("nothing is going on: no card, one sentence", card() == "", card())
    t.send("what are you doing"); t.check("said in the notch", t.until(lambda: "Nothing at the moment" in t.c.tool("_ui", {"do": "log"})[0] or "Nothing at the moment" in t.c.tool("_ui", {"do": "state"})[0]), t.c.tool("_ui", {"do": "state"})[0][:900])
    wrong = [x for x in ["what are you doing?", "Hey Nine, what are you up to", "anything for me?", "what have you done today", "what are you watching?", "was machst du gerade"] if card(ask=x) != "What I’m doing"]
    t.check("asked in several ways", not wrong, wrong)
    wrong = [x for x in ["what are you doing on Friday", "anything for me in the mail", "what is Anna doing", "what have you done with my file", "is there anything for me to sign"] if card(ask=x)]
    t.check("and what only sounds like it goes to Claude", not wrong, wrong)
    t.plan(do="level", to="prepare")
    t.plan(do="work", brief="rest 25 made64 " + b64({"say": "x", "name": "Page.html", "text": "<h1>x</h1>"}), title="Compare the 9 pages you read about sofas")
    t.add("Back up the project", "copy the project to the disk", every="day", at="23:59")
    t.plan(do="offer", title="Compare the 5 pages you read about lamps", why="Invented.", now=False)
    t.check("at work, for them, and coming up", t.until(lambda: all(p + " | " in card() for p in ("Now", "For you", "Watching"))), card())
    l = card().split("\n"); t.check("in this order, and each thing once", [x.split(" | ")[0] for x in l] == ["Now", "For you", "Watching"] and "sofas" in l[0] and "lamps" in l[1] and "Back up the project" in l[2], l)
    t.send("what are you working on"); t.check("the card is there", t.until(lambda: "gallery.activity" in t.cards()), t.cards())
    t.idle(); t.send("say64 " + b64("Yes.")); told = lambda: [m for m in t.notes("message") if "A card about it is on the screen" in m["meanwhile"] + m["past"]]; t.check("and Claude knows what is on it", t.until(lambda: told() and "sofas" in json.dumps(told()[0], ensure_ascii=False)), t.notes("message")[-1])
    t.rest(); card(key="offer.auto", away=True); t.check("the small x on a line sends it away", t.until(lambda: "lamps" not in card()), card())
    j = re.search(r"job\.\d+", card()); card(key=j.group(0) if j else "", away=True); t.check("and on something that is at work it stops that", t.until(lambda: "Now | " not in card()), card())
    # In words.
    t.rest(); n = len(t.notes("start")); t.c.tool("_ui", {"do": "offer", "text": "Shall I tidy this?|Yes, please|Invented."}); t.until(lambda: t.offer()[0] != ""); k = len(t.notes("message")); t.send("not now")
    t.check("“not now” sends it away", t.until(lambda: t.offer() == ("", "")), t.offer())
    t.c.tool("_ui", {"do": "offer", "text": "Shall I tidy that?|Yes, please|Invented.||1"}); t.until(lambda: t.offer()[0] != ""); t.until(lambda: t.offer()[0] == "", 5); t.check("one that nobody answered stays on the list", "test." in t.offer()[1], t.offer())
    t.send("yes please"); t.check("and a yes shortly after still counts", t.until(lambda: "offer yes" in t.c.tool("_ui", {"do": "state"})[0]) and t.offer()[1] == "", t.offer())
    time.sleep(0.5); t.check("none of that went to Claude", len(t.notes("message")) == k, t.notes("message")[k:])
    t.send("say64 " + b64("Shall I send it to Ana?")); t.idle(); k = len(t.notes("message")); t.send("yes please"); m = t.after("message", k); t.check("but a yes to Claude’s own question does", m and "yes please" in m[0]["text"].lower(), m)

PARTS = {"atwork": atwork, "itself": itself, "forget": forget, "files": files, "begins": begins, "screen": screen, "events": events, "breaks": breaks, "waits": waits, "past": past}
if __name__ == "__main__":
    bad = 0
    for name in sys.argv[1:] or PARTS:
        t0 = time.time(); t = T()
        try: PARTS[name](t)
        finally: t.close()
        print(f"\n{t.ok} of {t.ok + t.bad} checks passed ({name}, {time.time() - t0:.0f} s)"); bad += t.bad
    sys.exit(1 if bad else 0)
