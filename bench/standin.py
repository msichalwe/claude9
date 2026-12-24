#!/usr/bin/env python3
"""Stands in for Claude Code in the tests: reads messages line by line and prints the same kind of stream.
Uses no network, no account and no model.

What it does with a message depends on a word in it:
  "fail"    the turn ends in an error           "silent"  the turn ends without an answer
  "long"    a long answer                       "slow"    reports steps for about seven seconds
  "steps {json}"   really calls the app's `do` tool with that JSON over MCP, like Claude does, and reads its answer
  "steps64 …"   the same, with the JSON as base64
  "then64 …"   after steps64: a second call, a second later (and as slowly as the first, with "pace")
  "failend"   with steps: they are done, and then Claude's limit is used up
  "linger"   with steps: they are done, and the closing words take another 2.5 seconds
  "stubborn"   like "slow", and when it is interrupted it takes another 1.2 seconds to end
  "say64 …"    answers with this text
  <handback>, <later>, <unfinished>, <plan>   what Claude9 sends by itself: does the steps in what comes next, or says that it has gone on
  "file64 …"   base64 of {"name": …, "text": …}: writes that file into its folder first, as a background job does
  "made64 …"   the same for work that Claude9 begins by itself, and notes what lies in its folder "work"
  "rest 3"   with made64: only after so many seconds
  "pace 0.05"   with one of these: writes the call in small pieces, so many seconds apart. "cut 40": and stops after so many
  "which one"   the answer is a question
  "crash"   the process ends in the middle      anything else: two reported steps and an answer
Asked what a message tells Claude to do (Meant.swift), it answers what stands there itself: "means64 …" (base64 of the JSON), or it is
"judge late" (seven seconds), "judge odd" (no JSON), "judge talks" (corrects itself), "judge limit" (an error) or "judge dead" (the process ends).
A message that arrives while a step runs is read right after it, in the same turn, as Claude Code does it.
"""
import base64, json, os, queue, re, subprocess, sys, threading, time

if "auth" in sys.argv:
    print(json.dumps({"loggedIn": True})); sys.exit(0)

lock = threading.Lock()
def out(o):
    with lock:
        print(json.dumps(o), flush=True)

LOG = os.environ.get("C9_STANDIN_LOG")
def log(o):
    if LOG:
        with open(LOG, "a") as f: f.write(json.dumps(dict(o, at=time.time(), pid=os.getpid())) + "\n")

if "--system-prompt" in sys.argv and "You answer one question" in sys.argv[sys.argv.index("--system-prompt") + 1]:
    log({"kind": "judge", "args": [a for a in sys.argv[1:] if len(a) < 200], "thinks": os.environ.get("MAX_THINKING_TOKENS")})
    for line in sys.stdin:
        t = json.loads(line)["message"]["content"][0]["text"]; said = t.split("<person>")[-1]
        log({"kind": "judged", "text": t})
        if "judge dead" in said: os._exit(3)
        if "judge late" in said: time.sleep(7)
        w = re.search(r"means64 ([A-Za-z0-9+/=]+)", said)
        out({"type": "result", "subtype": "success", "is_error": "judge limit" in said, "result": "I would say so." if "judge odd" in said else ('{"told":{"send":1},"refused":[]}\n\nWait, that {was} wrong.\n\n' if "judge talks" in said else "") + (base64.b64decode(w.group(1)).decode() if w else '{"told":{},"refused":[]}')})
    sys.exit(0)

if "--system-prompt" in sys.argv and "small list of lasting facts" in sys.argv[sys.argv.index("--system-prompt") + 1]:
    # "Learn me": the lines "FACT topic: …" of the material are the facts. A file says how it goes: "ok", "slow 3", "limit", "out", "dead".
    t = sys.stdin.read()
    try: how = open(os.environ["C9_STANDIN_LEARN"]).read().strip()
    except Exception: how = "ok"
    log({"kind": "learned", "how": how, "chars": len(t), "text": t})
    if how.startswith("slow"): time.sleep(float(how.split()[1]))
    if how == "limit": print("You've hit your limit \u00b7 resets 3pm"); sys.exit(1)
    if how == "out": print("Invalid API key \u00b7 Please run /login"); sys.exit(1)
    if how == "dead": os._exit(3)
    print(json.dumps({"facts": [{"text": m.group(2).strip(), "topic": m.group(1), "sure": 0.9} for m in re.finditer(r"FACT (\w+): ([^\n]+)", t)], "voice": ["Writes short messages without a greeting"], "phrases": []}))
    sys.exit(0)

