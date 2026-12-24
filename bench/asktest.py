#!/usr/bin/env python3
"""Who is asking? Several programs and Claude9's own Claude at the same time, on a stage outside the screen: whose question comes
first, that nobody has to wait for a question of somebody else, what a yes and a no hold for, and that everybody can only take
back and steer what they have done themselves. In a home of its own, so nothing of the person's is touched.

With a folder as argument it also saves pictures of the questions.
"""
import base64, json, os, re, subprocess, sys, tempfile, threading, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, EXE, INIT, check, results, wait_socket
HERE = os.path.dirname(os.path.abspath(__file__))

class Other:
    """Another program: a process of its own."""
    def __init__(self, env, *a):
        self.p = subprocess.Popen([sys.executable, os.path.join(HERE, "otherprogram.py"), *a], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1); self.p.stdout.readline()
    def tool(self, name, args=None): self.p.stdin.write(json.dumps({"tool": name, "args": args or {}}) + "\n"); self.p.stdin.flush(); return tuple(json.loads(self.p.stdout.readline()))
    def close(self): self.p.stdin.close(); self.p.wait(5)

class Later(threading.Thread):
    """A call that waits for the person."""
    def __init__(self, f): super().__init__(daemon=True); self.f, self.out = f, None; self.start()
    def run(self): self.out = self.f()
    def get(self, seconds=8): self.join(seconds); return self.out or ("(still waiting)", None)

