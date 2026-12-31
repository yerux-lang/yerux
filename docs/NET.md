# std.net

`std.net` provides blocking TCP sockets over raw Linux system calls on the x86-64
and AArch64 native backends. Import it
with `import std.net`. Its `IoError` is `std.io.IoError`.

Build an AArch64 Linux executable with `yerux build app.yx --target aarch64`.
With `qemu-aarch64` on `PATH`, `python3 tests/a64_emu.py --network` checks
real loopback sockets, including IPv4 and IPv6 addresses and TCP timeouts,
against the same golden files used by the x86-64 suite. The worker-based
network fixtures run on native and x86-64.

`address(ip, port)` accepts numeric IPv4 dotted quads and IPv6 hexadecimal
groups, including `::1` and compressed forms. `resolve(name, port)` reads the
first `nameserver` in `/etc/resolv.conf` and queries A and AAAA records;
`resolve_timeout` sets a positive per-query timeout (1..60000 ms). Names must
use printable ASCII labels; internationalized names must be converted to their
ASCII form by the caller. `resolve_at` sends the same queries to an explicit
numeric resolver address, useful for private resolvers and local tests. DNS
uses UDP only and reports a truncated answer as an error.

`udp_bind(addr)` creates an owned UDP socket and reserves its local address exclusively.
`udp_send_to` sends one complete
datagram, and `udp_recv_from(socket, limit)` returns the bytes and sender
address. The receive limit is 1..65507 bytes; a larger datagram is truncated
by the system. Windows has no UDP or DNS yet: `udp_bind` returns an error that says so. UDP reads and writes default to five seconds.
`set_udp_read_timeout` and `set_udp_write_timeout` use milliseconds; zero
removes the library timeout. Every operation returns a
`Result` with `io.IoError`, and dropping `UdpSocket` closes it. Use
`close_udp(move socket)` when the close result matters.

## Unix-domain sockets

`unix_listen(path)` and `unix_connect(path)` use a filesystem socket path and return
`UnixListener` and `UnixStream`. `unix_accept`, `unix_read`, `unix_wait_readable`, `unix_write`,
`close_unix_listener` and `close_unix_stream` handle the accepted streams and
their ownership. `unix_accept_stream` accepts a connection as a `TcpStream`, for code written for one (std.websocket,
`server.serve_unix`), and `set_unix_accept_timeout` bounds the wait for it. Paths must contain 1..103 bytes and no NUL; that shared limit
fits Linux and macOS path fields. The socket file uses the process umask, and
the parent directory must allow creation and traversal. Closing a listener does
not remove its path; call `std.fs.remove_file` after closing it. Socket
descriptors and accepted streams are close-on-exec, and not inheritable on Windows.

On Windows these are the `AF_UNIX` stream sockets of Winsock, which need Windows 10
1803 or Windows Server 2019 or newer; on an older system both creation functions
return an error. The socket file is removed with `std.fs.remove_file` there too.
The local round trip is `tests/std_net_unix.yx`.

The local DNS test runs a tiny resolver on an ephemeral loopback UDP port,
answers both record types, and never contacts a public server:
`tests/std_net_udp_dns.yx`.
`listen(addr)` (with a backlog of up to 4096, as far as the system allows),
`accept(listener)`, `connect(addr)`, `read(stream, limit)`, `write(stream,
data)`, `close_stream` and `close_listener` report failures as `Result`
values. Reads return at most `limit` bytes; empty data denotes EOF.
`read_into(stream, buf)`
takes a mutable byte slice (or array/List), returns the number of bytes read,
and caps a read at 1 MiB. Use it for binary input or text spanning TCP reads.
`write(stream, data)` and `write_bytes(stream, data)` send all the bytes or
return an error. `write_bytes` takes a read-only byte slice. Interrupted reads
and writes are retried, and broken socket writes are reported as errors
without raising SIGPIPE.

`read_exact(stream, count)` loops until it has exactly `count` bytes (0..1 MiB), returning `UnexpectedEof` if the peer closes early. `read_until(stream, delimiter, limit)` returns through the first nonempty delimiter, inclusive, and rejects input that exceeds `limit` (0..1 MiB). It buffers bytes received after the delimiter for later `read_exact` or `read_until` calls. These methods take `mut TcpStream` because they maintain that buffer. They are intended for byte-oriented protocol framing; use the complete-reader methods consistently once a stream has buffered data, since the lower-level `read` and `read_into` perform one socket read and do not consume the internal buffer.

