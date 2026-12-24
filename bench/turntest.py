#!/usr/bin/env python3
"""Handing over and going on: a step that is the person's, tasks for later, and commands that were cut off.
bench/standin.py plays Claude, the test window plays the shop, and the test plays the person. No network, no account.

  python3 bench/turntest.py [first|second|third|fourth]     all of it takes about five minutes, each part about a quarter of that
  The fourth part needs no window: it can run beside another one.
"""
import base64, calendar, json, os, re, shutil, signal, subprocess, sys, tempfile, threading, time
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
from common import APP, EXE, start_target, shown
from selftest import Client, INIT, wait_socket

SHOP = {"title": "Checkout – Shop", "page": "https://shop.test/checkout", "text": "checkout total 24 euro card number pay now", "fields": ["the card"]}
def page(**a): return dict(SHOP, **a)
THANKS = page(title="Order 1234 – Shop", page="https://shop.test/done", text="thank you for your order 1234 total 24 euro", fields=[])
NATIVE = {"title": "Installer", "text": "introduction read me license destination install", "names": ["introduction", "read me", "license", "destination", "install"]}

# what the window was, what it is now, how the person and the window are at rest, and what follows from it
JUDGED = [
    ("nothing has changed", {}, page(), "wait"),
    ("the words that Claude named are there", {"until": ["Thank you for your order"]}, THANKS, "done"),
    ("in any spelling and spacing", {"until": ["THANK  you for\nyour Order"]}, THANKS, "done"),
    ("not while they are typing", {"until": ["thank you for your order"], "idle": 0.2, "rest": 0.1}, THANKS, "wait"),
    ("words that were there before say nothing", {"until": ["total 24 euro"], "base": page(fields=[], text="total 24 euro")}, page(fields=[], text="total 24 euro and more"), "wait"),
    ("nobody named any words, but the page says that it has worked", {}, THANKS, "look"),
    ("that is seen after two seconds already", {"since": 3, "idle": 1.2, "rest": 0.9}, THANKS, "look"),
    ("but not in the first moment", {"since": 1}, THANKS, "wait"),
    ("another page without a word of success", {}, page(title="Account – Shop", page="https://shop.test/account", text="your account", fields=[]), "look"),
    ("the bank wants a code: still theirs", {}, page(title="Your bank", page="https://bank.test/3ds", text="enter the code we sent", fields=["the code"]), "wait"),
    ("a wrong password brings the same form again", {}, page(page="https://shop.test/checkout?error=1", text="that did not work, try again"), "wait"),
    ("the card field is gone, and the page is the same", {}, page(text="one moment", fields=[]), "look"),
    ("they are looking at another tab", {}, page(title="Mail", page="https://mail.test", text="inbox thank you", fields=[], tabs=["Checkout – Shop", "News"]), "wait"),
    ("unless the words are in that tab", {"until": ["order 77 confirmed"]}, page(title="Mail", page="https://mail.test", text="order 77 confirmed", fields=[], tabs=["Checkout – Shop"]), "done"),
    ("a small window of the bank is in front of it", {}, page(elsewhere=True, page="", text="approve in your app", fields=[]), "wait"),
    ("the window was closed", {}, {"open": False}, "look"),
    ("the number of new messages in the title is no new page", {}, page(title="(3) Checkout – Shop"), "wait"),
    ("scrolling a page is not being done", {"base": page(fields=[], names=["a", "b", "c", "d"])}, page(fields=[], names=["w", "x", "y", "z"]), "wait"),
    ("in an app, a wholly different window is a sign", {"base": NATIVE}, dict(NATIVE, text="installing", names=["the installation is running", "cancel"]), "look"),
    ("and a slightly different one is not", {"base": NATIVE}, dict(NATIVE, names=NATIVE["names"][:4] + ["continue"]), "wait"),
    ("something is gone that was to go", {"base": dict(NATIVE, text="rendering 40 percent"), "gone": ["Rendering"]}, dict(NATIVE, text="ready"), "done"),
    ("the app does not answer", {}, {"silent": True}, "wait"),
    ("asked twice already: it waits longer", {"tries": 2, "since": 15}, page(title="Account – Shop", page="https://shop.test/account", fields=[]), "wait"),
    ("and then looks again", {"tries": 2, "since": 25}, page(title="Account – Shop", page="https://shop.test/account", fields=[]), "look"),
    ("asked fourteen times: only the words count now", {"tries": 14}, page(title="Account – Shop", page="https://shop.test/account", fields=[]), "wait"),
    ("a page that never rests, with the words on it", {"until": ["paid in full"], "rest": 0, "idle": 4}, page(text="paid in full 04:59", fields=[]), "done"),
    ("the card was declined: still theirs", {}, page(text="your payment was not approved try another card"), "wait"),
    ("and so it is when the page says it in the words of success", {}, page(page="https://shop.test/checkout?e=2", text="payment could not be completed not confirmed"), "wait"),
    ("the bank's page is “verified by” somebody", {}, page(title="Your bank", page="https://bank.test/3ds", text="verified by visa enter the code we sent", fields=["the code"]), "wait"),
    ("it has worked, and the page wants to sell something more", {}, page(text="payment successful save this card for later", fields=["the card"]), "look"),
    ("declined on a page of its own: Claude looks", {}, page(title="Declined – Shop", page="https://shop.test/declined", text="your payment was not successful", fields=[]), "look"),
    ("the list came only in part: what is missing in it may be there", {}, page(partial=True, text="checkout total", fields=[]), "wait"),
    ("nor are words gone then", {"base": dict(NATIVE, text="rendering 40 percent"), "gone": ["Rendering"]}, dict(NATIVE, text="", names=["introduction", "read me", "license", "destination"], partial=True), "wait"),
    ("a window of progress that closes is what was waited for", {"base": dict(NATIVE, text="rendering 40 percent"), "gone": ["Rendering"]}, {"open": False, "text": "library"}, "done"),
    ("an app that has ended is not", {"base": dict(NATIVE, text="rendering 40 percent"), "gone": ["Rendering"]}, {"open": False, "quit": True}, "look"),
    ("a page that loads is empty for a moment", {"base": dict(NATIVE, text="rendering 40 percent"), "gone": ["Rendering"], "missing": 0.4}, dict(NATIVE, text=""), "wait"),
    ("“Keep me signed in” is no sign of having signed in", {}, page(title="Sign in – Shop", text="email password keep me signed in", fields=["the password"]), "wait"),
    ("nor is the same without a field", {"base": page(text="one moment", fields=[])}, page(text="one moment stay signed in remember me", fields=[]), "wait"),
    ("but this is", {"base": page(text="email password", fields=[])}, page(text="you are now signed in", fields=[]), "look"),
    ("in German", {}, page(title="Bestellung", page="https://laden.test/fertig", text="vielen dank für ihre bestellung", fields=[]), "look"),
]
# how Claude ends a turn, and what the person is to do according to it ("" : nothing, it is just an answer)
ENDINGS = [
    ("Everything is filled in. Once you've paid, I'll save the receipt.", "Once you've paid, I'll save the receipt"),
    ("The checkout is open. Pay with your card. When that's done, I'll carry on.", "Pay with your card"),
    ("Please sign in to YouTube. Let me know when you’re done.", "Please sign in to YouTube"),
    ("I'll add the thumbnail as soon as you've verified your phone number.", "I'll add the thumbnail as soon as you've verified your phone number"),
    ("Tell me when you've entered the code and I'll finish the rest.", "Tell me when you've entered the code and I'll finish the rest"),
    ("Your sign-in page is in front. After you log in, I’ll download the invoice.", "After you log in, I'll download the invoice"),
    ("The bank needs your approval in its app. I'll go on once it's done.", "The bank needs your approval in its app"),
    ("Approve the sign-in on your phone. Then I'll go on.", "Approve the sign-in on your phone"), ("The form is ready. It needs your signature. I'll send it once that's done.", "It needs your signature"),
    ("I can't get in without your password. Sign in, and I'll carry on.", "Sign in, and I'll carry on"), ("The page asks for your card. Pay, then I'll save the receipt.", "Pay, then I'll save the receipt"),
    ("Enter your card details and I'll save the receipt when it's done.", "Enter your card details and I'll save the receipt when it's done"),
    ("I've started the job. I'll open it when it's done.", ""), ("I've started building the app in the background. When it's finished, I'll open it for you.", ""), ("I'll open it for you when it's finished.", ""),
    ("Your flight is confirmed. I'll add it to your calendar once it's done.", ""), ("The download is running. Once it's done, I'll unzip it.", ""), ("Your payment went through. I'll save the receipt once the mail arrives.", ""),
    ("The build is running. I'll tell you when it's done.", ""), ("Let me look at it, then I'll fix it.", ""), ("I've asked the big Claude to write it. I'll put it in Documents when it's finished.", ""),
    ("Done. Let me know if you want me to pick another colour.", ""), ("Done. The file is in Documents.", ""), ("I can sign you up for more if you'd like.", ""),
    ("I'll remind you when it's time to pay.", ""), ("The code runs when you press the button.", ""), ("It's paid. The receipt is in Downloads.", ""),
    ("Shall I go on once you've paid?", ""), ("I'll let you know when the payment arrives.", ""), ("You can change the card any time you like.", ""), (".", ""),
    ("Once you've paid, the shop sends a receipt. I have added the order to your notes. It is under Orders. The total is 24 euros.", ""),
]
REFUSED = [("don't send it", "send"), ("the mail to Anna, don't send it", "send"), ("no, please don't delete that", "delete"), ("actually don’t post it after all", "send"), ("wait, do not send the invoice", "send"), ("never delete my photos", "delete"),
           ("why is there no reply from Bob", ""), ("don't forget to send it", ""), ("tell me who did not reply", ""), ("is there a mail that I did not send", ""), ("what if we don't stop", ""), ("send it to Anna, not to Bob", ""), ("continue", "")]
