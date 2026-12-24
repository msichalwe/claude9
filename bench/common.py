"""Shared by the test and timing scripts: which build is under test, and the quiet test window."""
import json, os, re, socket, subprocess, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# CLAUDE9_EXE: the Claude9 executable to test, when it is not the one in build/test (its C9BenchTarget.app must sit next to its Claude9.app).
EXE = os.path.abspath(os.environ.get("CLAUDE9_EXE") or os.path.join(ROOT, "build", "test", "Claude9.app", "Contents", "MacOS", "Claude9"))
# Only a build for tests can be told to keep to itself. With any other one a test would work in the Claude9 that the person uses.
try: _is = subprocess.run([EXE, "--version"], capture_output=True, text=True, timeout=20).stdout
except (OSError, subprocess.TimeoutExpired): _is = ""
if "for tests" not in _is: raise SystemExit(f"This is not a build for tests: {EXE}\nRun ./build.sh test first.")
APP = "C9BenchTarget"
VERSION = "0.13.0"


def target_exe():
    """The test window app that sits next to Claude9.app."""
    apps = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(EXE))))
    return os.path.join(apps, "C9BenchTarget.app", "Contents", "MacOS", "C9BenchTarget")


def in_use():
    """Whether the person's own Claude9 is working for them right now (or has just done something on the screen)."""
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); s.settimeout(3)
    try:
        s.connect(os.path.expanduser("~/Library/Application Support/Claude9/mcp.sock"))
        f = s.makefile("rw", encoding="utf-8", newline="\n")
        def call(n, method, params):
            f.write(json.dumps({"jsonrpc": "2.0", "id": n, "method": method, "params": params}) + "\n"); f.flush()
            while True:
                m = json.loads(f.readline() or '{"id": %d}' % n)
                if m.get("id") == n: return m.get("result") or {}
        call(1, "initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "bench", "version": "1"}})
        t = "\n".join(c.get("text", "") for c in call(2, "tools/call", {"name": "events", "arguments": {"kinds": ["agent", "act"], "since": 0}}).get("content", []))
    except (OSError, ValueError):
        return False            # it does not run
    finally:
        s.close()
    began, ended, acted = 0, 0, None
    for n, l in enumerate(t.splitlines(), 1):
        if "got the typed command" in l or "Claude9's own Claude was told" in l: began = n
        if "Claude is done with the typed command" in l: ended = n
        m = re.match(r"\d+ (\d\d):(\d\d):(\d\d) act: ", l)
        if m: acted = int(m[1]) * 3600 + int(m[2]) * 60 + int(m[3])
    n = time.localtime(); ago = None if acted is None else (n.tm_hour * 3600 + n.tm_min * 60 + n.tm_sec - acted) % 86400
    return began > ended or ago is not None and ago < 15


def wait_for_rest(most=900):
    """A test window that opens while the person's own Claude9 works could get in its way: it waits until that is done."""
    t0 = time.time()
    while in_use():
        if time.time() - t0 > most: raise SystemExit("The person's own Claude9 is busy. Try again later.")
        if time.time() - t0 < 1: print("(waiting: the person's own Claude9 is working)", flush=True)
        time.sleep(4)


def start_target(read, timeout=6.0, extras=False, state=None):
    """Starts the quiet test window: it stays behind the other windows and never takes the keyboard.
    `extras`: with the second column that only the functional checks use.
    `state`: a file in which the window itself notes its counters (see `shown`).

    `read()` returns what Claude9's `see` says about the app named APP ("" or an error text while it cannot
    be read yet). Returns the process. Exits when another copy is already open, because two windows with
    one name cannot be told apart.
    """
    wait_for_rest()
    exe = target_exe()
    if not os.path.exists(exe):
        raise SystemExit(f"The test window app is missing: {exe}\nRun ./build.sh test first.")
    t0 = time.time()
    while subprocess.run(["/usr/bin/pgrep", "-x", APP], capture_output=True).stdout.strip():        # another test run has it: one after the other
        if time.time() - t0 > 240: raise SystemExit("A C9BenchTarget test window is already open. Close it (or end that test run) and try again.")
        if time.time() - t0 < 1: print("(waiting: another test has its window open)", flush=True)
        time.sleep(1 + os.getpid() % 7 / 10)
    p = subprocess.Popen([exe, "--bench-target", "--quiet"] + (["--extras"] if extras else []), env=dict(os.environ, C9_BENCH_STATE=state or ""))
    t0 = time.time()
    while time.time() - t0 < timeout:
        if p.poll() is not None:
            raise SystemExit("The test window app exited at start.")
        if "Bench Button" in read():
            return p
        time.sleep(0.05)
    p.terminate()
    raise SystemExit("The test window did not become readable. Is Accessibility available here?")


def shown(state, label):
    """What the test window itself says ("Count", "Deleted", "Keys", "Pad" or "Field"), without asking Claude9.
    Its note follows a change within a twentieth of a second."""
    time.sleep(0.12)
    try:
        m = re.search(rf"^{label}: (.*)$", open(state).read(), re.M)
    except OSError:
        return None
    return None if m is None else m.group(1) if label == "Field" else int(m.group(1))
