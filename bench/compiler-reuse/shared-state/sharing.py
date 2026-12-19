"""Run the sharing pilot: one-shot commands against the shared server.

usage: sharing.py CONFIG.json OUT_DIR [--only WORKLOAD:SCENARIO:PAIR] [--lock SCRIPT OWNER]
       sharing.py CONFIG.json OUT_DIR --summarize

CONFIG names the workloads (as pilot.py's does), the pairs, cycles and warmup
of every session, and which scenarios each workload runs. A scenario runs
`pairs` session pairs; each pair runs every route of the scenario once, the
one-shot baseline first in even pairs and last in odd ones.

Scenarios and their routes:

- `agent-unchanged`, `agent-body`: the repeated agent loop (check, references,
  bytecode) with the file unchanged or a body edit each cycle. Routes:
  `oneshot` (three CLI commands), `server` (an MCP client on one connection
  to a server of its own), `thin` (each command a process that connects to
  the server) and `direct` (direct.lua, no transport).
- `editor-body`: the agent loop with an editor attached, which reloads the
  edited file, asks for its references, and cancels one request each cycle.
  Routes: `separate` (one-shot agent commands beside `nupp lsp serve`) and
  `shared` (the editor and the agent both clients of one server).
- `edits`: edit-to-diagnostics of one reader across body and exported-type
  edits of a module it requires, an added, renamed and deleted module, and a
  manifest edit, each reverted. Routes: `oneshot` (`nupp check`) and `server`.
- `transport`: an editor, an MCP agent and CLI commands asking one server at
  once, to set the client's time beside the server's. Run once.
- `stress`: `stressRevisions` revisions through one server, with clients that
  leave and requests cancelled, sampling its footprint. Run once.

Raw samples are appended to OUT_DIR/samples.jsonl as they are measured, with
one `session` line after each finished session, so a run that stops keeps
what it measured and a run started again skips every finished session.
`--lock SCRIPT OWNER` runs each pair, every route of it, as its own process
under the machine's CPU lock (`SCRIPT OWNER -- command`), so other work runs
between pairs; `--only WORKLOAD:SCENARIO:PAIR` runs one of them.
`--summarize` writes OUT_DIR/summary.json from the samples.
"""

import hashlib
import json
import math
import os
import random
import socket
import statistics
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

here = Path(__file__).resolve().parent
checkout = here.parents[2]
nupp = str(checkout / "bin/nupp")
env = dict(os.environ, NUPP_CORE_AUTO_REBUILD="0")
TIME = ["/usr/bin/time", "-lp"]
if sys.platform == "linux":
    TIME = ["/usr/bin/time", "-f", "user %U\nsys %S\nrss_kib %M"]

ROUTES = {
    "agent-unchanged": ("oneshot", "server", "thin", "direct"),
    "agent-body": ("oneshot", "server", "thin", "direct"),
    "editor-body": ("separate", "shared"),
    "edits": ("oneshot", "server"),
    "stress": ("server",),
    "transport": ("server",),
}

# Scenarios run once rather than in pairs: they compare nothing.
SINGLE = {"stress", "transport"}

# The edits scenario's steps, in order and then again: each names the state the
# provider, the reader, a probe module and the manifest are put in before the
# reader is checked. A step that changes nothing is a warm check.
EDIT_STEPS = (
    ("body", {"body": True}),
    ("body-revert", {}),
    ("exported", {"exported": True}),
    ("exported-revert", {}),
    ("add-file", {"probe": "first"}),
    ("rename-file", {"probe": "second"}),
    ("delete-file", {}),
    ("manifest", {"manifest": True}),
    ("manifest-revert", {}),
)


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def root(work):
    return str((checkout / work["root"]).resolve())


class Samples:
    def __init__(self, out):
        self.path = out / "samples.jsonl"
        self.rows = []
        if self.path.exists():
            self.rows = [json.loads(line) for line in self.path.read_text().splitlines() if line]

    def done(self):
        return {tuple(r["key"]) for r in self.rows if r.get("kind") == "session"}

    def record(self, value):
        with open(self.path, "a") as file:
            file.write(json.dumps(value) + "\n")
        self.rows.append(value)


def timed(argv, cwd, extra=None):
    """Run argv under /usr/bin/time; return wall ms, cpu s, peak RSS, stdout."""
    start = time.monotonic()
    result = subprocess.run(
        [*TIME, *argv],
        cwd=cwd,
        env=dict(env, **(extra or {})),
        capture_output=True,
        text=True,
        check=False,
    )
    wall = (time.monotonic() - start) * 1000
    return dict(usage(result.stderr), ms=wall, code=result.returncode), result.stdout


def usage(stderr):
    cpu, rss = 0.0, 0
    for line in stderr.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[0] in ("user", "sys"):
            cpu += float(parts[1])
        if len(parts) == 2 and parts[0] == "rss_kib":
            rss = int(parts[1]) * 1024
        if line.strip().endswith("maximum resident set size"):
            rss = int(line.split()[0])
    return {"cpu": cpu, "rss": rss}


def pristine(work, relative):
    """A corpus file as its pinned commit has it, whatever a stopped run left."""
    return subprocess.run(
        ["git", "-C", root(work), "show", "HEAD:" + relative], capture_output=True, text=True, check=True
    ).stdout


def variants(work, out):
    path = Path(root(work)) / work["file"]
    original = pristine(work, work["file"])
    # A run stopped in the middle of a session leaves its edit on disk.
    path.write_text(original)
    edited = original.replace(work["from"], work["to"], 1)
    assert edited != original, "the edit does not apply"
    files = []
    for index, source in enumerate((original, edited)):
        file = out / (work["name"] + "-variant" + str(index) + ".nupp")
        file.write_text(source)
        files.append(file)
    return path, (original, edited), files