def main():
    out = sys.argv[1] if len(sys.argv) > 1 else None
    if out: os.makedirs(out, exist_ok=True)
    tmp = os.path.realpath(tempfile.mkdtemp(prefix="c9ask", dir="/private/tmp")); sock, home, log = (os.path.join(tmp, x) for x in ("s.sock", "home", "log")); os.mkdir(home); os.mkdir(os.path.join(tmp, "memory"))
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_STAGE="off", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"), CLAUDE9_ASKING="always", CLAUDE9_DESCENT="1", CLAUDE9_PARTS="1",
               CLAUDE9_CONFIRM_SECONDS="25", CFFIXED_USER_HOME=home, CLAUDE9_MEMORY=os.path.join(tmp, "memory"), C9_STANDIN_LOG=log)
    app = subprocess.Popen([EXE], env=env, stderr=subprocess.DEVNULL); c = a = b = g = None
    def ui(what, text=""): return c.tool("_ui", {"do": what, "text": text})[0]
    def asks():
        t = ui("state"); m = re.search(r"asks “(.*?)” shown", t, re.S); return m[1] if m and re.search(r"surface (?:question|ask)", t) else ""
    def until(test, seconds=8):
        t0 = time.time()
        while time.time() - t0 < seconds:
            if test(): return True
            time.sleep(0.04)
        return False
    def pic(name):
        if out: time.sleep(0.5); ui("picture", os.path.join(out, name + ".png"))
    def press(*keys):
        time.sleep(0.7); ui("hotkey"); time.sleep(0.5)          # (it takes no key at once: a Return that somebody was typing must not answer)
        for k in keys: ui("answer", k); time.sleep(0.06)
    def entries(kind):
        try: return [r for r in map(json.loads, open(log)) if r["kind"] == kind]
        except (OSError, ValueError): return []
    def claude(words, *steps): n = len(entries("answer")); c.tool("_submit", {"text": words + " steps64 " + base64.b64encode(json.dumps({"steps": list(steps)}).encode()).decode()}); return n
    def said(n): return until(lambda: len(entries("answer")) > n) and entries("answer")[n]["text"] or "(no answer)"
    # (An argument that does not exist: also after a yes nothing happens.)
    look = {"action": "find", "with": {"name": "zzqxv", "zzqxv": 1}}; harmless = "has no argument"
    try:
        if not wait_socket(sock, app): print("Claude9 did not start"); return 2
        c = Client(env); c.call("initialize", INIT); a = Other(env); b = Other(env); time.sleep(0.5)
        first = Later(lambda: a.tool("mac", look)); check("another program wants to get at files: the person is asked, and reads who it is", until(lambda: "otherprogram.py" in asks()), asks()); pic("1-program")
        t0 = time.time(); r = b.tool("mac", {"action": "battery"}); check("meanwhile the others go on", not r[1] and time.time() - t0 < 1.5, (r, time.time() - t0))
        n = claude("put it in the trash", {"mac": "trash", "with": {"path": "~/zzqxv.txt"}}); check("the person's own Claude has a question: it comes first", until(lambda: "zzqxv.txt" in asks()) and "otherprogram" not in asks(), asks()); pic("2-own")
        press("return"); t = said(n); check("the keyboard begins on “Don’t allow”, and that no is for this one alone", "did not approve" in t and first.out is None, (t[:200], first.out))
        check("then the other question is there again", until(lambda: "otherprogram.py" in asks()), asks())
        press("right", "return"); r = first.get(); check("a yes lets it in", harmless in r[0], r)
        r = a.tool("mac", look); check("and holds for the next time", harmless in r[0], r)
        # Jobs in the background, for two programs that say that they are Claude9's own Claude.
        g = Other(env, "--agent"); h = Other(env, "--agent")
        j = Later(lambda: g.tool("job", {"action": "start", "title": "zzqxv job", "brief": "say64 " + base64.b64encode(b"done").decode()})); check("a job of such a program needs the yes as well", until(lambda: "otherprogram.py" in asks()), asks())
        press("right", "return"); r = j.get(12); m = re.search(r"Job (\d+)", r[0]); check("then it begins", bool(m), r)
        l1, l2 = g.tool("job", {"action": "list"})[0], h.tool("job", {"action": "list"})[0]; check("its list has it, the list of the other has not", "zzqxv job" in l1 and "zzqxv job" not in l2, (l1, l2))
        r = h.tool("job", {"action": "stop", "id": int(m[1]) if m else 1}); check("and the other cannot stop it", r[1] and "no job" in r[0], r)
        h.close()
        # (A no holds for the program, and for whatever has started it and would start it again.)
        second = Later(lambda: b.tool("mac", look)); check("the second program is asked about, too", until(lambda: "otherprogram.py" in asks()), asks())
        press("return"); r = second.get(); check("a no is told to it", "did not approve this program" in r[0], r)
        t0 = time.time(); r = b.tool("mac", look); check("and it cannot ask again", "has said no" in r[0] and time.time() - t0 < 1 and asks() == "", (r, asks()))
        third = Later(lambda: a.tool("mac", {"action": "trash", "with": {"path": "~/zzqxv.txt"}})); check("who is let in is still asked about deleting, with its name", until(lambda: "zzqxv.txt" in asks()) and "otherprogram.py" in asks(), asks()); pic("3-delete")
        press("return"); r = third.get(); check("no: nothing is deleted", "did not approve this action" in r[0], r)
        # What each has done itself.
        n = claude("make a folder", {"mac": "new folder", "with": {"path": "~/Claude's folder"}}); said(n); mine = os.path.join(home, "Claude's folder"); check("Claude makes a folder", until(lambda: os.path.isdir(mine), 3), os.listdir(home))
        r = a.tool("mac", {"action": "undo"}); check("another program cannot take that back", "nothing I could take back" in r[0] and os.path.isdir(mine), r)
        a.tool("mac", {"action": "new folder", "with": {"path": "~/its folder"}}); its = os.path.join(home, "its folder"); there = os.path.isdir(its); r = a.tool("mac", {"action": "undo"}); check("but what it has made itself", there and not os.path.isdir(its) and os.path.isdir(mine), (there, r))
        note = os.path.join(home, "note.txt"); r = a.tool("mac", {"action": "write", "with": {"path": "~/note.txt", "text": "one"}}); there = os.path.exists(note)
        with open(note, "w") as f: f.write("two, by the person")
        r = a.tool("mac", {"action": "undo"}); check("a file that somebody has changed since stays as it is", there and os.path.exists(note) and open(note).read() == "two, by the person", (there, r))
    finally:
        for x in (a, b, g, c):
            if x: x.close()
        app.terminate(); app.wait(5)
    bad = [r for r in results if not r[1]]
    print(f"{len(results) - len(bad)} of {len(results)} checks passed"); return 1 if bad else 0

if __name__ == "__main__": sys.exit(main())