NOW = calendar.timegm((2026, 12, 22, 12, 0, 0)) + time.timezone       # noon here, a Tuesday

def send_lock(turn, on): turn(do="lock", on=on)
def b64(o): return base64.b64encode((o if isinstance(o, str) else json.dumps(o)).encode()).decode()
def steps(*l): return "steps64 " + b64({"steps": list(l)})

def fourth(check, notes, until, turn, listed, send, after, open_yours, restart, down, said):
    """The awkward moments: two things at once, files, times, and Claude9 closed in the middle."""
    def reads(): return len(notes("read")) + len(notes("read mid-turn"))
    def drop_all():
        for i in re.findall(r"#(\d+) \w+", listed()): turn(do="chosen", card=f"unfinished.{i}", text="Drop it")
        until(lambda: listed() == "")
    def rest(): until(lambda: turn(do="busy") == "no"); time.sleep(0.15); turn(do="due")
    def ask(text):
        """Typed, taken by Claude, and that turn has ended."""
        m = len(notes("message")); send(text); until(lambda: len(notes("message")) > m); rest()
    def put(name, text="x", how="w"):
        with open(os.path.join(down, name), how) as f: f.write(text)
    # 1. Typed, or pressed on a card, in the very moment in which a turn ends.
    r = reads(); late = []
    for n in range(16):
        send("say64 " + b64("Fine.")); time.sleep(0.13 + 0.02 * (n % 8))
        if n < 8: send("silent two")
        else: turn(do="asked", text="silent two")
        if not until(lambda: reads() >= r + 2 * (n + 1), 4): late.append(n); r = reads() - 2 * (n + 1)
    check("typed or pressed just when a turn ends: nothing gets lost", not late, str(late)); check("and nothing is left over", until(lambda: listed() == ""), listed())
    # 2. Stopped in the very moment in which a turn ends: what the person has been given an answer to is not kept as stopped.
    wrong, both = [], [0, 0]
    for n in range(12):
        m = said(); send("steps64 " + b64({"steps": [{"wait": 50}], "say": "Fine."}) + (" linger" if n > 8 else "")); time.sleep(0.03 + 0.04 * n); send("/stop"); time.sleep(0.4); l, answered = listed(), said() > m
        both[answered] += 1
        if bool(l) == answered: wrong.append(f"{n}: {'answered' if answered else 'not answered'}, {l or 'nothing kept'}")
        rest(); drop_all()
    check(f"stopped just when a turn ends: kept only when there was no answer yet ({both[0]} times, and {both[1]} times there was one)", not wrong and all(both), "; ".join(wrong))
    # 3. Stopped between Return and Claude: it never gets there.
    turn(do="lag", ms=700); m = len(notes("message")); send("slow look around"); time.sleep(0.3); send("/stop"); time.sleep(1.2); turn(do="lag", ms=0); l = listed()
    check("stopped before Claude has it: it does not get it, and it is kept", len(notes("message")) == m and "slow look around” tries 0 why You stopped it." in l, f"{len(notes('message')) - m} {l}")
    k = len(notes("unfinished")); send("continue"); check("and “continue” takes it up", after("unfinished", k), listed()); until(lambda: listed() == "")
    # 4. Claude takes its time to stop, and meanwhile they say that they are done with something.
    ask("wait for it " + steps({"yours": "Sign in", "until": ["never"]})); send("stubborn look around"); until(lambda: "stubborn" in listed()); time.sleep(0.6); k = len(notes("handback"))
    send("/stop"); time.sleep(0.3); turn(do="chosen", card="yours", text="I’m done"); check("asked for while a stop still takes effect: it goes on after that", after("handback", k, 6), listed()); rest(); drop_all()
    # 5. It is handed over, and only Claude's closing words fail.
    ask("buy it failend " + steps({"yours": "Pay", "until": ["never"]})); l = listed()
    check("handed over, and then Claude's limit is used up: one entry, not two", "yours “Pay”" in l and "\n" not in l, l); send("never mind"); until(lambda: listed() == "")
    # 6. What waits for Claude's limit to end obeys them, too.
    ask("delete the old item failend " + steps({"wait": 50})); l, a = listed(), turn(do="allowed"); ask("silent, don't delete it"); b = turn(do="allowed")
    check("“don't delete it” holds for what waits for Claude's limit to end", " later “delete the old item" in l and "limit" in l and "delete×1" in a and "delete×0" in b, f"{listed()} / {a} / {b}"); drop_all()
    # 7. A plan is about what it says, and not about the rest of the command that it came from.
    k = len(notes("later")); send("delete the old one and " + steps({"later": "say hello linger " + steps({"wait": 50}), "in": 0.02})); l = after("later", k)
    check("a plan is told that the rest of its command is not meant now", l and "whose other parts are not meant now: “delete the old one" in l[0]["text"], str(l)); time.sleep(0.7); send("/stop"); until(lambda: "why You stopped it." in listed())
    k = len(notes("unfinished")); send("continue"); u = after("unfinished", k); check("and it is still only that after a stop", u and "say hello linger" in u[0]["text"] and "delete the old one" not in u[0]["text"], f"{u} {listed()}"); rest(); drop_all()
    # 8. Files: there before the plan is noted; still being written in the last moment.
    k = len(notes("answer")); send("unpack " + steps({"wait": 900}, {"later": "unpack it", "file": "~/Downloads/*.dmg"})); time.sleep(0.5); put("a.dmg"); a = after("answer", k)
    check("a file that has come while it was being planned", a and a[0]["error"] and "“a.dmg” has arrived already" in a[0]["text"], str(a)); until(lambda: listed() == "")
    k = len(notes("later")); send("play " + steps({"later": "play it", "file": "~/Downloads/*.mov"})); until(lambda: "play it" in listed()); put("a.mov"); until(lambda: "play it" in turn(do="due"), 6); put("a.mov", "more", "a"); time.sleep(1.1); early = len(notes("later")) - k
    check("still being written in the last moment: it waits until that is over", early == 0 and after("later", k, 9), f"{early} {listed()}"); until(lambda: listed() == "")
    # 9. “When I am back”, and the Mac is locked in between.
    turn(do="press"); k = len(notes("later")); send("greet me " + steps({"later": "say welcome", "back": True})); until(lambda: "say welcome" in listed()); time.sleep(1.2); early = len(notes("later")) - k
    send_lock(turn, True); time.sleep(1.2); send_lock(turn, False); turn(do="press"); check("whoever locks the Mac is away, and is back after that", early == 0 and after("later", k, 9), f"{early} {listed()}"); until(lambda: listed() == "")
    # 10. Every weekday, planned for a Saturday.
    send("remind me " + steps({"later": "stand up", "at": "2027-01-02 09:00", "every": "weekday"})); until(lambda: "stand up" in listed()); l = listed(); check("every weekday, from a Saturday on: that is Monday", "Mon 4 Jan" in l, l)
    # 11. Closed while Claude goes on with their step. A file comes meanwhile, and something had been put off.
    send("call " + steps({"later": "call home", "in": 5})); until(lambda: "call home" in listed()); i = re.search(r"#(\d+) later “call home”", listed()); turn(do="chosen", card=f"unfinished.{i[1] if i else 0}", text="In 10 minutes")
    ask("read " + steps({"later": "read it", "file": "~/Downloads/*.pdf"}))
    ask("buy it " + steps({"yours": "Sign in", "until": ["never"], "next": "linger " + steps({"wait": 50})})); k = len(notes("handback")); turn(do="chosen", card="yours", text="I’m done"); after("handback", k); time.sleep(0.6)
    k = len(notes("later")); restart(lambda: put("r.pdf")); l = listed()
    check("closed while it went on with their step: one entry, not two", "yours" not in l and l.count("buy it") == 1 and "why Claude9 was closed in the middle of it." in l, l)
    check("what was put off stays put off", "put off until" in l, l)
    f = after("later", k, 9); check("a file that came while Claude9 was closed has arrived", f and "r.pdf" in f[0]["text"], f"{f} {listed()}"); rest(); drop_all()
    # 12. Closed just after a step was handed over.
    send("rent it linger " + steps({"yours": "Sign here", "until": ["never"]})); open_yours("Sign here"); time.sleep(0.3); a = listed(); restart(); l = listed()
    check("closed right after a handover: one entry, not two", "cut going" in a and "yours “Sign here”" in l and "cut" not in l, f"{a} / {l}"); drop_all()
    # 13. Words that take something back, and words that only sound like it.
    wrong = [f"{t} → {g or 'nothing'}" for t, w in REFUSED for g in [turn(do="refused", text=t)] if g != w]
    check(f"what takes something back, from {len(REFUSED)} sentences", not wrong, "; ".join(wrong))

