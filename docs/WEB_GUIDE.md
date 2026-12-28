# Building a web application

A step by step guide with what the standard library has today: `std.http.server`, `derive FromForm`, server-side
sessions, middleware, typed tables, `std.config`, `std.log`, `sync.select`, `std.json` and `std.crypto`. Every `yerux` block below is
compiled, and run unless marked otherwise, by `tests/doctests.sh`. The finished application that puts the pieces
together is [`examples/real/panel/`](../examples/real/panel/README.md).
For larger examples built on the same library, see [Yoke](https://github.com/yerux-lang/yoke), [Yawl](https://github.com/yerux-lang/yawl) and [Yurt](https://github.com/yerux-lang/yurt).

1. [A handler and its routes](#1-a-handler-and-its-routes)
2. [Forms](#2-forms)
3. [Sessions and sign-in](#3-sessions-and-sign-in)
4. [Middleware](#4-middleware)
5. [Storage](#5-storage)
6. [Configuration and logging](#6-configuration-and-logging)
7. [Background work](#7-background-work)
8. [Tests](#8-tests)
9. [Serving](#9-serving)
10. [A JSON API with bearer tokens](#10-a-json-api-with-bearer-tokens)

## 1. A handler and its routes

A type that implements `server.Handler` answers requests. A router maps a method and a pattern to a number of your
choice; `unrouted` is the standard 404 or 405. `server.test_client` runs the handler on the text of one request,
without a socket, which is how most of this guide shows its results.

```yerux
import std.http.server

struct App {}

impl server.Handler for App {
  fn handle(view self, req: view server.Request) -> server.Response {
    var routes = server.router()
    routes.add("GET", "/health", 1)
    routes.add("GET", "/hello/:name", 2)
    let routed = routes.route(req)
    match routed {
      server.Routed.Found(found) => {
        if found.id == 1 { return server.text(200, "ok") }
        let name = match server.param(found, "name") { Some(value) => { move value } None => { String.new() } }
        return server.text(200, "hello {name}")
      }
      _ => { return server.unrouted(routed) }
    }
  }
}

fn get(client: view server.TestClient<App>, path: view String) {
  match client.request("GET {path} HTTP/1.1\r\nHost: local\r\n\r\n") {
    Ok(answer) => { print("{path}: {answer.status} {answer.body.trim()}") }
    Err(problem) => { print(problem) }
  }
}

fn main() {
  let client = server.test_client(App {})
  get(client, "/health")
  get(client, "/hello/ada")
  get(client, "/missing")
}
```

```output
/health: 200 ok
/hello/ada: 200 hello ada
/missing: 404 no such route
```

`server.Routes<K>` does the same with a value of your own enum instead of a number: `r.on("GET", "/health",
Page.Health)`, then `r.find(req)` gives the matched page or the 404/405 answer to return, and the `match` over the
pages is checked.

A handler is shared by all the workers, so `handle` takes `view self`. State that changes lives in a `Locked`,
`Mutex` or `Atomic` field. See [NET.md](NET.md#stdhttpserver) for the parser limits and the rest of the API.

## 2. Forms

`server.form_urlencoded(req)` decodes a posted form into pairs. `derive FromForm for T` writes the mapping from
those pairs to a struct and reports every bad field at once. The rules of your domain stay ordinary code.

```yerux
import std.validation

struct Signup { email: String, age: Int, newsletter: Option<Bool> }
derive FromForm for Signup

fn bind(pairs: view List<(String, String)>) {
  let form = match Signup.from_form(pairs) {
    Ok(value) => { move value }
    Err(problems) => { print("422 {problems}"); return }
  }
  var problems = validation.new()
  if form.age < 13 { validation.add(problems, "age", "must be at least 13") }
  if !validation.is_empty(problems) { print("422 {problems}"); return }
  print("201 {form.email}")
}

fn main() {
  var good = List<(String, String)>.new()
  good.push(("email", "ada@example.com"))
  good.push(("age", "36"))
  bind(good)

  var bad = List<(String, String)>.new()
  bad.push(("age", "old"))
  bad.push(("admin", "true"))
  bind(bad)
}
```

```output
201 ada@example.com
422 admin: unknown field; email: is required; age: must be an integer
```

A query string binds the same way: `T.from_form` takes the pairs of `server.query_pairs(req)`.

Unknown and duplicate names are refused, a plain field is required and an `Option` field may be missing. The full
rules are in [REQUEST_BINDING.md](REQUEST_BINDING.md).

## 3. Sessions and sign-in

`server.session_store(key, server.session_config())` keeps sessions in memory. The cookie carries only a signed id;
the values stay in the server. The key is a secret of at least 32 bytes that comes from the configuration, never
from the source.

```yerux
import std.http.server

struct App { sessions: server.SessionStore }

impl server.Handler for App {
  fn handle(view self, req: view server.Request) -> server.Response {
    if req.path.eq("/login") {
      // check the password here
      var answer = server.text(200, "welcome")
      match self.sessions.create(answer) {
        Some(id) => { let _ = self.sessions.set(id, "user", "ada") }
        None => { return server.text(503, "try again later") }
      }
      return answer
    }
    let id = match self.sessions.id(req) {
      Some(value) => { move value }
      None => { return server.text(401, "sign in required") }
    }
    if req.path.eq("/logout") {
      var answer = server.text(200, "bye")
      self.sessions.destroy(id, answer)
      return answer
    }
    let user = match self.sessions.get(id, "user") { Some(value) => { move value } None => { String.new() } }
    return server.text(200, "signed in as {user}")
  }
}

// sends `path` with a cookie, prints the answer and returns the cookie it sets
fn visit(client: view server.TestClient<App>, path: view String, cookie: view String) -> String {
  var set = String.new()
  match client.request("GET {path} HTTP/1.1\r\nHost: local\r\nCookie: {cookie}\r\n\r\n") {
    Ok(answer) => {
      print("{path}: {answer.status} {answer.body}")
      for i in 0..answer.headers.len() {
        if answer.headers.at(i).0.eq("Set-Cookie") {
          let parts = answer.headers.at(i).1.split(";")
          set = String.from(parts.at(0))
        }
      }
    }
    Err(problem) => { print(problem) }
  }
  return move set
}

fn main() {
  let sessions = match server.session_store("example-only-key-of-32-bytes-or-more", server.session_config()) {
    Ok(value) => { move value }
    Err(problem) => { print(problem); return }
  }
  let client = server.test_client(App { sessions: move sessions })
  let _ = visit(client, "/", "")
  let cookie = visit(client, "/login", "")
  let _ = visit(client, "/", cookie)
  let _ = visit(client, "/logout", cookie)
  let _ = visit(client, "/", cookie)
}
```

```output
/: 401 sign in required
/login: 200 welcome
/: 200 signed in as ada
/logout: 200 bye
/: 401 sign in required
```

Three rules to keep:

- Give a new id at sign-in. If the request already has a session, `rotate` it (or `destroy` it and `create` one).
- A post that changes something should carry a token that another site can not read, in a header or a form field.
  `hash.hmac_sha256(key, "csrf:{id}")` ties it to the session without storing it; the panel does this in
  [`app.yx`](../examples/real/panel/app.yx).
- The cookie is `HttpOnly; SameSite=Lax; Secure`. `Secure` means HTTPS (browsers also accept `localhost`).

Each store call is atomic; a read followed by a write is not.

## 4. Middleware

A middleware is a generic struct that wraps a handler and is itself a handler. It sees the request before the
inner handler and the response after it. Nest as many as you need.

```yerux
import std.http.server
import std.log

struct Hello {}
impl server.Handler for Hello {
  fn handle(view self, req: view server.Request) -> server.Response { return server.text(200, "hello") }
}

struct Logging<H> { next: H, logger: log.Logger }
impl<H: server.Handler> server.Handler for Logging<H> {
  fn handle(view self, req: view server.Request) -> server.Response {
    let answer = self.next.handle(req)
    self.logger.info("{req.method} {req.path} {answer.status}")
    return answer
  }
}

struct SecurityHeaders<H> { next: H }
impl<H: server.Handler> server.Handler for SecurityHeaders<H> {
  fn handle(view self, req: view server.Request) -> server.Response {
    var answer = self.next.handle(req)
    server.add_header(answer, "Cache-Control", "no-store")
    server.add_header(answer, "X-Content-Type-Options", "nosniff")
    return answer
  }
}

fn main() {
  let logger = match log.configured("info", "stdout") {
    Ok(value) => { move value }
    Err(problem) => { print(problem); return }
  }
  let app = Logging { next: SecurityHeaders { next: Hello {} }, logger: move logger }
  let client = server.test_client(move app)
  match client.request("GET / HTTP/1.1\r\nHost: local\r\n\r\n") {
    Ok(answer) => { print("headers: {answer.headers.len()}") }
    Err(problem) => { print(problem) }
  }
}
```

```output
[INFO] GET / 200
headers: 3
```

Two handlers that need the same state (a middleware that checks the session, and the application that creates it)
each hold a `Shared<T>` of it, cloned before they are built.

## 5. Storage

The standard library includes `std.sql` (an embedded SQL database in one file, no outside library) and `std.sqlite`
(SQLite files through the system library; not available on Windows; see [STDLIB_SQL.md](STDLIB_SQL.md) and
[STDLIB_SQLITE.md](STDLIB_SQLITE.md)). A typed table in memory is a few lines, and keeping it in its own module gives
the rest of the application one place to change when the storage does. `repo.yx`:

```yerux file=repo.yx
pub trait Entity {
  fn key(view self) -> Int
  fn set_key(mut self, key: Int)
}

pub struct Table<T> { rows: List<T>, last: Int }

pub fn table<T: Entity>() -> Table<T> {
  return Table<T> { rows: List<T>.new(), last: 0 }
}

impl<T: Entity> Table<T> {
  // stores `row` under a new id, which is returned
  fn insert(mut self, row: T) -> Int {
    self.last = self.last + 1
    row.set_key(self.last)
    self.rows.push(move row)
    return self.last
  }

  fn position(view self, id: Int) -> Int {
    for i in 0..self.rows.len() {
      if self.rows.at(i).key() == id { return i }
    }
    return -1
  }

  fn delete(mut self, id: Int) -> Bool {
    let at = self.position(id)
    if at < 0 { return false }
    self.rows.remove(at)
    return true
  }
}
```

The application declares its rows and shares the table between the workers behind a `Locked`:

```yerux
import repo

struct Note { id: Int, title: String }

impl repo.Entity for Note {
  fn key(view self) -> Int { return self.id }
  fn set_key(mut self, key: Int) { self.id = key }
}

fn main() {
  let notes = Locked.new(repo.table<Note>())
  let first = notes.with(|t| { return t.insert(Note { id: 0, title: String.from("ship") }) })
  let second = notes.with(|t| { return t.insert(Note { id: 0, title: String.from("rest") }) })
  print("{first} {second}")
  print(notes.with(|t| { return t.delete(first) }))
  let titles = notes.with(|t| {
    var out = String.new()
    for i in 0..t.rows.len() { out.push_str(t.rows.at(i).title) }
    return move out
  })
  print(titles)
}
```

```output
1 2
true
rest
```

Inside `with` the lock is held: the closure may not wait, take another lock or read from a channel, and the checker
rejects it if it tries. Copy out what you need and answer outside. To keep data across restarts, see
[`std.kv`](STDLIB_KV.md) or write files with `std.fs`.

## 6. Configuration and logging

`derive FromConfig for T` binds a TOML table to a struct. With a prefix, `PREFIX_FIELD` environment variables
override the file: `APP_PORT` for `port` below.

```yerux
import std.config
import std.fs
import std.log

struct Settings { port: Int, log_level: String, workers: Option<Int> }
derive FromConfig for Settings

fn main() {
  let _ = fs.create_dir_all("target")
  match fs.write("target/web_guide.toml", "[server]\nport = 8080\nlog_level = \"info\"\n") {
    Ok(_) => {}
    Err(_) => { print("cannot write"); return }
  }
  let source = match config.load("target/web_guide.toml") {
    Ok(value) => { move value }
    Err(problem) => { print(problem); return }
  }
  let settings = match Settings.from_config(source, "server", "WEB_GUIDE") {
    Ok(value) => { move value }
    Err(problem) => { print(problem); return }
  }
  let workers = match settings.workers { Some(value) => { value } None => { 4 } }
  match log.configured(settings.log_level, "stdout") {
    Ok(logger) => { logger.info("port {settings.port}, {workers} workers") }
    Err(problem) => { print(problem) }
  }
}
```

```output
[INFO] port 8080, 4 workers
```

Secrets such as the session key belong in the environment, not in a file under version control. See
[STDLIB_IO.md](STDLIB_IO.md#stdconfig).

## 7. Background work

Work that should not delay an answer (an audit log, mail) goes through a channel to another thread.
`sync.select` waits on several channels of one type and returns the index of the one that had a value; it returns
`None` when all are closed and drained.

```yerux
import std.sync

fn collect(channels: view List<Receiver<String>>) -> Int {
  var seen = 0
  while true {
    let (from, line) = match sync.select(channels) {
      Some(event) => { move event }
      None => { break }
    }
    print("{from}: {line}")
    seen = seen + 1
  }
  return seen
}

fn main() {
  let (access, access_log) = Sender<String>.unbounded()
  let (security, security_log) = Sender<String>.unbounded()
  var channels = List<Receiver<String>>.new()
  channels.push(move access_log)
  channels.push(move security_log)
  scope {
    let worker = spawn move { return collect(channels) }
    let _ = access.send("GET /health 200")
    access.close()
    let _ = security.send("failed sign-in")
    security.close()
    match worker.join() {
      Ok(seen) => { print("{seen} events") }
      Err(_) => { print("the worker panicked") }
    }
  }
}
```

The two events can arrive in either order, so this block has no fixed output. A handler keeps the `Sender`; `send`
on an unbounded channel does not wait. [STDLIB_SYNC.md](STDLIB_SYNC.md#select-over-several-channels) and
[CONCURRENCY.md](CONCURRENCY.md) have the details.

## 8. Tests

`yerux test` runs the `test` blocks of a file. Go through `test_client` for routes, sessions and forms: it parses
the request exactly as the server does, so a wrong `Content-Length` or a missing `Host` fails the test too.

```yerux test
import std.http.server
import std.validation

struct Item { name: String }
derive FromForm for Item

struct App {}
impl server.Handler for App {
  fn handle(view self, req: view server.Request) -> server.Response {
    let pairs = match server.form_urlencoded(req) {
      Ok(value) => { move value }
      Err(problem) => { return server.text(415, problem) }
    }
    match Item.from_form(pairs) {
      Ok(item) => { return server.text(201, item.name) }
      Err(problems) => { return server.text(422, validation.display(problems)) }
    }
  }
}

fn post(client: view server.TestClient<App>, form: view String) -> server.Response {
  let raw = "POST / HTTP/1.1\r\nHost: local\r\nContent-Type: application/x-www-form-urlencoded\r\nContent-Length: {form.len()}\r\n\r\n{form}"
  match client.request(raw) {
    Ok(answer) => { return move answer }
    Err(problem) => { panic(problem) }
  }
}

test "a form creates an item" {
  let client = server.test_client(App {})
  let answer = post(client, "name=tea")
  assert(answer.status == 201)
  assert(answer.body.eq("tea"))
}

test "a missing field is refused" {
  let client = server.test_client(App {})
  let answer = post(client, "")
  assert(answer.status == 422)
  assert(answer.body.eq("name: is required"))
}
```

For a test over a real socket, listen on port 0, ask `net.listener_local_addr` for the port, and set
`max_connections` so that `serve` returns by itself. [`tests.yx`](../examples/real/panel/tests.yx) of the panel
does both kinds.

## 9. Serving

`serve` accepts connections and deals them to worker threads. Each request goes to the same `handle`.

```yerux check
import std.env
import std.http.server
import std.net

struct App {}
impl server.Handler for App {
  fn handle(view self, req: view server.Request) -> server.Response { return server.text(200, "hello") }
}

fn main() {
  var port = 8080
  match env.get("PORT") {
    Some(value) => { if !value.parse_int(port) { print("PORT must be a number"); env.exit(2) } }
    None => {}
  }
  let address = match net.address("127.0.0.1", port) {
    Ok(value) => { move value }
    Err(_) => { print("bad port"); return }
  }
  let listener = match net.listen(address) {
    Ok(value) => { move value }
    Err(problem) => { print(problem.message); return }
  }
  let _ = server.serve(listener, Shared.new(App {}), server.config(), server.stop_handle())
}
```

Before exposing it:

- The examples use plain HTTP: listen on `127.0.0.1` behind a proxy that terminates TLS, or serve them with
  `std.https` (experimental, Linux x86-64; see [TLS.md](TLS.md)).
- A panic in a handler ends its worker thread. Return an error answer instead.
- Store passwords with `crypto.hash_password` and check them with `crypto.verify_password`; compare tokens and
  signatures with `crypto.constant_time_eq`, and make secrets with `crypto.random_hex` (not `std.rand`). The panel's
  password hash is older than `std.crypto` and is an example only.
- `cfg.max_body` bounds every request and `cfg.limit_body(method, pattern, bytes)` changes it for one route.
- `cfg.spool_bodies(dir, over)` writes large bodies to files instead of holding them in memory ([NET.md](NET.md#large-bodies)).
- Sessions and the tables above live in one process and are lost on restart.

## 10. A JSON API with bearer tokens

An API for programs has no cookies: the client sends `Authorization: Bearer <token>` with each request.
`server.bearer_token` reads it and `server.bearer_required` is the 401. `json.record()` writes an answer and
`json.get_str` (and `get_int`, `get_bool`, `get_float`) reads a body. With `cfg.json_errors` the answers the server
makes itself, such as 413, are `{"error": ..}` too.

```yerux
import std.crypto
import std.http.server
import std.json

struct App { token: String }

impl server.Handler for App {
  fn handle(view self, req: view server.Request) -> server.Response {
    let sent = match server.bearer_token(req) {
      Some(value) => { move value }
      None => { return server.bearer_required("sign in first") }
    }
    if !crypto.constant_time_eq(sent, self.token) { return server.bearer_required("unknown token") }
    let body = match json.parse(req.body) {
      Ok(value) => { move value }
      Err(problem) => { return server.json_error(400, "{problem}") }
    }
    let name = match json.get_str(body, "name") {
      Some(value) => { move value }
      None => { return server.json_error(422, "name is required") }
    }
    var answer = json.record()
    answer.put_str("created", name)
    return server.json(201, answer.to_json())
  }
}

fn post(client: view server.TestClient<App>, authorization: view String, body: view String) {
  let raw = "POST /items HTTP/1.1\r\nHost: local\r\nAuthorization: {authorization}\r\nContent-Length: {body.len()}\r\n\r\n{body}"
  match client.request(raw) {
    Ok(answer) => { print("{answer.status} {answer.body}") }
    Err(problem) => { print(problem) }
  }
}

fn main() {
  var cfg = server.config()
  cfg.max_body = 64
  cfg.json_errors = true
  // a real token comes from `crypto.random_hex(32)`, or is signed and expires as in the example below
  let client = server.test_client_with(App { token: String.from("example-token") }, cfg)
  post(client, "Bearer other", "{{}}")
  post(client, "Bearer example-token", "{{\"name\": \"tea\"}}")
  post(client, "Bearer example-token", "{{}}")
  post(client, "Bearer example-token", String.from("x").repeat(100))
}
```

```output
401 {"error":"unknown token"}
201 {"created":"tea"}
422 {"error":"name is required"}
413 {"error":"request body too large"}
```

[`examples/37_bearer_json_api.yx`](../examples/37_bearer_json_api.yx) adds sign-in with a password and tokens that
are signed and expire; [`docshare`](../examples/real/docshare/README.md) adds pages, uploads and revocation.

## Where the rough edges are

Server-sent events (`Handler.stream`) and compressed answers (`server.gzip_response`) are in
[NET.md](NET.md#streaming-answers-and-compression). For two-way messages, `Handler.upgrades` and `upgraded` take WebSocket connections
([STDLIB.md](STDLIB.md#stdwebsocket)).
Uploads (`server.multipart`) and static files (`server.static_file`) are in `std.http.server`;
[`examples/real/docshare`](../examples/real/docshare/README.md) uses both
([351](FRICTION.md#351-examplesrealdocshare-an-api-with-tokens-uploads-and-static-files-and-what-is-missing)).

The [friction log](FRICTION.md) records what building these pieces ran into:
[339](FRICTION.md#339-added-derive-fromform-and-derive-fromconfig) (the binding derives),
[340](FRICTION.md#340-added-server-side-sessions-in-stdhttpserver) (sessions),
[341](FRICTION.md#341-added-syncselect-over-any-number-of-channels) (`select`),
[342](FRICTION.md#342-fixed-a-method-called-remove-or-pop-without-a-result-could-not-be-a-statement) (methods named
`remove` and `pop`), [343](FRICTION.md#343-added-examplesrealpanel-and-what-it-found) (the panel),
[352](FRICTION.md#352-the-gaps-of-351-closed-in-the-library-and-the-compiler) (`std.crypto`, uploads, routes) and
[354](FRICTION.md#354-json-helpers-a-typed-query-bearer-tokens-and-json-errors) (JSON and bearer helpers).
