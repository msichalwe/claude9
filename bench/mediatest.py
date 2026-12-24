#!/usr/bin/env python3
"""Looking at files and writing down recordings: `view` and `transcribe`, with invented files in an invented home folder.

A computer voice speaks into files; nothing is heard and no microphone is used. Nothing appears on the screen.
With a folder as argument it keeps the pictures.
"""
import base64, difflib, os, re, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, EXE, INIT, check, results, wait_socket
HERE = os.path.dirname(os.path.abspath(__file__))
SHORT = "Good morning. The ferry to the island leaves at half past nine. Please bring a warm coat and your ticket. Lunch is served on the upper deck."
LONG = ("The lighthouse was built in eighteen ninety two by a family of stone masons. Every evening the keeper climbed two hundred steps to light the lamp. "
        "Fishermen steered by it, and so did the ships that carried grain along the coast. When the storm came, the keeper stayed awake for three nights. "
        "The village still tells the story of the boat that found its way home. Today the lamp is electric, and nobody has to climb the stairs. ")

def tool():
    """The little program that makes the film; built once."""
    src = os.path.join(HERE, "film.swift"); out = os.path.join(os.environ.get("TMPDIR", "/tmp"), "c9film", "film")
    if not os.path.exists(out) or os.path.getmtime(out) < os.path.getmtime(src):
        os.makedirs(os.path.dirname(out), exist_ok=True)
        subprocess.run(["/usr/bin/xcrun", "swiftc", "-suppress-warnings", "-module-cache-path", os.path.dirname(out) + "/cache", "-disable-sandbox", "-o", out, src], check=True)
    return out

