#!/usr/bin/env python3
"""Typed back and forth with Claude9, on a stage outside the screen: nobody sees it and it never takes the keyboard.

The box stays open and ready after every answer and while Claude works. Claude only borrows the keyboard: the next letter
brings it back. Esc pauses, once more stops. bench/standin.py plays Claude.

  python3 bench/chattest.py [talk|pause|turn|away|between] [folder for pictures]      each part takes well under a minute
"""
import base64, json, os, re, subprocess, sys, tempfile, time
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
from selftest import Client, EXE, INIT, check, results, wait_socket

class Chat:
    """The box, and what stands in it."""
    def __init__(self, c, env): self.c, self.env = c, env
    def ui(self, what, text="", **more): return self.c.tool("_ui", dict(more, do=what, text=text))[0]
    def do(self, what, text=""):
        t = self.ui(what, text)
        if what == "key" and not t.startswith("surface"): self.way = t; t = self.ui("state")
        m = re.search(r"surface (\w+) size (\d+)x(\d+) .*under “(.*) \| (.*)” line “(.*)” draft “(.*)” letters.*\nopen (\w+) armed (\w+) keys (\w+) lent (\w+) held (\w+) slim (\w+) offered (\w+) button (.*?) ghost “(.*?)” tools “(.*?)” small “.*?” asks “.*?” shown “(.*)” at (-?\d+) talk (-?\d+) below (-?\d+) sees “(.*)”\nhit ", t, re.S)
        assert m, t
        self.surface, self.w, self.h, self.under, self.hint, self.line, self.draft = m[1], int(m[2]), int(m[3]), m[4], m[5], m[6], m[7]
        self.open, self.armed, self.keys, self.lent, self.held, self.slim, self.offered = (m[i] == "true" for i in range(8, 15))
        self.button, self.ghost, self.tools, self.shown, self.at, self.talk = m[15], m[16], m[17], m[18], int(m[19]), int(m[20])
        self.below, self.sees = int(m[21]), m[22].strip()       # how much of the text goes on out of sight; the words that are in view
        return self
    def until(self, test, seconds=6):
        t0 = time.time()
        while time.time() - t0 < seconds:
            if test(self.do("state")): return True
            time.sleep(0.03)
        return False
    def say(self, text): self.do("write", text); return self.do("press", "return")
    def into(self, seconds):
        """So far into something that the stand-in for Claude works on (it takes about seven seconds)."""
        self.until(lambda s: s.slim, 4); time.sleep(seconds); return self.do("state")
    @property
    def what(self): return {k: getattr(self, k) for k in ("surface", "w", "h", "under", "hint", "draft", "armed", "keys", "lent", "held", "slim", "offered", "button", "ghost", "at", "talk")} | {"shown": self.shown[-120:]}
    @property
    def ready(self): return self.surface == "command" and self.armed and self.keys and not self.lent and self.draft == ""

def messages(env, kind="message"):
    try: return [m["text"] for m in map(json.loads, open(env["C9_STANDIN_LOG"])) if m["kind"] == kind]
    except FileNotFoundError: return []

