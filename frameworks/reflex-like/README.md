# Reflex-like for Yerux

Build a browser UI as a tree of Yerux values. Components render on the server, and typed application state stays in the server process. The generated client posts events and replaces the contents of the page's component region with the returned HTML.

## Workshop

From `frameworks/reflex-like/examples/workshop`:

```sh
yerux run --locked
yerux test --locked
yerux test --native
```

To interact in a browser, set `REFLEX_SESSION_KEY` to a private random secret of at least 32 bytes and run `yerux run src/main.yx -- serve 8000`. Open `http://localhost:8000`. The server listens on loopback.

| Page | Example |
|---|---|
| `/` | Increment, decrement or reset a session counter with button clicks. |
| `/todos` | Add, complete, reopen and remove tasks. The number remaining is computed from the task list when the view renders. |
| `/signup` | Edit fields with change events, preview the name and submit a form using `derive FromForm` and domain validation. |
| `/chat` | Send a message and receive an echo. The transcript belongs to the browser session. |

## Building an application

Declare a path dependency named `reflex`. The [workshop state](examples/workshop/src/workshop.yx) implements `reflex.State` and uses `derive Clone` for state snapshots.

- Build a tree with `reflex.ui` constructors such as `stack`, `div`, `heading`, `paragraph`, `button`, `input` and `form`. Use `parent.append(child)` and `styled(ui.props(class_name, style))`. Text and attributes are HTML-escaped. Supply style properties from application code.
- Register a path and renderer with `reflex.pages<S>()` and `pages.add(path, title, renderer)`. Each renderer takes `view S` and returns a `ui.Node`. Use ordinary pure functions and methods for computed values.
- Attach a named action to a button, input or form using `ui.button(label, action, value)`, `ui.input(name, value, on_change)` or `ui.form(on_submit)`. Leave action empty on a submit button or a passive input. The `State.update` method receives the page and the event's `kind`, `action`, `value` and form fields. Authorize actions by page and event kind, as the workshop does.
- Pass the pages, a named initializer and a secret to `reflex.app`. A signed HttpOnly cookie identifies an in-memory state with a 30-minute idle timeout. The event token is tied to that session, and state mutations commit under a lock. `Ok(true)` commits the snapshot, `Ok(false)` keeps the previous state and `Err` returns an error without committing. Keep callbacks short and state local to the snapshot.

The first GET serves the document and its nonce-authorized client. Each action sends a URL-encoded POST to the current path. A successful response contains the rendered fragment. The component tree and all state logic live in Yerux. `std.http.server` currently provides neither WebSocket upgrades nor streaming responses, so the client uses request/response HTTP. The examples keep all data in memory and use exact page paths.
