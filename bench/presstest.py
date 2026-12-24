#!/usr/bin/env python3
"""What a real click, a key or a moment does to the notch: everything that a test through names would not notice.
The clicks go through the window, as macOS brings them. Off the visible screen; nothing on this Mac is touched.
usage: python3 presstest.py [folder for pictures]"""
import os, re, subprocess, sys, tempfile, time
from selftest import Client, EXE, INIT, check, results, wait_socket
HERE = os.path.dirname(os.path.abspath(__file__))

class Notch:
    def __init__(self, c): self.c = c
    def do(self, what, text=""):
        t = self.c.tool("_ui", {"do": what, "text": text})[0]
        if not t.startswith("surface"): t = self.c.tool("_ui", {"do": "state"})[0]
        m = lambda p: (re.search(p, t, re.S) or [None, ""])[1]
        self.all = t; self.surface = m(r"^surface (\w+)"); self.h = int(m(r"size \d+x(\d+)") or 0); self.ideas = m(r"ideas “(.*?)”")
        self.draft = m(r"draft “(.*?)” letters"); self.under, self.tail = m(r"under “(.*?) \| "), m(r"under “.*? \| (.*?)” line")
        self.button = m(r" button (.*?) ghost"); self.ghost = m(r" ghost “(.*?)”"); self.shown = m(r" shown “(.*?)” at "); self.sees = m(r" sees “(.*?)”\nhit "); self.asks = m(r" asks “(.*?)” shown")
        self.hit = m(r"\nhit (.*?) tip "); self.tip = m(r" tip “(.*?)”"); self.sign = m(r" sign (\w+) at"); self.keys = " keys true " in t; self.talk = int(m(r" talk (-?\d+) ") or 0)
        return self
    def until(self, test, secs=6):
        t0 = time.time()
        while time.time() - t0 < secs:
            if test(self.do("state")): return True
            time.sleep(0.05)
        return test(self.do("state"))
    def clear(self): self.do("press", "all"); return self.do("press", "delete")
    def send(self, t): self.do("write", t); return self.do("press", "return")

def copy(out, **more):
    tmp = tempfile.mkdtemp(prefix="c9press"); sock = os.path.join(tmp, "s.sock")
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_STAGE="off", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"), C9_STANDIN_LOG=os.path.join(tmp, "log"), **more)
    app = subprocess.Popen([EXE], env=env, stderr=subprocess.DEVNULL)
    if not wait_socket(sock, app): raise SystemExit("Claude9 did not start")
    c = Client(env); c.call("initialize", INIT); time.sleep(0.5)
    def pic(name):
        if out: time.sleep(0.5); c.tool("_ui", {"do": "picture", "text": os.path.join(out, name + ".png")})
    return app, c, Notch(c), pic