def talk(b, pic):
    b.do("open"); check("⌃Space opens the box with the keyboard in it", b.until(lambda s: s.ready), b.what)
    b.do("write", "first question"); b.do("press", "return")
    check("Return sends, and the box stays open and empty", b.surface == "command" and b.draft == "" and b.armed and b.keys, b.what)
    one = b.h; check("at work: what Claude does stands in the same row, and the button stops it", b.until(lambda s: s.slim and s.under and s.button == "Stop") and b.ghost == "" and b.h <= 82 and b.h == one, (one, b.what)); pic("20-working")
    check("the answer comes into the same box", b.until(lambda s: "third video is playing" in s.shown and not s.slim), b.what); pic("21-answer")
    check("and the box is ready: nothing to click, the keyboard is in it", b.ready and b.ghost == "Reply" and b.button != "Stop", b.what)
    check("only the newest answer stands there, not the whole conversation", "first question" not in b.shown and "first question" in b.ui("log"), b.shown[-200:])
    b.do("key", "s"); check("typing goes on at once", b.way == "here" and b.draft == "s", (b.way, b.draft)); b.do("press", "delete")
    for i, q in enumerate(["and then", "which one is it", "the blue one"]):
        b.say(q); ok = b.until(lambda s: s.ready and not s.slim and s.talk > 0 and s.shown.strip(), 8)
        check(f"back and forth {i + 2}: “{q}”", ok and b.shown.strip() != "" , b.what)
    check("a question of Claude's stands there with the field under it", messages(b.env)[-3:] == ["and then", "which one is it", "the blue one"], messages(b.env))
    # a long answer is read from its first line on
    b.say("a long answer please"); b.until(lambda s: s.ready and len(s.shown) > 1200, 8); time.sleep(0.1); b.do("state")
    lines = b.ui("log")
    check("a long answer begins at its first line and stays inside the notch", b.shown.startswith("This answer is long") and b.at > 0 and 150 <= b.talk <= 210 and b.h <= 450, b.what); pic("22-long")
    # answers while something is being typed
    b.say("slow please"); b.until(lambda s: s.slim); b.do("write", "a thought that is not finished")
    check("writing while Claude works", b.draft == "a thought that is not finished" and b.hint == "" and b.button == "Send", b.what); pic("23-writing")
    check("the answer comes and what is being written stays", b.until(lambda s: "all eight" in s.shown, 12) and b.draft == "a thought that is not finished" and b.keys, b.what)
    b.do("press", "all"); b.do("press", "delete")
    # added while it works, without losing the task
    n = len(messages(b.env)); b.say("slow please"); b.into(1.2); b.say("and make it blue")
    check("something added meanwhile goes to the same task", b.until(lambda s: s.ready and not s.slim and s.shown.strip(), 9) and messages(b.env)[n:] == ["slow please", "and make it blue"] and "and make it blue" in messages(b.env, "read mid-turn"), (messages(b.env)[n:], b.what))
    # a new conversation begins with an empty box
    b.say("/new"); check("/new: a word that it worked, the old answer is gone", b.until(lambda s: "fresh conversation" in s.under and s.shown == "" and s.ready, 3), b.what)
    b.do("ideas"); check("and suggestions stand there again", "Draft a reply" in b.ui("state").split("ideas “")[1], b.what)
    b.do("press", "escape"); check("Esc closes the box when nothing is going on", b.until(lambda s: s.surface == "rest"), b.what)
    b.do("open"); check("opened again: still nothing old", b.shown == "", b.what); b.do("press", "escape")

