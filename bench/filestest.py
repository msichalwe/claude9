#!/usr/bin/env python3
"""Which files the `mac` tool may use, tried in an invented home folder (about three seconds, nothing on the screen).

What background jobs make lies in Claude9's own workspace inside Library: it can be read, opened and copied from there,
while the rest of Library, hidden files and files that hold keys stay closed.
"""
import os, shutil, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, EXE, INIT, check, results, wait_socket

def main():
    tmp = os.path.realpath(tempfile.mkdtemp(prefix="c9files", dir="/private/tmp")); home = os.path.join(tmp, "home"); sock = os.path.join(tmp, "s.sock")
    work = os.path.join(home, "Library/Application Support/Claude9/Workspace"); job = os.path.join(work, "1 Poster")
    for d in (job, os.path.join(home, "Desktop"), os.path.join(home, "Library/Application Support/Other"), os.path.join(home, "Documents")): os.makedirs(d)
    def put(path, text="invented"):
        with open(path, "w") as f: f.write(text)
    put(os.path.join(job, "poster.txt"), "the poster"); put(os.path.join(work, "jobs.json"), "{}"); put(os.path.join(job, ".hidden"))
    put(os.path.join(job, "id_rsa")); put(os.path.join(home, "Library/Application Support/Other/data.txt")); put(os.path.join(home, "Documents/note.txt"))
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_CLAUDE="/usr/bin/false", CFFIXED_USER_HOME=home)
    app = subprocess.Popen([EXE, "--headless"], env=env); c = None
    try:
        if not wait_socket(sock, app): print("Claude9 did not start"); return 2
        c = Client(env); c.call("initialize", INIT); c.tool("_welcome")
        def mac(action, **a):
            t, bad = c.tool("mac", {"action": action, "with": a})[:2]
            if "needs “" in t: print("  note this call was not understood: " + t)
            return t, bad
        there = lambda p: os.path.exists(os.path.join(home, p))
        t, bad = mac(action="copy", path=os.path.join(job, "poster.txt"), to="~/Desktop")
        check("a job's result is copied to the Desktop", not bad and there("Desktop/poster.txt"), t)
        t, bad = mac(action="read file", path=os.path.join(job, "poster.txt"))
        check("a job's result can be read", not bad and "the poster" in t, t)
        t, bad = mac(action="list folder", path=job)
        check("a job's folder can be listed", not bad and "poster.txt" in t and "id_rsa" not in t, t)
        t, bad = mac(action="zip", path=os.path.join(job, "poster.txt"))
        check("zipped without a place, it lands on the Desktop", not bad and there("Desktop/poster.zip"), t)
        t, bad = mac(action="trash", path=os.path.join(job, "poster.txt"))
        check("nothing in the workspace is thrown away", bad and os.path.exists(os.path.join(job, "poster.txt")), t)
        t, bad = mac(action="copy", path=os.path.join(home, "Library/Application Support/Other/data.txt"), to="~/Desktop")
        check("another app's files in Library stay closed", bad and "Library" in t and not there("Desktop/data.txt"), t)
        t, bad = mac(action="copy", path=os.path.join(work, "jobs.json"), to="~/Desktop")
        check("the list of jobs is not handed out", bad and not there("Desktop/jobs.json"), t)
        for name in (".hidden", "id_rsa"):
            t, bad = mac(action="copy", path=os.path.join(job, name), to="~/Desktop")
            check(f"{name} in a job's folder stays closed", bad and not there("Desktop/" + name), t)
        t, bad = mac(action="copy", path=os.path.join(home, "Documents/note.txt"), to=job)
        check("nothing is written into the workspace", bad and not os.path.exists(os.path.join(job, "note.txt")), t)
        t, bad = mac(action="copy", path=os.path.join(job, "..", "..", "..", "Other", "data.txt"), to="~/Desktop")
        check("no way round with ..", bad and not there("Desktop/data.txt"), t)
        os.symlink(os.path.join(home, "Library/Application Support/Other/data.txt"), os.path.join(job, "link.txt"))
        t, bad = mac(action="copy", path=os.path.join(job, "link.txt"), to="~/Desktop")
        check("no way round with a link", bad and not there("Desktop/link.txt") and not there("Desktop/data.txt"), t)
        # What a job has made is handed over: into Documents, in the job's folder nothing is lost.
        def deliver(title, *files, folder=job, id=1): return c.tool("_deliver", {"id": id, "title": title, "folder": folder, "files": list(files)})[0].split("\n")
        docs = os.path.join(home, "Documents/Claude9")
        r = deliver("Poster", "poster.txt", "work/helper.py", ".hidden")
        check("a job's result is put into Documents › Claude9", r[0] == "true Documents › Claude9" and [os.path.realpath(x) for x in r[1:-1]] == [os.path.join(docs, "poster.txt")] and there("Documents/Claude9/poster.txt"), r)
        check("the copy in the job's folder stays", os.path.exists(os.path.join(job, "poster.txt")))
        put(os.path.join(job, "poster.txt"), "the poster, second version")
        r = deliver("Poster", "poster.txt")
        check("a newer version takes the place of the untouched copy", os.listdir(docs) == ["poster.txt"] and "second" in open(os.path.join(docs, "poster.txt")).read(), (r, os.listdir(docs)))
        put(os.path.join(docs, "poster.txt"), "changed by the person"); put(os.path.join(job, "poster.txt"), "third")
        r = deliver("Poster", "poster.txt")
        check("a copy the person has changed is never replaced", open(os.path.join(docs, "poster.txt")).read() == "changed by the person" and r[1].endswith("poster 2.txt") and open(r[1]).read() == "third", (r, os.listdir(docs)))
        r = deliver("Other", "poster.txt", id=2)
        check("another job's file with the same name gets a number", r[1].endswith("poster 3.txt"), r)
        for n in ("a.md", "b.html", "c.pdf", "d.csv"): put(os.path.join(job, n))
        r = deliver("Report: spring/summer", "a.md", "b.html", "c.pdf", "d.csv", id=3)
        check("many files get a folder of their own", len(r) == 6 and r[0].startswith("true Documents › Claude9 › Report") and r[-1] == "main c.pdf", r)
        site = os.path.join(job, "Website"); os.makedirs(site); put(os.path.join(site, "index.html"), "one")
        r = deliver("Site", "Website/index.html", "Website/index.html", id=4); put(os.path.join(docs, "Website", "index.html"), "edited by the person")
        put(os.path.join(site, "index.html"), "two"); r = deliver("Site", "Website/index.html", id=4)
        check("an edit deep in a delivered folder is seen", open(os.path.join(docs, "Website", "index.html")).read() == "edited by the person" and r[1].endswith("Website 2"), r)
        theirs = os.path.join(home, "Documents/Project"); os.makedirs(theirs); put(os.path.join(theirs, "x.swift"))
        r = deliver("Code", "x.swift", folder=theirs, id=5)
        check("work in a folder of theirs is not copied anywhere", r[0] == "true Documents › Project" and r[1] == os.path.join(theirs, "x.swift"), r)
        check("nothing hidden is left behind", not [f for d, _, fs in os.walk(docs) for f in fs if f.startswith(".")] and not [d for d in os.listdir(docs) if d.startswith(".")], os.listdir(docs))
    finally:
        if c: c.close()
        app.terminate(); app.wait(5); shutil.rmtree(tmp, ignore_errors=True)
    good = sum(1 for r in results if r[1]); print(f"{good} of {len(results)} checks passed")
    return 0 if good == len(results) else 1

if __name__ == "__main__": sys.exit(main())