log({"kind": "start", "args": sys.argv[1:]})
inbox, stop, at_work = queue.Queue(), threading.Event(), threading.Event()

def life(uuid, state): out({"type": "command_lifecycle", "command_uuid": uuid, "state": state})

def reader():
    for line in sys.stdin:
        try: m = json.loads(line)
        except Exception: continue
        if m.get("type") == "control_request":
            out({"type": "control_response", "response": {"subtype": "success", "request_id": m.get("request_id")}})
            log({"kind": "interrupt"})
            if at_work.is_set() or not inbox.empty(): stop.set()         # with nothing to end, it does nothing
        elif m.get("type") == "user":
            text = m["message"]["content"][0]["text"]
            # Only the command is kept, never what the screen shows.
            now, said = (text.split("</now>") + [""])[:2] if "</now>" in text else ("", text)
            log({"kind": "message", "text": said.strip(), "earlier": "<earlier>" in text, "before": (text.split("<before>") + [""])[1].split("</before>")[0].strip(), "planned": "".join(l for l in now.splitlines() if l.startswith("Planned (")), "about": (text.split("<about-user>") + [""])[1].split("</about-user>")[0], "meanwhile": (text.split("<meanwhile>") + [""])[1].split("</meanwhile>")[0][:600], "past": (text.split("<earlier>") + [""])[1].split("</earlier>")[0][:600], "now_lines": now.count("\n"), "now_chars": len(now), "has_button": "Bench Button" in now,
                 "spoken": "The user has spoken this" in text, "corrects": "The user corrects you" in text, "more": "while you are still working on it" in now, "says": "The user says this" in now, "heard": (now.split("Heard from the Mac's loudspeaker") + [""])[1].split("”")[0][-400:] if "Heard from the Mac's loudspeaker" in now else ""})
            life(m["uuid"], "queued"); inbox.put((m["uuid"], text))
    inbox.put(None)
threading.Thread(target=reader, daemon=True).start()

class MCP:
    """The app's own tools, reached the way Claude Code reaches them."""
    def __init__(self):
        cfg = json.loads(sys.argv[sys.argv.index("--mcp-config") + 1])["mcpServers"]["claude9"]
        env = dict(os.environ, **cfg.get("env", {}))
        self.p = subprocess.Popen([cfg["command"]] + cfg["args"], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
        self.n = 0
        self.call("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "claude-code", "version": "1"}})
        self.tools = self.call("tools/list", {})["tools"]
    def call(self, method, params):
        self.n += 1
        self.p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.n, "method": method, "params": params}) + "\n"); self.p.stdin.flush()
        while True:
            l = self.p.stdout.readline()
            if not l: raise EOFError
            m = json.loads(l)
            if m.get("id") == self.n: return m.get("result") or {"error": m.get("error")}
mcp = None
try:
    mcp = MCP(); log({"kind": "tools", "names": [t["name"] for t in mcp.tools]})
except Exception as e:
    log({"kind": "no tools", "why": repr(e)})

