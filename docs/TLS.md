# TLS: `std.tls` and `std.https` (experimental, Linux x86-64)

TLS comes from the system's OpenSSL 3 (`libssl.so.3`, `libcrypto.so.3`). Only a program that imports one of these
modules depends on it; if the library is missing the program does not start and the loader names it. Not available on
Windows, macOS or AArch64 yet.

## Client

```
import std.https

let page = https.fetch("https://example.org/", https.fetch_options())?
print(page.status)
```

`fetch` looks the name up with `std.net` and follows redirects (below). `get`, `post` and `request` take the address
to connect to instead, and follow nothing:

```
import std.https
import std.net

let found = net.resolve("example.org", 443)?          // or net.address("93.184.216.34", 443)? for a numeric one
let answer = https.get(found.at(0), "example.org", "/", List<(String, String)>.new())?
```

The certificate chain and the name are **always** verified, and nothing turns that off. The name is the `host`
argument without its port (anything else after a bracketed address, or a port that is not a number, is refused); only
the certificate's alternative names count, never its common name, and a numeric address is matched against its IP
addresses. To trust a private
authority, set `cfg.ca_file` to its PEM file and call `https.request(address, host, method, path, headers, body,
cfg)`: then only that file is trusted. The system store follows OpenSSL's rules, including the `SSL_CERT_FILE` and
`SSL_CERT_DIR` environment variables.

The answer is a `std.http.Response`. Chunked bodies are decoded; a body without a length must end with the server's
TLS close notice, so a cut connection is an error and never a shorter answer. An answer with both `Content-Length` and
`Transfer-Encoding`, or with a header name or value that no header has, is an error.

## Fetch and redirects

`https.fetch(url, options)` answers a `std.http.Response`, the last one of the chain. `https.fetch_options()` gives a
value to change:

| Field | Default | |
|---|---|---|
| `method`, `headers`, `body` | `GET`, none, empty | what is sent |
| `max_redirects` | 10 (at most 50) | redirects to follow; 0 returns the 3xx answer; one more is an error |
| `timeout_ms` | 60000 | the whole call, every lookup and hop included |
| `max_body` | 10 MiB (the most) | a larger body is an error, at any hop |
| `tls` | `tls.config()` | `ca_file`, and the time for each connection and handshake |
| `dns_server`, `dns_port` | empty, 53 | a numeric DNS server instead of the first one in `/etc/resolv.conf` |

- The URL starts with `https://`. It holds visible ASCII only (write other characters with `%`, international names in
  their `xn--` form); a user name or password in it, a backslash or a malformed port is an error. The fragment is not
  sent. The same applies to every `Location`, which may be relative.
- 301, 302, 303, 307 and 308 are followed. A redirect to `http` or to any other scheme is an error: the call never
  leaves TLS. A redirect without `Location` is returned as it is; with two of them it is an error.
- The origin is the host as written (case ignored) and the port. When it changes, `Authorization`, `Cookie` and
  `Proxy-Authorization` are dropped for the rest of the call, even if a later hop comes back. **Other headers are
  still sent**: a key in a header of your own (`X-Api-Key`) reaches wherever the redirect leads. Use
  `max_redirects = 0` when that matters.
- 303 continues as a GET (a HEAD stays one), and so do 301 and 302 after a POST; the body and the `Content-*` headers
  are left behind. 301 and 302 after any other method are returned as they are. 307 and 308 repeat the method and the
  body, but a body is never sent to another origin: that is an error.
- Names are looked up as `std.net.resolve` does: DNS only, `/etc/hosts` is not read, so `localhost` works only if the
  DNS server answers it. Up to 8 addresses are tried until one completes a verified handshake; nothing of the request
  is sent before that. A request is never repeated after it was sent.

### A redirect can point into your network

The server that redirects chooses where the next request goes: `https://127.0.0.1/`, an address of the internal
network, a name that resolves to one, another port. **`fetch` refuses none of these.** The certificate check still
applies, so the target needs a certificate your trust store accepts for that name, but the TCP connection and the TLS
handshake are made first. A program that fetches URLs chosen by others (server-side request forgery) should not show
them what it got, should not add private authorities to `ca_file`, and can set `max_redirects = 0` and check each
`Location` itself. Checking the name alone is not enough: it can resolve to an internal address, and differently the
next time. Restrict outgoing connections with the system's firewall where this matters.

## Server

```
import std.http.server as server
import std.https

let listener = net.listen(net.address("0.0.0.0", 8443)?)?
let summary = https.serve(listener, "cert.pem", "key.pem", Shared.new(app), server.config(), stop)?
```

The handler, `Config` and `Stop` are those of `std.http.server`. `cert.pem` holds the server's certificate followed
by the intermediates; the key must not be encrypted. Files that cannot be used are an error before any connection is
accepted. Each worker loads them when it starts, so a renewed certificate needs a restart. A worker that replaces one
whose handler panicked loads them again: if it cannot, it says so on standard error, turns connections away and tries
again with each one.

| Limit | Value |
|---|---|
| Protocol | TLS 1.2 and 1.3; no compression, no renegotiation; OpenSSL's default ciphers |
| Handshake | `read_timeout_ms` as a whole, in a worker (a silent peer holds one that long); it must be at least 1 |
| Request | the `Config` limits of `std.http.server`; `read_timeout_ms` for the whole request (408) |
| Response sent by the server | `write_timeout_ms` for the whole response |
| Server ceilings | a timeout over a day counts as a day, `queue` over 4096 as 4096 |
| Client | `cfg.timeout_ms` (10 s) to connect and handshake, 60 s for the whole exchange (`fetch`: `timeout_ms` for the whole call), a body of 10 MiB, 64 KiB of headers and as much of trailers, 16 interim answers |

Not available over TLS yet: streaming responses and WebSocket (501), static TLS session reuse across workers, ALPN,
client certificates.

## Connections

`std.tls` is usable without HTTP: `tls.connect`, `tls.connect_with`, `tls.identity`, `tls.accept`, `tls.read`
(an empty String is the peer's clean close), `tls.write`, `tls.close`, `tls.set_timeouts` (each limit is for a whole
`read` or `write`).

## What to know before relying on it

- It has had no review by anyone but its author.
- The fields of `tls.Conn` and `tls.Identity` are private to `std.tls`: a program that reads or writes them,
  builds one with a struct literal or derives for them does not compile (`field 'ssl' of tls.Conn is private to
  std.tls`). This holds for every standard-library struct that owns a raw pointer.
- Security fixes are OpenSSL's: keep the system updated.
- Revocation (CRL, OCSP) is not checked.

Tests: `tests/tls.sh` (certificates made on the spot; `curl`, `openssl s_server`, a hostile peer and, for `fetch`, a
redirecting server with its own DNS as the other end).
