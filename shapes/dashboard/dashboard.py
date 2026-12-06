# dashboard.py : live page for the air-drawn shape recognizer (replaces PuTTY).
#
#   python dashboard.py              -> opens http://localhost:8000 and connects to COM4
#   python dashboard.py --port COM5  -> another COM port
#   python dashboard.py --demo       -> fake board, to try the page without the Zybo
#
# Closing this window (or Ctrl+C) frees the COM port. The page also has a Disconnect button,
# and the port is released by itself 10 s after the last browser tab is closed.
# Needs only pyserial:  pip install pyserial
import argparse, json, os, queue, random, re, threading, time, webbrowser
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlparse, parse_qs

try:
    import serial
    import serial.tools.list_ports
except ImportError:
    serial = None

HERE = os.path.dirname(os.path.abspath(__file__))
HISTORY_FILE = os.path.join(HERE, "history.json")   # gestures, traces, what you drew
BOOT_FILE = os.path.join(HERE, "board.json")         # last start-up: self test + benchmark
LOG_FILE = os.path.join(HERE, "serial_log.txt")      # every line the Zybo sent, with the time
SHAPES = ["circle", "square", "triangle", "zigzag"]
RELEASE_AFTER_S = 10      # free the COM port when no page has been open for this long

# ------------------------------------------------------------------ shared state
lock = threading.Lock()
clients = []              # one queue per open page
state = {
    "connected": False, "port": None, "demo": False, "error": "",
    "boot": {},           # accelerator id, weights, self test, benchmark, ready
    "history": [],        # finished gestures, newest last
}
last_client_seen = time.time()


def push(kind, data):
    msg = "event: %s\ndata: %s\n\n" % (kind, json.dumps(data))
    with lock:
        for q in clients:
            q.put(msg)


def set_conn(**kw):
    with lock:
        state.update(kw)
        snap = {k: state[k] for k in ("connected", "port", "demo", "error")}
    push("conn", snap)


def save_history():
    with lock:
        data = state["history"][-500:]
    try:
        with open(HISTORY_FILE, "w") as f:
            json.dump(data, f)
    except OSError:
        pass


def load_history():
    try:
        with open(HISTORY_FILE) as f:
            state["history"] = json.load(f)
    except (OSError, ValueError):
        state["history"] = []
    try:
        with open(BOOT_FILE) as f:
            state["boot"] = json.load(f)
    except (OSError, ValueError):
        state["boot"] = {}


# ------------------------------------------------------------------ parsing the Zybo text
NUM = r"(-?\d+(?:\.\d+)?)"
re_id     = re.compile(r"Accelerator ID:\s*([0-9a-fA-F]+)\s*(.*)")
re_loaded = re.compile(r"Loaded (\d+) weight bytes")
re_test   = re.compile(r"test (\d+): label (\w+)\s+cpu (\w+)\s+fpga (\w+)\s+(\w+)")
re_self   = re.compile(r"Self test:\s*(\w+)")
re_b_arm  = re.compile(r"ARM Cortex-A9.*:\s*" + NUM + r" us")
re_b_fpga = re.compile(r"FPGA incl\. AXI.*:\s*" + NUM + r" us")
re_b_comp = re.compile(r"FPGA compute only.*:\s*" + NUM + r" us")
re_b_cyc  = re.compile(r"FPGA cycles.*:\s*(\d+)")
re_result = re.compile(r">>>\s*(\w+)\s*\(from (\w+)\)")
re_scores = re.compile(r"(\w+)=(-?\d+)")
re_timing = re.compile(r"FPGA " + NUM + r" us \(compute (\d+) ns\) \| ARM " + NUM + r" us \| ARM agrees: (\w+)")
re_short  = re.compile(r"got (\d+) samples, need (\d+)")
re_sample = re.compile(r"^~(-?\d+),(-?\d+),(-?\d+),(-?\d+),(-?\d+),(-?\d+)$")


