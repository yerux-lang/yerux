# Yawl

Yawl is a typed HTTP router over `std.http.server`. It builds its route table once and shares it with workers.

## Installation

Use a Yerux build containing `shared fn`, cross-module `?` conversions and the streaming HTTP API (all
available at upstream revision `c6fa8d8`; 2.0.0-rc3 predates these features). Clone Yawl beside your app,
add this path dependency and run `yerux lock`.

```toml
[dependencies]
yawl = { path = "../yawl" }
```

```yerux
import yawl

struct Site {}

fn hello(site: view Site, req: mut yawl.Request) -> Result<yawl.Response, yawl.Rejection> {
  return Ok(yawl.text("Hello, {req.param("name")?}!"))
}

fn main() {
  var router = yawl.router<Site>()
  router.get("/hello/:name", hello)
  let _ = yawl.serve(yawl.app(Site {}, move router), 3000)
}
```

## API reference

| HTTP feature | Yawl API |
|---|---|
| `Router::new().route("/x", get(h))` | `var r = yawl.router<S>()`, `r.get("/x", h)`, `post`, `put`, `patch`, `delete`, `r.route(method, ..)` |
| `/users/{id}`, `{*rest}` | `/users/:id`, `*rest` (a brace in a string would have to be doubled) |
| `nest`, `merge`, `fallback` | the same names |
| `.with_state(s)` | `yawl.app(s, move r)`; handlers receive `view S`; what changes lives in `Locked` or `Atomic` fields |
| `Path`, `Query`, `Json`, `Form`, `Multipart` | `req.param` / `param_int`, `req.query_param` / `req.query`, `req.json_body()`, `req.form()`, `req.multipart()` |
| `Query<T>`, `Form<T>` | `derive FromForm for T`, then `T.from_form(req.query)?` |
| headers, `CookieJar`, bearer | `req.header`, `req.cookie`, `req.bearer()?` |
| `Rejection`, `(StatusCode, String)` | `Result<yawl.Response, yawl.Rejection>`, `yawl.reject(code, message)`, `reject_with(response)` |
| `IntoResponse` | the trait `yawl.IntoResponse`; for your errors, write `rejection_from_your_error` and use `?` |
| `.layer(..)`, `.route_layer(..)` | `r.layer(yawl.Layer<S>.Trace)`, `r.route_layer(..)`: `Trace`, `Timeout(ms)`, `BodyLimit(bytes)`, `Cors(yawl.cors(origin))`, `SetHeader(n, v)`, `FromFn(f)`, `Rate(Shared.new(yawl.rate_limit(max, window_ms)))`, `Gzip` |
| `middleware::from_fn` | `fn f(state: view S, req: mut yawl.Request, next: view yawl.Next<S>) -> yawl.Response`, then `next.run(state, req)` |
| `Extension` | `req.extensions` (`Map<String, String>`) |
| `ServeDir` | `r.serve_dir("/assets", "assets")` |
| `oneshot` in tests | `import yawl.testing`, `testing.client(app)` |

As in Axum, a layer wraps what was added before it, and the one added last runs first.

## Five-minute tour

1. In [hello](examples/hello/), run `yerux run` to call a typed route in process.
2. In [todos](examples/todos/), run `yerux run` to create and list tasks in shared state.
3. In [auth](examples/auth/), run `yerux run` to issue a JWT, access a protected route and read two server-sent events.
   Follow that README to start the API on loopback. [Site](examples/site/) covers browser forms and static assets.

Run `bash check.sh` at the package root to test the library and run the examples.

## Streaming and shutdown

`Router.get_stream(pattern, handler)` registers a streaming GET with a callback taking
`view State, view yawl.Request, mut server.Stream`. Use `start(200, "text/event-stream")` and
`event(name, data)`. Keep loops bounded and exit when `open()` or `event()` returns false.
Streams apply admission inside their callback before sending headers. Buffered-response layers, including
CORS, compression and rate limiting, apply to buffered routes. Stream headers are currently fixed by stdlib.

`yawl.serve_until(app, port, config, stop)` binds to loopback and returns after the shared
`server.Stop` is requested and active workers have finished their current requests. The auth example exposes an
authenticated stop endpoint. `Timeout` changes the status of a late buffered response after the handler
returns. TLS termination, WebSockets, automatic extractor injection and per-client rate limiting are outside
the package scope.

CORS preflight checks the buffered route selected by the requested method, and validates the origin
and requested header names before permitting it. Buffered 429 responses from the rate layer carry
`Retry-After` in whole seconds. Wrap the rate layer in CORS if browsers should receive CORS headers on
those responses. Streaming routes share the quota when their callbacks use the same `RateLimit`.
