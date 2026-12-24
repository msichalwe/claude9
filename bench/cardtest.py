#!/usr/bin/env python3
"""The cards Claude puts up with what it has found: lists, tables, charts, pictures, links and "about", and cards that fill while
Claude is still writing them (about 40 seconds, off the screen, nothing from the web).

Usage: cardtest.py
"""
import base64, json, os, re, sys, subprocess, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest import Client, EXE, INIT, check, results, wait_socket
HERE = os.path.dirname(os.path.abspath(__file__))

SQUAD = {"kind": "list", "id": "squad", "title": "Harbour Town FC", "subtitle": "First team, 2026/27", "columns": 2, "source": "example.com", "sections": [
    {"title": "Goalkeepers", "rows": [{"lead": "1", "text": "Ola Brandt", "detail": "Norway", "trail": "29", "picture": "wiki:Ola Brandt", "ask": "Tell me about Ola Brandt"}]},
    {"title": "Defenders", "rows": [{"lead": "2", "text": "Tomás Rivas", "detail": "Spain", "trail": "24"}, {"lead": "5", "text": "Amara Diallo", "detail": "Senegal", "trail": "26"}]}]}
GOOD = [
    ("a squad as a list with sections", SQUAD, ["Goalkeepers", "Ola Brandt", "Amara Diallo"]),
    ("a list written as lines", {"kind": "list", "id": "lines", "title": "Harbour Town FC", "columns": 2, "ask": "Tell me about {}", "rows": "# Goalkeepers\n1 | Ola Brandt | Norway | 29\n12 | Pia Lund | Denmark\n# Defenders\n2 | Tomás Rivas | Spain\n | Amara Diallo | Senegal"},
     ["Goalkeepers:\n", "1 Ola Brandt (Norway) – 29", "12 Pia Lund (Denmark)", "Defenders:\n", "2 Tomás Rivas (Spain)", "  Amara Diallo (Senegal)"]),
    ("a list of books: a number in front is a title there", {"kind": "list", "id": "books", "title": "Books", "rows": "1984 | George Orwell\nEmma | Jane Austen\nUlysses | James Joyce"}, ["1984 (George Orwell)", "Emma (Jane Austen)"]),
    ("a day with times", {"kind": "list", "id": "day", "title": "Tomorrow", "rows": "09:00–10:00 | Dentist | Main Street 4\n12:30 | Lunch with Ana\n18:00 | Gym"}, ["12:30 Lunch with Ana", "18:00 Gym"]),
    ("what stands at the right only", {"kind": "list", "id": "buy", "title": "Shopping", "rows": "Milk | | 2 l\nBread\nEggs | large | 12"}, ["Milk – 2 l", "Bread", "Eggs (large) – 12"]),
    ("a row with a link and a picture", {"kind": "list", "id": "hits", "title": "Results", "rows": "How tides work | example.com | https://example.com/tides\nThe moon | wiki:Moon"}, ["How tides work (example.com)", "The moon"]),
    ("more parts than places", {"kind": "list", "id": "many", "title": "Players", "rows": "7 | Pedro Alba | Winger | Portugal | 24\n9 | Jo Ferro | Forward | Italy | 23"}, ["7 Pedro Alba (Winger · Portugal) – 24"]),
    ("a table written as lines", {"kind": "table", "id": "tl", "title": "League", "head": "Club | P | Pts", "rows": "Harbour Town | 16 | 39\nOld Mill | 16 | 33", "mark": 2}, ["Club", "Harbour Town", "39", "Old Mill"]),
    ("a table as people write it in text files", {"kind": "table", "id": "md", "title": "League", "rows": "| Club | Pts |\n|---|---:|\n| Harbour Town | 39 |\n| Old Mill | 33 |"}, ["Club", "Harbour Town", "33"]),
    ("a plain list without an id", {"kind": "list", "title": "Shopping", "rows": ["Milk", "Bread", "Eggs"]}, ["Milk", "Eggs"]),
    ("a table with one row marked", {"kind": "table", "id": "t", "title": "League", "head": ["", "P", "W", "Pts"], "rows": [["Harbour Town", 16, 12, 39], ["Old Mill", 16, 10, 33]], "mark": 1, "note": "After 16 of 38 games"}, ["Old Mill", "39"]),
    ("a chart", {"kind": "chart", "id": "c", "title": "Rain", "labels": ["Jan", "Feb", "Mar"], "values": [12, None, 15.5], "unit": "mm", "style": "bars"}, ["Jan", "15.5"]),
    ("two lines in one chart", {"kind": "chart", "id": "c2", "title": "Visitors", "labels": ["Q1", "Q2"], "style": "line", "series": [{"name": "2025", "values": [4, 6]}, {"name": "2026", "values": [5, 9]}]}, ["2025", "2026"]),
    ("pictures", {"kind": "pictures", "id": "p", "title": "The lake", "pictures": ["wiki:Lake Garda", {"picture": "https://example.com/a.jpg", "caption": "Evening"}]}, ["Evening"]),
    ("a link", {"kind": "link", "id": "l", "title": "How tides work", "open": "https://example.com/tides", "text": "A short explanation."}, ["tides"]),
    ("a link with http is opened as https", {"kind": "link", "id": "l2", "title": "Old page", "open": "http://example.com/old"}, ["https://example.com/old"]),
    ("about, with only its topic", {"kind": "about", "topic": "Cole Palmer"}, ["Cole Palmer"]),
    ("facts, as before", {"kind": "facts", "id": "f", "title": "Today", "facts": [{"label": "Sales", "value": "128", "change": "+12 %"}]}, ["128"]),
]
BAD = [
    ("a list without rows", {"kind": "list", "title": "Empty"}, "rows"),
    ("a field of another kind", {"kind": "chart", "title": "x", "labels": ["a", "b"], "values": [1, 2], "head": ["a"]}, "head"),
    ("a chart without numbers", {"kind": "chart", "title": "x", "labels": ["a", "b"], "values": ["many", "few"]}, "number"),
    ("a link to a program on the disk", {"kind": "link", "title": "x", "open": "/bin/ls"}, ""),
    ("a link that would run something", {"kind": "link", "title": "x", "open": "javascript:alert(1)"}, "https"),
    ("a link into the home network", {"kind": "link", "title": "x", "open": "https://192.168.0.1/"}, "https"),
    ("a kind that does not exist", {"kind": "squad", "title": "x"}, "list"),
]

