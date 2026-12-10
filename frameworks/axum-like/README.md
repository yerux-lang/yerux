# axum: an Axum-like web framework for Yerux

Over `std.http.server`. The router is built once and shared by the workers: handlers and middleware are `shared fn`
values ([SPEC.md](../../docs/SPEC.md), section 2.8).

```toml
[dependencies]
axum = { path = "../axum-like" }
```

```yerux
import axum

struct Site {}

fn hello(site: view Site, req: mut axum.Request) -> Result<axum.Response, axum.Rejection> {
  return Ok(axum.text("Hello, {req.param("name")?}!"))
}

fn main() {
  var router = axum.router<Site>()
  router.get("/hello/:name", hello)
  let _ = axum.serve(axum.app(Site {}, move router), 3000)
}
```

## Axum and here

| Axum | here |
|---|---|
| `Router::new().route("/x", get(h))` | `var r = axum.router<S>()`, `r.get("/x", h)`, `post`, `put`, `patch`, `delete`, `r.route(method, ..)` |
| `/users/{id}`, `{*rest}` | `/users/:id`, `*rest` (a brace in a string would have to be doubled) |
| `nest`, `merge`, `fallback` | the same names |
| `.with_state(s)` | `axum.app(s, move r)`; handlers receive `view S`; what changes lives in `Locked` or `Atomic` fields |
| `Path`, `Query`, `Json`, `Form`, `Multipart` | `req.param` / `param_int`, `req.query_param` / `req.query`, `req.json_body()`, `req.form()`, `req.multipart()` |
| `Query<T>`, `Form<T>` | `derive FromForm for T`, then `T.from_form(req.query).map_err(axum.invalid)?` |
| headers, `CookieJar`, bearer | `req.header`, `req.cookie`, `req.bearer()?` |
| `Rejection`, `(StatusCode, String)` | `Result<axum.Response, axum.Rejection>`, `axum.reject(code, message)`, `reject_with(response)` |
| `IntoResponse` | the trait `axum.IntoResponse`; for your errors, `.map_err(your_function)?` |
| `.layer(..)`, `.route_layer(..)` | `r.layer(axum.Layer<S>.Trace)`, `r.route_layer(..)`: `Trace`, `Timeout(ms)`, `BodyLimit(bytes)`, `Cors(axum.cors(origin))`, `SetHeader(n, v)`, `FromFn(f)` |
| `middleware::from_fn` | `fn f(state: view S, req: mut axum.Request, next: view axum.Next<S>) -> axum.Response`, then `next.run(state, req)` |
| `Extension` | `req.extensions` (`Map<String, String>`) |
| `ServeDir` | `r.serve_dir("/assets", "assets")` |
| `oneshot` in tests | `import axum.testing`, `testing.client(app)` |

As in Axum, a layer wraps what was added before it, and the one added last runs first.

## Not here

- No extractor by argument type: a handler asks the request for what it needs.
- No SSE, WebSocket or streaming bodies, and no compression: the standard library has none of them.
- `Timeout` answers 408 after a slow handler returns; it can not interrupt it.
- Layers take their settings as values. A middleware of your own that needs values known at run time keeps them in
  the state: a `shared fn` captures nothing.
- `serve` listens on 127.0.0.1.

## Examples

`yerux run` in each is a tour in the process, `yerux run -- serve 3000` serves it, `yerux test src/main.yx` checks it.

- `examples/todos`: Axum's `todos` (REST, pagination, timeout, tracing).
- `examples/auth`: Axum's `jwt` (HS256 tokens, a middleware that guards routes, an error type).
- `examples/site`: forms, multipart, static files, fallback, nesting, CORS, body limit, request ids.
