#!/usr/bin/env python3
"""The notch and its typing box, tried on a stage outside the screen: nobody sees it and it never takes the keyboard.

Several lines, letters that get smaller, the arrow keys, the draft, the pin, what stands there while Claude works, and
the cards around it. With a folder as argument it also saves pictures of Claude9's own window.
"""
import os, re, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, EXE, INIT, check, results, wait_socket
HERE = os.path.dirname(os.path.abspath(__file__))

class Box:
    def __init__(self, c): self.c = c
    def do(self, what, text="", **more):
        t, bad = self.c.tool("_ui", dict(more, do=what, text=text))
        if what in ("log", "bar", "hide", "picture") or bad: return t
        m = re.search(r"surface (\w+) size (\d+)x(\d+) .*key (\w+) window (\d+) .*chosen (.*) field (\d+)x(\d+) caret (\d+) under “(.*) \| (.*)” line “(.*)” draft “(.*)” letters ([\d.]+) pinned (\w+)", t, re.S)
        assert m, t
        self.surface, self.w, self.h, self.key, self.win = m[1], int(m[2]), int(m[3]), m[4] == "true", m[5]
        self.fw, self.fh, self.caret, self.under, self.hint, self.line, self.draft, self.size, self.pinned = int(m[7]), int(m[8]), int(m[9]), m[10], m[11], m[12], m[13], float(m[14]), m[15] == "true"
        n = re.search(r"button (.*?) ghost “.*?” tools “(.*?)” small “(.*?)” asks “(.*?)” shown", t, re.S); self.button, self.tools, self.small, self.asks = n[1], n[2], n[3], n[4]
        return self
    def until(self, test, seconds=6):
        t0 = time.time()
        while time.time() - t0 < seconds:
            if test(self.do("state")): return True
            time.sleep(0.04)
        return False