last = ""           # what it has written last: a job's report
def text(t, pause=0.01):
    global last
    last = t
    out({"type": "stream_event", "event": {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}}})
    for w in re.findall(r"\S+\s*", t):
        if stop.is_set(): return
        out({"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "text_delta", "text": w}}}); time.sleep(pause)
    out({"type": "assistant", "message": {"content": [{"type": "text", "text": t}], "usage": {"input_tokens": 900, "output_tokens": 20}}})
calls = 0
def step(name, args, slowly=0.0, cut=None):
    """Writes a call. slowly: seconds between its pieces. cut: stops writing after that many pieces, as when a turn is ended in the middle."""
    global calls
    calls += 1
    id = f"toolu_test{os.getpid()}_{calls}"
    out({"type": "stream_event", "event": {"type": "content_block_start", "index": 1, "content_block": {"type": "tool_use", "id": id, "name": "mcp__claude9__" + name, "input": {}}}})
    if slowly:
        j = json.dumps(args); n = 9
        for k, i in enumerate(range(0, len(j), n)):
            if stop.is_set() or cut is not None and k >= cut: return id
            out({"type": "stream_event", "event": {"type": "content_block_delta", "index": 1, "delta": {"type": "input_json_delta", "partial_json": j[i:i + n]}}}); time.sleep(slowly)
        out({"type": "stream_event", "event": {"type": "content_block_stop", "index": 1}})
    out({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": id, "name": "mcp__claude9__" + name, "input": args}], "usage": {"input_tokens": 900, "output_tokens": 20}}})
    return id
def end(ok=True, what=None):
    what = what if what is not None else last or "ok"
    out({"type": "result", "subtype": "success" if ok else "error_during_execution", "is_error": not ok, "result": what, "duration_ms": 900, "num_turns": 2})

def turn(first):
    read = [first]
    def take():
        """What was typed meanwhile is read now, in this same turn."""
        new = []
        while True:
            try: m = inbox.get_nowait()
            except queue.Empty: return new
            if m is None: inbox.put(None); return new
            life(m[0], "started"); read.append(m); new.append(m[1]); log({"kind": "read mid-turn", "text": m[1].split("</now>")[-1].strip()})
    out({"type": "system", "subtype": "init", "mcp_servers": [{"name": "claude9", "status": "connected" if mcp else "failed"}]})
    life(first[0], "started"); log({"kind": "read", "text": first[1].split("</now>")[-1].strip()})
    said = first[1].split("</now>")[-1].strip()
    time.sleep(0.15)
    def work(said):
        made = re.search(r"made64 ([A-Za-z0-9+/=]+)", said)
        if made:
            log({"kind": "made", "text": said, "work": sorted(os.listdir("work")) if os.path.isdir("work") else None, "folder": os.getcwd()})
            rest = re.search(r"rest (\d+)", said)
            if rest and "Added since:" not in said and stop.wait(int(rest.group(1))): return ""
            f = json.loads(base64.b64decode(made.group(1)))
            if f.get("name"):
                with open(f["name"], "w") as o: o.write(f["text"])
            text(f.get("say", "It is there.")); return ""
        own = re.search(r"<(handback|later|unfinished|plan)>", said)
        job = "What is to be done now: " in said and not own                                # the brief of a plan that runs in the background
        if own or job:
            log({"kind": own[1] if own else "job", "text": said})
            # Only what is to be done: its steps were done the first time, and the rest are instructions.
            said = re.split(r"Their task was:|It came from this command|The user's own words for it:|The last time, |</plan>|\n\nIt comes again|\n\nYour last message", said.split("What is to be done now: ")[-1] if own is None or own[1] == "plan" else said)[0]
            f = re.search(r"file64 ([A-Za-z0-9+/=]+)", said)
            if f:
                f = json.loads(base64.b64decode(f.group(1)))
                with open(f["name"], "w") as o: o.write(f["text"])
            if "slow" not in said and "steps" not in said and "say64" not in said: text("I went on, and it is finished."); return ""
        w = re.search(r"say64 ([A-Za-z0-9+/=]+)", said)
        if w: text(base64.b64decode(w.group(1)).decode()); return ""
        if "crash" in said: os._exit(3)
        if re.search(r"\bfail\b", said): end(False, "The page did not load. Check the connection and try again."); return "ended"
        if "which one" in said.lower(): text("Do you mean the red one or the blue one?"); return ""
        if "silent" in said: step("see", {}); time.sleep(0.3); return ""
        if "long" in said: text("This answer is long on purpose, to see that the card grows, then scrolls, and never runs off the screen. " * 14, 0.002); return ""
        if "slow" in said or "low song" in said or "stubborn" in said:          # (spoken, “slow song” is now and then heard as “low song”)
            for i in range(1, 9):
                step("do", {"steps": [{"click": f"Result {i}"}]})
                if stop.wait(0.85):
                    if "stubborn" in said: time.sleep(1.2)
                    return ""
                new = take()
                if new: return work(new[-1])
            text("Done. I looked at all eight."); return ""
        k = re.search(r"card64 ([A-Za-z0-9+/=]+)", said)              # a card, written as slowly as the real one writes it
        if k:
            a = json.loads(base64.b64decode(k.group(1))); pace = re.search(r"pace ([0-9.]+)", said); cut = re.search(r"cut (\d+)", said)
            t0 = time.time(); id = step("card", a, float(pace.group(1)) if pace else 0.0, int(cut.group(1)) if cut else None)
            log({"kind": "written", "secs": round(time.time() - t0, 3), "at": time.time()})
            if stop.is_set(): return ""
            if cut: time.sleep(0.4); text("Something else came up."); return ""
            r = mcp.call("tools/call", {"name": "card", "arguments": a, "_meta": {"claudecode/toolUseId": id, "progressToken": 2}})
            log({"kind": "answer", "error": r.get("isError", False), "text": "\n".join(c.get("text", "<picture>") for c in r.get("content", []))})
            time.sleep(0.3); text("." if "has read your sentence" in str(r) else "There it is."); return ""
        m = re.search(r"steps (\{.*\})", said, re.S)
        b = re.search(r"steps64 ([A-Za-z0-9+/=]+)", said)          # the same, unreadable: its words must not count as the person's
        if m or b:
            a = json.loads(m.group(1) if m else base64.b64decode(b.group(1)))
            pace = re.search(r"pace ([0-9.]+)", said); cut = re.search(r"cut (\d+)", said)
            t0 = time.time(); id = step("do", a, float(pace.group(1)) if pace else 0.0, int(cut.group(1)) if cut else None)
            log({"kind": "written", "secs": round(time.time() - t0, 3)})
            if stop.is_set(): return ""
            if cut: end(False, "Cut off in the middle."); return "ended"
            r = mcp.call("tools/call", {"name": "do", "arguments": a, "_meta": {"claudecode/toolUseId": id, "progressToken": 2}})
            log({"kind": "answer", "error": r.get("isError", False), "text": "\n".join(c.get("text", "<picture>") for c in r.get("content", []))})
            out({"type": "user", "message": {"role": "user", "content": [{"type": "tool_result", "content": r.get("content", [])}]}})
            later = re.search(r"then64 ([A-Za-z0-9+/=]+)", said)
            if later and not stop.is_set():
                time.sleep(1); a = json.loads(base64.b64decode(later.group(1))); id = step("do", a, float(pace.group(1)) if pace else 0.0)
                r = mcp.call("tools/call", {"name": "do", "arguments": a, "_meta": {"claudecode/toolUseId": id, "progressToken": 3}})
                log({"kind": "answer", "error": r.get("isError", False), "text": "\n".join(c.get("text", "<picture>") for c in r.get("content", []))})
            new = take()
            if new and not stop.is_set(): return work(new[-1])
            if "linger" in said and stop.wait(2.5): return ""
            if "failend" in said: end(False, "You've hit your limit · resets 5pm"); return "ended"
            text("."); return ""
        step("do", {"steps": [{"key": "cmd+t"}]}); time.sleep(0.3); step("do", {"steps": [{"click": "Search or type web address"}]}); time.sleep(0.3)
        text("Done. The third video is playing, muted."); return ""
    how = work(said)
    if stop.is_set():
        stop.clear(); end(False, ""); log({"kind": "interrupted"})
    elif how != "ended": end()
    for u, _ in read: life(u, "completed")

while True:
    m = inbox.get()
    if m is None: break
    at_work.set(); turn(m); at_work.clear()
log({"kind": "end"})
