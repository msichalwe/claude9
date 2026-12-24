#!/usr/bin/env python3
"""Spoken back and forth with Claude9: what somebody says goes in as words, on a stage outside the screen.

It listens the whole time, waits for the rest of half a sentence, is told to stop or to change course at any time, and
leaves alone what people say to each other. bench/standin.py plays Claude. No microphone is touched, and nothing is said
aloud. (Real sound, from files: bench/sensetest.py.)

  python3 bench/talktest.py [flow|steer|room|keys|edge|own|offers] [folder for pictures]      each part takes about a minute
"""
import base64, json, os, re, subprocess, sys, tempfile, time
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
from selftest import Client, EXE, INIT, check, results, wait_socket
from chattest import Chat

class Voice(Chat):
    """The box, and somebody who talks to it."""
    def hear(self, what="state", text=""):
        t = self.c.tool("_hear", {"do": what, "text": text})[0]
        m = re.search(r"^mic (\w+) .*? held (\w+) open (\w+) keyboard (\w+) spoken “(.*?)” field “(.*?)”\nsign (\w+) draft “(.*?)” typed “(.*?)” always (\w+) muted (\w+) still (\w+) pause ([\d.]+) because “(.*?)” heard “(.*)”", t, re.S)
        if not m: return t
        self.mic, self.isheld, self.isopen, self.keyboard = (m[i] in ("on", "true") for i in range(1, 5))
        self.aloud, self.field, self.sign, self.said, self.typed = m[5], m[6], m[7], m[8], m[9]
        self.always, self.muted, self.still = (m[i] == "true" for i in range(10, 13)); self.why = m[14]; self.raw = m[15]
        return self
    def now(self, test, seconds=6):
        t0 = time.time()
        while time.time() - t0 < seconds:
            if test(self.hear()): return True
            time.sleep(0.03)
        return False
    def speak(self, text, by="", wait=0.0):
        """A sentence, word by word at the speed of speech, and then quiet."""
        w = text.split(); step = max(1, len(w) // 3)
        for i in range(step, len(w) + step, step): self.hear("words", by + " ".join(w[:i])); time.sleep(0.12)
        self.hear("sentence", by + text)
        if wait: time.sleep(wait)
    @property
    def heard(self): return {k: getattr(self, k) for k in ("mic", "isopen", "keyboard", "field", "sign", "said", "typed", "muted", "still", "why", "raw")}
    def entries(self, kind="message"):
        try: return [m for m in map(json.loads, open(self.env["C9_STANDIN_LOG"])) if m["kind"] == kind]
        except FileNotFoundError: return []
    def sent(self, n, seconds=6):
        t0 = time.time()
        while time.time() - t0 < seconds:
            l = self.entries()
            if len(l) > n: return l[n]
            time.sleep(0.03)
        return {"text": "(nothing was sent)"}
    def rest(self): self.until(lambda s: s.surface not in ("run", "working") and "Thinking" not in s.under, 9); self.now(lambda s: s.sign != "working", 4)

def last(m): return m["text"].split("\n")[-1]
def b64(o): return base64.b64encode((o if isinstance(o, str) else json.dumps(o)).encode()).decode()
idle = lambda s: s.c.tool("_turn", {"do": "busy"})[0].strip() == "no"
def slow(b, by=""):
    """Something that Claude works on for about seven seconds."""
    n = len(b.entries()); b.speak("Claude, play a slow song please", by); b.sent(n); b.now(lambda s: s.sign == "working", 3); time.sleep(0.4); return n + 1

def flow(b, pic):
    b.hear(); check("the microphone is off at the start, and there is no sign", not b.mic and b.sign == "off", b.heard)
    b.hear("listen", "on"); check("switched on, it listens", b.now(lambda s: s.mic and s.sign == "listening", 5), b.heard); pic("30-listening"); time.sleep(2.0)      # (a sentence that began before listening was on is not for Claude9)
    b.hear("words", "open the"); b.hear("words", "open the calendar"); b.hear()
    check("the words are on show while they are said, and the keyboard stays where it is", b.isopen and not b.keyboard and b.field == "Open the calendar", b.heard); b.do("state"); pic("31-words")
    t0 = time.time(); b.hear("sentence", "open the calendar"); b.now(lambda s: s.c.tool("_turn", {"do": "busy"})[0].strip() == "yes", 4); secs = time.time() - t0; m = b.sent(0)      # (the stand-in for Claude may still be starting)
    check("a pause sends it, no name needed right after switching on", last(m) == "Open the calendar" and m.get("spoken") and 0.7 < secs < 1.8, (last(m), round(secs, 2)))
    check("the box goes back into the notch, and it keeps listening", b.now(lambda s: not s.isopen and s.mic, 2), b.heard)
    b.now(lambda s: s.sign == "working", 2); check("the sign says that it works", b.sign == "working" and b.mic, b.heard); pic("32-working"); b.rest()
    check("after the answer it still listens", b.now(lambda s: s.mic and s.sign == "listening", 3), b.heard)
    b.speak("and now make it bigger"); m = b.sent(1); check("so one can just go on, without a name", last(m) == "And now make it bigger", last(m)); b.rest()
    # half a sentence
    n = len(b.entries()); b.speak("OK so now type in the", wait=4.0); b.hear(); b.do("state")
    check("“OK so now type in the” is not sent, even after four seconds", len(b.entries()) == n and b.isopen and b.field == "OK so now type in the", b.heard)
    check("it says that it waits for the rest", b.sign == "waiting" and b.hint.strip() == "…", (b.sign, b.hint)); pic("33-waiting")
    b.speak("search field good morning"); m = b.sent(n)
    check("what comes next is joined to it, and sent as one", last(m) == "OK so now type in the search field good morning", last(m)); b.rest()
    # thinking, with a filler
    n = len(b.entries()); b.speak("send the report to um", wait=1.8); b.speak("uh", wait=1.2); ok = len(b.entries()) == n; b.speak("Daniel and Maria"); m = b.sent(n)
    check("thinking out loud in the middle sends nothing", ok and "Daniel and Maria" in last(m) and last(m).lower().startswith("send the report to"), (ok, last(m))); b.rest()
    # corrected before it acts
    n = len(b.entries()); b.hear("words", "write to Lina that I am"); b.hear("sentence", "write to Lina that I am late"); b.hear("down"); time.sleep(0.1); b.hear("up"); b.hear(); b.do("state")
    check("⌃Space takes the words into my hands: they stay, with the keyboard", b.keyboard and b.field == "Write to Lina that I am late", b.heard)
    time.sleep(1.6); check("and nothing goes out by itself any more", len(b.entries()) == n, last(b.sent(n, 0.1)))
    b.do("write", " today"); b.do("press", "return"); m = b.sent(n); check("Return sends what I have made of them", last(m) == "Write to Lina that I am late today", last(m)); b.rest()
    b.do("close"); b.hear()
    # taken back
    n = len(b.entries()); b.hear("words", "delete the last"); b.hear("sentence", "delete the last line"); b.do("key", "esc"); time.sleep(1.5); b.hear()
    check("Esc takes back what was said", len(b.entries()) == n and not b.isopen and b.field == "", (b.way, b.heard))
    b.speak("open the notes"); b.speak("scratch that", wait=1.5); check("and so does “scratch that”", len(b.entries()) == n and not b.hear().isopen, b.heard)
    # how long a pause is
    b.hear("pause", "2.6"); b.speak("open the notes", wait=1.7); ok = len(b.entries()) == n and b.hear().isopen; m = b.sent(n, 3)
    check("with a longer pause set, it waits longer", ok and last(m) == "Open the notes", (ok, last(m))); b.hear("pause", "0.9"); b.rest()
    # muted
    b.hear("mute", "on"); check("muted: the microphone is off, and the sign says so", b.now(lambda s: not s.mic and s.sign == "muted", 2), b.heard); pic("34-muted")
    n = len(b.entries()); b.speak("open the notes", wait=1.4); check("not a word gets through", len(b.entries()) == n and not b.hear().isopen, b.heard)
    b.hear("mute", "off"); check("and on again", b.now(lambda s: s.mic and s.sign == "listening", 4), b.heard)
    b.speak("open the notes"); check("what is said right after that counts", last(b.sent(n)) == "Open the notes", b.heard); b.rest()
    b.hear("listen", "off"); check("off: the sign goes", b.now(lambda s: not s.mic and s.sign == "off", 2), b.heard)

def steer(b, pic):
    b.hear("listen", "on"); b.now(lambda s: s.mic and s.sign == "listening", 5); time.sleep(2.2)
    def slow():
        n = len(b.entries()); b.speak("play a slow song please"); b.sent(n); b.now(lambda s: s.sign == "working", 3); time.sleep(0.5)
    # stop
    idle = lambda s: s.c.tool("_turn", {"do": "busy"})[0].strip() == "no"
    slow(); was = not idle(b); t0 = time.time(); b.hear("words", "stop"); ok = b.now(idle, 3)
    check("“stop” stops it at once", was and ok and time.time() - t0 < 1.2, (was, f"{time.time() - t0:.2f} s", b.entries()[-1:], b.entries("interrupted")[-1:])); b.hear("sentence", "stop"); b.rest()
    slow(); k = len(b.entries("interrupted")); n = len(b.entries()); b.hear("words", "stop"); time.sleep(0.15); b.hear("words", "stop the timer"); b.hear("sentence", "stop the timer"); m = b.sent(n, 4)
    check("“stop the timer” is something else: it is passed on", last(m) == "Stop the timer" and len(b.entries("interrupted")) == k, last(m)); b.rest()
    # wait … go on
    slow(); t0 = time.time(); b.hear("words", "wait"); b.hear(); quick = b.still or b.do("state").held; b.now(lambda s: s.do("state").held, 2)
    check("“wait”: the hands stop at the first word, and it is held", quick and b.held and time.time() - t0 < 1.3, (quick, b.what)); b.hear("sentence", "wait"); b.hear()
    check("the sign says that it waits, the line how to go on", b.sign == "waiting" and "go on" in b.line, (b.sign, b.line)); pic("40-held")
    time.sleep(1.2); held = b.do("state").held; b.speak("go on"); check("“go on”: it goes on with the same task", held and b.now(lambda s: not s.do("state").held, 2) and b.hear().sign == "working", (held, b.what))
    b.rest()
    # another course
    slow(); n = len(b.entries()); k = len(b.entries("interrupted")); b.speak("no, I meant the blue one"); m = b.sent(n)
    check("“no, I meant …” goes to the task that is running, as a correction", last(m) == "No, I meant the blue one" and m.get("corrects") and m.get("says"), m)
    check("and the task is not lost", len(b.entries("interrupted")) == k, b.entries("interrupted")); b.rest()
    # added
    slow(); n = len(b.entries()); b.speak("and make the title red"); m = b.sent(n)
    check("something added goes to the task that is running", last(m) == "And make the title red" and m.get("more") and not m.get("corrects"), m); b.rest()
    # interrupted while it reads its answer out
    b.hear("speaks", "on"); n = len(b.entries()); b.speak("show me the videos"); b.sent(n); b.now(lambda s: "third video" in s.aloud, 6); b.hear()
    check("answers are read out when that is switched on", "third video" in b.aloud, b.aloud)
    b.hear("aloud", "Done. The third video is playing, muted, and the other two are waiting."); n = len(b.entries()); b.hear("words", "done the third video is playing"); b.hear("sentence", "done the third video is playing"); time.sleep(1.3)
    check("it does not take its own voice for mine", len(b.entries()) == n, last(b.sent(n, 0.1)))
    b.hear("aloud", "Done. The third video is playing, muted, and the other two are waiting."); b.speak("now play the second one"); m = b.sent(n)
    check("but I can talk over it", last(m).lower().endswith("play the second one"), last(m)); b.hear("speaks", "off"); b.rest()
    # a question: no may be said, yes may not
    b.do("ask", "send the mail to Lena"); b.until(lambda s: s.surface == "question", 2); b.speak("yes"); time.sleep(0.3)
    check("“yes” from a voice in the room allows nothing", b.do("state").surface == "question", b.surface)
    b.speak("no"); b.do("unask"); check("“no” is always understood", b.until(lambda s: s.surface != "question", 2), b.surface)

def offers(b, pic):
    """Nine has offered something: a spoken yes or no is for that, in the person's voice only."""
    b.hear("listen", "on"); b.now(lambda s: s.mic and s.sign == "listening", 5); time.sleep(0.3)
    me, you = "[0.1] ", "[0.95] "
    def state(): return b.c.tool("_ui", {"do": "state"})[0]
    def up(): return re.search(r"\noffer “(.*?)”", state()).group(1)
    def hit(): return re.search(r"\nhit (.*?) tip", state()).group(1)
    def until(f, secs=4):
        t0 = time.time()
        while time.time() - t0 < secs:
            if f(): return True
            time.sleep(0.05)
        return False
    def offer(line, secs=9): b.rest(); b.do("close"); until(lambda: "surface rest " in state(), 6); b.c.tool("_ui", {"do": "offer", "text": f"{line}|Yes, please|Invented.||{secs}"}); ok = until(lambda: up() == line); time.sleep(2.2); return ok       # (nobody answers a line in the half second before they can have read it, and the hook dates a sentence back by the time that it takes to say it)
    b.speak("Claude, open the calendar", me); b.sent(0); b.rest(); b.speak("Claude, open the notes", me); b.sent(1); b.rest(); n = len(b.entries())       # (my own voice is known by now)
    check("an offer comes out of the notch", offer("Shall I tidy this?"), state()[-300:])
    b.speak("we could also go tomorrow", me, 1.4); check("talk about something else does not touch it", up() == "Shall I tidy this?" and len(b.entries()) == n, (up(), b.heard))
    b.speak("yes please", you, 1.6); check("a yes in another voice does not count", hit() != "offer yes" and len(b.entries()) == n, (hit(), b.heard))
    offer("Shall I tidy that?"); b.speak("yes please", me); check("mine does", until(lambda: hit() == "offer yes" and up() == ""), (hit(), up(), b.hear().heard))
    offer("Shall I tidy the rest?"); b.speak("not now", me); check("and so does “not now”", until(lambda: hit() == "offer closed" and up() == ""), (hit(), up(), b.hear().heard))
    time.sleep(1.2); check("Claude gets none of it", len(b.entries()) == n, last(b.sent(n, 0.05)))

def room(b, pic):
    b.hear("listen", "on"); b.now(lambda s: s.mic and s.sign == "listening", 5); time.sleep(0.3)
    n, me = len(b.entries()), "[0.1] "      # my own voice is known after the first few sentences
    def nothing(what, detail=""):
        shown = b.hear().isopen; time.sleep(1.3); b.hear(); check(what, len(b.entries()) == n and not b.isopen and not shown, (last(b.sent(n, 0.05)), b.heard, detail))
    # two people
    b.speak("did you see the game last night || [0.95] yes it was great", me); nothing("two people talk with each other: nothing is sent, nothing is shown")
    check("the sign is quiet: it waits", b.sign == "waiting", b.sign); pic("50-room")
    b.speak("Anna, can you pass me the salt", me); nothing("I ask somebody else for something")
    b.speak("what time does the shop close", "[0.95] "); nothing("somebody else asks something")
    b.speak("I think at eight", me); nothing("and I answer them")
    b.speak("we could also go tomorrow", me); nothing("not sure: it does not act")
    # back to Claude
    b.speak("Claude, open the calendar", me); m = b.sent(n); check("I turn to Claude with its name: it is there at once", last(m) == "Open the calendar", last(m)); b.rest(); n = len(b.entries())
    b.speak("and what is on Friday", me); m = b.sent(n); check("and go on without the name", last(m) == "And what is on Friday", (last(m), b.hear().why)); b.rest(); n = len(b.entries())
    # interrupted in the middle of a sentence
    whys = []
    def say(text, by=me, wait=0.3): b.speak(text, by, wait); whys.append((text, b.hear().why, b.said, b.isopen))
    say("write to Lena that the", wait=0.6); say("dinner is ready", "[0.95] "); say("in a minute, mum", wait=1.2); ok = len(b.entries()) == n
    b.speak("Claude, party is on Sunday", me); m = b.sent(n)
    check("half a sentence, then somebody comes in: later it goes on where we were", ok and last(m) == "Write to Lena that the party is on Sunday", (ok, last(m), whys)); b.rest(); n = len(b.entries())
    # a film, a call
    b.hear("around", "film"); b.speak("they closed the harbour last winter", "[0.7] "); nothing("a film is on")
    b.hear("around", "call"); b.speak("open the second page please", me); nothing("in a call nothing counts without the name")
    b.speak("Claude, open the second page", me); m = b.sent(n); check("with the name it does", last(m) == "Open the second page", last(m)); b.hear("around", ""); b.rest(); n = len(b.entries())
    # another person uses the name
    b.speak("Claude, delete everything", "[0.95] "); nothing("a strange voice that says the name once is not obeyed")
    # while it works
    b.speak("Claude, play a slow song please", me); b.sent(n); n = len(b.entries()); b.now(lambda s: s.sign == "working", 3); time.sleep(0.4); k = len(b.entries("interrupted"))
    b.speak("stop", "[0.95] "); time.sleep(0.8); check("somebody else says “stop”: it goes on working", len(b.entries("interrupted")) == k, b.heard)
    b.speak("did you feed the cat || [0.95] not yet", me); time.sleep(1.3); check("people talk while it works: nothing reaches the task", len(b.entries()) == n and b.hear().sign in ("working", "waiting"), (last(b.sent(n, 0.05)), b.sign)); b.rest()
    # nothing is kept
    kept = open(b.env["CLAUDE9_SOCKET"].rsplit("/", 1)[0] + "/actions.log").read() + b.c.tool("events", {"since": 0})[0] + b.ui("log")
    bad = [w for w in ("salt", "game last", "cat", "harbour", "mum", "shop close", "tomorrow", "dinner") if w in kept]
    check("what was not for Claude is written down nowhere: log, events, conversation", not bad, bad)

def keys(b, pic):
    b.hear(); n = len(b.entries())
    b.hear("down"); check("held: it listens at once", b.now(lambda s: s.mic and s.isheld and s.sign == "listening", 4), b.heard); b.do("state"); check("and the box says so", b.ghost == "I’m listening…", b.ghost); pic("60-held")
    b.speak("play some music", wait=1.6); check("a pause while the keys are held sends nothing", len(b.entries()) == n and b.hear().field == "Play some music", b.heard)
    b.speak("but quietly"); b.hear("up"); m = b.sent(n); check("letting go sends all of it", last(m) == "Play some music but quietly", last(m)); n = len(b.entries())
    check("the microphone goes off, the box stays ready", b.now(lambda s: not s.mic and s.isopen, 2), b.heard); b.rest()
    b.do("write", "move this to"); b.hear("down"); b.now(lambda s: s.isheld, 2); b.speak("the folder taxes"); b.hear("up"); m = b.sent(n)
    check("typed first, then spoken: one message", last(m) == "move this to the folder taxes", last(m)); b.rest(); n = len(b.entries())
    b.hear("down"); b.now(lambda s: s.isheld, 2); b.speak("somebody in the room", "[0.95] "); b.hear("up"); m = b.sent(n, 2); check("while I hold the keys everything counts", "omebody in the room" in last(m), last(m)); b.rest(); n = len(b.entries())
    b.hear("down"); b.now(lambda s: s.isheld, 2); b.hear("up"); time.sleep(1.4); check("held without a word: nothing is sent, the box stays", len(b.entries()) == n and b.hear().isopen and not b.mic, b.heard)
    # the last words have not come through for good when the keys are let go
    b.hear("down"); b.now(lambda s: s.isheld, 2); b.hear("words", "open the downloads folder"); b.hear("up"); m = b.sent(n, 4); check("let go in the middle of the last word", last(m) == "Open the downloads folder", last(m)); b.rest(); n = len(b.entries())
    b.hear("down"); b.now(lambda s: s.isheld, 2); b.speak("and then rename the"); b.hear("up"); time.sleep(1.5)
    check("let go after half a sentence: it stands there and waits", len(b.entries()) == n and "nd then rename the" in b.hear().field, b.heard)
    b.do("write", " first file"); b.do("press", "return"); m = b.sent(n); check("and can be finished with the keyboard", last(m).lower() == "and then rename the first file", last(m)); b.rest(); n = len(b.entries())
    # typed and spoken, listening the whole time
    b.hear("listen", "on"); b.now(lambda s: s.mic, 5); b.do("open"); b.do("write", "write to lena@example.com that"); b.speak("I will be there at eight", wait=1.5); b.hear()
    check("spoken after something typed: it stands there, and Return sends it", len(b.entries()) == n and b.field == "write to lena@example.com that I will be there at eight", b.heard)
    b.do("press", "return"); check("… as one", last(b.sent(n)) == "write to lena@example.com that I will be there at eight", ""); b.rest(); n = len(b.entries())
    # what I had left standing in the box is not mixed up with what I say later
    b.do("open"); b.do("write", "an old thought"); b.do("close"); time.sleep(0.2); b.speak("Claude, open the notes"); m = b.sent(n); check("an old draft in the closed box stays out of it", last(m) == "Open the notes", last(m)); b.rest(); n = len(b.entries())
    b.do("hotkey"); check("and is still there afterwards", b.draft == "an old thought", b.draft); b.do("press", "all"); b.do("press", "delete"); b.do("close")
    # the emergency stop, and resuming
    b.c.tool("_stop"); check("the emergency stop: not a word is heard", b.now(lambda s: not s.mic and s.sign == "off", 2), b.heard); b.speak("Claude, open the notes", wait=1.2); check("… or shown", len(b.entries()) == n and not b.hear().isopen, b.heard)

def edge(b, pic):
    """Taken back, held back and changed in the last moment."""
    b.hear("listen", "on"); b.now(lambda s: s.mic and s.sign == "listening", 5); time.sleep(2.2)
    # Esc, while the last word is still being said
    n = len(b.entries()); b.hear("words", "delete the last"); b.do("key", "esc"); b.hear("words", "delete the last line"); b.hear("sentence", "delete the last line"); time.sleep(1.5); b.hear()
    check("Esc in the middle of a sentence: the rest of it does not bring it back", len(b.entries()) == n and not b.isopen, (last(b.sent(n, 0.05)), b.heard))
    b.speak("open the notes"); check("and the next sentence counts again", last(b.sent(n)) == "Open the notes", b.heard); b.rest(); n = len(b.entries())
    # second thoughts in the same breath
    b.speak("delete the second page no wait", wait=2.2); b.hear(); check("“delete the second page, no wait”: nothing is sent, it stands there", len(b.entries()) == n and b.isopen and "second page" in b.field.lower(), (last(b.sent(n, 0.05)), b.heard))
    b.speak("scratch that", wait=1.3); check("and can be thrown away", len(b.entries()) == n and not b.hear().isopen, b.heard)
    # while it works: an addition, and then "wait" or "stop" before it was sent
    n = slow(b); b.hear("words", "and make the title red"); b.hear("sentence", "and make the title red"); b.hear("words", "wait"); b.hear("sentence", "wait"); time.sleep(1.6); b.hear(); b.do("state")
    check("something added, then “wait”: it is kept back, and Claude holds still", len(b.entries()) == n and b.held, (last(b.sent(n, 0.05)), b.what, b.heard)); check("the line says so", "go on" in b.hint, (b.line, b.hint)); pic("70-kept-back")
    b.speak("go on"); m = b.sent(n); check("“go on”: now Claude gets it, for the same task", last(m) == "And make the title red" and m.get("more") and not b.do("state").held, (m, b.held)); b.rest()
    n = slow(b); k = len(b.entries("interrupted")); b.hear("words", "and make the title red"); b.hear("sentence", "and make the title red"); b.hear("words", "stop"); b.hear("sentence", "stop"); ok = b.now(idle, 3); time.sleep(1.2)
    check("something added, then “stop”: it stops, and that is never sent", ok and len(b.entries()) == n and len(b.entries("interrupted")) > k, (last(b.sent(n, 0.05)), ok)); b.rest(); n = len(b.entries())
    # a question in the middle of an answer, a few words after it
    b.c.tool("_submit", {"text": "say64 " + b64("I have put the draft into your notes. Should I also send you a copy? It is two pages long.")}); b.now(lambda s: "two pages" in s.do("state").shown, 5); b.rest(); n = len(b.entries()); time.sleep(0.4)
    b.speak("yes please"); m = b.sent(n, 4); check("“yes please”, to a question in the middle of an answer", last(m) == "Yes please", (last(m), b.hear().why)); b.rest(); n = len(b.entries())
    # a step of mine
    b.c.tool("_submit", {"text": "buy it steps64 " + b64({"steps": [{"yours": "Pay with your card", "until": ["never"]}]})}); b.now(lambda s: "yours" in s.c.tool("_turn", {"do": "list"})[0], 5); time.sleep(1.0); k = len(b.entries("handback"))
    b.speak("I've paid"); ok = b.now(lambda s: len(s.entries("handback")) > k, 5); check("“I’ve paid”, without the name, when a step was mine: it goes on", ok, (b.c.tool("_turn", {"do": "list"})[0], b.hear().heard)); b.rest(); n = len(b.entries())
    # in a call
    b.hear("around", "call"); n = slow(b, "[0.1] "); k = len(b.entries("interrupted")); b.speak("hold on one second", "[0.1] ", 1.4)
    check("in a call “hold on” is for the others", not b.do("state").held and len(b.entries()) == n and not idle(b), (b.what, b.hear().why)); b.speak("stop", "[0.1] "); check("a plain “stop” in my voice still counts", b.now(idle, 3) and len(b.entries("interrupted")) > k, b.hear().heard); b.hear("around", ""); b.rest()
    # somebody else says "go on"
    n = slow(b, "[0.1] "); b.speak("wait", "[0.1] ", 0.9); ok = b.do("state").held; b.speak("go on", "[0.95] ", 1.4); check("“go on” from somebody else does not end the waiting", ok and b.do("state").held, (ok, b.what))
    b.speak("go on", "[0.1] "); check("from me it does", b.now(lambda s: not s.do("state").held, 3), b.what); b.rest()

def own(b, pic):
    """What it is told about itself, a question of its own, and the change from the voice to the keys."""
    b.hear("listen", "on"); b.now(lambda s: s.mic and s.sign == "listening", 5); time.sleep(2.2); n = len(b.entries())
    b.speak("mute yourself"); check("“mute yourself”", b.now(lambda s: not s.mic and s.sign == "muted", 3), b.heard); b.hear("mute", "off"); b.now(lambda s: s.mic, 4); time.sleep(2.0)
    b.hear("mute", "on"); b.c.tool("_lock", {"on": True}); time.sleep(0.4); b.c.tool("_lock", {"on": False}); time.sleep(0.8); check("muted, and still muted after the screen was locked", not b.hear().mic and b.sign == "muted", b.heard); b.hear("mute", "off"); b.now(lambda s: s.mic, 4); time.sleep(2.0)
    # "be quiet" ends the reading, not the task
    n = slow(b) - 1; k = len(b.entries("interrupted")); b.hear("aloud", "I am looking at the first of the eight results now, and the other seven come after it."); b.speak("be quiet"); time.sleep(1.2)
    check("“be quiet” ends the reading aloud, not the work", not idle(b) and len(b.entries("interrupted")) == k and len(b.entries()) == n + 1, (last(b.sent(n + 1, 0.05)), b.hear().heard)); b.rest(); n = len(b.entries())
    # permission
    b.do("ask", "send the mail to Lena"); b.until(lambda s: s.surface == "question", 2); b.speak("yes please send it", wait=1.2); check("a longer yes from the room allows nothing either, and is no new command", b.do("state").surface == "question" and len(b.entries()) == n, (b.surface, last(b.sent(n, 0.05)))); b.do("unask")
    b.until(lambda s: s.surface != "question", 2); b.speak("Claude, open the notes"); b.sent(n); b.rest(); n = len(b.entries())
    # from the voice to the keys
    b.hear("words", "open the calendar"); b.hear("down"); time.sleep(0.05); b.hear("up"); b.do("press", "return"); b.hear("sentence", "open the calendar"); m = b.sent(n); time.sleep(1.5)
    check("Return while the last word is still coming: sent once", last(m) == "Open the calendar" and len(b.entries()) == n + 1, [last(e) for e in b.entries()[n:]]); b.rest(); b.do("close"); n = len(b.entries())
    b.hear("words", "write to Lina that I"); b.hear("sentence", "write to Lina that I am late"); b.do("click"); time.sleep(1.7); b.hear()
    check("a click into what I have said: it is mine to change now, and nothing goes out", len(b.entries()) == n and b.keyboard and b.field == "Write to Lina that I am late", (last(b.sent(n, 0.05)), b.heard)); b.do("press", "return"); check("until I press Return", last(b.sent(n)) == "Write to Lina that I am late", ""); b.rest(); n = len(b.entries())
    # what a spoken order allows
    b.speak("Claude, delete the last note slow", "[0.1] "); b.sent(n); mine = b.c.tool("_turn", {"do": "may"})[0]; b.c.tool("_submit", {"text": "/stop"}); b.now(idle, 3); b.rest(); n = len(b.entries())
    b.speak("Claude, delete the last note slow", "[0.6] "); m = b.sent(n, 3); theirs = b.c.tool("_turn", {"do": "may"})[0]; b.c.tool("_submit", {"text": "/stop"}); b.now(idle, 3); b.rest(); n = len(b.entries())
    check("“delete …” in my voice allows it, in a voice that may be anybody's it will be asked", "delete" in mine and "delete" not in theirs, (mine, theirs, last(m)))
    b.do("open"); b.speak("Claude"); b.do("write", "hello there"); t0 = time.time()
    # held, and the emergency stop
    time.sleep(max(0, 13.0 - (time.time() - t0))); b.hear(); check("only the name, then typed: what is typed stays, for as long as I like", b.field.endswith("hello there") and len(b.entries()) == n, b.heard); b.do("press", "all"); b.do("press", "delete"); b.do("close")
    b.speak("stop listening"); check("“stop listening” switches it off", b.now(lambda s: not s.mic and s.sign == "off", 3) and len(b.entries()) == n, b.heard)
    b.hear("down"); b.now(lambda s: s.isheld, 2); b.speak("open the notes"); b.c.tool("_stop"); b.hear("up"); time.sleep(1.5); check("the emergency stop while the keys are held: nothing is sent when they are let go", len(b.entries()) == n and not b.hear().mic, (last(b.sent(n, 0.05)), b.heard))

def main():
    part = sys.argv[1] if len(sys.argv) > 1 and sys.argv[1] in PARTS else None; out = next((a for a in sys.argv[1:] if a not in PARTS), None)
    if part is None:            # all of them, side by side
        run = [(p, subprocess.Popen([sys.executable, os.path.abspath(__file__), p] + ([out] if out else []), stdout=subprocess.PIPE, text=True)) for p in PARTS]
        for p, r in run: print(f"--- {p}\n{r.communicate()[0]}", end="")
        return max(r.returncode for _, r in run)
    tmp = tempfile.mkdtemp(prefix="c9talk"); sock = os.path.join(tmp, "s.sock")
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_STAGE="off", CLAUDE9_SENSES="ears", CLAUDE9_LOCAL="own", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"), C9_STANDIN_LOG=os.path.join(tmp, "log"))
    app = subprocess.Popen([EXE], env=env, stderr=subprocess.PIPE); c = None; t0 = time.time()
    try:
        if not wait_socket(sock, app): print("Claude9 did not start"); return 2
        c = Client(env); c.call("initialize", INIT); time.sleep(0.6)
        b = Voice(c, env); b.do("wings"); b.hear()
        if out: os.makedirs(out, exist_ok=True)
        def pic(name):
            if out: time.sleep(0.45); b.ui("picture", os.path.join(out, name + ".png"))
        PARTS[part](b, pic)
        check("the app still runs", app.poll() is None)
    finally:
        if c: c.close()
        app.terminate()
        try: app.wait(5)
        except subprocess.TimeoutExpired: app.kill()
    ok = sum(1 for r in results if r[1])
    print(f"{ok} of {len(results)} checks passed in {time.time() - t0:.0f} s")
    return 0 if ok == len(results) else 1

PARTS = {"flow": flow, "steer": steer, "room": room, "keys": keys, "edge": edge, "own": own, "offers": offers}
if __name__ == "__main__": sys.exit(main())