def pause(b, pic):
    # Claude borrows the keyboard
    b.do("open"); b.until(lambda s: s.ready); b.say("slow please"); b.until(lambda s: s.slim)
    b.do("lend"); check("Claude borrows the keyboard: the box stays, with its caret", b.surface == "command" and b.lent and not b.keys and b.armed, b.what); pic("24-lent")
    b.do("key", "space"); check("a space by itself is for the app in front", b.way == "pass" and b.draft == "" and b.lent, (b.way, b.draft))
    b.do("key", "return"); check("and so is Return with nothing written", b.way == "pass" and b.lent, b.way)
    b.do("key", "w"); check("the first letter brings the keyboard back and is not lost", b.way == "field" and b.draft == "w" and b.keys and not b.lent, (b.way, b.what))
    b.do("write", "rite it in blue"); b.do("lend"); b.do("key", "return")
    check("Return sends what is written, also when the keyboard was lent", b.way == "field" and b.draft == "" and b.until(lambda s: "write it in blue" in messages(s.env)), (b.way, messages(b.env)))
    b.until(lambda s: not s.slim, 9)
    # another app comes to the front
    b.say("slow please"); b.until(lambda s: s.slim); b.do("taken")
    check("Claude brings another app to the front: the box stays ready", b.until(lambda s: s.lent, 1) and b.surface == "command", b.what)
    check("the answer is there and the keyboard comes back by itself", b.until(lambda s: "all eight" in s.shown and s.ready, 12), b.what)
    # Esc
    b.say("slow please"); b.into(1.8); b.do("lend"); b.do("key", "esc")
    check("Esc pauses at once", b.way == "hold" and b.held and b.keys and b.button == "Go on" and b.ghost == "Paused. What should change?", (b.way, b.what)); pic("25-paused")
    b.do("press", "return"); check("Return with nothing written: it goes on", not b.held and b.until(lambda s: s.slim and "Paused" not in s.under), b.what)
    b.do("press", "escape"); check("Esc in the field does the same", b.held and b.surface == "command", b.what)
    n = len(messages(b.env)); b.say("ok go on please"); check("so do the words for it, and they are not a command", not b.held and len(messages(b.env)) == n, (b.held, messages(b.env)[n:]))
    n = len(messages(b.env)); b.say("wait a second"); time.sleep(1.8); b.do("state")
    check("“wait a second”, typed, does what Esc does, and stays so", b.held and b.keys and len(messages(b.env)) == n, (b.held, messages(b.env)[n:]))
    b.say("pause everything"); time.sleep(1.8); b.do("state"); check("once more changes nothing", b.held and len(messages(b.env)) == n, (b.held, messages(b.env)[n:])); b.do("press", "return")
    b.until(lambda s: "all eight" in s.shown and s.ready, 12)
    b.say("slow please"); b.into(1.8); b.do("press", "escape"); n = len(messages(b.env)); b.say("only the first two, and in green")
    check("paused, new words: Claude goes on with them, the task is not lost", b.until(lambda s: not s.held and messages(s.env)[n:] == ["only the first two, and in green"] and s.ready and not s.slim, 9) and not messages(b.env, "interrupt"), (b.what, messages(b.env)[n:]))
    b.say("slow please"); b.into(1.8); b.do("press", "escape"); b.do("press", "escape")
    check("Esc twice: stopped, and ready for the next thing", b.until(lambda s: s.ready and not s.held and not s.slim and "Stopped" in s.under, 5), b.what); pic("26-stopped")
    b.say("and now this"); check("which works as before", b.until(lambda s: s.ready and "third video" in s.shown, 8), b.what)
    # the round button
    b.say("slow please"); b.into(1.8); b.do("press-send"); check("the round button stops when nothing is written", b.until(lambda s: s.ready and "Stopped" in s.under, 5), b.what)
    b.do("write", "and this"); b.do("press-send"); check("and sends what is written", b.draft == "" and b.until(lambda s: s.ready and "third video" in s.shown, 8), b.what)
    b.do("press", "escape")

