"""A local log receiver for the log sender test. Test harness only.

    python3 -I tests/vm/log_receiver.py syslog|otlp DIR PORT

Serves TLS with DIR/tls.crt and DIR/tls.key and appends what arrives to
DIR/received, one message per line:
- syslog: RFC 5424 messages with RFC 5425 octet counting, one per line.
- otlp: for every OTLP/HTTP request, a line "POST <path> <Authorization>"
  followed by the raw protobuf body (strings in it stay readable).
"""
import http.server
import socketserver
import ssl
import sys
import threading

mode, directory, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
lock = threading.Lock()


def write(data):
    with lock, open(f"{directory}/received", "ab") as f:
        f.write(data + b"\n")
        f.flush()


def context():
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(f"{directory}/tls.crt", f"{directory}/tls.key")
    return ctx


class Syslog(socketserver.BaseRequestHandler):
    def handle(self):
        buf = b""
        while True:
            try:
                chunk = self.request.recv(65536)
            except OSError:
                return
            if not chunk:
                return
            buf += chunk
            while True:
                space = buf.find(b" ")
                if space <= 0 or not buf[:space].isdigit():
                    break
                length = int(buf[:space])
                if len(buf) < space + 1 + length:
                    break
                write(buf[space + 1:space + 1 + length])
                buf = buf[space + 1 + length:]


class TLSServer(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True

    def get_request(self):
        sock, addr = super().get_request()
        return self.ctx.wrap_socket(sock, server_side=True), addr


class OTLP(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        auth = self.headers.get("Authorization", "-")
        write(f"POST {self.path} {auth}".encode() + b"\n" + body)
        self.send_response(200)
        self.send_header("Content-Type", "application/x-protobuf")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, *args):
        pass


class HTTPSServer(http.server.ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True

    def get_request(self):
        sock, addr = super().get_request()
        return self.ctx.wrap_socket(sock, server_side=True), addr


server = TLSServer(("0.0.0.0", port), Syslog) if mode == "syslog" else HTTPSServer(("0.0.0.0", port), OTLP)
server.ctx = context()
server.serve_forever()
