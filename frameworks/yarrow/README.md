# yarrow

Reactive web interfaces in [Yerux](https://github.com/yerux-lang/yerux), in the spirit of Reflex: a page is a
function from your state to a tree of components, rendered on the server. A small script in the page sends the
events and puts the answer in place; live pages are pushed over server-sent events. You write no JavaScript.

## Install

You need Yerux with streaming answers in `std.http.server` (`Handler.stream`):

```sh
curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | sh
```

Then depend on this repository from your `yerux.toml`:

```toml
[dependencies]
yarrow = { path = "../yarrow" }
```

## Five minutes

State is a struct that derives `Clone`; each visitor has their own.

```yerux
import yarrow
import yarrow.ui

struct State { count: Int }
derive Clone for State

fn initial() -> State { return State { count: 0 } }

fn home(state: view State) -> ui.Node {
  var screen = ui.stack()
  screen.append(ui.paragraph("Count: {state.count}"))
  screen.append(ui.button("+1", "add", ""))
  return move screen
}

impl yarrow.State for State {
  fn update(mut self, page: view String, event: view yarrow.Event) -> Result<Bool, String> {
    if !event.action.eq("add") { return Err("unknown action") }
    self.count = self.count + 1
    return Ok(true)
  }
}

fn main() {
  var routes = yarrow.pages<State>()
  let added = routes.add("/", "Counter", home)
  match yarrow.app(move routes, initial, "a secret of at least thirty-two bytes") {
    Ok(site) => { let code = yarrow.serve(move site, 8000) }
    Err(problem) => { print(problem) }
  }
}
```

A component is any function that returns a `ui.Node`. To share something between visitors, make the page live and
say what to announce:

```
routes.live("/chat", "Chat", chat)      // fn chat(state: view State, lines: view List<String>) -> ui.Node

fn announce(view self, page: view String, event: view yarrow.Event) -> Option<String> { .. }   // in State
```

## Examples

| Directory | What it shows |
| --- | --- |
| [examples/hola](examples/hola/) | one page, one button |
| [examples/tareas](examples/tareas/) | reusable components, forms, two routes |
| [examples/sala](examples/sala/) | counter, to-dos, validation, live chat, environment configuration |

## Reference

| | |
| --- | --- |
| `yarrow.pages<S>()` | the routes of an application |
| `.add(path, title, display)` | a page: `display(view S) -> ui.Node` |
| `.live(path, title, display)` | a pushed page: `display(view S, view List<String>) -> ui.Node` (the last 100 announced lines) |
| `yarrow.app(pages, initial, secret)` | the application, a `server.Handler`; the secret has 32 bytes or more |
| `App.limit_streams(n)` | open event streams allowed (32); each holds a worker |
| `App.live_for(ms)` | how long a stream lasts before the browser reconnects (60000); 0 sends once |
| `yarrow.serve(app, port)` | listens on 127.0.0.1 until stopped |
| `State.update(page, event)` | `Ok(true)` keeps the change, `Ok(false)` drops it, `Err` answers 422 |
| `State.announce(page, event)` | optional: a line for everyone on a live page |
| `Event` | `kind` ("click", "change", "submit"), `action`, `value`, `fields`, `field(name)` |
| `yarrow.ui` | `stack div heading paragraph text button input field form items item label link`, `props`, `Node.append`, `Node.styled`, `render` |
| `yarrow.testing` | `browser`, `open`, `send`, `post`, `listen`, `header`, with `server.test_client(app)` |

Everything shown is HTML-escaped. Each event carries a token tied to the session, the session cookie is signed and
`HttpOnly`, and the page runs only its own script (a nonce in `Content-Security-Policy`). Authorize actions in
`update`: any client can send any action name.

## Limits

State and announcements live in memory, one process. Paths are exact (no parameters). A pushed page replaces its
whole region. Each open live page holds a thread. There is no TLS: serve behind a proxy that has it.

## License

MIT or Apache-2.0, at your choice.