def grow(c, g, words, log):
    """Cards that fill while Claude is still writing them. The stand-in for Claude writes nine characters at a time."""
    PLAYERS = [f"{n} | {f} {l} | {w}" for n, f, l, w in zip(range(1, 25), "Ola Pia Tomás Amara Jonas Ines Kaya Lena Mira Jola Hana Elif".split() * 2, "Brandt Lund Rivas Diallo Weil Duarte Holm Moreau Kovač Nowak Sato Demir Rossi Petrov Marsh Berg Novak Silva Costa Meyer Keller Aydin Bauer Stone".split(),
                                                           "Norway Denmark Spain Senegal Austria Portugal Norway France Croatia Poland Japan Türkiye".split() * 2)]
    def squad(id, n=24): return {"id": id, "kind": "list", "title": "Harbour Town \"First\" Team", "symbol": "sportscourt", "columns": 2, "rows": "\n".join(["# Goalkeepers"] + PLAYERS[:3] + ["# Others"] + PLAYERS[3:n]), "ask": "Tell me about {}", "source": "example.com"}
    count = lambda w: len(re.findall(r"^\s*\d+ \S+ \S+ \(", w, re.M))
    def lines(): return [json.loads(l) for l in open(log)] if os.path.exists(log) else []
    def written(): return [l for l in lines() if l["kind"] in ("written", "answer")]
    def run(how, a, id, pace=0.02, extra="", at=None, meanwhile=None, rows=count):
        """Sends it and looks at the card until the turn is over. Gives (seconds from the beginning, rows) for each change, and how long the writing took."""
        n = len(written()); c.tool("_submit", {"text": f"{how} {base64.b64encode(json.dumps(a).encode()).decode()} pace {pace} {extra}"})
        t0 = time.time(); seen = []; end = None
        while time.time() - t0 < 14:
            w = words(id); k = -1 if w == "no card" else rows(w)
            if not seen or seen[-1][1] != k: seen.append((time.time() - t0, k))
            if meanwhile and k >= meanwhile[0]: meanwhile[1](); meanwhile = None
            new = written()[n:]
            if end is None and (len(new) > 1 or extra and new): end = time.time()
            if end and time.time() - end > 1.0: break
            time.sleep(0.03)
        new = written()[n:]
        return seen, new[0]["secs"] if new else 0, new
    seen, secs, new = run("card64", squad("g1"), "g1"); ks = [k for _, k in seen if k >= 0]; first = next((t for t, k in seen if k > 0), 99)
    check("a list grows while it is being written", len(ks) >= 8 and ks == sorted(ks) and ks[-1] == 24, (seen, secs))
    check("its first rows are there long before the last one is written", first < secs * 0.45 + 0.4, f"first row after {first:.2f} s, written in {secs:.2f} s")
    print(f"  note 24 rows were written in {secs:.1f} s; the first stood there after {first:.1f} s")
    w = words("g1"); check("complete it says the same as one that came at once", (g.tool("card", squad("g1b")), w.split(" ", 1)[1] == words("g1b").split(" ", 1)[1])[1] and "Goalkeepers:" in w and "example.com" in w, (w[:300], words("g1b")[:300]))
    seen, secs, new = run("steps64", {"steps": [{"card": squad("g2", 14)}], "say": "There."}, "g2"); ks = [k for _, k in seen if k >= 0]
    check("the same as a step of `do`", len(ks) >= 5 and ks == sorted(ks) and ks[-1] == 14, (seen, secs))
    def told(): return [l for l in c.tool("events", {"kinds": ["say"], "since": 0})[0].split("\n") if "Claude answered" in l]
    n = len(told()); seen, secs, new = run("card64", dict(squad("g2s"), say="Twenty-four players, from their own site."), "g2s"); notch = c.tool("_ui", {"do": "state"})[0]
    check("a card brings its closing sentence with it", seen[-1][1] == 24 and any("has read your sentence" in x.get("text", "") for x in new) and "Twenty-four players" in notch and len(told()) == n + 1, (seen[-2:], new, notch[:300], told()[n:]))
    n = len(told()); seen, secs, new = run("steps64", {"steps": [{"card": dict(squad("g2t", 14), say="Fourteen of them.")}]}, "g2t"); notch = c.tool("_ui", {"do": "state"})[0]
    check("also when it is a step of `do`", seen[-1][1] == 14 and any("has read your sentence" in x.get("text", "") for x in new) and "Fourteen of them" in notch and len(told()) == n + 1, (seen[-2:], new, notch[:300], told()[n:]))
    seen, secs, new = run("steps64", {"steps": [{"wait": 1500}, {"card": squad("g3", 14)}]}, "g3", 0.012); first = next((t for t, k in seen if k >= 0), 99)
    check("it does not come before the step before it is done", first > 1.45 and seen[-1][1] == 14, (seen, secs))
    seen, secs, new = run("card64", squad("g1"), "g1"); check("one that stands there already is not taken apart to be written anew", all(k == 24 for _, k in seen), seen)
    seen, secs, new = run("card64", squad("g4"), "g4", extra="cut 60"); ks = [k for _, k in seen]
    check("one that is never finished goes away again", max(ks) > 2 and ks[-1] == -1, seen)
    seen, secs, new = run("card64", squad("g5"), "g5", meanwhile=(4, lambda: g.tool("card", {"close": "g5"}))); ks = [k for _, k in seen]
    check("closed by the person while it is being written: it stays away, and Claude is told", ks[-1] == -1 and any("closed this card" in n.get("text", "") for n in new), (seen, new))
    seen, secs, new = run("card64", squad("g5b"), "g5b", meanwhile=(23, lambda: g.tool("card", {"close": "g5b"}))); ks = [k for _, k in seen]
    check("and also when it is closed in the last moment", ks[-1] == -1 and any("closed this card" in n.get("text", "") for n in new), (seen, new))
    first_mark = {"id": "g6b", "kind": "table", "title": "League", "mark": 14, "note": "After 16 games", "head": "# | Club | P | Pts", "rows": "\n".join(f"{i} | Club {chr(64 + i)} | {14 + i % 3} | {40 - 2 * i}" for i in range(1, 19))}
    seen, secs, new = run("card64", first_mark, "g6b", rows=lambda w: w.count("Club ") - 1 if "Club" in w else 0); ks = [k for _, k in seen if k >= 0]
    check("a table grows although the row to be highlighted is still to come", len(ks) >= 5 and ks == sorted(ks) and ks[-1] >= 17 and ks[0] < 8, (seen, secs))
    table = {"id": "g6", "kind": "table", "title": "League", "head": "# | Club | P | Pts", "rows": "\n".join(f"{i} | Club {chr(64 + i)} | {14 + i % 3} | {40 - 2 * i}" for i in range(1, 19)), "mark": 4, "note": "After 16 games"}
    seen, secs, new = run("card64", table, "g6", rows=lambda w: w.count("Club ") - 1 if "Club" in w else 0); ks = [k for _, k in seen if k >= 0]
    check("a table grows the same way", len(ks) >= 5 and ks == sorted(ks) and ks[-1] >= 17, (seen, secs))
    facts = {"id": "g7", "kind": "facts", "title": "Today", "facts": [{"label": f"Shop {i}, \"north\"", "value": f"{100 + i} €", "change": "+3 %", "spark": [1, 2, 3, i]} for i in range(1, 9)]}
    seen, secs, new = run("card64", facts, "g7", rows=lambda w: w.count("Shop")); ks = [k for _, k in seen if k >= 0]
    check("facts come one after the other", len(ks) >= 4 and ks == sorted(ks) and ks[-1] == 8, (seen, secs))
    prose = {"id": "g8", "kind": "text", "title": "In short", "text": "**Tides** come from the moon. " + "It pulls on the water, and the earth turns under it, so the sea rises and falls twice a day. " * 5}
    seen, secs, new = run("card64", prose, "g8", rows=lambda w: len(w) // 40); ks = [k for _, k in seen if k >= 0]
    check("a text grows word by word", len(ks) >= 5 and ks == sorted(ks), (seen, secs))
    ask = {"id": "g9", "kind": "choices", "title": "Which one?", "question": "Which of these two do you mean, the red one or the blue one over there?", "answers": ["The red one", "The blue one"]}
    seen, secs, new = run("card64", ask, "g9", rows=lambda w: 1); check("a question comes only when it is complete", next((t for t, k in seen if k > 0), 0) > secs, (seen, secs))

def main():
    tmp = tempfile.mkdtemp(prefix="c9card"); log = os.path.join(tmp, "log"); sock = os.path.join(tmp, "s.sock"); home = os.path.join(tmp, "home"); os.makedirs(home)
    env = dict(os.environ, CLAUDE9_SOCKET=sock, CLAUDE9_TEST="1", CLAUDE9_STAGE="off", CLAUDE9_PARTS="1", CFFIXED_USER_HOME=home, CLAUDE9_CLAUDE=os.path.join(HERE, "standin.py"), C9_STANDIN_LOG=log)
    app = subprocess.Popen([EXE], env=env, stderr=subprocess.DEVNULL); c = None
    try:
        if not wait_socket(sock, app): print("Claude9 did not start"); return 2
        c = Client(env); c.call("initialize", INIT); g = Client(env, ("--agent",)); g.call("initialize", INIT); time.sleep(0.5)
        words = lambda i: c.tool("_ui", {"do": "card", "text": i})[0]
        took = []
        for name, card, says in GOOD:
            t0 = time.time(); t, bad = g.tool("card", card); took.append((time.time() - t0) * 1000)
            i = card.get("id", card.get("title", card.get("topic"))); seen = words(i)
            check(name, not bad and all(s in seen for s in says), (t[:200], seen[:300]))
        SQUAD["sections"][1]["rows"].append({"lead": "4", "text": "Jonas Weil"})
        t, bad = g.tool("card", SQUAD); check("the same id: the card changes in place", not bad and "Jonas Weil" in words("squad"), (t, words("squad")[:200]))
        t, bad = g.tool("do", {"steps": [{"card": {"kind": "list", "id": "inside", "title": "From a step", "rows": ["one", "two"]}}]})
        check("a card as one step of `do`", not bad and "two" in words("inside"), (t[:200], words("inside")[:200]))
        t, bad = g.tool("do", {"steps": [{"card": {"kind": "text", "id": "before", "title": "x", "text": "y"}}, {"sheet": [{"format": "A1", "colour_of_the_sky": 1, "nothing": 2}]}]})
        check("a mistake in a sheet step stops the call before its first step", bad and "Nothing was done" in t and words("before") == "no card", (t[:300], words("before")))
        t, bad = g.tool("do", {"steps": [{"mac": "timer", "with": {"minutes": 10, "title": "Tea"}}, {"mac": "timer", "with": {"seconds": 90}}, {"mac": "timer", "with": {"hours": 2}}]})
        seen = words("gallery.timer"); check("timers are the widget that can be paused, and one does not push out the other", not bad and "Tea" in seen and "1 min" in seen and "2 hr" in seen, (t[:200], seen[:300]))
        r = g.call("tools/list", {}); names = {x["name"]: list(x["inputSchema"]["properties"]) for x in (r.get("result") or r)["tools"]}; f = names["card"]
        check("Claude reads the fields of a card in the order in which it can be shown early", f[:3] == ["kind", "id", "title"] and max(f.index(k) for k in ("columns", "head", "ask", "source", "mark")) < f.index("rows") and names["do"][0] == "steps", f)
        t, bad = g.tool("do", {"steps": [{"widget": "note", "with": {"name": "Groceries", "text": "Milk"}}, {"widget": "note", "with": {"name": "Ideas", "text": "A boat"}}]}); time.sleep(0.4)
        a, b = words("gallery.note.groceries"), words("gallery.note.ideas"); check("two notes with names of their own are two cards", not bad and "Milk" in a and "A boat" in b and "Milk" not in b, (t[:200], a[:200], b[:200]))
        g.tool("do", {"steps": [{"widget": "note", "close": True}]}); time.sleep(0.3); check("and “close the note” means both", words("gallery.note.groceries") == words("gallery.note.ideas") == "no card", (words("gallery.note.groceries"), words("gallery.note.ideas")))
        for name, card, says in BAD:
            t, bad = g.tool("card", card); check("refused: " + name, bad and says in t and len(t) < 400, t[:300])
        t, bad = g.tool("card", {"close": "all"}); check("all of them are taken away", not bad and all(words(i) == "no card" for i in ("squad", "t", "c", "inside")), (t, words("squad")[:100]))
        guess = lambda t: c.tool("_guess", {"text": t})[0]
        for text, want in (("who is Cole Palmer", "Look up Cole Palmer"), ("who was marie curie?", "Look up Marie Curie")): check(f"“{text}” looks it up at once", want in guess(text), guess(text)[:200])
        for text in ("who is winning", "who is my boss", "what's Chelsea's current team?", "who is on the call"): check(f"“{text}” is for Claude", "Look up" not in guess(text), guess(text)[:200])
        grow(c, g, words, log)
        took.sort(); print(f"  note a card is up after {took[len(took) // 2]:.0f} ms (median), {took[-1]:.0f} ms at most")
        g.close()
    finally:
        if c: c.close()
        app.terminate()
        try: app.wait(5)
        except subprocess.TimeoutExpired: app.kill()
    good = sum(1 for r in results if r[1]); print(f"{good} of {len(results)} checks passed")
    return 0 if good == len(results) else 1

if __name__ == "__main__": sys.exit(main())