## Timeouts and addresses

`set_accept_timeout(listener, ms)` bounds how long `accept` waits (default 5000; on expiry it fails with a timeout error, code 110; 0 waits forever): a server uses a short one to notice a stop request.

`connect(addr)`, stream reads and writes, and `accept(listener)` default to
five seconds. Use `connect_timeout(addr, ms)` to change the connection timeout
for one attempt. The connected stream starts with the default read and write
timeouts. Use `set_read_timeout(stream, ms)` and `set_write_timeout(stream, ms)`
to change those independently. All three functions take milliseconds and
return `InvalidInput` for negative values. Zero removes the library timeout
and lets the OS govern the wait. Expired connections, reads and writes return
an `IoError` with code 110 (`ETIMEDOUT`).

The I/O timeout applies to each blocking kernel call. A write-all operation
can take longer if it makes partial progress, and a write that returns an
error may already have sent bytes.

`listener_local_addr(listener)` returns the bound address, including the
kernel-assigned port when binding to port 0. `local_addr(stream)` and
`peer_addr(stream)` return the two ends of a connected stream. Each returns
`Result<SocketAddr, io.IoError>`. IPv6 addresses are written out as eight
four-digit hexadecimal groups. `SocketAddr` contains only the numeric IP
and port, so it cannot represent an IPv6 scope ID.

```yerux
import std.net

fn main() {
  let loopback = net.address("127.0.0.1", 0).unwrap()
  let listener = net.listen(loopback).unwrap()
  let bound = net.listener_local_addr(listener).unwrap()
  let client = net.connect_timeout(bound, 1000).unwrap()
  let server = net.accept(listener).unwrap()
  let timeout = net.set_read_timeout(client, 250).unwrap()
  let peer = net.peer_addr(server).unwrap()
  print(peer.port)
}
```

## Socket ownership and close

TCP and UDP sockets, including accepted connections, are marked close-on-exec (or non-inheritable on Windows). A
child process therefore cannot keep a listener or connection alive after its owner exits. Other library descriptors
opened directly by `std.fs`, `std.io` and `std.process` also use close-on-exec flags; the SQL directory-sync handle
now does too.

The descriptor is private: `raw_fd()` gives its number, and a program can neither write it nor build a `TcpStream`
or `TcpListener` by hand (the same holds for `fs.File` and the handles of `std.process`).

`TcpStream` and `TcpListener` own their descriptors. When a live wrapper is
dropped, its destructor closes the descriptor. This applies to scope exit,
early returns, destruction of containers, and unwinding after a recoverable
worker panic. Moving a socket transfers responsibility for the descriptor to
the new owner.

Use `net.close_stream(move stream)` or `net.close_listener(move listener)` when
you need the result of `close(2)`. Both consume the socket and mark its
descriptor closed before making the syscall, so subsequent cleanup cannot
close it again, even if the syscall reports an error. Automatic close discards
that error. Treat the underlying descriptor as an implementation detail and
obtain owning sockets through `connect`, `listen` or `accept`.

`tests/net_drop.yx` checks descriptor counts via `/proc/self/fd`, including
descriptor reuse after a conditional move. The leak checker also verifies
the test's heap allocations.

# std.http.server

An HTTP/1.1 server for the standard library (`import std.http.server`; Experimental; Linux x86-64 native and the native
backend). `std.http` stays the small client; webkv (`examples/real/webkv`) is the reference application. The module
is one file, `stdlib/std/http_server.yx`, over `std.net`, threads and channels.

```
import std.http.server
struct App { hits: Atomic<Int> }
impl server.Handler for App {
  fn handle(view self, req: view server.Request) -> server.Response {
    self.hits.add(1)
    return server.text(200, "hello {req.path}\n")
  }
}
fn main() {
  let l = net.listen(net.address("127.0.0.1", 8080).unwrap()).unwrap()
  let _ = server.serve(l, Shared.new(App { hits: Atomic<Int>.new(0) }), server.config(), server.stop_handle())
}
```