def compiler_identity(work):
    """The identity a client names at initialize, worked out once."""
    script = here / "runs" / "identity.lua"
    script.write_text(
        'local shared = dofile(os.getenv("SCS_CHECKOUT") .. "/tests/helpers/sharedserver.lua")\n'
        "io.write(shared.compilerIdentity())\n"
    )
    value, stdout = timed([nupp, "run", str(script)], root(work), {"SCS_CHECKOUT": str(checkout)})
    script.unlink()
    assert value["code"] == 0, stdout
    return stdout.strip()


# ---------------------------------------------------------------------------
# Clients
# ---------------------------------------------------------------------------


class Connection:
    """A JSON-RPC client over a local socket or a child's pipes."""

    def __init__(self, framing, sock=None, process=None):
        self.framing = framing
        self.sock = sock
        self.process = process
        self.buffer = b""
        self.next_id = 0
        self.inbox = []
        self.lock = threading.Lock()
        self.sent_bytes = 0
        self.received_bytes = 0

    def write(self, data):
        self.sent_bytes += len(data)
        if self.sock:
            self.sock.sendall(data)
        else:
            self.process.stdin.write(data)
            self.process.stdin.flush()

    def send(self, message):
        body = json.dumps(message).encode()
        if self.framing == "lines":
            self.write(body + b"\n")
        else:
            self.write(b"Content-Length: %d\r\n\r\n" % len(body) + body)

    def read_more(self):
        chunk = self.sock.recv(1 << 20) if self.sock else os.read(self.process.stdout.fileno(), 1 << 20)
        assert chunk, "the peer closed the connection"
        self.received_bytes += len(chunk)
        self.buffer += chunk

    def take(self):
        if self.framing == "lines":
            at = self.buffer.find(b"\n")
            if at < 0:
                return None
            line, self.buffer = self.buffer[:at], self.buffer[at + 1 :]
            return json.loads(line)
        at = self.buffer.find(b"\r\n\r\n")
        if at < 0:
            return None
        length = int(self.buffer[:at].split(b":")[1])
        if len(self.buffer) < at + 4 + length:
            return None
        body = self.buffer[at + 4 : at + 4 + length]
        self.buffer = self.buffer[at + 4 + length :]
        return json.loads(body)

    def await_message(self, accept):
        while True:
            for index, message in enumerate(self.inbox):
                if accept(message):
                    return self.inbox.pop(index)
            message = self.take()
            if message is None:
                self.read_more()
            else:
                self.inbox.append(message)

    def request_id(self, method, params):
        self.next_id += 1
        self.send({"jsonrpc": "2.0", "id": self.next_id, "method": method, "params": params})
        return self.next_id

    def answer(self, id):
        return self.await_message(lambda m: m.get("id") == id and "method" not in m)

    def request(self, method, params):
        message = self.answer(self.request_id(method, params))
        assert "error" not in message or message["error"] is None, message
        return message.get("result")

    def notify(self, method, params):
        self.send({"jsonrpc": "2.0", "method": method, "params": params})

    def diagnostics(self, uri, version):
        return self.await_message(
            lambda m: m.get("method") == "textDocument/publishDiagnostics"
            and m["params"]["uri"] == uri
            and m["params"].get("version") == version
        )["params"]


def socket_connection(path, framing):
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.connect(path)
    return Connection(framing, sock=sock)


def uri_of(path):
    return "file://" + str(Path(path).resolve())


def answers(diagnostics, references, artifact):
    codes = sorted(str(d.get("code")) for d in diagnostics or [])
    text = artifact.get("text") if isinstance(artifact, dict) else None
    return {
        "diagnostics": codes,
        "references": len(references or []),
        "artifactDigest": digest(text) if text else None,
        "artifactRefusal": unavailable(artifact),
    }


def unavailable(artifact):
    """Why there is no artifact, in a few hundred characters, or None."""
    refusal = artifact.get("unavailable") if isinstance(artifact, dict) else None
    if not refusal:
        return None
    return (str(refusal.get("reason")) + ": " + str(refusal.get("detail") or ""))[:300]


def agent_cycle(client, work, path, source, absolute):
    """One agent loop over a persistent connection."""
    document = {"uri": uri_of(absolute)}
    position = {"line": work["line"] - 1, "character": work["column"] - 1}
    start = time.monotonic()
    path.write_text(source)
    check = client.request("textDocument/diagnostic", {"textDocument": document})
    t1 = time.monotonic()
    references = client.request(
        "textDocument/references",
        {"textDocument": document, "position": position, "context": {"includeDeclaration": False}},
    )
    t2 = time.monotonic()
    artifact = client.request("nupp/artifact", {"textDocument": document, "kind": "bytecode"})
    t3 = time.monotonic()
    return dict(
        answers(check["items"], references, artifact),
        checkMs=(t1 - start) * 1000,
        referencesMs=(t2 - t1) * 1000,
        artifactMs=(t3 - t2) * 1000,
        totalMs=(t3 - start) * 1000,
    )