class Parser:
    def __init__(self):
        self.pending = None   # result being assembled (3 lines)
        self.trace = []       # samples echoed by the Zybo for the current gesture

    def boot(self, **kw):
        with lock:
            state["boot"].update(kw)
            b = dict(state["boot"])
        push("boot", b)
        try:
            with open(BOOT_FILE, "w") as f:
                json.dump(b, f)
        except OSError:
            pass

    def line(self, s):
        s = s.rstrip()
        if not s:
            return
        print(s)
        try:
            with open(LOG_FILE, "a") as f:
                f.write(time.strftime("%Y-%m-%d %H:%M:%S  ") + s + "\n")
        except OSError:
            pass
        if "=== Air-drawn shape recognizer ===" in s:
            with lock:
                state["boot"] = {"seen": time.strftime("%d %b %H:%M:%S"), "tests": []}
            self.boot()
            return
        if s == "~S":
            self.trace = []
            push("trace_start", {})
            return
        m = re_sample.match(s)
        if m:
            v = [int(x) for x in m.groups()]
            self.trace.append(v)
            push("sample", {"i": len(self.trace), "v": v})
            return
        m = re_id.search(s)
        if m:
            return self.boot(acc_id=m.group(1), acc_ok="OK" in m.group(2))
        m = re_loaded.search(s)
        if m:
            return self.boot(weights=int(m.group(1)))
        m = re_test.search(s)
        if m:
            with lock:
                state["boot"].setdefault("tests", []).append(
                    {"n": int(m.group(1)), "label": m.group(2).lower(), "cpu": m.group(3).lower(), "fpga": m.group(4).lower(), "ok": m.group(5) == "OK"})
            return self.boot()
        m = re_self.search(s)
        if m:
            return self.boot(self_test=m.group(1))
        for rx, key in ((re_b_arm, "bench_arm"), (re_b_fpga, "bench_fpga"), (re_b_comp, "bench_compute")):
            m = rx.search(s)
            if m:
                return self.boot(**{key: float(m.group(1))})
        m = re_b_cyc.search(s)
        if m:
            return self.boot(bench_cycles=int(m.group(1)))
        if s.startswith("Ready"):
            return self.boot(ready=True)
        m = re_result.search(s)
        if m:
            self.pending = {"shape": m.group(1).lower(), "src": m.group(2)}
            return
        if self.pending is not None and "scores:" in s:
            self.pending["scores"] = {k.lower(): int(v) for k, v in re_scores.findall(s)}
            return
        m = re_timing.search(s)
        if m and self.pending is not None:
            g = self.pending
            self.pending = None
            g.update(fpga_us=float(m.group(1)), compute_us=int(m.group(2)) / 1000.0,
                     arm_us=float(m.group(3)), agree=m.group(4) == "yes",
                     time=time.strftime("%H:%M:%S"), truth=None,
                     trace=self.trace if len(self.trace) >= 10 else None)
            sc = sorted(g.get("scores", {}).values(), reverse=True)
            g["margin"] = sc[0] - sc[1] if len(sc) > 1 else 0
            self.trace = []
            with lock:
                g["id"] = (state["history"][-1]["id"] + 1) if state["history"] else 1
                state["history"].append(g)
            push("result", g)
            save_history()
            return
        m = re_short.search(s)
        if m:
            push("warn", {"text": "The Zybo got %s samples instead of %s. Draw again." % m.groups()})


# ------------------------------------------------------------------ serial port thread
link = {"thread": None, "stop": None, "manual_off": False}


def reader(port, stop):
    parser = Parser()
    try:
        ser = serial.Serial(port, 115200, timeout=0.1)
    except Exception as e:
        if "FileNotFound" in str(e) or "could not open port" in str(e) and "denied" not in str(e).lower():
            msg = "%s not found: the Zybo is unplugged or off. Your earlier gestures are still shown below." % port
        else:
            msg = "Cannot open %s: %s (is PuTTY or another program using it?)" % (port, e)
        set_conn(connected=False, port=port, error=msg)
        return
    set_conn(connected=True, port=port, demo=False, error="")
    buf = b""
    try:
        while not stop.is_set():
            data = ser.read(512)
            if not data:
                continue
            buf += data
            while b"\n" in buf:
                raw, buf = buf.split(b"\n", 1)
                parser.line(raw.decode(errors="ignore"))
    except Exception as e:
        set_conn(error="Lost %s: %s" % (port, e))
    finally:
        ser.close()
        set_conn(connected=False)


def demo(stop):
    """Fake Zybo output, same text format as gesture_app.c."""
    parser = Parser()
    set_conn(connected=True, port="demo", demo=True, error="")
    boot = ["", "=== Air-drawn shape recognizer ===", "Accelerator ID: 4d4c5031 (OK)",
            "Loaded 10368 weight bytes into the FPGA"]
    boot += ["  test %d: label %s  cpu %s  fpga %s  OK" % (t, SHAPES[t % 4], SHAPES[t % 4], SHAPES[t % 4]) for t in range(8)]
    boot += ["Self test: PASSED", "", "=== Speed, one inference (average of 1000) ===",
             "ARM Cortex-A9 (C code)        : 68.512 us", "FPGA incl. AXI transfers      : 38.304 us",
             "FPGA compute only (100 MHz)   : 6.600 us", "FPGA cycles for all 3 layers  : 660", "",
             "Ready: press the Nucleo button and draw a shape."]
    for l in boot:
        parser.line(l)
    import math
    while not stop.wait(3):
        k = random.randrange(4)
        parser.line("~S")
        for i in range(100):
            if stop.is_set():
                break
            t = i / 99.0
            if k == 0:   gx, gy = math.cos(2 * math.pi * t), math.sin(2 * math.pi * t)
            elif k == 1: gx, gy = [(1, 0), (0, 1), (-1, 0), (0, -1)][min(int(t * 4), 3)]
            elif k == 2: gx, gy = [(0.5, 0.87), (0.5, -0.87), (-1, 0)][min(int(t * 3), 2)]
            else:        gx, gy = 0.3, (1 if int(t * 6) % 2 == 0 else -1)
            n = lambda: random.randint(-120, 120)
            parser.line("~%d,%d,%d,%d,%d,%d" % (n(), n(), 8192 + n(), int(gx * 9000) + n(), int(gy * 9000) + n(), n()))
            time.sleep(0.02)
        sc = [random.randint(-4000, 2000) for _ in range(4)]
        sc[k] = max(sc) + random.randint(200, 6000)
        f = 38.3 + random.uniform(-0.3, 0.3)
        a = 68.5 + random.uniform(-0.5, 0.5)
        parser.line(">>> %s   (from Nucleo)" % SHAPES[k])
        parser.line("    scores: " + " ".join("%s=%d" % (SHAPES[j], sc[j]) for j in range(4)))
        parser.line("    FPGA %.3f us (compute 6600 ns) | ARM %.3f us | ARM agrees: yes" % (f, a))
    set_conn(connected=False)


