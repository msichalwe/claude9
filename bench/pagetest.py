#!/usr/bin/env python3
"""Reading a whole page or document in one go, and pressing what stands far down on it. A small window of my own shows an invented
page behind all other windows; nothing comes from the web and nobody's window is touched (about 50 seconds).

Usage: pagetest.py
"""
import os, pathlib, re, socket, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, EXE, INIT, check, results, wait_socket
HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(HERE)
DOT = "data:image/gif;base64,R0lGODlhAQABAAAAACw="
TEAM = {"Goalkeepers": [(1, "Ada", "Lindqvist", "Sweden"), (13, "Berta", "Okafor", "Nigeria"), (40, "Cleo", "Marsh", "Wales")],
        "Defenders": [(2, "Dana", "Petrov", "Bulgaria"), (3, "Elif", "Demir", "Türkiye"), (4, "Freya", "Holm", "Norway"), (5, "Gina", "Rossi", "Italy")]}

def page():
    card = lambda n, a, b, c: f'<a class="card" href="#p{n}"><img alt="{a} {b}" src="{DOT}"><span class="no">{n}</span><div><div>{a}</div><div class="last">{b}</div><div>{c}</div></div></a>'
    out = ['<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Harbour Ladies FC – First team</title><style>body{font:16px -apple-system;margin:0} nav,footer{background:#eee;padding:12px} nav a{margin-right:18px} main{padding:20px}'
           '.grid{display:grid;grid-template-columns:repeat(3,1fr);gap:14px} .card{border:1px solid #ccc;padding:14px;display:flex;gap:14px;color:inherit;text-decoration:none} .no{font-size:30px} .last{font-weight:700} .row{display:flex} .row div{width:120px}</style></head><body>',
           '<nav aria-label="Main">' + "".join(f'<a href="#m{i}">Menu {i}</a>' for i in range(1, 30)) + '</nav><main><h1>First team</h1><p>The squad for the season, as of <time>today</time>. <a href="#more">Read more</a>, or call <b>us</b>.</p>']
    for h, l in TEAM.items(): out.append(f'<section><h2>{h}</h2><div class="grid">' + "".join(card(*p) for p in l) + "</div></section>")
    out.append("<h2>Table</h2><table><thead><tr><th>#</th><th>Club</th><th>P</th><th>Pts</th></tr></thead><tbody>" + "".join(f"<tr><td>{i}</td><td><a href='#c{i}'>Club {chr(64 + i)}</a></td><td>{14 + i % 3}</td><td>{40 - 2 * i}</td></tr>" for i in range(1, 13)) + "</tbody></table>")
    out.append("<h2>Table of boxes</h2>" + "".join(f'<div class="row"><div>{i}</div><div>Team {i}</div><div>16</div><div>{44 - 3 * i}</div></div>' for i in range(1, 9)))
    out.append('<h2>Shop</h2><button id="cart">Add to cart</button> <button aria-label="Close the basket">×</button><form><label>Name <input value="Ada"></label> <label>Password <input type="password" value="hunter2-secret"></label>'
               '<label><input type="checkbox" checked> Send me news</label> <select aria-label="Size"><option>Small</option><option selected>Large</option></select></form>')
    out.append("<h2>History</h2>" + "".join(f"<p>Paragraph {i}: the harbour of Lunden was built in {1700 + i} and is <a href='#x{i}'>one of the oldest</a> on that coast, with <b>{3 * i} berths</b> and a lighthouse that can be seen from far away when the weather is clear.</p>" for i in range(1, 221)))
    out.append('<ul><li>First point</li><li>Second <i>point</i><ul><li>Inner point</li></ul></li></ul><ol><li>One</li><li>Two</li></ol><p id="late"></p><p id="said">Nothing was pressed.</p><p><button id="deep">Take the ferry</button> <a href="#deep" id="last">The very last link</a></p></main>'
               '<footer>© Harbour Ladies FC. <a href="#i">Imprint</a> <a href="#pr">Privacy</a></footer>')
    out.append("<script>const say=t=>{document.getElementById('said').textContent=t};document.getElementById('last').onclick=()=>say('The last link was pressed.');document.getElementById('deep').onclick=()=>say('The ferry was taken.');"
               "document.getElementById('cart').onclick=()=>say('The cart was filled.');setTimeout(()=>{document.getElementById('late').textContent='This sentence came a moment later.'},700);</script></body></html>")
    return "".join(out)

