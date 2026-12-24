#!/usr/bin/env python3
"""What Nine offers by himself: one line out of the notch, one button, and a dot when nobody has answered.
Everything happens in a private copy outside the visible screen. With a folder as argument it saves pictures."""
import os, re, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, EXE, INIT, check, results, wait_socket
HERE = os.path.dirname(os.path.abspath(__file__))

class Notch:
    def __init__(self, c): self.c = c
    def do(self, what, text=""):
        t, _ = self.c.tool("_ui", {"do": what, "text": text})
        m = re.search(r"surface (\w+) size (\d+)x(\d+)", t); assert m, t
        self.surface, self.w, self.h = m.group(1), int(m.group(2)), int(m.group(3))
        m = re.search(r"\noffer “(.*?)” waiting (\w+) dot (\w+) all (.*)", t); assert m, t
        self.offer, self.waiting, self.dot, self.all = m.group(1), m.group(2) == "true", m.group(3) == "true", m.group(4)
        self.ideas = re.search(r"\nideas “(.*?)”", t).group(1); self.tools = re.search(r" tools “(.*?)”", t).group(1)
        self.hit = re.search(r"\nhit (.*?) tip", t).group(1); self.draft = (re.search(r"draft “(.*?)”", t) or [None, ""])[1]
        return self
    def until(self, test, seconds=4):
        t0 = time.time()
        while time.time() - t0 < seconds:
            if test(self.do("state")): return True
            time.sleep(0.04)
        return False

