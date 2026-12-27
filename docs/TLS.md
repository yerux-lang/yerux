# TLS: `std.tls` and `std.https` (experimental, Linux x86-64)

TLS comes from the system's OpenSSL 3 (`libssl.so.3`, `libcrypto.so.3`). Only a program that imports one of these
modules depends on it; if the library is missing the program does not start and the loader names it. Not available on
Windows, macOS or AArch64 yet.

## Client

```
import std.https
import std.net
import std.tls

let address = net.address("93.184.216.34", 443)?      // numeric: there is no name lookup
let answer = https.get(address, "example.org", "/", List<(String, String)>.new())?
print(answer.status)
```

The certificate chain and the name are **always** verified, and nothing turns that off. The name is the `host`
argument (without its port); a numeric address is matched against the certificate's IP addresses. To trust a private
authority, set `cfg.ca_file` to its PEM file and call `https.request(address, host, method, path, headers, body,
cfg)`: then only that file is trusted. The system store follows OpenSSL's rules, including the `SSL_CERT_FILE` and
`SSL_CERT_DIR` environment variables.

The answer is a `std.http.Response`. Chunked bodies are decoded; a body without a length must end with the server's
TLS close notice, so a cut connection is an error and never a shorter answer. Redirects are not followed.

## Server

```
import std.http.server as server
import std.https

let listener = net.listen(net.address("0.0.0.0", 8443)?)?
let summary = https.serve(listener, "cert.pem", "key.pem", Shared.new(app), server.config(), stop)?
```

The handler, `Config` and `Stop` are those of `std.http.server`. `cert.pem` holds the server's certificate followed
by the intermediates; the key must not be encrypted. Files that cannot be used are an error before any connection is
accepted. Each worker loads them when it starts, so a renewed certificate needs a restart.

| Limit | Value |
|---|---|
| Protocol | TLS 1.2 and 1.3; no compression, no renegotiation; OpenSSL's default ciphers |
| Handshake | `read_timeout_ms` as a whole, in a worker (a silent peer holds one that long) |
| Request | the `Config` limits of `std.http.server`; `read_timeout_ms` for the whole request (408) |
| Response sent by the server | `write_timeout_ms` per socket write |
| Client | `cfg.timeout_ms` (10 s) to connect and handshake, 60 s and 10 MiB for the answer, 64 KiB of headers |

Not available over TLS yet: streaming responses and WebSocket (501), static TLS session reuse across workers, ALPN,
client certificates.

## Connections

`std.tls` is usable without HTTP: `tls.connect`, `tls.connect_with`, `tls.identity`, `tls.accept`, `tls.read`
(an empty String is the peer's clean close), `tls.write`, `tls.close`, `tls.set_timeouts`.

## What to know before relying on it

- It has had no review by anyone but its author.
- The fields of `tls.Conn` and `tls.Identity` are private to `std.tls`: a program that reads or writes them,
  builds one with a struct literal or derives for them does not compile (`field 'ssl' of tls.Conn is private to
  std.tls`). This holds for every standard-library struct that owns a raw pointer.
- Security fixes are OpenSSL's: keep the system updated.
- Names are not resolved, and revocation (CRL, OCSP) is not checked.

Tests: `tests/tls.sh` (certificates made on the spot; `curl`, `openssl s_server` and a hostile peer as the other end).
