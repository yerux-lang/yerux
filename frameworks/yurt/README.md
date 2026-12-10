# Yurt

A small Django-style web toolkit over `std.http.server`. It includes named routes, typed views, versioned model tables, data migrations, template inheritance, forms, signed sessions, permission checks, a model admin, middleware and an in-process client.

## Install and take the tour

Install Yerux with `shared fn` support. Upstream revision `c6fa8d8` includes it, and 2.0.0-rc3 predates it. Add the package as a path dependency:

```toml
[dependencies]
yurt = { path = "../yurt" }
```

Start with [Hello](examples/hello/README.md) for named routes, then [Catalogue](examples/catalogue/README.md)
for a model-backed JSON view and [Polls](examples/polls/README.md) for voting, permissions and administration.

### Polls

From `examples/polls`, using a Yerux build with `shared fn` (SPEC §2.8):

```sh
yerux run --locked
yerux test --locked
yerux test --native
```

The first command renders the index through the in-process client. The tests open the detail view, submit and count a vote, sign in, view the admin and sign out. For the browser version, set `POLLS_SESSION_KEY` to a private random secret of at least 32 bytes and run `yerux run src/main.yx -- serve 8000`. Open `http://localhost:8000`. Polls remain public. To enable the `staff` account, provide `POLLS_STAFF_HASH` in the format produced by `std.crypto.hash_password`. The server binds to loopback. Set `POLLS_DATABASE` to keep votes and title edits across restarts. Sessions reset at restart.

1. In [src/polls.yx](examples/polls/src/polls.yx), `Question` and `Choice` derive `Clone` for independent query snapshots. The first migration creates a question with two choices, and the second edits the first label. `VoteForm` derives `FromForm` and the view checks that the selected choice belongs to the question.
2. The index uses a function view. The detail URL uses `yurt.as_view<Polls>()`, which dispatches to `get` or `post` on the application state. The link and post-vote redirect use the name `polls:detail`.
3. The pages in [templates/](examples/polls/templates/) extend `base.html`. The browser posts a CSRF token tied to its signed session. After validating the form, the view commits the vote and returns a 303. With a database configured, a failed commit returns 503 and the previous results stay visible.
4. The admin registers `Question` with three visible columns. Its index links only to models the user may view. Each model listing checks the permission independently and escapes cell values. The staff form issues a new session on login and clears it on logout.

## Toolkit

Add a path dependency named `yurt` pointing at this directory. Use the modules below directly.

| Django concept | Yerux API |
|---|---|
| `path(..., name=...)`, `resolve`, `reverse` | `yurt.urls` implements first-match routing, literal segments, `<name>`, `<int:id>` (decimal digits) and terminal `<path:rest>`. Slashes at the end are significant. Names can use namespaces such as `polls:detail`. Reverse accepts named arguments and percent-encodes them. |
| Functions and `View.as_view()` | `yurt.router<S>()` plus `on` for a function, `route` for a list of method handlers, or `as_view<S>()` for a state implementing `yurt.View`. Handlers receive the state, services, resolved context and request. GET handles HEAD unless explicitly overridden. Wrong methods return 405 with `Allow`. |
| Models and `QuerySet` | `yurt.models.table<R>()`, `insert`, `all`, then eager chainable `filter`, `exclude`, stable `order_by`, `get` and `count`. Predicates and comparators are typed functions. `get` distinguishes zero matches from multiple matches. Wrap a shared table in `Locked` and take snapshots under that lock. |
| Migrations | `models.migrate` applies a consecutive, forward list of numbered callbacks to a copy of the rows. An error leaves the original version and rows intact. Callbacks edit only the supplied rows. Run migrations before sharing a table. `yurt.storage` loads and saves a versioned snapshot in `std.kv`. For dedicated files, `replace_snapshot` writes a single KV record by atomic replacement. |
| `Form.is_valid()` | `yurt.forms.secure` checks the session's CSRF token and strips it from the URL-encoded form. Bind the remaining pairs with `YourForm.from_form`, then add domain rules using `std.validation`. `forms.invalid` returns 422. |
| Template inheritance | `yurt.templates` ships a local renderer for `extends`, named `block` overrides, loops and automatic escaping. Resolve URLs in the view and pass them as template data. Load templates from trusted local files at startup. |
| `AdminSite` / `ModelAdmin` | `yurt.admin` generates an index, list views, edit links and escaped text-field forms. The application declares the permission and supplies validation and write logic. |
| Authentication and permissions | `yurt.auth` wraps `SessionStore`, rotates credentials by issuing a new session after application-level verification, and distinguishes unauthenticated (401) from missing permission (403). Grants are stored for the session's lifetime. |
| Generic JSON views | `yurt.views.list` and `detail` render query snapshots through a projection. |
| Middleware | Register `before_request` callbacks in execution order. A returned response short-circuits routing. `after_request` callbacks run in reverse order on every handler response, including short circuits and 404s. |
| `Client` | `yurt.testing.client` goes through the real parser and handler in process and carries the session cookie between calls. Redirects are explicit. |

Polls serializes writes inside one server process. With `POLLS_DATABASE`, votes and admin edits
commit to a dedicated KV file before the server publishes them to readers. The file is synced
before replacement. Recovery after a system power loss is outside the KV example's guarantees.
Without `POLLS_DATABASE`, changes live in memory. Stop the server before running management commands
on the same file.

The [optional SQLite entry point](examples/polls/README.md#sqlite-on-linux) stores Polls snapshots
using Linux system SQLite through the C backend. The library itself uses only the standard library.
Relationships, multi-table transactions and a persistent account database are outside the example.
Run `bash check.sh` to test the library and all examples, including SQLite.