| Item | What it is |
|---|---|
| `Handler` | trait with `handle(view self, req: view Request) -> Response`; the handler is shared by all workers (`Shared<H>`), so changing state lives in `Atomic`, `Locked` or `Mutex` fields |
| `Request` | `method`, `target`, `path` (percent-decoded), `raw_path`, `query`, `minor` (0 or 1), `headers`, `body`, `keep_alive`; `header(req, name)` and `query_param(req, name)` |
| `Response` | `status`, `headers`, `body`, `close`; built with `text`, `json`, `response(status, type, body)`, `empty(status)`, `add_header` |
| `router()`, `r.add(method, pattern, id)`, `r.route(req)` | patterns like `/kv/:key` and `/files/*rest`; a literal segment beats `:name`; `HEAD` uses the `GET` routes; the result is `Found(Match)` (`param(m, name) -> Option<String>`, `param_or(m, name, default) -> String`, `m.id`), `NotFound` or `MethodNotAllowed(allow)`; `unrouted` is the standard 404/405 answer |
| `query_pairs(req)`, `T.from_form(pairs)` | every query parameter, decoded; with `derive FromForm` (docs/REQUEST_BINDING.md) a query binds to a struct: `Option<Int>` fields for paging |
| `remote_addr(req) -> Option<String>` | the client's IP for requests served by `serve` (the proxy's, behind one); None in a test client. It is kept as a header named `:remote-addr`, which no client can send; skip names starting with `:` when forwarding headers |
| `bearer_token(req) -> Option<String>`, `bearer_required(message)` | the token of `Authorization: Bearer`, and the 401 with `WWW-Authenticate: Bearer`; compare tokens with `crypto.constant_time_eq` |
| `json_error(status, message)`, `cfg.json_errors = true` | an `{"error": ..}` answer; with the setting, the answers the server makes itself (400, 408, 413, 431, ..) are JSON too |
| `Routes<K>.new()`, `r.on(method, pattern, page)`, `r.find(req) -> Result<Hit<K>, Response>` | like `router()`, but a route names a value of your enum `K` (derive `Clone`): `match hit.page` is checked, `hit.params` is the `Match`, and `Err` is the 404/405 answer to return |
| `cfg.limit_body(method, pattern, bytes)` | another `max_body` for one route, applied while the request is read; `test_client_with(handler, cfg)` tests it |
| `cfg.spool_bodies(dir, over)`, `body_file(req)`, `body_size(req)` | bodies of more than `over` bytes go to a file instead of memory ([below](#large-bodies)) |
| `multipart(req, max_parts) -> Result<List<Part>, String>` | the parts of a `multipart/form-data` body: `name`, `filename` (never use it as a path), `content_type`, `data` (bytes, not necessarily text) |
| `static_file(req, root, relative) -> Response`, `content_type(name)` | a file under `root` with a type by extension and an `ETag` (`304` on `If-None-Match`); `..`, hidden names and symbolic links are `404`; a directory serves `index.html`; at most `MAX_STATIC_FILE` (16 MiB) |
| `config()` | `Config`: `workers` 4, `queue` 16, `max_head` 8192, `max_headers` 64, `max_uri` 2048, `max_body` 1 MiB, `read_timeout_ms` / `write_timeout_ms` / `idle_timeout_ms` 5000, `max_requests` 100 per connection, `max_connections` 0 (no limit) |
| `serve(listener, handler, cfg, stop)` | accept loop and worker pool; returns `Summary { connections, requests, per_worker }` when stopped |
| `stop_handle()`, `stop.request()`, `stop.share()` | ordered stop |
| `parse(buf, from, cfg)` | the pure parser behind it: `Need(expect_continue)`, `Done(Request, used)` or `Reject(status, message)`; no I/O, so it can be tested and fuzzed on byte strings |
| `url_decode(s, plus)` | returns `Some(String)` for valid percent-decoded UTF-8 and `None` for malformed escapes, NUL or invalid UTF-8; `plus` decodes literal `+` as a space |

`form_urlencoded(req)` checks for `application/x-www-form-urlencoded` (including optional parameters such as `charset`),
then returns decoded ordered key/value pairs or an error. It builds on `std.text.parse_urlencoded`; applications still map
the pairs into input structs (`derive FromForm for T` writes that mapping) and apply domain validation. See
[request binding](REQUEST_BINDING.md).

`cookie(req, name)` reads the first matching request cookie. `set_session_cookie(response, name, value)` adds a host-only
cookie with `Path=/; HttpOnly; SameSite=Lax`, rejecting unsafe bytes. This is a cookie transport helper, not a secure
session store (see server-side sessions below).
`set_signed_session_cookie` and `signed_session_cookie` helpers append and verify an HMAC-SHA-256 tag; pass a secret key
from a protected configuration source and rotate it deliberately. Cookie names are limited to 256 bytes and values to
4096 bytes. Signed values are limited to 4029 bytes to leave room for the 64-character tag. These helpers do not add
expiry, `Secure`, encryption, key rotation or replay protection. The pure `test_client(handler).request(raw)` parses
and dispatches exactly one complete request without binding a socket; it
returns `Err(String)` for malformed, incomplete or trailing input. See [`examples/34_http_sessions.yx`](../examples/34_http_sessions.yx)
and `tests/std_http_server_helpers.yx`.

#### Large bodies

A request body is read into memory before the handler runs. For uploads, ask for the large ones to go to a file as they
arrive:

```
var cfg = server.config()
cfg.limit_body("POST", "/api/files", 104857600)    // the whole body, as always: 413 beyond it
cfg.spool_bodies("/var/lib/app/incoming", 65536)   // more than this goes to a file
```

For such a request `req.body` is empty and `server.body_file(req)` names the file; `server.body_size(req)` is the length
wherever the body is. Read it in pieces with `fs.open` and `read_bytes`, or keep it with `fs.rename` (same file system)
before returning.

- The total limit is `max_body` / `limit_body`, for `Content-Length` and chunked bodies alike. Each worker takes one
  upload at a time, so the files use at most `workers` times the largest limit; renamed files are the application's.
- File names are `yerux-body-` and 32 random hex digits, never anything the client sent; a file is created new (never
  over an existing name or through a link), with mode 0600 where the system has permissions.
- The file is removed when the request is over: answered, refused, timed out, abandoned by the client or ended by a
  panic in the handler. A process that is killed leaves the files of the requests it had: clear `yerux-body-*` when the
  service starts, if no other process uses the directory.
- `cfg.spool_timeout_ms` (60 s) bounds the whole upload and `read_timeout_ms` each silence within it.
- If the file cannot be written (missing directory, full disk) the answer is 500 and the reason goes to standard error.
- `multipart` and `form_urlencoded` return an error for a body that is in a file, and a handler that reads `req.body`
  sees it empty: turn spooling on where the handlers are ready for it. `test_client_with(handler, cfg)` spools too.
- `serve_tls` of `std.https` does not spool: its bodies stay in memory, within the same limits.

**Bodies read in pieces.** A handler that returns `true` from `takes_body(req)` (asked when the head is in, with
`req.body` empty) answers in `receive_body(req, body: mut server.Body)` and reads the body as it arrives:

```yerux
fn takes_body(view self, req: view server.Request) -> Bool { return req.path.eq("/upload") }

fn receive_body(view self, req: view server.Request, body: mut server.Body) -> server.Response {
  while true {
    match body.read(65536) {
      Ok(piece) => {
        if piece.is_empty() { break }
        self.consume(piece)
      }
      Err(refused) => { return move refused }
    }
  }
  return server.text(200, "{body.received()} bytes\n")
}
```

- `read(limit)` returns 1 to `limit` bytes (at most 1 MiB), or "" once the body is complete; `done()` and `received()`
  say where it is. `Content-Length` and chunked bodies read the same way, with the same refusals as a buffered body.
- `max_body` and `limit_body` are still the limit of the whole body. `read_timeout_ms` bounds each silence of the
  client and `spool_timeout_ms` the whole of the waiting for it (the handler's own time does not count). An `Err` is
  the answer for that: 400, 408, 413 or 431. After one the connection is closed, whatever the handler answers.
- `Expect: 100-continue` gets its interim answer at the first `read` that needs it.
- A handler may answer before the end. If the rest has not arrived, the answer closes the connection (up to 256 KiB
  of it are read and dropped for half a second, so that the answer is not lost): it is never read as another request.
- `spool_bodies` does not apply. Not asked for CONNECT or a WebSocket handshake, and `streams` is not asked for a
  request taken this way. Over TLS (`std.https`) the body arrives whole first and is then handed out in pieces.
- `server.body_of(req)` makes a `Body` of a body in memory, to call `receive_body` directly.

**CONNECT.** With `cfg.allow_connect = true` a CONNECT request reaches `handle` (or `streams`): `req.target` is its
`host:port` (checked: a name, IPv4 or `[IPv6]`, port 1..65535), `req.path` is empty, and one with `Transfer-Encoding`
or a `Content-Length` other than 0 is refused (400). The server makes no tunnel: a 2xx goes without body and
`Content-Length`, and the connection is closed after any answer, so nothing sent behind the request is read as HTTP.

**Unix-domain sockets.** `server.serve_unix(listener, handler, cfg, stop)` is `serve` on a listener of
`net.unix_listen(path)`: the same parser, limits, keep-alive, streams, upgrades and stop. There is no `remote_addr`.
Whoever can open the socket file can connect (its permissions follow the umask and the directory's). The file is the
caller's: remove it with `fs.remove_file` when done, and remove one left by a killed process before listening again.
`std.https` serves TCP only.

**Server-side sessions.** `session_store(key, session_config())` returns a `SessionStore` to keep in the `Handler`:
the cookie carries only a signed id, and the values stay in the server's memory. `create(answer)` starts a session and
sets the cookie, `id(req)` returns the live session of a request, `get`/`set`/`unset` work on its string values,
`rotate(id, answer)` changes the id (do it at sign-in) and `destroy(id, answer)` signs out. `SessionConfig` sets
`cookie_name` (`sid`), `idle_ms` (30 minutes), `lifetime_ms` (12 hours), `max_sessions` (10000; `create` returns `None`
when full) and `secure` (true: `Secure` is added to the cookie). The key needs at least 32 bytes. Ids are
HMAC-SHA-256 of a counter and the clocks under that key, so they are only as secret as the key. Sessions are lost on
restart and are not shared between processes. Each call is atomic, a read followed by a write is not. See
[`examples/36_server_sessions.yx`](../examples/36_server_sessions.yx) and `tests/http_server_sessions.yx`.

**Parser.** Strict and bounded; nothing past the limits is read or kept. A request line is `METHOD SP target SP
HTTP/1.0|1.1` (an origin-form target, `*` for OPTIONS, or an absolute `http://` target; CONNECT is 501 unless `allow_connect`, other versions
505). Header fields: a token name, no space before the colon, no obsolete line folding, no control bytes, bare CR or
bare LF, at most `max_headers` of them and `max_head` bytes (431); HTTP/1.1 needs exactly one valid `Host`. Bodies:
`Content-Length` (digits only; repeated values must agree; over `max_body` is 413) or `Transfer-Encoding: chunked`
(chunk extensions ignored, trailers read and dropped, the decoded size counts against `max_body`); both together, or
any other coding, is refused (400 / 501), which closes the request-smuggling shapes. `Expect: 100-continue` gets its
interim answer before the body is read, any other expectation is 417. The parser returns 400 if the path or query
has malformed percent escapes, NUL or invalid UTF-8 after decoding. `Request.query` retains its raw spelling.
`query_param` decodes the first matching value and returns `None` for a missing or invalid value. The verdict
depends on the bytes regardless of where reads split them. The parser copies buffer ranges byte by byte.
`String.slice` could panic if a range in a body or a pipelined request ends inside a UTF-8 character.

**Connections.** Keep-alive follows the HTTP/1.1 default (`Connection: close` and HTTP/1.0 close after the answer);
`max_requests` bounds a connection; a keep-alive connection that sends nothing for `idle_timeout_ms` is closed
silently; a request that does not finish within `read_timeout_ms` of its first byte gets 408 (slow-loris bound);
writes time out after `write_timeout_ms`. A refused request is answered with its status and `Connection: close`.
Responses always carry `Content-Length` (not for 1xx, 204, 304), `Connection` and `Server`; a CR, LF or NUL in a
handler's header name or value is replaced by a blank, so a handler cannot split a response.

**Workers and stop.** `serve` spawns `workers` threads that take accepted connections from one queue (`queue` per
worker); the accept loop waits when it is full. A connection keeps its worker while it is open, so while
connections are waiting, a kept-alive one with no request under way is closed (after 100 ms of silence; one that
never sent anything, after 1 s) and answers carry `Connection: close`: idle browsers cannot hold the whole pool.
A stream or a WebSocket does keep its worker until it ends: count them in `workers`. `stop.request()` (from any thread) ends accepting within 100 ms; queued connections are
answered, requests in progress finish with `Connection: close`, idle keep-alive connections are closed, the workers are
joined and `serve` returns. A handler that panics loses its connection (the client gets no answer) and its worker thread,
which is replaced, so the pool keeps its size; a `Locked` it was holding stays poisoned, and later requests that need
it panic too.

**Framework example.** [`examples/33_web_middleware.yx`](../examples/33_web_middleware.yx) loads defaults from TOML,
lets `YERUX_WEB_PORT` and `YERUX_WEB_LOG` override them, validates the resolved configuration, and wraps a `Handler`
with access logging. Log levels filter events; 4xx responses are warnings and 5xx responses are errors. Its fixture is
[`examples/33_web_middleware.toml`](../examples/33_web_middleware.toml), and `tests/run_all.sh '^33_web_middleware$'`
checks the example on native, native, and ASan.

**Tests.** `tests/http_server/parse.yx` (13 `yerux test` cases: acceptance, every refusal with its status, limits,
smuggling shapes, prefixes of requests, routing, responses; native and native), `tests/http_server_loopback.yx` (the
`std.http` client and raw sockets against a live server: keep-alive, pipelining, chunked bodies, 100-continue, hostile
requests, 408, idle close, `max_requests`, a stop with a request in flight; golden output on native, native and ASan) and
`tests/http_server_fuzz.yx` (seeded mutations of valid requests, one piece and fragmented, then a sample over a real
socket; `tests/http_server.sh` runs a 15000-input pass in `run_all`). Measured: a 200000-input run (seed 99) judged
1172197 fragments and 8831 live-server exchanges with 0 invariant violations, 0 verdicts that changed with more bytes and 0 answers that differ from the parser's verdict. The fuzzer found one real bug
in the first version (the `String.slice` panic above) and one design flaw (a too-large head and a malformed request line
were refused differently depending on how the bytes were split).

## Stopping on SIGINT and SIGTERM

`stop.on_signals()`, called before `serve` and before starting any thread, makes the `Stop` also answer Ctrl-C and
`kill`: the requests under way are answered and `serve` returns. A second signal ends the program. Linux only; an
error elsewhere. Details: [STDLIB_SIGNAL.md](STDLIB_SIGNAL.md).

## Streaming answers and compression

A handler that returns `true` from `streams(req)` answers that request in `stream(req, out: mut server.Stream)`
instead of `handle`. `out.start(status, content_type)` sends the head, `out.send(data)` a piece of the body and
`out.event(name, data)` one server-sent event; each returns `false` when the client has gone. `out.open()` is
`false` after a failed write or once the server is stopping, so a loop of events ends on it. The connection
closes when `stream` returns (no chunked encoding), and the worker that runs it serves nothing else meanwhile:
`cfg.workers` bounds the number of open streams.

```yerux
fn streams(view self, req: view server.Request) -> Bool { return req.path.eq("/events") }

fn stream(view self, req: view server.Request, out: mut server.Stream) {
  if !out.start(200, "text/event-stream") { return }
  for i in 0..10 {
    if !out.open() || !out.event("tick", "{i}") { return }
  }
}
```

The head of a stream carries only Content-Type, `Cache-Control: no-cache` and what the server needs: headers that
`handle` puts on its answers are not added on their own. `out.add_header(name, value)` before `start` adds one, and
`out.start_with(status, content_type, headers)` takes a list of them. Both refuse a name that is not a token, a value
with CR, LF, NUL or another control byte (tab is fine) and the fields the server writes itself; `add_header` then adds
nothing and `start_with` sends nothing, and each returns `false`. A `Cache-Control` replaces the default. A wrapper
around another handler can add its security headers to `out` and pass it on:

```yerux
fn stream(view self, req: view server.Request, out: mut server.Stream) {
  let _added = out.add_header("X-Content-Type-Options", "nosniff")
  self.inner.stream(req, out)
}
```

`server.gzip_response(req, answer)` compresses the body of an answer when the request accepts gzip, the body is
text, JSON, JavaScript or XML of 256 bytes or more and has no `Content-Encoding`. Call it at the end of
`handle`. Do not use it on answers that echo a secret next to text the requester chose (BREACH).