def presses(out):
    app, c, b, pic = copy(out)
    quiet = lambda s: s.surface == "command" and s.button == "Send" and s.ghost in ("What should Claude do?", "Reply")
    log = lambda: c.tool("_ui", {"do": "log"})[0]
    try:
        # suggestions
        b.do("open"); b.send("/new"); time.sleep(0.4); b.do("ideas"); time.sleep(0.5)
        b.do("hit", "pill1"); check("a click on a suggestion lands on it", b.hit == "IdeaPill", b.hit)
        check("and does it", b.until(lambda s: "Draft a reply to this mail" in log(), 3), log()[-200:]); b.until(quiet, 8)
        # the round button
        b.do("write", "hello there"); time.sleep(0.5); b.do("hit", "send"); check("a click on the round button sends", b.hit == "IslandButton" and b.until(lambda s: "hello there" in log(), 3), (b.hit, log()[-80:])); b.until(quiet, 8)
        b.send("slow please"); b.until(lambda s: s.button == "Stop", 3); b.do("write", "  "); check("only spaces are nothing to send: the button still stops", b.button == "Stop", b.button)
        time.sleep(1); b.do("hit", "send"); check("and does", b.until(lambda s: "Stopped" in s.shown + s.sees + log(), 4), b.all[-300:]); b.clear(); b.until(quiet, 6)
        # whose card is it?
        c.tool("say", {"text": "Shall I go on with the build?"}); time.sleep(0.3); c.tool("_ui", {"do": "hide"}); time.sleep(0.3)
        b.do("error", "The disk is full."); check("an error of its own has a card", b.until(lambda s: s.surface == "result", 3), b.surface); pic("1-error")
        time.sleep(0.4); b.do("hit", "result"); time.sleep(0.4); b.do("state")
        check("a click on it opens the field, and what it said stands under it", b.surface == "command" and "The disk is full." in b.sees, (b.surface, b.sees)); pic("2-error-open")
        check("an answer now goes to Claude9’s own Claude, not to the session that wrote before", "that session" not in b.ghost, b.ghost)
        b.do("point"); time.sleep(0.4); check("close says what Esc does when the field has the keyboard", b.do("state").tip == "Close (esc)", b.tip); b.do("point", "off"); c.tool("_ui", {"do": "hide"}); time.sleep(0.4)
        # a command that Claude9 does itself leaves nothing old under the field
        b.do("nod", "Done"); b.do("open"); check("after a short word nothing old stands under the field", b.do("state").surface == "command" and b.talk <= 40, (b.talk, b.sees[:80])); b.do("press", "escape"); time.sleep(0.4)
        # sentences
        b.do("open"); b.do("nod", "Deleted “Morning news summary”. “Undo that” brings it back"); time.sleep(0.3); b.do("state")
        check("a sentence does not have to fit into the line", "brings it back" in b.sees and b.ghost in ("Reply", "What should Claude do?"), (b.ghost, b.sees)); pic("3-sentence")
        b.do("nod", "Open Notes"); check("two words still stand in the line", b.do("state").ghost == "Open Notes", b.ghost); c.tool("_ui", {"do": "hide"}); time.sleep(0.4)
        # the answer stays on its card while another program works
        c.tool("_ui", {"do": "bar", "text": "The answer is forty-two. " + "It took a while to find out, and this is why it is a little longer than usual. " * 4}); b.until(lambda s: "forty-two" in s.sees, 3); t0 = time.time()
        while time.time() - t0 < 7.2: b.do("step", "Clicking OK"); time.sleep(0.4)
        check("an answer stays readable while another program works", b.do("state").surface == "command" and "forty-two" in b.sees, (b.surface, b.sees, b.talk)); pic("4-answer"); c.tool("_ui", {"do": "hide"}); time.sleep(3.6)
    finally: c.close(); app.terminate(); app.wait(5)

def questions(out):
    app, c, b, pic = copy(out)
    try:
        b.do("ask", "click “Send” in Mail || the control is called “Send”"); b.until(lambda s: s.surface == "question")
        check("why: not said when the question says it", b.asks.split(" | ")[1] == "", b.asks)
        b.do("unask"); time.sleep(0.3); b.do("ask", "click Button “arrow up” in Messages || the control is called “Send message”"); b.until(lambda s: s.surface == "question")
        check("why: said when only the help text names it", "The control is called “Send message”" in b.asks, b.asks); pic("5-why")
        b.do("unask"); time.sleep(0.3)
        long = "; also: ".join(["three rows are deleted", "the sheet “Old numbers” is deleted", "a formula contacts a web address", "a column is replaced", "the file is saved"]) + ". I couldn’t tell for sure that it was you who said so"
        b.do("ask", f"change the sheet “Sales” in Excel || {long} || =A1 ‹U+200B›"); b.until(lambda s: s.surface == "question"); why = b.asks.split(" | ")[1]
        check("the doubt and hidden letters come before a long list", why.startswith("I couldn’t tell for sure that it was you who said so. 1 hidden character"), why); pic("6-long")
        h = b.h; b.do("yes"); time.sleep(0.3); b.do("state"); check("a spoken yes is not enough: how it counts stands below, and why they are asked stays", b.asks.split(" | ")[1] == why and 0 < b.h - h <= 22, (b.h, h, b.asks)); pic("6-yes")
        # with the keys
        b.do("hotkey"); time.sleep(0.5); b.do("state"); check("⌃Space: the keys choose now", "← →  ⏎" in b.asks, b.asks); pic("7-keys")
        b.do("answer", "left"); b.do("answer", "return"); check("⌃Space, ← and ⏎ says yes, as the card tells", b.until(lambda s: s.hit == "answered true", 3), b.hit)
        time.sleep(0.4); b.do("ask", "click “Delete” in Files"); b.until(lambda s: s.surface == "question"); b.do("hotkey"); time.sleep(0.5); b.do("answer", "return"); check("and ⏎ alone says no", b.until(lambda s: s.hit == "answered false", 3), b.hit)
    finally: c.close(); app.terminate(); app.wait(5)

