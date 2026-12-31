#!/usr/bin/env python3
"""Measure the native byte path cases in interleaved, independent guest processes."""

import argparse
import csv
import gzip
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import random
import socketserver
import subprocess
import tempfile
import threading


class TcpServer(socketserver.ThreadingTCPServer):
    daemon_threads = True


class TcpPeer(socketserver.BaseRequestHandler):
    def handle(self):
        self.request.sendall(self.server.payload)


class HttpPeer(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Length", str(len(self.server.payload)))
        self.end_headers()
        self.wfile.write(self.server.payload)

    def log_message(self, *args):
        pass


def measure(root, servers, path, route, fixture, chunk, rounds):
    port = servers[path].server_address[1] if path in servers else 0
    inputs = [path, route, str(fixture), str(port), str(chunk), str(rounds)]
    if path == "digest":
        inputs.append(hashlib.sha256(fixture.read_bytes()).hexdigest())
    result = subprocess.run(
        [str(root / "bin/nupp"), "run", "bench/byte-paths/workload.nupp", *inputs],
        cwd=root,
        capture_output=True,
        text=True,
        check=False,
        timeout=180,
    )
    if result.returncode:
        raise RuntimeError(f"{path}/{route}: {result.stderr.strip()}\n{result.stdout.strip()}")
    row = result.stdout.strip().split("\t")
    if len(row) != 10 or row[:2] != [path, route]:
        raise ValueError(f"Unexpected result from {path}/{route}: {result.stdout!r}")
    if int(row[2]) != (0 if path == "pending" else fixture.stat().st_size * rounds):
        raise ValueError(f"Unexpected transfer size from {path}/{route}: {row[2]}")
    return row


def run(out, forks, rounds, selected, comparison):
    root = Path(__file__).resolve().parents[2]
    cases = [
        (path, route)
        for path in ("file", "process", "network", "http", "compression", "scalar")
        for route in ("read", "scalar" if path == "scalar" else "span")
    ]
    cases.append(("pending", "poll"))
    if comparison == "codec":
        cases = [("compression", "span"), ("compression", "lease")]
    elif comparison == "digest":
        cases = [("digest", "write"), ("digest", "span")]
    else:
        cases = [case for case in cases if not selected or case[0] in selected]
    columns = [
        "size", "chunk", "fork", "repetitions", "path", "route", "bytes",
        "calls", "short", "wall_ms", "guest_operation_kib", "guest_retained_kib",
        "guest_retained_delta_kib", "destination_capacity",
    ]
    with tempfile.TemporaryDirectory(prefix="nupp-byte-path-") as directory:
        with TcpServer(("127.0.0.1", 0), TcpPeer) as tcp, ThreadingHTTPServer(
            ("127.0.0.1", 0), HttpPeer
        ) as http:
            servers = {"network": tcp, "http": http}
            workers = [threading.Thread(target=s.serve_forever, daemon=True) for s in servers.values()]
            for worker in workers:
                worker.start()
            try:
                with out.open("w", newline="") as result:
                    writer = csv.writer(result, delimiter="\t")
                    writer.writerow(columns)
                    fixture = Path(directory) / "payload"
                    for fork in range(1, forks + 1):
                        sizes = [(16384, 2048), (262144, 16384)]
                        if fork % 2 == 0:
                            sizes.reverse()
                        for size, chunk in sizes:
                            payload = bytes(range(256)) * (size // 256)
                            fixture.write_bytes(payload)
                            fixture.with_suffix(".gz").write_bytes(gzip.compress(payload, mtime=0))
                            for server in servers.values():
                                server.payload = payload
                            order = cases.copy()
                            random.Random(942 + fork).shuffle(order)
                            for path, route in order:
                                row = measure(root, servers, path, route, fixture, chunk, rounds)
                                writer.writerow([size, chunk, fork, rounds, *row])
                                result.flush()
            finally:
                for server in servers.values():
                    server.shutdown()
                for worker in workers:
                    worker.join()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--forks", type=int, default=3)
    parser.add_argument("--rounds", type=int, default=4)
    comparisons = parser.add_mutually_exclusive_group()
    comparisons.add_argument("--codec-output", dest="comparison", action="store_const", const="codec",
                             help="compare reusable spans with per-read leases")
    comparisons.add_argument("--digest-input", dest="comparison", action="store_const", const="digest",
                             help="compare equivalent string and span digest writes")
    parser.add_argument("--only", action="append", choices=[
        "file", "process", "network", "http", "compression", "scalar", "pending",
    ])
    args = parser.parse_args()
    if args.forks < 1 or args.rounds < 1:
        parser.error("forks and rounds must be positive")
    run(args.output, args.forks, args.rounds, args.only, args.comparison)


if __name__ == "__main__":
    main()
