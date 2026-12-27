# TLS in the standard library: plan

What writing it in Yerux would take, and the primitives that exist so far: [DESIGN-TLS.md](DESIGN-TLS.md).

The first phase exists: `std.tls` and `std.https` on Linux x86-64 ([TLS.md](TLS.md)). `std.http.server` and
`std.websocket` still speak clear text, and a server that faces the internet is better behind a proxy that terminates TLS (Caddy, nginx, a cloud load balancer). That stays the
recommended setup until the plan below is done.

## Choice

| Option | For | Against |
| --- | --- | --- |
| Bind the system's TLS library (OpenSSL `libssl.so.3`, SChannel on Windows) through `extern` ([FFI.md](FFI.md)) | audited code, security updates come with the system, small std module | a run-time dependency, one binding per platform |
| Write TLS 1.3 in Yerux | no dependency | no bit operators, no constant-time guarantees, no AES or carry-less multiply: not safe to ship |
| Ship a native library inside the toolchain | same behaviour everywhere | the toolchain would have to publish its security fixes |

Take the first, for Linux, and keep it out of programs that do not ask for it.

## Shape

```
import std.tls

let identity = tls.identity_from_files("cert.pem", "key.pem")?
server.serve_tls(listener, handler, cfg, identity, stop)
var conn = tls.connect(addr, "example.org")?     // verifies the chain and the name
```

`std.tls` is a module of its own: only a program that imports it links `libssl`, so every other program stays free
of the dependency and `yerux build` keeps working without OpenSSL installed.

## Steps

1. A connection trait in `std.net` (`read_into`, `write`, read and write timeouts), implemented by `TcpStream`.
   `serve_connection`, `server.Stream` and `websocket.Socket` take it instead of `TcpStream`. No behaviour change;
   this is the larger part of the work.
2. `std.tls` over OpenSSL: context from PEM files, server and client handshake, the trait above, ALPN `http/1.1`.
   TLS 1.2 as the minimum, the library's default ciphers, certificate and host name verification on in the client,
   with no way to turn it off by accident. Handshake bounded by `read_timeout_ms`.
3. `server.serve_tls`, `server.Request.secure`, `Secure` cookies and `wss://` follow from it.
4. Tests with a throwaway certificate authority made at test time: a good chain, an expired one, the wrong name, a
   client that stalls in the handshake.

## Open questions

- Both native backends import shared libraries eagerly: check that a missing `libssl` fails with a clear message.
- Certificate reload without a restart (new context, old connections finish on the old one).
- Windows (SChannel) and AArch64 come after Linux x86-64.
- HTTP/2 only makes sense after this (browsers use it over TLS alone) and needs HPACK and stream multiplexing, which
  the thread-per-connection server does not offer. Not planned.
