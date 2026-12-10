# Yoke

A web microframework over `std.http.server`. Install Yerux from upstream revision `c6fa8d8` or a compatible newer release. Clone Yoke beside your app and add the path dependency below. Run `yerux lock` in your app before running it.

```toml
[dependencies]
yoke = { path = "../yoke" }
```

```yerux
import yoke

struct Hello {}
impl yoke.Application for Hello {
  fn setup(view self, app: mut yoke.App<Hello>) { app.get("/hello/<name>", "hello", hello) }
}
fn hello(self: view Hello, c: mut yoke.Context) -> Result<yoke.Response, yoke.Abort> {
  return Ok(yoke.html("<p>Hello, {yoke.escape(c.view_arg("name"))}!</p>"))
}
fn main() { let _ = yoke.run(Hello {}, yoke.configure("a secret of 32 bytes or more, kept out"), 5000) }
```

## API reference

| Feature | Yoke |
|---|---|
| `@app.route("/x", methods=[..])` | `app.route("GET,POST", "/x", "name", view)` in `setup`, or `app.get` / `app.post` |
| `<int:id>`, `<path:p>` | the same; `c.view_int("id")`, `c.view_arg("p")` |
| `Blueprint`, `url_prefix` | `app.register_blueprint("/auth", "auth", auth.register_routes)` |
| `request.args` / `form` / `files` / `get_json()` | `c.arg(n)` / `c.form(n)` / `c.files` / `c.json_body()?` |
| `request.headers` / `cookies` | `c.header(n)` / `c.cookie(n)` |
| `session[k]` | `c.session_get` / `session_set` / `session_pop` / `session_clear` (signed cookie) |
| `g` | `c.set_g(n, json)` / `c.g(n)` |
| `flash`, `get_flashed_messages()` | `c.flash(msg)`, and the same call in templates |
| `redirect(url_for(..))` | `c.redirect_to("blog.index")`, `c.url_for`, `c.url_with(endpoint, name, value)` |
| `abort(404)` | `return Err(yoke.abort(404))` (`?` carries it out of helpers) |
| `@login_required` | a function that returns `Result<Int, yoke.Abort>`, called with `?` |
| `before_request`, `after_request`, `errorhandler` | methods of `app`, in `setup` |
| `render_template("x.html", a=..)` | `c.render("x.html", json_object)` |
| `app.config`, `from_file` | `yoke.configure(key)`, `cfg.from_toml(file)`, `cfg.from_env()` |
| `app.test_client()` | `import yoke.testing`, `testing.client(app, cfg)` |

`cfg.from_env()` returns a result and applies typed overrides for `YOKE_SECRET_KEY`, `YOKE_STATIC_FOLDER`,
`YOKE_TEMPLATE_FOLDER`, `YOKE_MAX_BODY`, `YOKE_SESSION_LIFETIME`, `YOKE_SECURE_COOKIES` and `YOKE_CSRF`.
`cfg.from_toml(file)` reads `[yoke]` and applies the same environment precedence. Maximum body size
is in bytes, session lifetime in seconds, and both must be positive.

`yoke.save_upload(part, directory, max_bytes)` writes raw multipart file bytes to a new private file
in an existing directory and returns the generated name. Choose a directory outside any static root.

## Templates

`{{ a.b }}`, `{{ a['b'] }}`, `{{ x|safe }}`, `url_for('name', k=expr)`, `if`/`elif`/`else`, `for` (with `loop.index`,
`loop.first`, `loop.last`), `extends`, `block`, `include`, comments, `==`, `!=`, `not`, `and`, `or`. Every value is
escaped unless `|safe`. A subset of Jinja: no filters besides `safe`, no `set`, no macros, no arithmetic.

## Five-minute tour

From `examples/hello`, run `yerux run` for a named route and `yerux test src` for its in-process test.
Move on to [checks](examples/checks/) for routing, config and request bodies and to [Flaskr](examples/flaskr/)
for accounts, forms, the JSON API and uploads. Run `bash check.sh` from the package root for all three.

## Deployment scope

- `cfg.csrf = true` verifies `X-CSRF-Token` or the `csrf_token` form field on unsafe requests. Templates receive
  the token automatically. Signed session cookies are readable by the client. Enable `secure_cookies` behind HTTPS.
- `setup` builds a route table per request. Keep persistent request-to-request state in the application struct,
  for example in `Locked<T>`.
- The server listens on loopback. The library omits a reloader and debugger. Flaskr ships its own CLI and keeps
  accounts and posts in memory.
