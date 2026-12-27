"""A TLS server that answers badly on purpose, for tests/tls.sh: peer.py CERT KEY PORT MODE (one connection)."""
import socket
import ssl
import sys

certificate, key, port, mode = sys.argv[1:]
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(certificate, key)
listener = socket.create_server(("127.0.0.1", int(port)))
print("ready", flush=True)
plain, _ = listener.accept()
conn = context.wrap_socket(plain, server_side=True)
conn.recv(65536)
head = b"HTTP/1.1 200 OK\r\n"
answers = {
    "chunked": head + b"Transfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n7;x=1\r\n, world\r\n0\r\nX-T: 1\r\n\r\n",
    "interim": b"HTTP/1.1 103 Early Hints\r\nA: b\r\n\r\n" + head + b"Content-Length: 2\r\n\r\nok",
    "closed": head + b"\r\nwhole",
    "cut": head + b"\r\npartial",
    "short": head + b"Content-Length: 50\r\n\r\npartial",
    "badchunk": head + b"Transfer-Encoding: chunked\r\n\r\nffffffff\r\nx",
    "twolengths": head + b"Content-Length: 1\r\nContent-Length: 2\r\n\r\nok",
    "noise": b"not http at all\r\n\r\n",
}
conn.sendall(answers[mode])
if mode == "cut":
    # close the socket under TLS: no close notice
    conn.detach() if False else socket.socket(fileno=conn.detach()).close()
else:
    try:
        conn.unwrap().close()
    except OSError:
        conn.close()