def words(out):
    """The faint words behind the text. (Everyday phrases are only typed here, never sent.)"""
    app, c, b, pic = copy(out, CLAUDE9_LOCAL="1")
    try:
        b.do("open"); time.sleep(0.6); b.do("write", "open calc"); time.sleep(0.3); one = b.do("state").h
        check("what Return would do stands behind the words", "Open Calculator" in b.tail, b.tail); pic("8-tail"); b.clear()
        b.do("write", "search the web for cheap flights to rome"); time.sleep(0.3); b.do("state")
        check("also when the words fill the line", b.tail != "" and b.h > one + 12, (b.tail, b.h, one)); pic("9-tail-long"); h = b.h
        b.do("write", " a"); check("and the card does not jump with the next letters", b.do("state").h == h, (b.h, h)); b.clear(); check("back to one row", b.do("state").h == one, (b.h, one))
        b.do("write", "open שלום"); time.sleep(0.3); pic("a-hebrew"); b.clear()
        # what Return would do changes when Claude is done
        b.send("slow please"); b.until(lambda s: s.button == "Stop", 3); b.do("write", "open calc"); time.sleep(0.3); was = b.do("state").tail
        b.until(lambda s: not s.under or "⇥" not in s.tail, 14); now = b.do("state").tail
        check("the hint follows when Claude is done", "⇥" in was and "Open Calculator" in now and "⇥" not in now, (was, now)); b.clear()
        b.do("write", "open calc"); time.sleep(0.2); b.do("press", "escape"); time.sleep(0.5); b.do("hotkey"); time.sleep(0.2)
        check("a draft that comes back has its hint again", b.do("state").draft == "open calc" and "Open Calculator" in b.tail, (b.draft, b.tail)); b.clear(); b.do("press", "escape")
    finally: c.close(); app.terminate(); app.wait(5)

def elsewhere(out):
    """A display without a notch."""
    app, c, b, pic = copy(out, CLAUDE9_NOTCH="none", CLAUDE9_SENSES="ears")
    try:
        b.do("open"); time.sleep(0.4); b.do("write", "hello"); time.sleep(0.4); check("no notch: the field is one row as well", b.do("state").surface == "command" and b.h <= 70, (b.surface, b.h)); pic("b-no-notch"); b.do("point"); time.sleep(0.4); pic("c-no-notch-pointer"); b.do("point", "off"); b.clear()
        b.send("slow please"); time.sleep(1.2); pic("d-no-notch-working")
    finally: c.close(); app.terminate(); app.wait(5)

if __name__ == "__main__":
    parts = {"presses": presses, "questions": questions, "words": words, "elsewhere": elsewhere}
    a = [x for x in sys.argv[1:]]; which = [x for x in a if x in parts] or list(parts); out = next((x for x in a if x not in parts), None)
    if out: os.makedirs(out, exist_ok=True)
    for w in which: parts[w](out)
    good = sum(1 for r in results if r[1]); print(f"{good} of {len(results)} checks passed"); sys.exit(0 if good == len(results) else 1)