def main():
    out = sys.argv[1] if len(sys.argv) > 1 else None
    if out: os.makedirs(out, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="c9offer"); sock = os.path.join(tmp, "s.sock")
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_STAGE="off", CLAUDE9_SENSES="1", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"))
    app = subprocess.Popen([EXE], env=env, stderr=subprocess.PIPE); c = None
    def pic(name):
        if not out: return
        time.sleep(0.6); c.tool("_ui", {"do": "picture", "text": os.path.join(out, name + ".png")})
    try:
        if not wait_socket(sock, app): print("Claude9 did not start"); return 2
        c = Client(env); c.call("initialize", INIT); n = Notch(c); time.sleep(0.5)
        n.do("offer", "Ana has been waiting since Monday|Draft a reply|She asked whether Thursday works for the kitchen.")
        check("an offer comes out of the notch as one row", n.until(lambda s: s.surface == "offer") and n.offer.startswith("Ana") and n.h <= 82 and 340 <= n.w <= 500, (n.surface, n.w, n.h)); pic("1-offer")
        check("no small buttons and no dot while it is on show", n.tools == "" and not n.dot, (n.tools, n.dot)); one = n.h
        n.do("point"); n.until(lambda s: s.tools == "Not now" and s.h > one, 2)
        check("under the pointer: why, and a small x", n.tools == "Not now" and n.h > one, (n.tools, n.h)); pic("2-pointer")
        n.do("point", "off"); n.until(lambda s: s.tools == "" and s.h == one, 2)
        check("and back to one row without it", n.h == one, n.h)
        n.do("offer", "yes"); n.until(lambda s: s.surface == "rest")
        check("the button: done, gone, and no dot", n.surface == "rest" and n.hit == "offer yes" and not n.dot and n.all == "", (n.surface, n.hit, n.dot, n.all))

        n.do("offer", "Two appointments overlap tomorrow at 14:00|Show me|||1.2"); n.until(lambda s: s.surface == "offer")
        t0 = time.time(); n.until(lambda s: s.surface == "rest" and s.dot, 6)
        check("nobody answers: it folds away by itself and leaves a dot", n.surface == "rest" and n.dot and n.hit == "offer left" and time.time() - t0 < 4, (n.surface, n.dot, n.hit, round(time.time() - t0, 1))); pic("3-dot")
        n.do("offer", "look"); n.until(lambda s: s.surface == "offer")
        check("the pointer on the notch brings it back", n.surface == "offer" and n.offer.startswith("Two"), n.surface)
        n.do("offer", "close"); n.until(lambda s: s.surface == "rest")
        check("the x: gone for good", n.surface == "rest" and not n.dot and n.hit == "offer closed" and n.all == "", (n.surface, n.dot, n.hit))

        n.do("offer", "The contract is due today|Open it|||0.8"); n.until(lambda s: s.surface == "rest" and s.dot, 5)
        n.do("ideas", "live"); n.do("open"); n.until(lambda s: s.ideas != "")
        check("in the field it is the first suggestion", n.surface == "command" and n.ideas.split(" | ")[0] == "The contract is due today", n.ideas); pic("4-field")
        time.sleep(0.45); n.do("press", "tab"); n.until(lambda s: s.hit == "offer yes")
        check("Tab takes it, and nothing is sent to Claude", n.hit == "offer yes" and n.draft == "" and n.all == "", (n.hit, n.draft, n.all))
        n.do("press", "escape"); n.until(lambda s: s.surface == "rest")

        n.do("offer", "Shall I get to know you?|Yes, go ahead|I read short pieces of your calendar, mail and messages. Your own Claude sums them up, and what I learn stays on this Mac. Afterwards I look a few times a day for what is new.|always|45")
        n.until(lambda s: s.surface == "offer"); time.sleep(0.3); n.do("state")
        check("where a yes needs to know more, that always stands there", n.surface == "offer" and n.h > one + 25 and n.w <= 500, (n.w, n.h)); pic("5-told")
        n.do("ask", "send the email || it would be sent to Ana"); n.until(lambda s: s.surface == "question" and s.offer == "")
        check("a question goes first", n.surface == "question" and n.offer == "", (n.surface, n.offer))
        n.do("offer", "Your export is done|Show me"); time.sleep(0.4); n.do("state")
        check("nothing is offered over a question", n.surface == "question", n.surface)
        n.do("unask"); n.until(lambda s: s.surface != "question")
        check("after the question the offer is not lost", "test." in n.all, (n.surface, n.all))
        n.do("offer", "gone"); time.sleep(0.2); n.do("state")
        check("what is no longer so goes from the list", n.all == "" and not n.waiting, n.all)
        n.until(lambda s: s.surface == "rest", 8)
        n.do("offer", "The document “Quarterly numbers for the northern region” is due today at five|Open the document now please|||30"); n.until(lambda s: s.surface == "offer")
        check("a long line stays within the notch", n.w <= 500 and n.h <= 100, (n.w, n.h, n.offer)); pic("6-long")
        n.do("offer", "close"); n.until(lambda s: s.surface == "rest")

        # In a call, or where the screen is shown to others: news they wait for comes at once, but without the name.
        news = "Ana has answered|Open it|She writes that Thursday works.|||News about something you’re waiting for."
        c.tool("_hear", {"do": "around", "text": "call"}); n.do("offer", news); n.until(lambda s: s.surface == "offer")
        check("in a call news comes without the name", n.offer.startswith("News about") and "Ana" not in n.offer, n.offer)
        n.do("point"); n.until(lambda s: s.tools == "Not now", 2); time.sleep(0.3)
        why = c.tool("_ui", {"do": "offer", "text": "why"})[0].splitlines()[0]
        check("and nothing under the pointer gives it away", "Ana" not in why and "Thursday" not in why and n.do("state").h <= 82, (n.h, why)); n.do("point", "off")
        n.do("offer", "yes"); n.until(lambda s: s.offer.startswith("Ana"))
        check("its button brings it with the name", n.surface == "offer" and n.offer.startswith("Ana has answered") and n.hit != "offer yes", (n.surface, n.offer, n.hit))
        n.do("offer", "yes"); n.until(lambda s: s.hit == "offer yes")
        check("and then the button does what it says", n.hit == "offer yes" and n.all == "", (n.hit, n.all)); n.until(lambda s: s.surface == "rest")
        c.tool("_hear", {"do": "around", "text": ""}); n.do("offer", news); n.until(lambda s: s.surface == "offer")
        check("after the call it has its name at once", n.offer.startswith("Ana has answered"), n.offer); n.do("offer", "close")
    finally:
        if c: c.close()
        app.terminate()
        try: app.wait(5)
        except subprocess.TimeoutExpired: app.kill()
    good = sum(1 for r in results if r[1]); print(f"{good} of {len(results)} checks passed")
    return 0 if good == len(results) else 1

if __name__ == "__main__": sys.exit(main())
