"""The other end of `https.fetch` for tests/tls.sh: redirect.py CERT KEY.

Two HTTPS origins, a plain HTTP server that must never be reached, and a DNS server that answers 127.0.0.1 for every
name. Prints "ready PORT_A PORT_B PLAIN DNS", then a line for each request that reaches the plain server.

/r?s=CODE&to=LOCATION redirects ({A}, {B} and {P} in LOCATION stand for the ports); /echo tells what it received.
"""
import http.server
import socket
import ssl
import sys
import threading
import time
import urllib.parse

certificate, key = sys.argv[1:]
ports = {}


class Secure(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def answer(self, status, body=b"", headers=()):
        head = [b"HTTP/1.1 %d X" % status, b"Connection: close", b"Content-Length: %d" % len(body)]
        head += [name + b": " + value for name, value in headers]
        self.wfile.write(b"\r\n".join(head) + b"\r\n\r\n" + body)
        self.close_connection = True

    def serve(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        url = urllib.parse.urlsplit(self.path)
        query = dict(urllib.parse.parse_qsl(url.query, keep_blank_values=True, encoding="latin-1"))
        if url.path == "/r":
            to = query.get("to", "")
            for name, port in ports.items():
                to = to.replace("{%s}" % name, str(port))
            self.answer(int(query["s"]), b"moved", [(b"Location", to.encode("latin-1"))])
        elif url.path == "/twice":
            self.answer(302, headers=[(b"Location", b"/echo"), (b"Location", b"/echo")])
        elif url.path == "/nowhere":
            self.answer(302, b"no location")
        elif url.path == "/chain":
            left = int(query["n"])
            to = b"/chain?n=%d" % (left - 1) if left > 1 else b"/echo"
            self.answer(302, headers=[(b"Location", to)])
        elif url.path == "/slow":
            time.sleep(float(query["s"]))
            self.answer(302, headers=[(b"Location", b"/slow?s=" + query["s"].encode())])
        elif url.path == "/size":
            self.answer(200, b"a" * int(query["n"]))
        else:
            seen = "%s %s host=%s" % (self.command, self.path, self.headers.get("Host"))
            for name in ("Authorization", "Cookie", "Proxy-Authorization", "X-Keep", "Content-Type", "X-Injected"):
                if self.headers.get(name) is not None:
                    seen += " %s=%s" % (name.lower(), self.headers[name])
            self.answer(200, seen.encode() + b" body=" + body)

    do_GET = do_POST = do_PUT = do_DELETE = do_HEAD = serve


class Plain(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        print("plain HTTP reached", self.path, flush=True)
        self.send_response(200)
        self.end_headers()

    do_POST = do_GET


def start(handler, context=None):
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    server.daemon_threads = True
    server.handle_error = lambda *args: None
    if context:
        server.socket = context.wrap_socket(server.socket, server_side=True)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server.server_address[1]


def names(sock):
    while True:
        query, peer = sock.recvfrom(512)
        end, labels = 12, []
        while query[end]:
            labels.append(query[end + 1:end + 1 + query[end]])
            end += query[end] + 1
        end += 5
        kind = int.from_bytes(query[end - 4:end - 2], "big")
        # "two.apps.test" has a first address where nothing listens
        addresses = [b"\x7f\x00\x00\x02", b"\x7f\x00\x00\x01"] if labels[0] == b"two" else [b"\x7f\x00\x00\x01"]
        records = [b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x00\x00\x00\x04" + a for a in addresses] if kind == 1 else []
        head = query[:2] + b"\x81\x80\x00\x01" + len(records).to_bytes(2, "big") + b"\x00\x00\x00\x00"
        sock.sendto(head + query[12:end] + b"".join(records), peer)


context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(certificate, key)
ports["A"] = start(Secure, context)
ports["B"] = start(Secure, context)
ports["P"] = start(Plain)
dns = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
dns.bind(("127.0.0.1", 0))
print("ready", ports["A"], ports["B"], ports["P"], dns.getsockname()[1], flush=True)
names(dns)