def main():
    keep = sys.argv[1] if len(sys.argv) > 1 else None
    if keep: os.makedirs(keep, exist_ok=True)
    tmp = os.path.realpath(tempfile.mkdtemp(prefix="c9media", dir="/private/tmp")); home = os.path.join(tmp, "home"); sock = os.path.join(tmp, "s.sock")
    films = os.path.join(home, "Movies"); os.makedirs(films); os.makedirs(os.path.join(home, "Documents")); os.makedirs(os.path.join(home, ".ssh"))
    at = lambda n: os.path.join(films, n)
    def say(name, text): subprocess.run(["/usr/bin/say", "-v", "Samantha", "-o", at(name), text], check=True)
    exe = tool()
    with ThreadPoolExecutor() as p: list(p.map(lambda a: say(*a), [("voice.aiff", SHORT), ("long.aiff", LONG * 4), ("huge.aiff", LONG * 16)]))
    print("       " + subprocess.run([exe, films, at("voice.aiff")], check=True, capture_output=True, text=True).stdout.strip())
    open(at("note.txt"), "w").write("Minutes of the harbour board\n\nThe crane will be repaired on Friday.\n")
    subprocess.run(["/usr/bin/textutil", "-convert", "docx", at("note.txt"), "-output", at("minutes.docx")], check=True)
    open(os.path.join(home, ".ssh/id_rsa"), "w").write("invented")
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_CLAUDE="/usr/bin/false", CFFIXED_USER_HOME=home)
    app = subprocess.Popen([EXE, "--headless"], env=env); c = None
    try:
        if not wait_socket(sock, app): print("Claude9 did not start"); return 2
        c = Client(env); c.call("initialize", INIT); c.tool("_welcome")
        def mac(action, name=None, **a):
            t0 = time.time(); r = c.call("tools/call", {"name": "mac", "arguments": {"action": action, "with": a}})["result"]
            text = "\n".join(x.get("text", "") for x in r["content"]); pic = next((base64.b64decode(x["data"]) for x in r["content"] if x["type"] == "image"), b"")
            if keep and pic and name: open(os.path.join(keep, name + ".jpg"), "wb").write(pic)
            return text, r.get("isError", False), pic, time.time() - t0
        def words(pic):
            if not pic: return ""
            open(at("shown.jpg"), "wb").write(pic)
            return mac("words in picture", path=at("shown.jpg"))[0]
        t, bad, p, s = mac("view", "chart", path=at("chart.png")); check("a picture is shown with its size", not bad and "2400x1200" in t and "Rain in Lisbon" in words(p), (t, words(p))); print(f"        in {s * 1000:.0f} ms")
        t, bad, p, s = mac("view", "page", path=at("pages.pdf"), page=2); check("page 2 of a PDF", not bad and "page 2 of 3" in t and "Opening hours" in words(p), (t, words(p))); print(f"        in {s * 1000:.0f} ms")
        t, bad, *_ = mac("view", path=at("pages.pdf"), page=9); check("a page that is not there", bad and "3 pages" in t, t)
        t, bad, *_ = mac("view", path=at("secret.pdf")); check("a PDF with a password", bad and "password" in t, t)
        t, bad, p, s = mac("view", "word", path=at("minutes.docx")); w = words(p); check("a Word file as macOS draws it", not bad and "harbour board" in w, (t, w)); print(f"        in {s * 1000:.0f} ms")
        t, bad, p, s = mac("view", "film", path=at("film.mp4")); w = words(p); got = set(re.findall(r"Second (\d+)", w))
        check("a film: moments from all of it, with times", not bad and "12 moments" in t and len(got) >= 6 and "0:0" in w, (t, w)); print(f"        in {s * 1000:.0f} ms")
        t, bad, p, s = mac("view", "moment", path=at("film.mp4"), at=6.5); w = words(p); check("one moment of it", not bad and "Second 6" in w and "At 0:06" in t, (t, w)); print(f"        in {s * 1000:.0f} ms")
        t, bad, *_ = mac("view", path=at("voice.aiff")); check("a sound file has nothing to look at", bad and "transcribe" in t, t)
        t, bad, *_ = mac("view", path=os.path.join(home, ".ssh/id_rsa")); check("a key file stays closed", bad, t)
        t, bad, _, s = mac("transcribe", path=at("film.mp4"))
        plain = lambda x: re.findall(r"[a-z]+", x.lower())
        right = difflib.SequenceMatcher(None, plain(SHORT), plain(t.splitlines()[-1])).ratio()        # macOS mishears a word now and then
        check("what is said in a film", not bad and right > 0.85, (right, t)); print(f"        in {s:.1f} s, {right * 100:.0f} % of the words as they were said")
        t, bad, _, s = mac("transcribe", path=at("long.aiff")); length = float(re.search(r"([\d.]+) sec", subprocess.run(["/usr/bin/afinfo", at("long.aiff")], capture_output=True, text=True).stdout)[1])
        check("a longer recording, with times", not bad and t.count("[") >= 3 and "lighthouse" in t.lower() and "[0:3" in t, t[:600]); print(f"        {length:.0f} s of speech in {s:.1f} s ({length / s:.0f} times as fast as listening)")
        t, bad, _, s = mac("transcribe", path=at("huge.aiff")); saved = os.path.join(home, "Documents/Claude9/huge (words).txt")
        check("a very long one is saved as a file, whole", not bad and os.path.exists(saved) and open(saved).read().lower().count("lighthouse") >= 15 and len(t) < 7500, (t[:400], os.path.exists(saved))); print(f"        in {s:.1f} s")
        t, bad, *_ = mac("transcribe", path=at("chart.png")); check("a picture cannot be written down", bad and "neither a recording nor a film" in t, t)
        t, bad, *_ = mac("transcribe", path=at("voice.aiff"), language="Klingon"); check("a language macOS does not know", bad, t)
        c.tool("_stop"); t, bad, *_ = mac("transcribe", path=at("voice.aiff")); check("nothing is heard during the emergency stop", bad, t)
    finally:
        if c: c.close()
        app.terminate()
        try: app.wait(5)
        except subprocess.TimeoutExpired: app.kill()
    ok = sum(1 for r in results if r[1])
    print(f"{ok} of {len(results)} checks passed")
    return 0 if ok == len(results) else 1

if __name__ == "__main__": sys.exit(main())