def main():
    out = sys.argv[1] if len(sys.argv) > 1 else None
    if out: os.makedirs(out, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="c9box"); sock = os.path.join(tmp, "s.sock")
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_STAGE="off", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"))
    app = subprocess.Popen([EXE], env=env, stderr=subprocess.PIPE); c = None
    def pic(name):
        if not out: return
        time.sleep(0.55); c.tool("_ui", {"do": "picture", "text": os.path.join(out, name + ".png")})
    try:
        if not wait_socket(sock, app): print("Claude9 did not start"); return 2
        c = Client(env); c.call("initialize", INIT); b = Box(c); time.sleep(0.5)
        b.do("open")
        check("the field opens", b.until(lambda s: s.surface == "command"), b.surface)
        one = b.do("state").h
        line = b.fh
        check("empty: one line of large letters", 22 <= line <= 25 and b.size == 17, f"{b.fh} {b.size}"); pic("1-empty")
        check("the open box is one row: nothing stands under the field", b.h <= 82 and b.under == "What should Claude do?" and b.hint == "" and b.tools == "", (b.h, b.under, b.hint, b.tools))
        b.do("point"); time.sleep(0.3); b.do("state"); check("pin and close come only with the pointer, and move nothing", b.tools == "Keep open, Close" and b.h == one, (b.tools, b.h, one)); pic("1-pointer")
        b.do("point", "off"); check("and go with it", b.tools == "", b.tools)
        b.do("write", "open the sales sheet"); pic("2-short")
        check("a short text stays on one line", b.fh == line and b.h == one and b.size == 17, f"{b.fh} {b.h} {one}")
        b.do("press", "shift-return"); b.do("write", "and make the headings bold")
        check("⇧Return begins a new line and the box grows", b.draft == "open the sales sheet\nand make the headings bold" and b.fh > 40 and b.h > one + 12 and b.size == 17, f"{b.fh} {b.h}"); pic("3-two")
        b.do("press", "option-return"); b.do("write", "then sort by date"); b.do("press", "option-return"); b.do("write", "and save a copy as PDF")
        check("four lines: smaller letters, all in view", b.size == 15 and b.fh > 68 and b.w == 600, f"{b.size} {b.fh} {b.w}"); pic("4-four")
        b.do("write", "\n" + "\n".join(f"line {i} of a longer list of wishes" for i in range(5, 25)))
        check("many lines: small letters, then it scrolls inside the notch", b.size == 13.5 and b.fh == 190 and b.h <= 450, f"{b.size} {b.fh} {b.h}"); pic("5-many")
        b.do("press", "all"); b.do("press", "delete")
        check("emptied: back to one line of large letters", b.draft == "" and b.fh == line and b.size == 17 and b.h == one, f"{b.fh} {b.size} {b.h}")
        b.do("press", "undo")
        check("⌘Z brings the text back", b.draft.startswith("open the sales sheet\nand make") and b.size == 13.5, b.draft[:60])
        b.do("press", "all"); b.do("press", "delete")
        long = "please " * 30
        b.do("write", long)
        check("a long line wraps instead of running out of sight", b.fh > 45 and b.size < 17, f"{b.fh} {b.size}")
        # the draft
        b.do("press", "escape"); b.until(lambda s: s.surface == "rest")
        check("esc closes it, the words stay for the next time", b.surface == "rest" and b.draft == long, f"{b.surface} {b.draft[:30]!r}")
        b.do("open", long); b.do("press", "all"); b.do("press", "delete")
        # sending and going back through commands
        b.do("write", "first command"); b.do("press", "return")
        done = lambda s: s.surface == "command" and s.button in ("Send", "Listen to me") and s.under in ("What should Claude do?", "Reply")
        check("Return sends: the field is empty, and it stays open", b.draft == "" and b.surface == "command", b.surface)
        b.until(lambda s: not done(s), 1); b.until(done, 8); c.tool("_ui", {"do": "hide"})
        b.do("open"); b.do("write", "second\nwith two lines"); b.do("press", "return"); b.until(lambda s: not done(s), 1); b.until(done, 8); c.tool("_ui", {"do": "hide"})
        b.do("open"); b.do("write", "a draft"); b.do("press", "up")
        check("↑ brings the last command back", b.draft == "second\nwith two lines", b.draft)
        b.do("press", "up")
        check("↑ inside several lines only moves the caret", b.draft == "second\nwith two lines" and b.caret < 8, f"{b.draft!r} {b.caret}")
        b.do("press", "up")
        check("↑ again: the one before", b.draft == "first command", b.draft)
        b.do("press", "down"); b.do("press", "down")
        check("↓ comes back down to the draft", b.draft == "a draft", b.draft)
        b.do("press", "all"); b.do("press", "delete")
        # the pin
        b.do("pin")
        check("the pin holds the field open", b.pinned and b.surface == "command")
        b.do("write", "slow please"); b.do("press", "return")
        ok = b.until(lambda s: s.surface == "command" and s.button == "Stop" and s.under != "", 3)
        check("while Claude works what it does stands in the same row, and the button stops it", ok and b.draft == "" and b.h == one, f"{b.surface} {b.under!r} {b.button} {b.h} {one}"); pic("6-working")
        b.do("write", "and this too"); b.do("press", "return")
        check("a follow-up can be sent meanwhile", b.draft == "" and b.surface == "command")
        check("then it is quiet again, still open", b.until(done, 20) and b.surface == "command", (b.under, b.button)); pic("7-after")
        b.do("point"); time.sleep(0.3); check("the answer can be copied, with the pointer on it", b.do("state").tools == "Copy the answer, Keep open, Close", b.tools); pic("7-pointer"); b.do("point", "off")
        log = b.do("log")
        check("both are in the conversation under it", "slow please" in log and "and this too" in log, log[-200:])
        b.do("pin", "off"); b.do("elsewhere")
        check("without the pin it goes when the person turns to another app", b.until(lambda s: s.surface == "rest", 3), b.surface)
        # what could be done now, under the empty field
        ideas = lambda: re.search(r"ideas “(.*)”", c.tool("_ui", {"do": "state"})[0])[1]
        b.do("open"); b.do("write", "/new"); b.do("press", "return"); time.sleep(0.2); b.do("ideas"); shown = ideas()
        check("suggestions stand under the empty field", shown == "Draft a reply | Sum up this mail" and one + 15 < b.do("state").h <= one + 30, (shown, b.h, one)); pic("10-ideas")
        b.do("write", "x"); gone = ideas(); b.do("press", "delete")
        check("a letter hides them, and without it they are back", gone == "" and ideas() == shown and b.do("state").h > one + 15, (gone, ideas(), b.h))
        time.sleep(0.45); b.do("press", "tab"); check("Tab takes the first one", b.until(lambda s: s.draft == "" and "Draft a reply to this mail" in s.do("log")) and "Draft a reply to this mail" in b.do("log"), b.do("log")[-160:])
        b.until(done, 8); c.tool("_ui", {"do": "hide"})
        b.do("open"); b.do("write", "/new"); b.do("press", "return"); time.sleep(0.2); b.do("ideas"); time.sleep(0.45); b.do("option", "2"); check("⌥2 takes the second", b.until(lambda s: "Sum up this mail" in s.do("log")) and "Sum up this mail" in b.do("log"), b.do("log")[-160:])
        b.until(done, 8); c.tool("_ui", {"do": "hide"})
        b.do("open"); b.do("write", "/new"); b.do("press", "return"); time.sleep(0.2); b.do("ideas"); b.do("press", "escape"); b.until(lambda s: s.surface == "rest"); b.do("open"); check("closed and opened again: not the old ones", ideas() == "", ideas())
        t0 = time.time(); b.do("ideas", "live"); time.sleep(0.4); print(f"        what fits the app in front now: {len([x for x in ideas().split(' | ') if x])} suggestion(s)"); b.do("ideas", "none"); b.do("press", "escape")
        b.do("glance"); check("the small card is one row: what is being watched", b.until(lambda s: s.surface == "glance") and b.h <= 82 and b.small.startswith("Watching ") or b.small.startswith("Eyes closed"), (b.h, b.small)); pic("8-glance"); b.do("glance", "off")
        c.tool("_ui", {"do": "bar", "text": "This is an answer.\nIt has two lines."})
        check("an answer that comes while it is closed opens it, without the keyboard", b.until(lambda s: s.surface == "command") and "offered true" in c.tool("_ui", {"do": "state"})[0]); pic("9-answer")
        b.do("point"); time.sleep(0.3); check("nothing but the words, and with the pointer: copy and close", b.do("state").tools == "Copy the answer, Close", b.tools); pic("9-pointer"); b.do("point", "off")
        low = b.h; b.do("click"); check("a click on it: the field is there, the words under it", b.until(lambda s: s.under == "Reply", 5) and b.h > low + 15, (b.h, low, b.under)); pic("9-reply"); c.tool("_ui", {"do": "hide"})
        # the cards that are not the box
        c.tool("say", {"text": "The build is finished."}); check("what another session says: only its words", b.until(lambda s: s.surface == "result") and b.h <= 82, (b.surface, b.h)); pic("a-session")
        b.do("point"); time.sleep(0.3); check("with the pointer: reply, copy, close", b.do("state").tools in ("Reply, Copy, Close", "Copy, Close"), b.tools); pic("a-pointer"); b.do("point", "off"); c.tool("_ui", {"do": "hide"})
        b.do("ask", "click “Send” in Mail"); check("a question is one line and its answers", b.until(lambda s: s.surface == "question") and b.asks.startswith("Click “Send” in Mail? | This is a test |") and b.h <= 130, (b.h, b.asks)); pic("b-question"); b.do("unask")
        c.tool("_stop"); check("stopped: one row with the way to go on", b.until(lambda s: s.surface == "result") and b.h <= 82, (b.surface, b.h)); pic("c-stopped"); c.tool("_stop", {"on": False})
        check("the keyboard was never taken", not b.do("state").key)
    finally:
        if c: c.close()
        app.terminate()
        try: app.wait(5)
        except subprocess.TimeoutExpired: app.kill()
    good = sum(1 for r in results if r[1]); print(f"{good} of {len(results)} checks passed")
    return 0 if good == len(results) else 1

if __name__ == "__main__": sys.exit(main())