def main(part):
    tmp = tempfile.mkdtemp(prefix="c9turn"); home = os.path.join(tmp, "home"); down = os.path.join(home, "Downloads"); os.makedirs(down)
    sock, state, log = (os.path.join(tmp, n) for n in ("s.sock", "window", "log"))
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_PARTS="1", CFFIXED_USER_HOME=home, CLAUDE9_LOCAL="1", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"),
               CLAUDE9_FRONT=APP if part != "fourth" else "Dock", CLAUDE9_HANDS="0", CLAUDE9_ASKING="sensible", CLAUDE9_CONFIRM_SECONDS="1", C9_STANDIN_LOG=log)
    eng = subprocess.Popen([EXE, "--headless"], env=env); bench = c = None; ok = bad = 0
    def check(name, good, detail=""):
        nonlocal ok, bad
        ok, bad = ok + bool(good), bad + (not good)
        print(f"  {'ok  ' if good else 'FAIL'} {name}" + ("" if good else f"   — {detail}"), flush=True)
    def notes(kind):
        try: return [r for r in map(json.loads, open(log)) if r["kind"] == kind]
        except (OSError, ValueError): return []
    def until(f, secs=8.0):
        t0 = time.time()
        while time.time() - t0 < secs:
            v = f()
            if v: return v
            time.sleep(0.03)
        return None
    def turn(**a): return c.tool("_turn", a)[0]
    def listed(): return turn(do="list")
    def send(text): c.tool("_submit", {"text": text})
    def press(label): turn(do="press"); return c.tool("click", {"label": label, "app": APP})
    def pay(): turn(do="press"); bench.send_signal(signal.SIGUSR1)
    def after(kind, n, secs=9.0): return until(lambda: notes(kind)[n:] or None, secs)
    def quiet(): return until(lambda: "going" not in listed() and len(notes("read")) <= len(notes("ended")) + 999 and not c.tool("_turn", {"do": "busy"})[0] == "yes", 9)
    def count(): return shown(state, "Count") or 0
    try:
        if not wait_socket(sock, eng): print("engine did not start"); return 2
        c = Client(env); c.call("initialize", INIT)
        if part == "first":
            wrong = []
            for name, a, now, want in JUDGED:
                a = dict(a); got = turn(do="judge", base=a.pop("base", SHOP), now=now, **a)
                if got.split(":")[0] != want: wrong.append(f"{name}: {got}")
            check(f"when they are done, from {len(JUDGED)} pairs of windows", not wrong, "; ".join(wrong))
            wrong = [f"{t[-60:]} → {g}" for t, w in ENDINGS for g in [turn(do="asks", text=t)] if g != (w or "nothing")]
            check(f"what Claude waits for, from {len(ENDINGS)} answers", not wrong, "; ".join(wrong))
            TIMES = [("17:30", "Tue 17:30"), ("9:15", "Wed 09:15"), ("5pm", "Tue 17:00"), ("8:05 am", "Wed 08:05"), ("2026-12-24 09:00", "Thu 09:00"), ("2026-12-24T09:00", "Thu 09:00"), ("2020-01-01 09:00", "no time"), ("soon", "no time")]
            def local(t): return "no time" if t == "no time" else time.strftime("%a %H:%M", time.localtime(int(t)))
            wrong = [f"{t} → {g}" for t, w in TIMES for g in [local(turn(do="time", text=t, now=NOW))] if g != w]
            wrong += [f"{t} → {g}" for t, w in [("You've hit your limit · resets 5pm (Europe/London)", "Tue 17:01"), ("Claude usage limit reached. Your limit will reset at 3:30pm", "Tue 15:31"), ("limit reached, resets Dec 24, 9am", "Thu 09:01"), ("The page did not load", "no time"), ("resets at 5pm", "no time")]
                      for g in [local(turn(do="resets", text=t, now=NOW))] if g != w]
            wrong += [f"every {e} → {g}" for e, at, late, w in [("day", "17:30", 1, "Wed 17:30"), ("weekday", "2026-12-25 09:00", 1, "Mon 09:00"), ("week", "17:30", 1, "Tue 17:30"), ("hour", "17:30", 1, "Tue 18:30"), ("day", "17:30", 3 * 86400, "Sat 17:30")]
                      for g in [turn(do="next", at=at, every=e, now=NOW, after=late)] if g != w]
            check("times, times that come back, and when Claude's limit ends", not wrong, "; ".join(wrong))

        def open_yours(what="Press the button"): return until(lambda: f"yours “{what}”" in listed())
        def restart(between=lambda: None):
            nonlocal eng, c
            eng.kill(); eng.wait(); c.close(); os.unlink(sock) if os.path.exists(sock) else None; between()
            eng = subprocess.Popen([EXE, "--headless"], env=env)
            if not wait_socket(sock, eng): raise SystemExit("engine did not start again")
            c = Client(env); c.call("initialize", INIT); until(listed)
        if part == "fourth":
            fourth(check, notes, until, turn, listed, send, after, open_yours, restart, down, lambda: c.tool("events", {"kinds": ["say"], "since": 0})[0].count("Claude answered the typed command"))
            print(f"\n{ok} of {ok + bad} checks passed"); return 1 if bad else 0
        def window(): return start_target(lambda: c.tool("see", {"app": APP, "fresh": True})[0], extras=True, state=state)
        bench = window()
        if part == "first":
            # 1. The person's turn: it notices by itself that they are done, and goes on with what comes next.
            n = count() + 1
            send("buy it " + steps({"yours": "Press the button", "until": [f"Count: {n}"], "next": "write it down: " + steps({"type": "receipt", "into": "Bench Field", "replace": True})}))
            a = after("answer", 0)
            check("Claude hands a step over, and is told to rest", a and "The user has it now" in a[0]["text"] and "yours “Press the button”" in listed(), f"{a} / {listed()}")
            time.sleep(2.2); check("nothing happens while they have not done it", not notes("handback"), str(notes("handback")))
            press("Bench Button"); t0 = time.time(); h = after("handback", 0)
            check("Claude9 notices by itself and wakes Claude", h and f"“Count: {n}” is on the screen now" in h[0]["text"] and "buy it" in h[0]["text"], str(h))
            if h: print(f"       ({h[0]['at'] - t0:.1f} s after the press)")
            check("and it goes on with what comes next", until(lambda: shown(state, "Field") == "receipt"), str(shown(state, "Field")))
            check("then nothing is open any more", until(lambda: listed() == ""), listed())
            # 2. Not certain: Claude looks, finds that it is not done, and hands it over again.
            again = steps({"yours": "Pay with your card", "until": ["never shown"]})
            send("order it " + steps({"yours": "Pay with your card", "until": ["never shown"], "next": again})); until(lambda: "yours" in listed()); time.sleep(2.2)
            k = len(notes("handback")); pay(); h = after("handback", k)
            check("words of success on the page are noticed too", h and "It may be done: the window says “" in h[0]["text"], str(h))
            check("not done yet: it is handed over again, and counted", until(lambda: "tries 1" in listed()), listed())
            time.sleep(3.5); check("the same words do not wake it twice", len(notes("handback")) == k + 1, str(len(notes("handback")) - k))
            send("I'm done"); h = after("handback", k + 1)
            check("“I'm done” goes on at once", h and "The user says: “I'm done”" in h[0]["text"], str(h))
            until(lambda: "yours" in listed() and "tries 0" in listed()); send("never mind"); check("“never mind” ends the waiting", until(lambda: listed() == "", 3), listed())
            k = len(notes("handback")); time.sleep(1.5); check("and Claude is left in peace", len(notes("handback")) == k)
            # 3. Claude only says it: Claude9 waits all the same.
            send("say64 " + b64("Everything is filled in. Once you've paid, I'll save the receipt.")); check("a promise at the end of an answer counts as well", until(lambda: "Once you've paid" in listed()), listed())
            turn(do="chosen", card="yours", text="I’m done"); h = after("handback", k); check("the button on the card goes on", h and "The user says that they are done" in h[0]["text"], str(h))
            until(lambda: listed() == "")
            # 4. What the person allowed with their command holds after the handover, and only that.
            for words, may in (("delete the item", True), ("tidy up", False)):
                d, g = shown(state, "Deleted"), count() + 1; k = len(notes("answer"))
                send(words + " " + steps({"yours": "Press the button", "until": [f"Count: {g}"], "next": steps({"click": "Delete Item"})})); after("answer", k); time.sleep(1.8)
                press("Bench Button"); a = after("answer", k + 1, 12); got = shown(state, "Deleted") - d
                check("deleting stays allowed after the handover when they asked for it" if may else "and is asked about when they did not", a and got == (1 if may else 0) and a[0]["error"] != may, f"{got} / {a}")
                until(lambda: listed() == "")
            # 5. Cut off: stopped by the person, or Claude itself has broken down.
            send("slow search for flats"); time.sleep(1.2); check("a command counts as open while it runs", "cut going “slow search for flats”" in listed(), listed())
            send("/stop"); check("stopped: it is kept", until(lambda: "why You stopped it." in listed()), listed())
            k = len(notes("unfinished")); send("continue"); u = after("unfinished", k)
            check("“continue” takes it up again", u and "slow search for flats" in u[0]["text"] and "You stopped it" in u[0]["text"], str(u))
            check("and then it is done", until(lambda: listed() == ""), listed())
            send("slow look for a car"); until(lambda: "slow look for a car" in listed()); time.sleep(0.5); send("never mind"); time.sleep(0.8); check("“never mind” while it works: it is not kept", listed() == "", listed())
            send("wait for it " + steps({"yours": "Sign in", "until": ["never"]})); until(lambda: "yours" in listed()); time.sleep(0.5); send("/stop"); check("“stop” ends the waiting too", until(lambda: listed() == "", 3), listed())
            send("crash in the middle"); check("Claude breaks down: the command is kept", until(lambda: "Claude stopped answering" in listed()), listed())
            k = len(notes("unfinished")); i = listed().split()[0].strip("#"); turn(do="chosen", card=f"unfinished.{i}", text="Continue"); u = after("unfinished", k, 12)
            check("and goes on from the card", u and "crash in the middle" in u[0]["text"], str(u)); until(lambda: listed() == "")
            # 6. Later: at a time, when words show up, when a file has arrived.
            k = len(notes("later")); send("in a moment " + steps({"later": "say it: " + steps({"type": "later", "into": "Bench Field", "replace": True}), "in": 0.05}))
            check("planned", until(lambda: " later “" in listed()), listed()); l = after("later", k, 9)
            check("it starts by itself when it is time", l and until(lambda: shown(state, "Field") == "later"), str(l)); until(lambda: listed() == "")
            k = len(notes("later")); send("watch " + steps({"later": "tell me", "until": ["Named: 1"]})); until(lambda: "Named: 1" in listed()); time.sleep(0.8); early = len(notes("later")) - k
            c.tool("click", {"label": "Label One", "app": APP}); l = after("later", k, 9); check("when words show up", early == 0 and l and "Named: 1" in l[0]["text"], f"{early} {l}"); until(lambda: listed() == "")
            k = len(notes("later")); send("unpack " + steps({"later": "unpack it", "file": "~/Downloads/*.zip"})); until(lambda: "has arrived" in listed())
            # As a browser does it: first under another name. Then something else goes on writing in it for a moment.
            open(os.path.join(down, "b.zip"), "w").write("half"); open(os.path.join(down, "b.zip.part"), "w").write("x")          # one that is still being loaded all the time
            old = os.path.join(down, "a.zip.partial"); open(old, "w").write("x"); os.utime(old, (time.time() - 900,) * 2)          # left over from a download that was given up
            for i in range(2): open(os.path.join(down, "a.zip.crdownload"), "a").write("part "); time.sleep(0.7)
            os.rename(os.path.join(down, "a.zip.crdownload"), os.path.join(down, "a.zip"))
            for i in range(3):
                with open(os.path.join(down, "a.zip"), "a") as f: f.write("part ")
                time.sleep(0.7)
            early = len(notes("later")) - k; l = after("later", k, 9)
            check("when a file has arrived, whole", early == 0 and l and "/Downloads/a.zip" in l[0]["text"], f"{early} {l}"); until(lambda: listed() == "")
            k = len(notes("answer")); send("no " + steps({"later": "x", "file": "/etc/*"})); a = after("answer", k); check("only in the person's own folders", a and a[0]["error"], str(a))
            k = len(notes("answer")); send("no " + steps({"yours": "Pay"}, {"key": "a"})); a = after("answer", k); check("nothing comes after a handover", a and a[0]["error"] and "last step" in a[0]["text"], str(a))
            # 7. Another app comes to the front between two steps: what was meant for one app is not typed into another.
            k = len(notes("answer")); before = shown(state, "Field"); send("write " + steps({"wait": 50}) + " then64 " + b64({"steps": [{"scroll": "down"}]})); after("answer", k)
            turn(do="front", app="Finder"); a = after("answer", k + 1); turn(do="front", app=APP)
            check("nothing is done in an app that has come to the front by itself", a and a[0]["error"] and "has come to the front without a step of yours" in a[0]["text"], str(a))
            time.sleep(0.5)
            # 8. Another program that uses Claude9 can wait for the person as well.
            g = count() + 1; got = []; o = Client(env); o.call("initialize", INIT)
            th = threading.Thread(target=lambda: got.append(o.tool("wait", {"app": APP, "user": "Press the button", "text": f"Count: {g}", "timeout_ms": 9000}))); th.start(); time.sleep(1.0)
            press("Bench Button"); th.join(12); o.close(); check("another program waits for the person", got and "Done: " in got[0][0] and not got[0][1], str(got))
            # 9. Claude9 is closed in the middle of it: everything is still there afterwards, and the waiting goes on.
            g = count() + 1; send("buy more " + steps({"yours": "Press it again", "until": [f"Count: {g}"], "next": "note it"})); until(lambda: "yours" in listed())
            k = len(notes("answer")); send("tomorrow " + steps({"later": "water the plants", "at": "2030-01-01 09:00", "every": "day"})); after("answer", k); until(lambda: "going" not in listed())
            send("slow and long"); until(lambda: "slow and long" in listed()); time.sleep(0.6)
            eng.kill(); eng.wait(); c.close(); os.unlink(sock) if os.path.exists(sock) else None
            eng = subprocess.Popen([EXE, "--headless"], env=env)
            if not wait_socket(sock, eng): print("engine did not start again"); return 2
            c = Client(env); c.call("initialize", INIT); until(lambda: listed()); l = listed()
            check("after a crash all of it is still there", "yours “Press it again”" in l and "water the plants" in l and "slow and long” tries 0 why Claude9 was closed in the middle of it." in l, l)
            c.tool("see", {"app": APP, "fresh": True}); time.sleep(2.2); k = len(notes("handback")); press("Bench Button"); h = after("handback", k)
            check("and it still notices when they are done", h and "Press it again" in h[0]["text"], str(h)); until(lambda: "yours" not in listed())
            f = os.path.join(home, "Library/Application Support/Claude9/Workspace/unfinished.json")
            check("the list is for the person alone", os.path.exists(f) and os.stat(f).st_mode & 0o77 == 0, f)
            # 10. The emergency stop also ends the waiting.
            send("pay it " + steps({"yours": "Pay", "until": ["never"]})); until(lambda: "yours" in listed()); c.tool("_stop"); check("the emergency stop ends the waiting, and what is planned stays", until(lambda: "yours" not in listed() and "You stopped everything." in listed() and "plants" in listed(), 3), listed())
        elif part == "third":
            def yours(n, **more): return dict({"yours": "Press the button", "until": [f"Count: {n}"]}, **more)
            # 1. While Claude has a look, they turn to another app. The place is still the old one.
            g = count() + 1; k = len(notes("handback")); send("order it " + steps(yours(g, next=steps({"wait": 1200}, yours(g))))); open_yours()
            turn(do="chosen", card="yours", text="I’m done"); after("handback", k); turn(do="front", app="Finder"); until(lambda: "tries 1" in listed()); l = listed(); turn(do="front", app=APP)
            check("they turn to another app while Claude looks: it goes on watching the old place", "tries 1" in l and "in Finder" not in l, l)
            until(lambda: "going" not in listed()); press("Bench Button"); h = after("handback", k + 1); check("and notices there that they are done", h and f"“Count: {g}” is on the screen now" in h[0]["text"], str(h)); until(lambda: listed() == "")
            # 2. While Claude has a look, they type something else. Their own step is still open after that, unless Claude has worked there.
            g = count() + 1; k = len(notes("handback")); send("get it " + steps(yours(g, next=steps({"wait": 1200})))); open_yours(); turn(do="chosen", card="yours", text="I’m done"); after("handback", k); time.sleep(0.4)
            send("silent, what time is it"); until(lambda: "yours “" in listed()); l = listed(); check("they type something else while Claude looks: their step is still open", "yours “Press the button”" in l, l)
            press("Bench Button"); h = after("handback", k + 1); check("and is noticed", h and f"“Count: {g}” is on the screen now" in h[0]["text"], str(h)); until(lambda: listed() == "")
            k = len(notes("handback")); send("get it " + steps(yours(99, next=steps({"wait": 900})))); open_yours(); turn(do="chosen", card="yours", text="I’m done"); after("handback", k); time.sleep(0.3)
            send("and name it " + steps({"click": "Label One"})); check("Claude has worked there since: then it is over", until(lambda: listed() == ""), listed())
            # 3. They are done, and say what comes now.
            k = len(notes("handback")); send("buy it " + steps(yours(99))); open_yours(); time.sleep(0.4); send("paid and unpaid bills, silent"); time.sleep(1.2)
            check("“paid and unpaid bills” is something else", len(notes("handback")) == k and "yours “Press the button”" in listed(), listed())
            send("I've paid, now " + steps({"type": "paid", "into": "Bench Field", "replace": True})); h = after("handback", k)
            check("“I've paid, now …” goes on, with what they want now", h and "The user says: “I've paid, now" in h[0]["text"] and until(lambda: shown(state, "Field") == "paid"), f"{h} {shown(state, 'Field')}"); until(lambda: listed() == "")
            # 4. Right after the handover another page comes up, in words that nobody has thought of, and without a press here.
            k = len(notes("handback")); send("rent it " + steps({"yours": "Approve it on your phone", "until": ["never shown"]})); open_yours("Approve it on your phone"); bench.send_signal(signal.SIGUSR2)
            h = after("handback", k, 10); check("another page right after the handover: Claude has a look", h and "changed right after you had handed it over" in h[0]["text"], str(h)); until(lambda: listed() == "")
            # 5. A Claude that was started anew hands it over again without the words.
            g = count() + 1; k = len(notes("handback")); send("pay it " + steps(yours(g, next="note the number: " + steps({"yours": "Press the button"})))); open_yours(); turn(do="chosen", card="yours", text="I’m done"); until(lambda: "tries 1" in listed() and "going" not in listed())
            press("Bench Button"); h = after("handback", k + 1); check("handed over again without the words: they are kept, and so is what comes next", h and f"“Count: {g}” is on the screen now" in h[0]["text"] and "note the number" in h[0]["text"], str(h))
            until(lambda: "tries 2" in listed() and "going" not in listed()); send("never mind"); until(lambda: listed() == "")
            # 6. Claude only says that it waits, and meanwhile it has happened.
            until(lambda: "Nothing yet" in c.tool("see", {"app": APP, "fresh": True})[0], 15)
            k = len(notes("handback")); send("fill it in " + steps({"yours": "Pay with your card", "until": ["never shown"], "next": "say64 " + b64("Once you've paid, I'll save the receipt.")})); open_yours("Pay with your card"); time.sleep(0.4)
            turn(do="lag", ms=1500); turn(do="chosen", card="yours", text="I’m done"); pay(); after("handback", k); turn(do="lag", ms=0); h = after("handback", k + 1)
            check("it only says that it waits, and meanwhile they are done: it looks again", h and "It may be done: the window says" in h[0]["text"], f"{h} {listed()}"); until(lambda: "going" not in listed()); send("never mind"); until(lambda: listed() == "")
            # 7. A plan does not take the screen while their own part is in front of them.
            send("book it " + steps({"yours": "Sign in", "until": ["never shown"]})); open_yours("Sign in"); turn(do="press"); k = len(notes("later")); send("soon " + steps({"later": "say hello", "in": 0.02})); until(lambda: "say hello" in listed()); time.sleep(5)
            check("a plan waits while they are at their own part", len(notes("later")) == k and "yours “Sign in”" in listed(), listed())
            turn(do="chosen", card="yours", text="Stop waiting"); check("and comes after that", after("later", k), listed()); until(lambda: listed() == "")
        else:
            # 1. Pressed twice, it goes on once. And while Claude has it, nothing on the list asks for them.
            send("buy it " + steps({"yours": "Press the button", "until": ["never"], "next": "note it"})); until(lambda: "yours" in listed()); time.sleep(0.4)
            turn(do="chosen", card="yours", text="I’m done"); turn(do="chosen", card="yours", text="I’m done"); after("handback", 0); time.sleep(1.2)
            check("pressed twice: it goes on once", len(notes("handback")) == 1 and until(lambda: listed() == "", 4), f"{len(notes('handback'))} {listed()}")
            # 2. It is done on their phone, right after the handover and without a key pressed here.
            k = len(notes("handback")); send("pay it " + steps({"yours": "Approve it on your phone", "until": ["Payment received"]})); until(lambda: "yours" in listed()); bench.send_signal(signal.SIGUSR1)
            h = after("handback", k, 6); check("done elsewhere in the first seconds: the words count", h and "“Payment received” is on the screen now" in h[0]["text"], str(h)); until(lambda: listed() == "")
            # 3. It gets done while Claude is still looking: the next handover would wait for ever for what is there already.
            g = count() + 1; yours = {"yours": "Press the button", "until": [f"Count: {g}"]}; k = len(notes("answer")); j = len(notes("handback"))
            send("order it " + steps(dict(yours, next=steps({"wait": 1500}, yours)))); after("answer", k); time.sleep(0.4)
            turn(do="chosen", card="yours", text="I’m done"); after("handback", j); time.sleep(0.5); press("Bench Button"); a = after("answer", k + 1)
            check("done while Claude looks: it is told so, and does not hand it over again", a and "Not handed over: “Count: " in a[0]["text"] and "did not work" not in a[0]["text"], str(a)); until(lambda: listed() == "")
            # 4. Claude works in the same window for something else meanwhile. That neither ends the waiting nor hides that they are done.
            until(lambda: "Nothing yet" in c.tool("see", {"app": APP, "fresh": True})[0], 15)      # the window has forgotten the payment before
            k = len(notes("handback")); send("get it " + steps({"yours": "Pay with your card", "next": "note it"})); until(lambda: "yours" in listed()); time.sleep(0.4)
            n = len(notes("answer")); send("and name it " + steps({"click": "Label One"}, {"type": "meanwhile", "into": "Bench Field", "replace": True})); after("answer", n); time.sleep(2.4)
            check("Claude's own work in that window is not theirs", len(notes("handback")) == k and "yours “Pay with your card”" in listed(), listed())
            pay(); h = after("handback", k, 10); check("and does not hide it when they are done", h and "It may be done: the window says" in h[0]["text"], f"{h} {listed()}"); until(lambda: listed() == "")
            # 5. Two things wait for them, in two places. (The Finder's window is only read.)
            g = count() + 1; k = len(notes("handback")); send("one " + steps({"yours": "Press the button", "until": [f"Count: {g}"]})); until(lambda: "Press the button" in listed()); time.sleep(0.3)
            turn(do="front", app="Finder"); send("two " + steps({"yours": "Choose the folder", "until": ["never shown"]})); until(lambda: "Choose the folder" in listed()); turn(do="front", app=APP); l = listed()
            check("two things can wait for them at once", "“Press the button”" in l and "“Choose the folder”" in l, l); time.sleep(0.4)
            press("Bench Button"); h = after("handback", k, 10); check("the one that is done goes on, the other one waits", h and "Press the button" in h[0]["text"] and until(lambda: "Press the button" not in listed()) and "Choose the folder" in listed(), f"{h} {listed()}")
            i = re.search(r"#(\d+) yours", listed()); turn(do="chosen", card=f"yours.{i[1] if i else 0}", text="Stop waiting"); check("each has its own card", until(lambda: listed() == "", 3), listed())
            # 6. “Go ahead” is an answer to Claude, unless something has only just been cut off.
            send("slow search"); time.sleep(1.0); send("/stop"); until(lambda: "why You stopped it." in listed()); send("write " + steps({"wait": 50})); until(lambda: "going" not in listed()); time.sleep(0.3)
            k, r = len(notes("unfinished")), len(notes("read")); send("go ahead"); x = after("read", r); check("“go ahead” goes to Claude", x and x[0]["text"].endswith("go ahead") and len(notes("unfinished")) == k, str(x))
            until(lambda: "going" not in listed(), 6); time.sleep(0.4); send("continue"); check("“continue” takes up the older one", after("unfinished", k), listed()); until(lambda: listed() == "")
            # 7. Something is about to go on by itself while Claude works, and the person presses stop: both are kept, neither goes on.
            g = count() + 1; send("buy that " + steps({"yours": "Press the button", "until": ["never"]})); until(lambda: "yours" in listed()); time.sleep(0.3); k = len(notes("handback"))
            send("slow look around"); until(lambda: "slow look around" in listed()); turn(do="chosen", card="yours", text="I’m done"); until(lambda: "yours going" in listed()); send("/stop"); until(lambda: "going" not in listed()); time.sleep(1.2)
            l = listed(); check("stop holds for what was about to go on as well, and both are kept", len(notes("handback")) == k and l.count("why You stopped it.") == 2 and "yours" not in l, f"{len(notes('handback')) - k} {l}")
            for i in re.findall(r"#(\d+) cut", l): turn(do="chosen", card=f"unfinished.{i}", text="Drop it")
            until(lambda: listed() == "")
            # 8. They take back what they had allowed while it waits.
            d, g = shown(state, "Deleted"), count() + 1; k = len(notes("answer")); send("delete the item " + steps({"yours": "Press the button", "until": [f"Count: {g}"], "next": steps({"click": "Delete Item"})})); after("answer", k); time.sleep(0.4)
            send("silent: don't delete it"); until(lambda: "going" not in listed()); time.sleep(0.4); press("Bench Button"); a = after("answer", k + 1, 12)
            check("what they take back later is not done", a and a[0]["error"] and shown(state, "Deleted") == d, f"{a} {shown(state, 'Deleted')}"); until(lambda: listed() == "")
            # 9. A plan may do what it says, and nothing else that the command allowed.
            for says, may in (("look at the item: ", False), ("delete the item: ", True)):
                d, k = shown(state, "Deleted"), len(notes("answer")); send("delete the item in a moment " + steps({"later": says + steps({"click": "Delete Item"}), "in": 0.04})); a = after("answer", k + 1, 14)
                check("a plan that speaks of deleting may delete" if may else "a plan that does not is not allowed to", a and a[0]["error"] != may and shown(state, "Deleted") - d == (1 if may else 0), f"{a} {shown(state, 'Deleted') - d}"); until(lambda: listed() == "")
            # 10. They close the card that says that it is about to begin: not now. It stays on the list.
            k = len(notes("later")); send("soon " + steps({"later": "say hello", "in": 0.04})); until(lambda: " later “" in listed()); i = re.search(r"#(\d+) later", listed())[1]; t0 = time.time()
            while time.time() - t0 < 5: turn(do="closed", card=f"unfinished.{i}"); time.sleep(0.08)
            check("its card closed: put off, and still on the list", len(notes("later")) == k and "say hello" in listed(), listed())
            turn(do="chosen", card=f"unfinished.{i}", text="Start now"); check("and it starts when they say so", after("later", k), listed()); until(lambda: listed() == "")
            # 11. What comes back every day, with a file that sets it off: once for each file, and the plan stays.
            k = len(notes("later")); send("sort them " + steps({"later": "sort it", "file": "~/Downloads/*.csv", "at": "2030-01-01 09:00", "every": "day"})); until(lambda: "sort it" in listed()); open(os.path.join(down, "one.csv"), "w").write("a")
            l = after("later", k, 9); time.sleep(4.5); check("the same file sets it off once", l and len(notes("later")) == k + 1 and "every day" in listed(), f"{len(notes('later')) - k} {listed()}")
            open(os.path.join(down, "two.csv"), "w").write("b"); check("and the next one does so again", (after("later", k + 1, 9) or [{"text": ""}])[0]["text"].count("two.csv") > 0, listed())
            # 12. The app is closed and opened again in between: the words are watched for in the one that runs now.
            k = len(notes("later")); send("watch " + steps({"later": "tell me", "until": ["Hops: 1"]})); until(lambda: "tell me" in listed()); bench.terminate(); bench.wait(); time.sleep(0.6); bench = window(); time.sleep(1.6)
            c.tool("click", {"label": "Hop", "app": APP}); l = after("later", k, 9); check("words are watched for in an app that was opened again", l and "Hops: 1" in l[0]["text"], f"{l} {listed()}")
            until(lambda: "tell me" not in listed()); i = re.search(r"#(\d+) later", listed()); send("no more " + steps({"drop": int(i[1]) if i else 0})); check("Claude can take a plan off the list", until(lambda: listed() == "", 6), listed())
            # 13. The words that were to go are there first, and only then gone.
            k = len(notes("later")); n = len(notes("answer")); send("then " + steps({"later": "x", "gone": ["not there at all"]})); a = after("answer", n); check("words that are not there cannot go", a and a[0]["error"] and "is not on the screen" in a[0]["text"], str(a))
            # 14. The person types something new while Claude is handing something over: then it is not theirs yet.
            n = len(notes("answer")); send("hand it " + steps({"wait": 900}, {"yours": "Sign in", "until": ["never"]})); time.sleep(0.75); send("silent and also this"); time.sleep(2.0)
            check("typed in the same moment: it goes on with that", "yours" not in listed() or "going" not in listed(), listed())
    finally:
        if c: c.close()
        for p in (bench, eng):
            if p and p.poll() is None: p.terminate()
        shutil.rmtree(tmp, ignore_errors=True)
    print(f"\n{ok} of {ok + bad} checks passed"); return 1 if bad else 0

if __name__ == "__main__": sys.exit(max(main(p) for p in ([a for a in sys.argv[1:] if a in ("first", "second", "third", "fourth")] or ["first", "second", "third", "fourth"])))