def turn(b, pic):
    # turning to something else
    b.do("open"); b.until(lambda s: s.ready); b.say("slow please"); b.until(lambda s: s.slim); b.do("write", "half a thou"); b.do("elsewhere")
    check("a click in another app folds the box, the words are kept", b.until(lambda s: s.surface in ("rest", "run")) and b.draft == "half a thou" and not b.armed, b.what)
    b.do("key", "x"); check("and letters go to that app", b.way == "pass" and b.draft == "half a thou", (b.way, b.draft))
    check("the answer opens the box by itself, without the keyboard", b.until(lambda s: s.offered and "all eight" in s.shown, 12) and b.surface == "command" and not b.keys and not b.armed and "all eight" in b.sees, (b.sees, b.what)); pic("27-offered")
    b.do("key", "x"); check("typing meanwhile stays where the person is", b.way == "pass" and b.draft == "half a thou" and b.offered, (b.way, b.what))
    b.do("click"); check("one click and the conversation goes on, the answer still there", b.ready is False and b.keys and b.armed and "all eight" in b.shown and b.draft == "half a thou", b.what)
    b.do("press", "all"); b.do("press", "delete")
    # pinned
    b.do("pin"); b.do("elsewhere"); check("pinned: it stays open while the person is elsewhere", b.surface == "command" and not b.keys and not b.armed and "go on" in b.ghost, b.what); pic("28-pinned")
    b.do("key", "x"); check("without taking letters that are not for it", b.way == "pass" and b.draft == "", (b.way, b.draft))
    b.do("click"); check("and a click is enough to go on", b.keys and b.armed, b.what); b.do("pin", "off"); b.do("press", "escape")
    # answers of the same height, one after the other, while the box is closed
    b.do("press", "escape"); b.until(lambda s: s.surface == "rest")
    b.ui("bar", "The first short answer."); b.until(lambda s: s.offered); one = b.sees; b.ui("hide"); b.until(lambda s: s.surface == "rest")
    b.ui("bar", "The second short answer."); b.until(lambda s: s.offered)
    check("a new answer is the one in view, also when it is as tall as the last", one == "The first short answer." and b.sees == "The second short answer." and b.below <= 6, (one, b.sees, b.below))
    b.ui("hide"); b.until(lambda s: s.surface == "rest")
    # another session's answer keeps a card of its own
    b.c.tool("say", {"text": "The build is finished."}); check("what another session says has its own card", b.until(lambda s: s.surface == "result"), b.what)
    b.ui("hide"); b.until(lambda s: s.surface == "rest")
    # a question over the box
    b.do("open"); b.until(lambda s: s.ready); b.say("slow please"); b.until(lambda s: s.slim); b.do("lend")
    b.ui("ask", "press “Delete”"); check("a question goes first", b.until(lambda s: s.surface == "question"), b.what)
    b.do("key", "x"); check("no letter lands in the hidden field", b.way == "pass" and b.draft == "", (b.way, b.draft))
    b.ui("unask"); check("after it the box is back as it was", b.until(lambda s: s.surface == "command" and s.armed), b.what)
    check("and ready at the end", b.until(lambda s: s.ready and "all eight" in s.shown, 12), b.what)
    # a step that is the person's
    sign = lambda: re.search(r" sign (\w+) at", b.ui("state"))[1]; listed = lambda: b.c.tool("_turn", {"do": "list"})[0]
    b.do("press", "escape"); b.until(lambda s: s.surface == "rest"); none = sign()
    b.c.tool("_submit", {"text": "buy it steps64 " + base64.b64encode(json.dumps({"steps": [{"yours": "Pay with your card", "until": ["never"]}]}).encode()).decode()})
    b.until(lambda s: "yours" in listed(), 8); time.sleep(1.2); b.ui("hide"); b.until(lambda s: s.surface == "rest" and sign() == "waiting", 4); waits = sign(); pic("2a-your-turn"); b.do("open"); inside = sign(); b.do("press", "escape")
    check("a step is mine: the resting notch shows that Claude9 waits, an open one only says it in words", (none, waits, inside) == ("off", "waiting", "off"), (none, waits, inside, listed()))
    b.c.tool("_turn", {"do": "chosen", "card": "unfinished." + re.search(r"#(\d+)", listed())[1], "text": "Drop it"}); check("and nothing any more when that is over", b.until(lambda s: listed() == "" and sign() == "off", 5), (sign(), listed())); b.ui("hide"); b.do("open")
    # the emergency stop
    b.do("write", "words that must not be lost"); b.c.tool("_stop", {})
    check("the emergency stop says how to go on, the words are kept", b.until(lambda s: s.surface == "result") and b.draft == "words that must not be lost", b.what); pic("29-stop")
    b.do("open"); check("⌃Space shows that card, no field that cannot do anything", b.surface == "result" and not b.keys, b.what)

