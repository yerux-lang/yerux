# flask: a Flask-like micro-framework for Yerux

Over `std.http.server`. Use it as a path dependency:

```toml
[dependencies]
flask = { path = "../flask-like" }
```

```yerux
import flask

struct Hello {}
impl flask.Application for Hello {
  fn setup(view self, app: mut flask.App<Hello>) { app.get("/hello/<name>", "hello", hello) }
}
fn hello(self: view Hello, c: mut flask.Context) -> Result<flask.Response, flask.Abort> {
  return Ok(flask.html("<p>Hello, {flask.escape(c.view_arg("name"))}!</p>"))
}
fn main() { let _ = flask.run(Hello {}, flask.configure("a secret of 32 bytes or more, kept out"), 5000) }
```

## Flask and here

| Flask | here |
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
| `abort(404)` | `return Err(flask.abort(404))` (`?` carries it out of helpers) |
| `@login_required` | a function that returns `Result<Int, flask.Abort>`, called with `?` |
| `before_request`, `after_request`, `errorhandler` | methods of `app`, in `setup` |
| `render_template("x.html", a=..)` | `c.render("x.html", json_object)` |
| `app.config`, `from_file` | `flask.configure(key)`, `cfg.from_toml(file)`, `cfg.from_env()` |
| `app.test_client()` | `import flask.testing`, `testing.client(app, cfg)` |

## Templates

`{{ a.b }}`, `{{ a['b'] }}`, `{{ x|safe }}`, `url_for('name', k=expr)`, `if`/`elif`/`else`, `for` (with `loop.index`,
`loop.first`, `loop.last`), `extends`, `block`, `include`, comments, `==`, `!=`, `not`, `and`, `or`. Every value is
escaped unless `|safe`. A subset of Jinja: no filters besides `safe`, no `set`, no macros, no arithmetic.

## Not here

- The application keeps no route table between requests: `setup` runs for each one (function values can not be
  shared between threads). Keep state in the application struct (`Locked<T>`), not in `setup`.
- No CSRF protection (Flask core has none either). The session cookie is signed, not encrypted: the client can read it.
  Set `secure_cookies` behind HTTPS.
- `run` listens on 127.0.0.1 only. No reloader, debugger or CLI commands.

## Examples

- `examples/flaskr`: the blog of Flask's tutorial (accounts, posts, templates, static file). `yerux run` is a tour in
  the process; `yerux run -- serve 5000` serves it. It keeps its data in memory (there is no SQL in the library).
- `examples/checks`: `yerux test src/main.yx`.
