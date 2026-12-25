"""A loopback HTTP peer with a small TCP receive window for photo transfer tests."""

import os
import socket
import socketserver
import time
from http.server import BaseHTTPRequestHandler, HTTPServer


class Peer(socketserver.ThreadingMixIn, HTTPServer):
    daemon_threads = True

    def server_bind(self):
        """Inherit the small window in each accepted connection."""
        self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 16 * 1024)
        super().server_bind()


class PhotoHandler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        """Keep request paths and headers out of fixture output."""

    def do_PUT(self):
        """Consume the body at 32 KiB/s, or stop after one chunk."""
        try:
            left = int(self.headers["Content-Length"])
            full = os.environ.get("HONOME_TRANSFER_FULL") == "1"
            if self.path.startswith("/stall/"):
                self.rfile.read(min(left, 1024))
                time.sleep(8)
                return
            start = time.monotonic()
            received = 0
            while left:
                chunk = self.rfile.read(min(left, 1024))
                if not chunk or any(byte != 5 for byte in chunk):
                    self.send_error(400)
                    return
                received += len(chunk)
                left -= len(chunk)
                time.sleep(max(0, start + received / (32 * 1024) - time.monotonic()))
            if full:
                print(f"PUT {received} bytes in {time.monotonic() - start:.2f}s", flush=True)
            self.send_response(201)
            self.send_header("Content-Length", "0")
            self.end_headers()
        except (OSError, TypeError, ValueError):
            return


with Peer(("127.0.0.1", 0), PhotoHandler) as peer:
    print(f"READY {peer.server_port}", flush=True)
    peer.serve_forever()