def away(b, pic):
    """Claude has the keyboard, and the person does something else with theirs."""
    def busy(draft=""):
        b.do("open"); b.until(lambda s: s.ready or s.draft != ""); b.do("press", "all"); b.do("press", "delete"); b.say("slow please"); b.until(lambda s: s.slim)
        if draft: b.do("write", draft)
        b.do("lend")
    def stop(): b.c.tool("_submit", {"text": "/stop"}); b.until(lambda s: not s.slim and "Thinking" not in s.under, 5); b.do("open"); b.do("press", "all"); b.do("press", "delete")
    # keys that belong to what is written
    busy("half a thought"); b.do("key", "tab"); check("Tab with something written is for the box", b.way == "field", b.way); b.do("lend")
    l = {}
    for k in ("cmd+left", "cmd+v", "cmd+delete"): l[k] = b.ui("key", k); b.do("lend")
    check("and so are ⌘⌫, ⌘← and ⌘V", set(l.values()) == {"field"}, l)
    # keys that lead elsewhere
    stop(); l = {}
    for k in ("cmd+l", "cmd+t", "opt+space", "ctrl+right", "cmd+tab"):
        busy(); l[k] = b.ui("key", k); time.sleep(0.1); b.do("key", "x"); l[k] += " " + b.way + (" open" if b.armed else ""); stop()
    check("⌘L, ⌘T, ⌥Space, ⌘Tab or the next desktop: what I write then is not for Claude", all(v == "leaves pass" for v in l.values()), l)
    # a password field
    busy(); b.do("secret", "other"); check("a password is being typed: the box does not say that it is ready", b.until(lambda s: not s.lent and s.button == "Stop", 2), b.what); b.do("secret", ""); check("afterwards it is again", b.until(lambda s: s.lent, 2), b.what)
    b.do("secret", "front"); ok = b.until(lambda s: "all eight" in s.shown or s.offered, 12); time.sleep(0.4); b.do("state"); check("the task ends while I am at a password: the keyboard stays there", ok and not b.keys and not b.armed, b.what); b.do("secret", "")
    # going through a list with the arrow keys
    b.ui("hide"); busy(); b.into(3.6); b.do("lend"); b.do("key", "down"); ok = b.way == "pass"; b.until(lambda s: "all eight" in s.shown or s.offered, 8); time.sleep(0.4); b.do("state")
    check("the task ends while I go through a list: the keyboard stays there, the answer is on its card", ok and not b.keys and not b.armed and "all eight" in b.shown, b.what)
    # another window of Claude9
    b.ui("hide"); b.do("open"); b.until(lambda s: s.ready); b.do("own"); check("another window of Claude9 has the keyboard: the box is not in its way", b.until(lambda s: not s.armed and not s.keys and s.surface == "rest", 2), b.what)
    # another session's work
    b.ui("hide"); b.do("open"); b.until(lambda s: s.ready); b.c.tool("scroll", {"app": "No Such App 4711", "direction": "down"}); ok = b.until(lambda s: s.button == "Stop", 1); b.do("press", "escape")
    check("another session works, and the box shows it: Esc holds that, too", ok and b.held, (ok, b.what)); b.do("press", "return"); check("and Return lets it go on", not b.held, b.what)
    # paused, and then used by the person
    n = len(messages(b.env, "answer")); b.do("open"); b.do("press", "all"); b.do("press", "delete"); b.say("steps64 " + base64.b64encode(json.dumps({"steps": [{"wait": 1500}, {"click": "No Such Button 4711"}]}).encode()).decode()); b.until(lambda s: s.slim)
    time.sleep(0.5); b.do("lend"); b.do("key", "esc"); held = b.held; b.do("elsewhere"); b.do("key", "x"); ok = b.way == "pass"; time.sleep(1.4); b.do("open"); b.do("press", "return")
    b.until(lambda s: len(messages(s.env, "answer")) > n, 8); t = (messages(b.env, "answer")[n:] or [""])[0]; check("paused, and I use the Mac myself: Claude’s next step is not done before it has looked again", held and ok and "used the Mac themselves" in t, (held, ok, t[:300]))

def mine(b, pic):
    """They write in an app of their own while Claude works: the first Esc is for that app, a second one in a moment is for Claude."""
    b.do("open"); b.until(lambda s: s.ready); b.say("slow please"); b.into(1.0); b.do("elsewhere"); b.do("works"); time.sleep(0.15); b.do("key", "x"); first = b.way
    b.do("key", "esc"); one, held = b.way, b.held; b.do("key", "esc")
    check("I write in my own app: one Esc is for that app, a second one pauses Claude", (first, one, b.way) == ("pass", "pass", "hold") and not held and b.held, (first, one, held, b.way, b.what))
    b.do("open"); b.do("press", "return"); b.until(lambda s: not s.held, 2); time.sleep(0.3)       # (the first two must not count any more)
    b.do("elsewhere"); b.do("works"); time.sleep(0.15); b.do("key", "x"); b.do("key", "esc"); time.sleep(1.4); b.do("key", "esc")
    check("a second one much later is for the app again", b.way == "pass" and not b.held, (b.way, b.what))
    time.sleep(1.3); b.do("key", "x"); b.do("key", "esc"); b.do("key", "x"); b.do("key", "esc")
    check("and so do two with a letter between them (as in vim)", b.way == "pass" and not b.held, (b.way, b.what)); time.sleep(1.3)
    time.sleep(1.8); b.do("key", "esc"); check("and when I have not written for three seconds, the first one is enough", b.way == "hold" and b.held, (b.way, b.what))
    b.do("open"); b.do("press", "return"); b.until(lambda s: "all eight" in s.shown and s.ready, 12)