def connect(port, use_demo=False):
    disconnect()
    stop = threading.Event()
    target = (lambda: demo(stop)) if use_demo else (lambda: reader(port, stop))
    t = threading.Thread(target=target, daemon=True)
    link.update(thread=t, stop=stop)
    t.start()


def disconnect():
    if link["thread"]:
        link["stop"].set()
        link["thread"].join(timeout=2)
        link["thread"] = None
    with lock:
        was = state["connected"]
    if was:
        set_conn(connected=False)


def watchdog():
    # free the COM port when no page is open
    while True:
        time.sleep(1)
        with lock:
            n = len(clients)
        global last_client_seen
        if n:
            last_client_seen = time.time()
        elif link["thread"] and time.time() - last_client_seen > RELEASE_AFTER_S:
            print("No page open for %d s: releasing the port." % RELEASE_AFTER_S)
            disconnect()


# ------------------------------------------------------------------ web server
class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, code, body, ctype="application/json"):
        if isinstance(body, (dict, list)):
            body = json.dumps(body)
        if isinstance(body, str):
            body = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        if u.path == "/":
            with open(os.path.join(HERE, "index.html"), "rb") as f:
                return self.send(200, f.read(), "text/html; charset=utf-8")
        if u.path == "/api/ports":
            ports = [p.device for p in serial.tools.list_ports.comports()] if serial else []
            return self.send(200, {"ports": ports, "default": ARGS.port})
        if u.path == "/api/connect":
            link["manual_off"] = False
            connect(q.get("port", ARGS.port), use_demo=q.get("port") == "demo")
            return self.send(200, {"ok": True})
        if u.path == "/api/disconnect":
            link["manual_off"] = True
            disconnect()
            return self.send(200, {"ok": True})
        if u.path == "/api/truth":
            gid, truth = int(q.get("id", 0)), q.get("shape") or None
            with lock:
                for g in state["history"]:
                    if g["id"] == gid:
                        g["truth"] = truth
            save_history()
            push("truth", {"id": gid, "shape": truth})
            return self.send(200, {"ok": True})
        if u.path == "/api/clear":
            with lock:
                state["history"] = []
            save_history()
            push("cleared", {})
            return self.send(200, {"ok": True})
        if u.path == "/events":
            return self.events()
        self.send(404, {"error": "not found"})

    def events(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        q = queue.Queue()
        with lock:
            snap = {k: state[k] for k in ("connected", "port", "demo", "error", "boot", "history")}
            clients.append(q)
        q.put("event: snapshot\ndata: %s\n\n" % json.dumps(snap))
        # first page opened and nothing connected yet: connect to the default port
        alive = link["thread"] is not None and link["thread"].is_alive()
        if not alive and not link["manual_off"]:
            connect(ARGS.port, use_demo=ARGS.demo)
        try:
            while True:
                try:
                    msg = q.get(timeout=15)
                except queue.Empty:
                    msg = ": ping\n\n"   # keeps the connection alive, and detects closed tabs
                self.wfile.write(msg.encode())
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError, OSError):
            pass
        finally:
            with lock:
                if q in clients:
                    clients.remove(q)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="COM4", help="Zybo USB serial port (default COM4)")
    ap.add_argument("--demo", action="store_true", help="fake board data, no Zybo needed")
    ap.add_argument("--http", type=int, default=8000, help="web page port (default 8000)")
    ap.add_argument("--no-browser", action="store_true")
    ARGS = ap.parse_args()
    if ARGS.demo:
        ARGS.port = "demo"
        HISTORY_FILE = os.path.join(HERE, "history_demo.json")   # keep fake gestures out of the real files
        BOOT_FILE = os.path.join(HERE, "board_demo.json")
        LOG_FILE = os.path.join(HERE, "serial_log_demo.txt")
    elif serial is None:
        raise SystemExit("pyserial is missing. Run:  pip install pyserial")
    load_history()
    threading.Thread(target=watchdog, daemon=True).start()
    srv = ThreadingHTTPServer(("127.0.0.1", ARGS.http), Handler)
    srv.daemon_threads = True
    url = "http://localhost:%d" % ARGS.http
    print("Dashboard on %s  (close this window or press Ctrl+C to stop and free %s)" % (url, ARGS.port))
    if not ARGS.no_browser:
        threading.Timer(0.5, lambda: webbrowser.open(url)).start()
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        disconnect()
        print("Stopped, %s is free." % ARGS.port)
