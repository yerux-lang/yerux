# Mini panel with sign-in

A small web application over `std.http.server`: sign-in, notes owned by their author, and user administration.

| File | What it shows |
|---|---|
| `models.yx` | the rows, and forms bound with `derive FromForm` plus ordinary validation |
| `repo.yx` | a small ORM: `Table<T: Entity>` that assigns ids |
| `app.yx` | routes, server-side sessions (`server.SessionStore`) and generic middleware: audit, security headers, CSRF |
| `audit.yx` | an audit thread reading two channels with `sync.select` |
| `main.yx` | a scripted tour without a socket, or the real server |
| `tests.yx` | `yerux test` cases through the handler and over a loopback socket |

```sh
yerux run examples/real/panel/main.yx                 # the tour; its output is expected.out
PANEL_KEY=a-secret-of-32-bytes-or-more-... PANEL_PASSWORD=choose-one \
  yerux run examples/real/panel/main.yx serve 8080    # user `admin`
yerux test examples/real/panel/tests.yx
bash tests/panel_app.sh
```

A form post other than the sign-in carries the `X-CSRF-Token` returned by `/login` (`csrf=...`):

```sh
curl -c jar -d 'name=admin&password=choose-one' http://127.0.0.1:8080/login
curl -b jar -H "X-CSRF-Token: TOKEN" -d 'title=hello' http://127.0.0.1:8080/notes
curl -b jar http://127.0.0.1:8080/notes
```

It is an example, not a product: data and sessions live in memory, the password hash is a salted iterated HMAC and
not a memory-hard KDF, and there is no TLS (put it behind a proxy that has it).
