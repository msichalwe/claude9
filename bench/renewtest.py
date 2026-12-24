#!/usr/bin/env python3
"""A newer build lies in the place of the running one: Nine notices it, waits until it is whole, and offers to restart.
Three private copies outside the visible screen, at the same time, each with other things put in its place. Nothing is restarted.
SIGN_ID="a certificate": the copies are signed with it, and then one that is not is never offered."""
import os, plistlib, re, shutil, subprocess, sys, tempfile, threading, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, EXE, INIT, check, results, wait_socket
from offertest import Notch
HERE = os.path.dirname(os.path.abspath(__file__)); BUNDLE = os.path.dirname(os.path.dirname(os.path.dirname(EXE))); SIGN = os.environ.get("SIGN_ID") or "-"

class Copy:
    """Claude9 in a folder of its own, and what is put there while it runs."""
    def __init__(self):
        self.dir = tempfile.mkdtemp(prefix="c9new"); self.n = 0; self.app = os.path.join(self.dir, "Claude9.app")
        os.rename(self.build(), self.app)
        self.first = os.stat(self.exe()).st_ino
        sock = os.path.join(self.dir, "s.sock")
        env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_STAGE="off", CLAUDE9_RENEW="1", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"))
        self.p = subprocess.Popen([self.exe()], env=env, stderr=subprocess.DEVNULL)
        if not wait_socket(sock, self.p, 12): raise SystemExit("Claude9 did not start")
        self.c = Client(env); self.c.call("initialize", INIT); self.notch = Notch(self.c)
    def exe(self, app=None): return os.path.join(app or self.app, "Contents", "MacOS", "Claude9")
    def build(self, version=None, sign=SIGN, id=None, half=False):
        self.n += 1; to = os.path.join(self.dir, f"next{self.n}", "Claude9.app"); shutil.copytree(BUNDLE, to)
        f = os.path.join(to, "Contents", "Info.plist"); i = plistlib.load(open(f, "rb"))
        if version: i["CFBundleShortVersionString"] = version
        if id: i["CFBundleIdentifier"] = id
        plistlib.dump(i, open(f, "wb"))
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", sign, to], check=True, capture_output=True)
        if half:            # as if it were still being written
            b = open(self.exe(to), "rb").read(); os.remove(self.exe(to)); open(self.exe(to), "wb").write(b[:len(b) // 2])
        return to
    def put(self, build):
        """It changes places with what is there. Gives back where that lies now."""
        self.n += 1; old = os.path.join(self.dir, f"old{self.n}.app"); os.rename(self.app, old); os.rename(build, self.app); return old
    def offered(self, seconds=11):
        """The line that comes up within that time (a look every three seconds, and two of them have to find the same)."""
        self.notch.until(lambda s: s.offer != "", seconds); return self.notch.offer
    def said(self):
        self.notch.do("point"); time.sleep(0.4); t, _ = self.c.tool("_ui", {"do": "state"}); self.notch.do("point", "off"); return t
    def why(self): return self.c.tool("_ui", {"do": "offer", "text": "why"})[0]
    def end(self):
        try: self.c.close()
        except Exception: pass
        self.p.terminate(); self.p.wait(5); shutil.rmtree(self.dir, ignore_errors=True)

def newer():
    c = Copy()
    try:
        check("the same file: nothing to say", c.offered(8) == "", c.notch.offer)
        c.put(c.build("9.9.9", half=True))
        check("half a build: not offered", c.offered(10) == "", c.notch.offer)
        c.put(c.build("9.9.9"))
        check("a newer version: one line, one button", c.offered() == "Version 9.9.9 of me is ready", c.notch.offer)
        check("… also as the first suggestion in the field", (c.notch.do("ideas", "live").do("open").until(lambda s: s.ideas != "") or True) and c.notch.ideas.split(" | ")[0] == "Restart into 9.9.9", c.notch.ideas)
        time.sleep(0.45); c.notch.do("press", "tab"); time.sleep(1.2); log = c.c.tool("_ui", {"do": "log"})[0]
        check("yes: it restarts (only told in a test)", "(restart)" in log or "(restart)" in c.said(), log[-200:])
        check("and it is not offered again", c.offered(8) == "", c.notch.offer)
    finally: c.end()

def rebuilt():
    c = Copy()
    try:
        old = c.put(c.build())
        check("the same version, built again: said so", c.offered() == "A new build of me is ready", c.notch.offer)
        c.notch.do("offer", "close"); c.notch.until(lambda s: s.offer == "")
        check("not now: not offered a second time", c.offered(8) == "", c.notch.offer)
        c.put(c.build("9.9.8"))
        check("the next one is offered again", c.offered() == "Version 9.9.8 of me is ready", c.notch.offer)
        c.put(old)
        check("the first one is back: the offer goes", c.notch.until(lambda s: s.offer == "" and s.all == "", 8), (c.notch.offer, c.notch.all))
    finally: c.end()

def foreign():
    c = Copy()
    try:
        c.put(c.build("9.9.9", id="local.somebody.else"))
        check("another program in its place: not offered", c.offered(10) == "", c.notch.offer)
        if SIGN != "-":
            c.put(c.build("9.9.9", sign="-"))
            check("this one has a certificate, that one has none: not offered", c.offered(10) == "", c.notch.offer)
        c.put(c.build("9.9.9"))
        check("the right one afterwards: offered", c.offered() == "Version 9.9.9 of me is ready", c.notch.offer)
        w = c.why(); good = "so do the permissions" if SIGN != "-" else "asks for the permissions again"
        check("it says what becomes of the permissions", good in w, w[-300:])
    finally: c.end()

def main():
    t = [threading.Thread(target=f) for f in (newer, rebuilt, foreign)]
    for x in t: x.start()
    for x in t: x.join(120)
    bad = [r for r in results if not r[1]]; want = 13 if SIGN == "-" else 14
    print(f"{len(results) - len(bad)} of {len(results)} checks passed" + ("" if len(results) == want else f" ({want} expected: some did not run)")); return 1 if bad or len(results) != want else 0

if __name__ == "__main__": raise SystemExit(main())
