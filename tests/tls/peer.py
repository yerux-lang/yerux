"""A TLS server that answers badly on purpose, for tests/tls.sh: peer.py CERT KEY PORT MODE (one connection)."""
import socket
import ssl
import sys
import time

certificate, key, port, mode = sys.argv[1:]
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(certificate, key)
listener = socket.create_server(("127.0.0.1", int(port)))
print("ready", flush=True)
plain, _ = listener.accept()
conn = context.wrap_socket(plain, server_side=True)
conn.recv(65536)
if mode == "slowread":
    # take the request a little at a time, for ever
    # fast enough that every send makes progress, too slow to take 32 MiB within the test
    taken = 0
    while True:
        chunk = conn.recv(65536)
        if not chunk:
            break
        taken += len(chunk)
        if taken >= 262144:
            taken = 0
            time.sleep(0.1)
    sys.exit(0)
head = b"HTTP/1.1 200 OK\r\n"
limit = 10 * 1024 * 1024
ok = head + b"Content-Length: 2\r\n\r\nok"
answers = {
    "chunked": head + b"Transfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n7;x=1\r\n, world\r\n0\r\nX-T: 1\r\n\r\n",
    "interim": b"HTTP/1.1 103 Early Hints\r\nA: b\r\n\r\n" + head + b"Content-Length: 2\r\n\r\nok",
    "closed": head + b"\r\nwhole",
    "cut": head + b"\r\npartial",
    "short": head + b"Content-Length: 50\r\n\r\npartial",
    "badchunk": head + b"Transfer-Encoding: chunked\r\n\r\nffffffff\r\nx",
    "twolengths": head + b"Content-Length: 1\r\nContent-Length: 2\r\n\r\nok",
    "noise": b"not http at all\r\n\r\n",
    "bighead": head + b"X-Fill: " + b"a" * 70000 + b"\r\nContent-Length: 2\r\n\r\nok",
    "exact": head + b"Content-Length: %d\r\n\r\n" % limit + b"a" * limit,
    "exactchunked": head + b"Transfer-Encoding: chunked\r\n\r\n" + (b"10000\r\n" + b"a" * 65536 + b"\r\n") * 160 + b"0\r\n\r\n",
    "exactclosed": head + b"\r\n" + b"a" * limit,
    "over": head + b"Content-Length: %d\r\n\r\n" % (limit + 1) + b"a" * (limit + 1),
    "overclosed": head + b"\r\n" + b"a" * (limit + 1),
    "bothlengths": head + b"Content-Length: 3\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\n\r\n",
    "badname": head + b"X Bad: 1\r\nContent-Length: 2\r\n\r\nok",
    "barelf": head + b"X-A: 1\nX-B: 2\r\nContent-Length: 2\r\n\r\nok",
    "manyinterim": b"HTTP/1.1 100 Continue\r\n\r\n" * 1000 + ok,
    "bigtrailers": head + b"Transfer-Encoding: chunked\r\n\r\n2\r\nok\r\n0\r\n" + b"X-T: aaaaaaaaaaaaaaaa\r\n" * 5000 + b"\r\n",
}
try:
    conn.sendall(answers[mode])
except OSError:
    sys.exit(0)  # the client had enough
if mode == "cut":
    # close the socket under TLS: no close notice
    conn.detach() if False else socket.socket(fileno=conn.detach()).close()
else:
    try:
        conn.unwrap().close()
    except OSError:
        conn.close()