def between(b, pic):
    """Claude9 answers something by itself while Claude is at work on something else: that goes on, and looks like it."""
    busy = lambda: b.c.tool("_turn", {"do": "busy"})[0].strip() == "yes"
    out, back = "I keep out of Calculator", "I may use Calculator again"
    b.do("open"); b.until(lambda s: s.ready); b.say("slow please"); b.into(1.2); n = len(messages(b.env)); b.say("keep out of Calculator")
    check("an order in the middle of a task is carried out at once, and says so", b.until(lambda s: out in s.shown, 1.5), b.what); pic("2b-between")
    check("the task goes on, and the box shows that", busy() and b.slim and b.button == "Stop" and b.armed, (busy(), b.what))
    check("Claude is not sent that order", len(messages(b.env)) == n, messages(b.env)[n:])
    check("its answer comes as always, and the box is ready", b.until(lambda s: "all eight" in s.shown and s.ready and not s.slim, 12) and not busy(), b.what)
    b.say("slow please"); b.into(1.0); b.do("press", "escape"); b.say("you may use Calculator again"); ok = b.until(lambda s: back in s.shown, 1.5)
    check("an order while Claude is paused", ok and busy(), (busy(), b.what)); b.do("open")
    if b.held: b.do("press", "return")
    check("and the task still comes to its end", b.until(lambda s: "all eight" in s.shown and s.ready and not s.slim, 14), b.what)
    # with the box closed: the card with it, and then Claude's
    b.do("press", "escape"); b.until(lambda s: s.surface == "rest"); b.c.tool("_submit", {"text": "slow please"}); b.until(lambda s: busy(), 3); time.sleep(0.8); b.c.tool("_submit", {"text": "keep out of Calculator"})
    check("with the box closed it has a card of its own", b.until(lambda s: s.surface == "result" and out in s.ui("log"), 2) and busy(), (busy(), b.what)); pic("2c-between-closed")
    check("and then the answer of the task comes", b.until(lambda s: "all eight" in s.ui("log")[-400:] and not busy(), 12), b.what); b.c.tool("_submit", {"text": "you may use Calculator again"})
    b.until(lambda s: back in s.ui("log")[-300:], 3)

PARTS = {"talk": talk, "pause": pause, "turn": turn, "away": away, "mine": mine, "between": between}
def run(parts, out, **more):
    tmp = tempfile.mkdtemp(prefix="c9chat"); sock = os.path.join(tmp, "s.sock")
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_STAGE="off", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"), C9_STANDIN_LOG=os.path.join(tmp, "claude.log"), **more)
    app = subprocess.Popen([EXE], env=env, stderr=subprocess.PIPE); c = None
    def pic(name):
        if out: time.sleep(0.5); c.tool("_ui", {"do": "picture", "text": os.path.join(out, name + ".png")})
    try:
        if not wait_socket(sock, app): return check("Claude9 starts", False)
        c = Client(env); c.call("initialize", INIT); b = Chat(c, env); time.sleep(0.5)
        for p in parts: PARTS[p](b, pic)
    finally:
        if c: c.close()
        app.terminate()
        try: app.wait(5)
        except subprocess.TimeoutExpired: app.kill()

def main():
    a = sys.argv[1:]; parts = [p for p in PARTS if p in a] or list(PARTS)
    out = next((x for x in a if x not in PARTS), None)
    if out: os.makedirs(out, exist_ok=True)
    if [p for p in parts if p != "between"]: run([p for p in parts if p != "between"], out)
    if "between" in parts: run(["between"], out, CLAUDE9_LOCAL="own")       # (Claude9's own orders only: no phrase opens an app)
    good = sum(1 for r in results if r[1]); print(f"{good} of {len(results)} checks passed")
    return 0 if good == len(results) else 1

if __name__ == "__main__": sys.exit(main())