def oneshot_cycle(work, path, source):
    cwd = root(work)
    rel = work["file"]
    start = time.monotonic()
    path.write_text(source)
    check, check_out = timed([nupp, "check", "--json", rel], cwd)
    t1 = time.monotonic()
    refs, refs_out = timed(
        [nupp, "lsp", "references", "--json", rel, str(work["line"]), str(work["column"])], cwd
    )
    t2 = time.monotonic()
    art, art_out = timed([nupp, "lsp", "artifact", "--kind", "bytecode", "--json", rel], cwd)
    t3 = time.monotonic()
    checked = json.loads(check_out)
    artifact = json.loads(art_out)
    return {
        "checkMs": (t1 - start) * 1000,
        "referencesMs": (t2 - t1) * 1000,
        "artifactMs": (t3 - t2) * 1000,
        "totalMs": (t3 - start) * 1000,
        "cpu": check["cpu"] + refs["cpu"] + art["cpu"],
        "rss": max(check["rss"], refs["rss"], art["rss"]),
        "codes": [check["code"], refs["code"], art["code"]],
        "compiledModules": checked.get("timing", {}).get("compiledModules"),
        "diagnostics": sorted(str(d.get("code")) for d in checked["diagnostics"]),
        "references": len(json.loads(refs_out)["references"]),
        "artifactDigest": digest(artifact["text"]) if artifact.get("text") else None,
        "artifactRefusal": unavailable(artifact),
    }


def thin_cycle(work, path, source, extra):
    cwd = root(work)
    start = time.monotonic()
    path.write_text(source)
    results, spent = {}, {"cpu": 0.0, "rss": 0}
    marks = [start]
    for op in ("diagnostic", "references", "artifact"):
        value, stdout = timed(
            [nupp, "run", str(here / "thin.lua")],
            cwd,
            dict(
                extra,
                SCS_OP=op,
                SCB_FILE=work["file"],
                SCB_LINE=str(work["line"]),
                SCB_COLUMN=str(work["column"]),
            ),
        )
        assert value["code"] == 0, stdout
        results[op] = json.loads(stdout)
        spent["cpu"] += value["cpu"]
        spent["rss"] = max(spent["rss"], value["rss"])
        marks.append(time.monotonic())
    return dict(
        answers(results["diagnostic"]["items"], results["references"], results["artifact"]),
        checkMs=(marks[1] - marks[0]) * 1000,
        referencesMs=(marks[2] - marks[1]) * 1000,
        artifactMs=(marks[3] - marks[2]) * 1000,
        totalMs=(marks[3] - marks[0]) * 1000,
        cpu=spent["cpu"],
        rss=spent["rss"],
    )


# ---------------------------------------------------------------------------
# Processes
# ---------------------------------------------------------------------------


def footprint(pid):
    """Current and peak physical footprint on macOS or RSS on Linux, in KiB."""
    if sys.platform == "linux":
        try:
            status = Path(f"/proc/{pid}/status").read_text()
        except FileNotFoundError:
            return 0, 0
        values = {
            parts[0]: int(parts[1])
            for line in status.splitlines()
            if (parts := line.split()) and parts[0] in ("VmRSS:", "VmHWM:")
        }
        return values.get("VmRSS:", 0), values.get("VmHWM:", 0)

    text = subprocess.run(
        ["footprint", "-p", str(pid), "-f", "bytes", "--noCategories"], capture_output=True, text=True
    ).stdout
    now = peak = 0
    for line in text.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[0] == "phys_footprint:":
            now = int(parts[1]) // 1024
        if len(parts) >= 2 and parts[0] == "phys_footprint_peak:":
            peak = int(parts[1]) // 1024
    return now, peak


def aggregate_rss():
    """Sum RSS in KiB across the compiler processes running for this session."""
    snapshot = subprocess.run(
        ["ps", "-axo", "pid=,ppid=,rss=,comm="], capture_output=True, text=True, check=True
    ).stdout
    children = {}
    for line in snapshot.splitlines():
        pid, parent, rss, command = line.split(maxsplit=3)
        if Path(command).name not in ("ps", "footprint"):
            children.setdefault(int(parent), []).append((int(pid), int(rss)))
    pending = children.get(os.getpid(), []).copy()
    resident = 0
    while pending:
        pid, rss = pending.pop()
        resident += rss
        pending.extend(children.get(pid, ()))
    return resident


class Sampler(threading.Thread):
    """Sample persistent-process footprint and the entire session's RSS."""

    def __init__(self, pids):
        super().__init__(daemon=True)
        self.pids = pids
        self.peak = 0
        self.peak_rss = 0
        self.stop = threading.Event()

    def run(self):
        while not self.stop.is_set():
            self.peak = max(self.peak, sum(footprint(p)[0] for p in self.pids()))
            self.peak_rss = max(self.peak_rss, aggregate_rss())
            self.stop.wait(1)

    def finish(self, session):
        self.stop.set()
        self.join()
        quiescent = aggregate_rss()
        session["sampledPeakFootprintKiB"] = self.peak
        session["aggregatePeakRssKiB"] = max(self.peak_rss, quiescent)
        session["aggregateQuiescentRssKiB"] = quiescent