def tool(tmp):
    exe = os.path.join(ROOT, "build", "pagewin"); src = os.path.join(HERE, "pagewin.swift")
    if os.path.exists(exe) and os.path.getmtime(exe) > os.path.getmtime(src): return exe
    if not os.access(os.path.join(ROOT, "build"), os.W_OK): exe = os.path.join(tmp, "pagewin")
    r = subprocess.run(["/usr/bin/xcrun", "swiftc", "-suppress-warnings", "-disable-sandbox", "-module-cache-path", os.path.join(os.path.dirname(exe), "modcache"), "-o", exe, src], capture_output=True, text=True)
    if r.returncode: raise SystemExit("The test window could not be compiled:\n" + r.stderr[:600])
    return exe

def main():
    tmp = tempfile.mkdtemp(prefix="c9page"); sock = os.path.join(tmp, "s.sock"); exe = tool(tmp)
    write = lambda n, s: (open(os.path.join(tmp, n), "w", encoding="utf-8").write(s), os.path.join(tmp, n))[1]
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_STAGE="off", CLAUDE9_HANDS="0", CLAUDE9_FRONT="pagewin", CLAUDE9_ASKING="sensible", CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"))
    app = subprocess.Popen([EXE], env=env, stderr=subprocess.DEVNULL); win = c = None
    def show(kind, file):
        nonlocal win
        if win: win.terminate(); win.wait(5)
        win = subprocess.Popen([exe, kind, file], stdout=subprocess.PIPE); win.stdout.readline(); time.sleep(1.2)
        do({"wait": 10})                            # (another window than before: a first step is refused until Claude has been told)
    try:
        if not wait_socket(sock, app): print("Claude9 did not start"); return 2
        c = Client(env); c.call("initialize", INIT); g = Client(env, ("--agent",)); g.call("initialize", INIT); time.sleep(0.3)
        do = lambda *s: g.tool("do", {"steps": list(s)})
        see = lambda **a: c.tool("see", dict({"app": "pagewin", "scope": "page"}, **a))

        show("web", write("team.html", page()))
        t, bad = do({"read": True}); lines = t.split("\n"); has = lambda s: s in lines
        check("a whole page is read in one step", not bad and "All that is written on the page" in t and "Paragraph 100:" in t, t[:300])
        check("headings", all(has(h) for h in ("# First team", "## Goalkeepers", "## Defenders", "## History")), [l for l in lines if l.startswith("#")][:12])
        check("a card of boxes is one line", all(has(f"{n} | {a} | {b} | {x}") or has(f"{n} {a} | {b} | {x}") for l in TEAM.values() for n, a, b, x in l), [l for l in lines if "Ada" in l or "Dana" in l][:6])
        check("a table keeps its rows", has("# | Club | P | Pts") and all(has(f"{i} | Club {chr(64 + i)} | {14 + i % 3} | {40 - 2 * i}") for i in range(1, 13)), [l for l in lines if "Club" in l][:5])
        check("and so does one made of boxes", all(has(f"{i} | Team {i} | 16 | {44 - 3 * i}") for i in range(1, 9)), [l for l in lines if "Team" in l][:5])
        check("a paragraph with links and bold words is one line", has("Paragraph 7: the harbour of Lunden was built in 1707 and is one of the oldest on that coast, with 21 berths and a lighthouse that can be seen from far away when the weather is clear."), [l for l in lines if "Paragraph 7:" in l])
        check("buttons, fields, ticks", all(s in t for s in ("[Add to cart]", "[Close the basket]", "[Name: Ada]", "[x] Send me news", "[Size: Large]")), [l for l in lines if "[" in l][:8])
        check("a password is never read", "hunter2" not in t and "[password field]" in t, [l for l in lines if "assword" in l])
        check("the menu of the site is short", any(l.startswith("(menu: Menu 1") for l in lines) and sum("Menu" in l for l in lines) == 1, [l for l in lines if "Menu" in l][:3])
        m = re.search(r'"from":(\d+)', t); check("a long page says where it goes on", bool(m), t[-300:])
        if m:
            t2, bad = do({"read": True, "from": int(m.group(1))}); rest = t2.split("\n"); n = [int(x) for x in re.findall(r"^Paragraph (\d+):", t + "\n" + t2, re.M)]
            check("and goes on exactly there: no line twice, none missing", not bad and n == list(range(1, 221)), (n[:3], n[-3:], len(n)))
            check("points, numbers and the last lines", all(s in rest for s in ("- First point", "- Second point", "- Inner point", "1. One", "2. Two")), rest[-14:])
            check("a sentence that came later is there", "This sentence came a moment later." in rest, rest[-8:])
        t, bad = do({"read": "lindqvist"}); check("only the lines with some words, with their heading", not bad and "## Goalkeepers" in t and "Ada | Lindqvist | Sweden" in t and "Paragraph 50" not in t and len(t) < 700, t[:500])
        t, bad = do({"read": "1866 lighthouse"}); check("words from the end of a long page", not bad and "Paragraph 166:" in t and "Paragraph 160" not in t, t[:400])
        t, bad = do({"read": "submarine"}); check("words that are not there", not bad and "none of its" in t, t[:300])
        t, bad = see(query="dana"); check("other programs can do it too (`see`, scope page)", not bad and "Dana | Petrov | Bulgaria" in t, t[:300])
        t, bad = do({"click": "The very last link"}); time.sleep(0.3); t2, _ = do({"read": "pressed"}); check("a link far down on the page is found and pressed", not bad and "The last link was pressed." in t2, (t[:200], t2[-200:]))
        t, bad = do({"click": "Take the ferry"}); time.sleep(0.3); t2, _ = do({"read": "ferry was"}); check("a button too", not bad and "The ferry was taken." in t2, (t[:200], t2[-200:]))
        t, bad = do({"click": "Add to cart"}, {"read": "cart was"}); check("click and read in one go", not bad and "The cart was filled." in t, t[-300:])
        took = []
        for _ in range(7): t0 = time.time(); see(); took.append((time.time() - t0) * 1000)
        took.sort(); print(f"  note reading the first {len(see()[0]):,} characters of 220 paragraphs takes {took[3]:.0f} ms (median of 7), {took[-1]:.0f} ms at most")
        c.tool("_lock", {"on": True}); t, bad = do({"read": True}); check("nothing is read while the screen is locked", bad and "Paragraph" not in t, t[:200]); c.tool("_lock", {"on": False})
        c.tool("_stop", {}); t, bad = do({"read": True}); check("nor after the emergency stop", bad and "Paragraph" not in t, t[:200]); c.tool("_stop", {"on": False}); time.sleep(0.2)

        # A name that is only a part of a longer one.
        far = "".join(f"<p>Rule {i}: whoever finds a hat on pier {i % 9 + 1} hands it in at the harbour office.</p>" for i in range(1, 80))
        names = write("names.html", "<!doctype html><title>Names</title><style>body{font:16px -apple-system}</style><p>Please keep your harbour pass at hand and read all of the rules again before you continue to the last step.</p>"
             "<button>Sea view room</button> <button>Save as draft</button> <p><a href='#ada'>Unread, Ada Lindqvist, The ferry is late, 10:24, Dear all, the ferry is late again and nobody knows why</a></p><p id=said>Nothing was pressed.</p>" + far +
             "<button>Continue</button> <button>Save</button><script>for(const b of document.querySelectorAll('button,a'))b.onclick=()=>{said.textContent='Pressed: '+b.textContent.slice(0,24)+'.'}</script>")
        show("frame", names)
        said = lambda: re.search(r"(Nothing was pressed|Pressed: [^\n]*)\.", do({"read": True})[0])[1]; bar = lambda: "the bar was used" in c.tool("see", {"app": "pagewin", "fresh": True})[0].split("\n")[0]
        t, bad = do({"click": "harbour pass"}); check("words in the middle of a sentence are not a control", bad and "No control" in t, t[:300])
        t, bad = do({"click": "Sea view"}); time.sleep(0.3); check("the beginning of a name is enough", not bad and said() == "Pressed: Sea view room", (t[:300], said()))
        t, bad = do({"click": "Ada Lindqvist"}); time.sleep(0.3); check("and so are a few words of the only long one that has them", not bad and said() == "Pressed: Unread, Ada Lindqvist, T", (t[:300], said()))
        t, bad = do({"click": "Save"}); time.sleep(0.3); ids = re.findall(r"(\d+) Button", t); check("“Save as draft” in view, “Save” further down: it asks which one", bad and "Save as draft" in t and len(ids) == 2 and "Save" not in said(), (t[:500], said()))
        if len(ids) == 2: t, bad = do({"click": int(ids[1])}); time.sleep(0.4); check("and the number leads there", not bad and said() == "Pressed: Save", (t[:300], said()))
        show("frame", names); t, bad = do({"click": "Continue"}); time.sleep(0.3); check("the button of that name further down, not one of the program's own that has the word in a long description", not bad and said() == "Pressed: Continue" and not bar(), (t[:300], said(), bar()))
        t, bad = do({"click": "Downloads"}); time.sleep(0.3); check("the program's own buttons can still be pressed by their name", not bad and bar(), t[:300])

        # Pages that have just been opened: when is what stands on them all there?
        deaf = socket.socket(); deaf.bind(("127.0.0.1", 0)); deaf.listen(8)        # takes every call and never answers
        def fresh(name, html, words):
            """Opens it, reads it at once, says how long that took and whether the words were there."""
            nonlocal win
            win.terminate(); win.wait(5); f = write(name, html); win = subprocess.Popen([exe, "web", f], stdout=subprocess.PIPE); win.stdout.readline(); t0 = time.time()
            t, bad = c.tool("_page", {"app": "pagewin", "opened": pathlib.Path(f).resolve().as_uri()}); return not bad and all(w in t for w in words), time.time() - t0, t
        lines = lambda n, w="Entry": "".join(f"<p>{w} {i}: the harbour master of pier {i % 9 + 1} keeps the light burning.</p>" for i in range(1, n))
        ok, took, t = fresh("never.html", f'<!doctype html><title>Never done</title><img src="http://127.0.0.1:{deaf.getsockname()[1]}/advert.png">' + lines(90), ["Entry 1:", "Entry 89:"])
        check("a page that never finishes loading is read all the same", ok and took < 3.6 and "still loading" in t, (f"{took:.1f} s", t[:200])); note = [f"never done {took:.1f} s"]
        ok, took, t = fresh("late.html", f'<!doctype html><title>Late</title><p>One moment.</p><script>setTimeout(()=>{{document.body.innerHTML=`{lines(60, "Late")}`}},1600)</script>', ["Late 1:", "Late 59:"])
        check("one whose text comes later is waited for", ok and took < 5, (f"{took:.1f} s", t[:300])); note.append(f"text after 1.6 s {took:.1f} s")
        ok, took, t = fresh("bits.html", f'<!doctype html><title>Bits</title><div id=d></div><script>let n=0;const f=()=>{{n++;d.insertAdjacentHTML("beforeend",`{lines(16, "Part")}`.replaceAll("Part","Part "+n));if(n<7)setTimeout(f,230)}};f()</script>', ["Part 1 1:", "Part 7 15:"])
        check("one that comes in pieces is read when the last one is there", ok and took < 4.5, (f"{took:.1f} s", t[-300:])); note.append(f"in pieces over 1.4 s {took:.1f} s")
        ok, took, t = fresh("clock.html", f'<!doctype html><title>Clock</title><p id=c>0</p><script>setInterval(()=>{{c.textContent=Date.now()}},60)</script>' + lines(60), ["Entry 59:"])
        check("a clock on it holds nothing up", ok and took < 2.5, (f"{took:.1f} s", t[:200])); note.append(f"with a clock {took:.1f} s")
        ok, took, t = fresh("short.html", '<!doctype html><title>Short</title><h1>Closed on Sundays</h1><p>We are back on Monday at nine. Call the harbour office if a boat is on fire. For everything else there is the letter box beside the blue door, which is emptied twice a week by whoever is on duty that day.</p>', ["Closed on Sundays"])
        check("a short page is not waited for forever", ok and took < 3, (f"{took:.1f} s", t[:200])); note.append(f"a short one {took:.1f} s")
        print("  note read after opening: " + ", ".join(note)); deaf.close()

        show("web", write("empty.html", "<!doctype html><title>Nothing</title><canvas width=300 height=200></canvas>"))
        t, bad = do({"read": True}); check("a page that only draws says so", not bad and ("nothing that can be read" in t or "Nothing else can be read there" in t), t[:300])
        text = "Minutes of the meeting\n\n" + "\n".join(f"Line {i}: the ferry leaves at {i % 24:02d}:{i % 60:02d} from pier {i % 9 + 1}." for i in range(1, 2001))
        show("text", write("minutes.txt", text))
        t, bad = do({"read": True}); m = re.search(r'"from":(\d+)', t); check("a document in an ordinary window", not bad and "All that is written in the window" in t and "Line 300: the ferry leaves" in t and bool(m), (t[:200], t[-200:]))
        got = re.findall(r"^Line (\d+):", t, re.M)
        for _ in range(6):
            if not m: break
            t, bad = do({"read": True, "from": int(m.group(1))}); got += re.findall(r"^Line (\d+):", t, re.M); m = re.search(r'"from":(\d+)', t)
        check("all of its 2,000 lines, part by part", [int(x) for x in got] == list(range(1, 2001)), (len(got), got[-2:]))
        t, bad = do({"read": "line 1987"}); check("words near its end", not bad and "Line 1987: the ferry leaves" in t and len(t) < 900, t[:400])
        g.close()
    finally:
        if c: c.close()
        app.terminate()
        if win: win.terminate()
        try: app.wait(5)
        except subprocess.TimeoutExpired: app.kill()
    good = sum(1 for r in results if r[1]); print(f"{good} of {len(results)} checks passed")
    return 0 if good == len(results) else 1

if __name__ == "__main__": sys.exit(main())