class Server:
    """The pilot's server as a process of its own."""

    def __init__(self, work, out, identity, label):
        # A socket path is limited to about a hundred bytes, so the socket
        # lives in a short directory of its own, readable by this user only.
        self.dir = Path(tempfile.mkdtemp(prefix="scs-"))
        self.socket = str(self.dir / "server.sock")
        self.stop = self.dir / "stop"
        self.log = out / "server-logs" / (label + ".jsonl")
        self.log.parent.mkdir(exist_ok=True)
        for path in (Path(self.socket), self.stop, self.log):
            if path.exists():
                path.unlink()
        start = time.monotonic()
        self.process = subprocess.Popen(
            [*TIME, nupp, "run", str(here / "server.lua")],
            cwd=root(work),
            env=dict(
                env,
                SCS_CHECKOUT=str(checkout),
                SCS_ROOT=root(work),
                SCS_SOCKET=self.socket,
                SCS_LOG=str(self.log),
                SCS_STOP=str(self.stop),
            ),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            # Keep Python's ignored SIGPIPE so a closed socket fails the write
            # without terminating the server process.
            restore_signals=False,
        )
        line = self.process.stdout.readline()
        assert line.strip() == "ready", line + self.process.stderr.read()
        self.readyMs = (time.monotonic() - start) * 1000
        found = subprocess.run(["pgrep", "-P", str(self.process.pid)], capture_output=True, text=True).stdout.split()
        self.pid = int(found[0])

    def connect(self, framing, identity):
        client = socket_connection(self.socket, framing)
        start = time.monotonic()
        try:
            result = client.request("initialize", {"initializationOptions": {"nuppCompiler": identity}})
        except (OSError, AssertionError) as error:
            client.sock.close()
            try:
                code = self.process.wait(timeout=1)
            except subprocess.TimeoutExpired:
                raise error from None
            detail = self.process.stderr.read().strip()
            raise RuntimeError(f"Sharing server exited with status {code}: {detail}") from error
        assert result, "the server refused the client"
        client.connectMs = (time.monotonic() - start) * 1000
        return client

    def idle_cpu(self, seconds):
        """Percent of one core the server used over `seconds` with no requests.

        The server logs its own CPU time once a second while it is idle, as
        `status` lines, since nothing else here may read another process's.
        """
        time.sleep(seconds)
        status = [json.loads(line) for line in self.log.read_text().splitlines() if '"status"' in line]
        window = [s for s in status if s["at"] >= status[-1]["at"] - seconds * 1000]
        first, last = window[0], window[-1]
        return (last["cpu"] - first["cpu"]) * 1000 / (last["at"] - first["at"]) * 100

    def close(self):
        self.stop.write_text("")
        _, stderr = self.process.communicate(timeout=600)
        self.usage = usage(stderr)
        self.records = [json.loads(line) for line in self.log.read_text().splitlines() if line]
        return self.usage


# ---------------------------------------------------------------------------
# Sessions
# ---------------------------------------------------------------------------


def run_session(samples, work, scenario, route, pair, texts, files, path, identity, out):
    cycles, warmup = config["cycles"], config["warmup"]
    mode = scenario.split("-")[-1]
    base = {"workload": work["name"], "scenario": scenario, "route": route, "pair": pair}
    absolute = Path(root(work)) / work["file"]
    label = "%s-%s-%s-%d" % (work["name"], scenario, route, pair)

    def variant_of(cycle):
        return (cycle % 2) if mode == "body" else 0

    session = dict(base, kind="session", key=[work["name"], scenario, route, pair], started=time.time())
    if scenario == "edits":
        edits_session(samples, work, route, base, identity, out, label, session)
    elif scenario == "stress":
        stress_session(samples, work, base, texts, path, identity, out, label, session)
    elif scenario == "transport":
        transport_session(samples, work, base, texts, path, identity, out, label, session)
    elif route == "oneshot":
        peak_rss = 0
        for cycle in range(1, warmup + cycles + 1):
            value = oneshot_cycle(work, path, texts[variant_of(cycle)])
            samples.record(dict(base, kind="cycle", cycle=cycle, warmup=cycle <= warmup, variant=variant_of(cycle), **value))
            # The one-shot commands run one at a time, and usage reports bytes.
            peak_rss = max(peak_rss, value["rss"] // 1024)
        session.update(aggregatePeakRssKiB=peak_rss, aggregateQuiescentRssKiB=0)
    elif route == "direct":
        extra = {
            "SCB_ROOT": root(work),
            "SCB_FILE": str(path),
            "SCB_LINE": str(work["line"]),
            "SCB_COLUMN": str(work["column"]),
            "SCB_CYCLES": str(cycles),
            "SCB_WARMUP": str(warmup),
            "SCB_MODE": mode,
            "SCB_VARIANT0": str(files[0]),
            "SCB_VARIANT1": str(files[1]),
        }
        process, stdout = timed([nupp, "run", str(here / "direct.lua")], root(work), extra)
        assert process["code"] == 0, stdout
        for line in stdout.splitlines():
            if line.startswith("{"):
                value = json.loads(line)
                if "artifactText" in value:
                    text = value.pop("artifactText")
                    value["artifactDigest"] = digest(text) if text else None
                samples.record(dict(base, **value))
        session.update(ms=process["ms"], cpu=process["cpu"], rss=process["rss"])
    elif route in ("server", "thin"):
        server = Server(work, out, identity, label)
        sampler = Sampler(lambda: [server.pid])
        sampler.start()
        session["readyMs"] = server.readyMs
        client = server.connect("lines", identity) if route == "server" else None
        if client:
            session["connectMs"] = client.connectMs
        extra = {"SCS_SOCKET": server.socket, "SCS_COMPILER": identity}
        for cycle in range(1, warmup + cycles + 1):
            source = texts[variant_of(cycle)]
            if client:
                value = agent_cycle(client, work, path, source, absolute)
            else:
                value = thin_cycle(work, path, source, extra)
            samples.record(dict(base, kind="cycle", cycle=cycle, warmup=cycle <= warmup, variant=variant_of(cycle), **value))
        if config.get("idleSeconds") and route == "server":
            session["idleCpuPercent"] = server.idle_cpu(config["idleSeconds"])
        else:
            time.sleep(2)
        session["quiescentFootprintKiB"], session["peakFootprintKiB"] = footprint(server.pid)
        if client:
            session["bytes"] = {"sent": client.sent_bytes, "received": client.received_bytes}
            client.sock.close()
        sampler.finish(session)
        usage_ = server.close()
        session.update(serverCpu=usage_["cpu"], serverRss=usage_["rss"])
        for record in server.records:
            samples.record(dict(base, **{**record, "kind": "server", "item": record.get("kind")}))
    elif route in ("separate", "shared"):
        editor_session(samples, work, route, base, texts, path, identity, out, label, session)
    path.write_text(texts[0])
    session["ended"] = time.time()
    samples.record(session)


def editor_session(samples, work, route, base, texts, path, identity, out, label, session):
    """The agent loop with an editor attached, on two threads."""
    cycles, warmup = config["cycles"], config["warmup"]
    absolute = Path(root(work)) / work["file"]
    uri = uri_of(absolute)
    position = {"line": work["line"] - 1, "character": work["column"] - 1}
    server = None
    if route == "shared":
        server = Server(work, out, identity, label)
        editor = server.connect("headers", identity)
        agent = server.connect("lines", identity)
        pids = lambda: [server.pid]
        session["readyMs"] = server.readyMs
    else:
        lsp = subprocess.Popen(
            [*TIME, nupp, "lsp", "serve", root(work)],
            cwd=root(work),
            env=env,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        editor = Connection("headers", process=lsp)
        editor.request("initialize", {"rootUri": "file://" + root(work)})
        editor.notify("initialized", {})
        lsp_pid = int(subprocess.run(["pgrep", "-P", str(lsp.pid)], capture_output=True, text=True).stdout.split()[0])
        pids = lambda: [lsp_pid]
        agent = None
    sampler = Sampler(pids)
    sampler.start()
    version = 1
    start = time.monotonic()
    editor.notify(
        "textDocument/didOpen",
        {"textDocument": {"uri": uri, "languageId": "nupp", "version": version, "text": texts[0]}},
    )
    editor.diagnostics(uri, version)
    session["editorOpenMs"] = (time.monotonic() - start) * 1000
    for cycle in range(1, warmup + cycles + 1):
        variant = cycle % 2
        source = texts[variant]
        result = {}

        def run_agent():
            if agent:
                result["agent"] = agent_cycle(agent, work, path, source, absolute)
            else:
                result["agent"] = oneshot_cycle(work, path, source)

        thread = threading.Thread(target=run_agent)
        thread.start()
        # The editor reloads the file the agent is writing, then asks about it
        # and cancels one more question, while the agent's loop runs.
        time.sleep(random.Random(cycle).uniform(0.05, 0.5))
        version += 1
        t0 = time.monotonic()
        editor.notify(
            "textDocument/didChange",
            {"textDocument": {"uri": uri, "version": version}, "contentChanges": [{"text": source}]},
        )
        editor.diagnostics(uri, version)
        t1 = time.monotonic()
        refs = editor.request(
            "textDocument/references",
            {"textDocument": {"uri": uri}, "position": position, "context": {"includeDeclaration": False}},
        )
        t2 = time.monotonic()
        cancelled = editor.request_id(
            "textDocument/references",
            {"textDocument": {"uri": uri}, "position": position, "context": {"includeDeclaration": True}},
        )
        editor.notify("$/cancelRequest", {"id": cancelled})
        reply = editor.answer(cancelled)
        t3 = time.monotonic()
        thread.join()
        samples.record(
            dict(
                base,
                kind="cycle",
                cycle=cycle,
                warmup=cycle <= warmup,
                variant=variant,
                editorDiagnosticsMs=(t1 - t0) * 1000,
                editorReferencesMs=(t2 - t1) * 1000,
                editorReferences=len(refs or []),
                cancelMs=(t3 - t2) * 1000,
                cancelAnswered="error" in reply and reply["error"] is not None,
                **result["agent"],
            )
        )
    sampler.finish(session)
    if server:
        session["quiescentFootprintKiB"], session["peakFootprintKiB"] = footprint(server.pid)
        editor.sock.close()
        agent.sock.close()
        usage_ = server.close()
        session.update(serverCpu=usage_["cpu"], serverRss=usage_["rss"])
        for record in server.records:
            samples.record(dict(base, **{**record, "kind": "server", "item": record.get("kind")}))
    else:
        session["quiescentFootprintKiB"], session["peakFootprintKiB"] = footprint(lsp_pid)
        editor.request("shutdown", None)
        editor.notify("exit", None)
        _, stderr = lsp.communicate(timeout=600)
        usage_ = usage(stderr.decode())
        session.update(lspCpu=usage_["cpu"], lspRss=usage_["rss"])


class EditState:
    """Puts the edits scenario's files in the state a step names."""

    def __init__(self, work, out):
        self.edits = work["edits"]
        self.root = Path(root(work))
        self.originals = {}
        for name in ("provider", "reader"):
            self.originals[name] = pristine(work, self.edits[name])
        self.originals["manifest"] = pristine(work, "nupp.lua")

    def probe_paths(self):
        first = self.root / self.edits["probe"]
        return {"first": first, "second": first.with_name(first.stem + "moved.nupp")}

    def apply(self, state):
        """Writes the files for `state`; returns the paths whose bytes changed."""
        provider = self.originals["provider"]
        if state.get("body"):
            provider = provider.replace(*self.edits["body"], 1)
        if state.get("exported"):
            provider = provider.replace(*self.edits["exported"], 1)
        reader = self.originals["reader"]
        probe = state.get("probe")
        module = self.edits["probeModule"] + ("" if probe != "second" else "moved")
        if probe:
            anchor = self.edits["requireAfter"]
            reader = reader.replace(anchor, anchor + '\nlocal _probe = require("%s")' % module, 1)
        manifest = self.originals["manifest"] + ("-- touched by the sharing pilot\n" if state.get("manifest") else "")
        wanted = {
            self.root / self.edits["provider"]: provider,
            self.root / self.edits["reader"]: reader,
            self.root / "nupp.lua": manifest,
        }
        for name, path in self.probe_paths().items():
            wanted[path] = "module %s\n\nexport const value = 1\n" % (self.edits["probeModule"] + ("" if name == "first" else "moved")) if probe == name else None
        changed = []
        for path, text in wanted.items():
            now = path.read_text() if path.exists() else None
            if now != text:
                changed.append(path)
                if text is None:
                    path.unlink()
                else:
                    path.write_text(text)
        return changed

    def restore(self):
        self.apply({})


def edits_session(samples, work, route, base, identity, out, label, session):
    """Edit-to-diagnostics of a reader across body, interface, file and manifest edits."""
    cycles, warmup = config["cycles"], config["warmup"]
    state = EditState(work, out)
    reader = Path(root(work)) / work["edits"]["reader"]
    state.restore()
    server = client = None
    if route == "server":
        server = Server(work, out, identity, label)
        client = server.connect("lines", identity)
        session["readyMs"] = server.readyMs
    for cycle in range(1, warmup + cycles + 1):
        step, wanted = EDIT_STEPS[(cycle - 1) % len(EDIT_STEPS)]
        start = time.monotonic()
        changed = state.apply(wanted)
        if client:
            result = client.request("textDocument/diagnostic", {"textDocument": {"uri": uri_of(reader)}})
            value = {"diagnostics": sorted(str(d.get("code")) for d in result["items"])}
        else:
            check, stdout = timed([nupp, "check", "--json", work["edits"]["reader"]], root(work))
            checked = json.loads(stdout)
            value = {
                "diagnostics": sorted(str(d.get("code")) for d in checked["diagnostics"]),
                "compiledModules": checked.get("timing", {}).get("compiledModules"),
                "cpu": check["cpu"],
                "rss": check["rss"],
            }
        value["totalMs"] = (time.monotonic() - start) * 1000
        samples.record(
            dict(base, kind="cycle", cycle=cycle, warmup=cycle <= warmup, variant=step, step=step, changed=len(changed), **value)
        )
    state.restore()
    if server:
        client.sock.close()
        usage_ = server.close()
        session.update(serverCpu=usage_["cpu"], serverRss=usage_["rss"])
        for record in server.records:
            samples.record(dict(base, **{**record, "kind": "server", "item": record.get("kind")}))


def stress_session(samples, work, base, texts, path, identity, out, label, session):
    """A thousand revisions through one server, with clients that leave and
    requests that are cancelled, sampling the server's footprint as it goes."""
    absolute = Path(root(work)) / work["file"]
    document = {"uri": uri_of(absolute)}
    position = {"line": work["line"] - 1, "character": work["column"] - 1}
    server = Server(work, out, identity, label)
    client = server.connect("lines", identity)
    for revision in range(1, config["stressRevisions"] + 1):
        start = time.monotonic()
        path.write_text(texts[revision % 2])
        client.request("textDocument/diagnostic", {"textDocument": document})
        if revision % 10 == 0:
            client.request("textDocument/references", {"textDocument": document, "position": position})
            client.request("nupp/artifact", {"textDocument": document, "kind": "bytecode"})
        if revision % 25 == 0:
            cancelled = client.request_id("textDocument/references", {"textDocument": document, "position": position})
            client.notify("$/cancelRequest", {"id": cancelled})
            client.answer(cancelled)
        if revision % 50 == 0:
            # A client that goes away with a request outstanding.
            client.request_id("nupp/artifact", {"textDocument": document, "kind": "bytecode"})
            client.sock.close()
            client = server.connect("lines", identity)
        value = {"revision": revision, "ms": (time.monotonic() - start) * 1000}
        if revision % 50 == 0:
            value["footprintKiB"], value["peakFootprintKiB"] = footprint(server.pid)
        samples.record(dict(base, kind="stress", **value))
    client.sock.close()
    time.sleep(5)
    session["quiescentFootprintKiB"], session["peakFootprintKiB"] = footprint(server.pid)
    usage_ = server.close()
    session.update(serverCpu=usage_["cpu"], serverRss=usage_["rss"])


def transport_session(samples, work, base, texts, path, identity, out, label, session):
    """An editor, an MCP agent and CLI commands asking one server at once.

    Every request's time at the client is recorded beside the server's own
    account of the same piece of work (its log, matched by connection and
    order), so what is left is the transport: connecting, framing, writing,
    reading and decoding.
    """
    absolute = Path(root(work)) / work["file"]
    uri = uri_of(absolute)
    document = {"uri": uri}
    position = {"line": work["line"] - 1, "character": work["column"] - 1}
    server = Server(work, out, identity, label)
    editor = server.connect("headers", identity)
    agent = server.connect("lines", identity)
    extra = {"SCS_SOCKET": server.socket, "SCS_COMPILER": identity}
    version = 1
    editor.notify("textDocument/didOpen", {"textDocument": {"uri": uri, "languageId": "nupp", "version": 1, "text": texts[0]}})
    editor.diagnostics(uri, 1)
    timings = {"editor": [], "agent": []}
    for cycle in range(1, config["warmup"] + config["cycles"] + 1):
        source = texts[cycle % 2]
        path.write_text(source)
        version += 1
        results = {}

        def as_editor():
            t0 = time.monotonic()
            editor.notify("textDocument/didChange", {"textDocument": {"uri": uri, "version": version}, "contentChanges": [{"text": source}]})
            editor.diagnostics(uri, version)
            t1 = time.monotonic()
            editor.request("textDocument/references", {"textDocument": document, "position": position})
            t2 = time.monotonic()
            results["editor"] = {"syncMs": (t1 - t0) * 1000, "referencesMs": (t2 - t1) * 1000}

        def as_agent():
            marks = [time.monotonic()]
            agent.request("textDocument/diagnostic", {"textDocument": document})
            marks.append(time.monotonic())
            agent.request("textDocument/references", {"textDocument": document, "position": position})
            marks.append(time.monotonic())
            agent.request("nupp/artifact", {"textDocument": document, "kind": "bytecode"})
            marks.append(time.monotonic())
            results["agent"] = {
                "diagnosticMs": (marks[1] - marks[0]) * 1000,
                "referencesMs": (marks[2] - marks[1]) * 1000,
                "artifactMs": (marks[3] - marks[2]) * 1000,
            }

        def as_cli():
            results["cli"] = thin_cycle(work, path, source, extra)

        threads = [threading.Thread(target=fn) for fn in (as_editor, as_agent, as_cli)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()
        samples.record(dict(base, kind="cycle", cycle=cycle, warmup=cycle <= config["warmup"], variant=cycle % 2, **{
            role: {k: v for k, v in value.items() if k.endswith("Ms")} for role, value in results.items()
        }))
    session["bytes"] = {
        "editor": {"sent": editor.sent_bytes, "received": editor.received_bytes},
        "agent": {"sent": agent.sent_bytes, "received": agent.received_bytes},
    }
    editor.sock.close()
    agent.sock.close()
    usage_ = server.close()
    session.update(readyMs=server.readyMs, serverCpu=usage_["cpu"], serverRss=usage_["rss"])
    for record in server.records:
        samples.record(dict(base, **{**record, "kind": "server", "item": record.get("kind")}))


def pairs_to_run(samples):
    done = samples.done()
    # Scenario by scenario, each over every workload, so the first scenarios
    # listed are complete everywhere before the later ones start.
    ordered = []
    for work in config["workloads"]:
        for index, scenario in enumerate(work["scenarios"]):
            ordered.append((index, work, scenario))
    ordered.sort(key=lambda entry: entry[0])
    for _, work, scenario in ordered:
        for pair in range(1 if scenario in SINGLE else config["pairs"]):
            routes = ROUTES[scenario]
            order = routes if pair % 2 == 0 else tuple(reversed(routes))
            todo = [r for r in order if (work["name"], scenario, r, pair) not in done]
            if todo:
                yield work, scenario, pair, todo


def run_pair(samples, work, scenario, pair, routes):
    path, texts, files = variants(work, out)
    identity = compiler_identity(work)
    # Warm the disk caches on both variants before each pair, as pilot.py does.
    for source in (texts[1], texts[0]):
        oneshot_cycle(work, path, source)
    # What starting a command costs before it does anything.
    for _ in range(3):
        value, _ = timed([nupp, "version"], root(work))
        samples.record(dict(value, kind="launch", workload=work["name"], scenario=scenario, pair=pair))
    for route in routes:
        run_session(samples, work, scenario, route, pair, texts, files, path, identity, out)
    path.write_text(texts[0])


# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------


def bootstrap(per_session, statistic, draws=10000, seed=7):
    """95% bootstrap interval of `statistic` over sessions resampled whole."""
    rng = random.Random(seed)
    values = []
    for _ in range(draws):
        values.append(statistic([rng.choice(per_session) for _ in per_session]))
    values.sort()
    return {"low": values[int(0.025 * draws)], "high": values[int(0.975 * draws) - 1]}


def p95(values):
    ordered = sorted(values)
    return ordered[math.ceil(0.95 * len(ordered)) - 1]


def summarize_single(rows, work, scenario):
    mine = [r for r in rows if r.get("workload") == work["name"] and r.get("scenario") == scenario]
    entry = {"workload": work["name"], "scenario": scenario}
    if scenario == "stress":
        stress = [r for r in mine if r.get("kind") == "stress"]
        if not stress:
            return entry
        footprints = [r for r in stress if "footprintKiB" in r]
        entry["revisions"] = len(stress)
        entry["revisionMs"] = {"median": statistics.median(r["ms"] for r in stress), "p95": p95([r["ms"] for r in stress])}
        # Footprint every 50 revisions: the first and last tenth say whether
        # retention keeps growing.
        entry["footprintKiB"] = [[r["revision"], r["footprintKiB"]] for r in footprints]
        return entry
    attempts = [r for r in mine if r.get("kind") == "cycle"]
    cycles = [r for r in attempts if not r["warmup"]]
    server = [r for r in mine if r.get("kind") == "server" and r.get("item") == "request"]
    if not cycles:
        return entry
    for role in ("editor", "agent", "cli"):
        steps = {}
        for step in cycles[0].get(role, {}):
            values = [r[role][step] for r in cycles if role in r]
            steps[step] = {"median": statistics.median(values), "p95": p95(values)}
        entry[role] = steps
    # When the server coalesces callers, it logs the dispatch under the
    # first connection. A shorter series cannot be aligned to agent cycles.
    names = {"textDocument/diagnostic": "diagnosticMs", "textDocument/references": "referencesMs", "nupp/artifact": "artifactMs"}
    entry["agentServerMs"] = {}
    entry["agentTransportMs"] = {}
    entry["agentRequestsWithoutTimings"] = {}
    for method, step in names.items():
        server_times = [r["totalMs"] for r in server if r.get("conn") == 2 and r["method"] == method]
        if len(server_times) != len(attempts):
            entry["agentRequestsWithoutTimings"][method] = len(attempts) - len(server_times)
            continue
        measured = [(r["agent"][step], ms) for r, ms in zip(attempts, server_times) if not r["warmup"]]
        entry["agentServerMs"][method] = statistics.median(ms for _, ms in measured)
        entry["agentTransportMs"][step] = statistics.median(elapsed - ms for elapsed, ms in measured)
    return entry


def last_attempts(rows):
    """The rows with only the last attempt of each session's cycles.

    A run stopped inside a session leaves that session's first cycles behind
    and no session line; the resumed run measures the session again from
    cycle 1. Only the cycles after a session's last cycle 1 are its own.
    """
    starts = {}
    for index, r in enumerate(rows):
        if r.get("kind") == "cycle" and r.get("cycle") == 1:
            starts[(r.get("workload"), r.get("scenario"), r.get("route"), r.get("pair"))] = index
    kept = []
    for index, r in enumerate(rows):
        key = (r.get("workload"), r.get("scenario"), r.get("route"), r.get("pair"))
        if r.get("kind") == "cycle" and index < starts.get(key, 0):
            continue
        kept.append(r)
    return kept


def summarize(rows):
    rows = last_attempts(rows)
    finished = {tuple(r["key"]) for r in rows if r.get("kind") == "session"}
    results = []
    for work in config["workloads"]:
        for scenario in work["scenarios"]:
            if scenario in SINGLE:
                results.append(summarize_single(rows, work, scenario))
                continue
            routes = ROUTES[scenario]
            entry = {"workload": work["name"], "scenario": scenario, "routes": {}}
            measured = [
                r
                for r in rows
                if r.get("workload") == work["name"]
                and r.get("scenario") == scenario
                and r.get("kind") == "cycle"
                and not r["warmup"]
                and (work["name"], scenario, r["route"], r["pair"]) in finished
            ]
            pairs = sorted({r["pair"] for r in measured})
            for route in routes:
                mine = [r for r in measured if r["route"] == route]
                if not mine:
                    continue
                by_pair = {p: [r["totalMs"] for r in mine if r["pair"] == p] for p in pairs}
                medians = [statistics.median(v) for v in by_pair.values() if v]
                entry["routes"][route] = {
                    "sessions": len(medians),
                    "samples": len(mine),
                    "loopMs": statistics.median(medians),
                    "loopMsInterval": bootstrap(medians, statistics.median),
                    "p95Ms": p95([r["totalMs"] for r in mine]),
                    "steps": {
                        step: statistics.median(r[step] for r in mine)
                        for step in ("checkMs", "referencesMs", "artifactMs")
                        if step in mine[0]
                    },
                }
                for field in ("editorDiagnosticsMs", "editorReferencesMs", "cancelMs"):
                    if field in mine[0]:
                        entry["routes"][route][field] = {
                            "median": statistics.median(r[field] for r in mine),
                            "p95": p95([r[field] for r in mine]),
                        }
            baseline = routes[0]
            for route in routes[1:]:
                paired = []
                for p in pairs:
                    a = [r["totalMs"] for r in measured if r["route"] == baseline and r["pair"] == p]
                    b = [r["totalMs"] for r in measured if r["route"] == route and r["pair"] == p]
                    if a and b:
                        paired.append((statistics.median(a), statistics.median(b)))
                if not paired:
                    continue
                ratio = lambda s: statistics.median(a / b for a, b in s)
                saving = lambda s: statistics.median(a - b for a, b in s)
                entry["routes"][route]["speedup"] = dict(median=ratio(paired), **bootstrap(paired, ratio))
                entry["routes"][route]["savingMs"] = dict(median=saving(paired), **bootstrap(paired, saving))
            agree = {}
            for variant in sorted({r["variant"] for r in measured}, key=str):
                seen = {}
                for route in routes:
                    seen[route] = sorted(
                        {
                            json.dumps([r.get("diagnostics"), r.get("references"), r.get("artifactDigest")])
                            for r in measured
                            if r["route"] == route and r["variant"] == variant
                        }
                    )
                if any(seen.values()):
                    agree[str(variant)] = seen
            entry["answers"] = agree
            results.append(entry)
    sessions = [r for r in rows if r.get("kind") == "session"]
    launch = {}
    for r in rows:
        if r.get("kind") == "launch":
            launch.setdefault(r["workload"], []).append(r["ms"])
    launchMs = {w: {"median": statistics.median(v), "samples": len(v)} for w, v in launch.items()}
    return {"config": config, "results": results, "launchMs": launchMs, "sessions": sessions}


if __name__ == "__main__":
    config = json.loads(Path(sys.argv[1]).read_text())
    out = Path(sys.argv[2]).resolve()
    out.mkdir(parents=True, exist_ok=True)
    args = sys.argv[3:]
    samples = Samples(out)
    if args == ["--summarize"]:
        summary = summarize(samples.rows)
        (out / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
        print(json.dumps(summary["results"], indent=2))
        sys.exit(0)
    only = args[args.index("--only") + 1] if "--only" in args else None
    lock = args[args.index("--lock") + 1 : args.index("--lock") + 3] if "--lock" in args else None
    # Under --lock, each pair holds the lock once: long enough to keep a quiet
    # host for one comparison of every route, short enough that other work on
    # the machine waits for one pair rather than a whole scenario.
    for work, scenario, pair, routes in list(pairs_to_run(samples)):
        key = "%s:%s:%d" % (work["name"], scenario, pair)
        if only and key != only:
            continue
        if lock and not only:
            subprocess.run([lock[0], lock[1], "--", sys.executable, __file__, sys.argv[1], sys.argv[2], "--only", key], check=True)
            continue
        print("pair", key, routes, flush=True)
        run_pair(Samples(out), work, scenario, pair, routes)
