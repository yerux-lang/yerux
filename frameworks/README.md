# Frameworks written in Yerux

These five libraries recreate parts of familiar frameworks in Yerux. Each includes runnable examples and links
to the language and standard-library issues it exposed. Use a compiler built from this checkout.

| Framework | What it reproduces | Scope | Friction |
| --- | --- | --- | --- |
| [Yoke](yoke/README.md) | Routing, blueprints, request hooks, signed sessions, Jinja-style templates, JSON, text uploads and an in-process client. | Flaskr stores data in memory. The toolkit omits a reloader and debugger. CSRF is opt-in. | [355–362](../docs/FRICTION.md#rewriting-flask-frameworksyoke) and [381](../docs/FRICTION.md#381-multipart-uploads-carry-arbitrary-bytes-in-string) cover shared functions, raw strings and multipart bytes. |
| [Yawl](yawl/README.md) | Typed routing, JWT example, middleware, gzip, SSE and graceful shutdown. | Handlers request data explicitly. Streams apply their own admission policy. The rate limit is process-wide. | [363–365](../docs/FRICTION.md#rewriting-axum-frameworksyawl) and [382](../docs/FRICTION.md#382-streaming-responses-cannot-set-their-own-http-headers) cover error conversion, HTTP extensions and streaming headers. |
| [Yurt](yurt/README.md) | Named route reversal, function and typed views, in-memory models, chainable queries, migrations, forms, template inheritance, sessions and admin. | The optional KV store persists votes and admin edits. Polls requires one server process per database. | [366–372](../docs/FRICTION.md#rewriting-django-frameworksyurt) and [379–380](../docs/FRICTION.md#standalone-framework-packages) cover model projections, SQLite and locked I/O. |
| [yarrow](yarrow/README.md) (after Reflex) | Reusable server-rendered components, typed per-session state, routes, browser events and live pages pushed over SSE. | State lives in memory; no WebSocket; paths are exact. | [373–375](../docs/FRICTION.md#rewriting-reflex-frameworksyarrow) and [400–401](../docs/FRICTION.md#making-yarrow-a-package-of-its-own). |
| [yonder](yonder/README.md) (after Flutter) | Widgets, keyed reconciliation, box layout, tap and text input, navigation, tick animations and SVG/ASCII painting with palettes. | No platform window or IME; text uses fixed cells. | [376–378](../docs/FRICTION.md#rewriting-flutter-frameworksyonder). |

## Run the examples

Change into each example directory before running its commands. Web servers listen on loopback.

| Directory | Run |
| --- | --- |
| [yoke/examples/hello](yoke/examples/hello/) | `yerux run` renders a greeting in process. |
| [yoke/examples/checks](yoke/examples/checks/) | `yerux test src/main.yx` runs routing, request and upload checks. |
| [yoke/examples/flaskr](yoke/examples/flaskr/) | `yerux run` tours the blog. `yerux run src/main.yx -- serve 5000` serves it. |
| [yawl/examples/hello](yawl/examples/hello/) | `yerux run` calls a typed route in process. |
| [yawl/examples/auth](yawl/examples/auth/) | `yerux run` tours JWT authentication and SSE. See the example README to set the two secrets and serve the API. |
| [yawl/examples/site](yawl/examples/site/) | `yerux run` shows routing and forms. `yerux run src/main.yx -- serve 3000` serves the site. |
| [yawl/examples/todos](yawl/examples/todos/) | `yerux run` creates and lists a task. `yerux run src/main.yx -- serve 3000` serves the REST API. |
| [yurt/examples/hello](yurt/examples/hello/) | `yerux run` reverses a named URL. |
| [yurt/examples/catalogue](yurt/examples/catalogue/) | `yerux run` renders a migrated catalogue through a generic JSON view. |
| [yurt/examples/polls](yurt/examples/polls/) | `yerux run --locked` renders the index. Set `POLLS_SESSION_KEY` to a private random secret of at least 32 bytes, then run `yerux run src/main.yx -- serve 8000` for the browser version. |
| [yarrow/examples/hola](yarrow/examples/hola/) | `yerux run` serves one counter on port 8000. |
| [yarrow/examples/tareas](yarrow/examples/tareas/) | `yerux run` serves a task list on port 8000. |
| [yarrow/examples/sala](yarrow/examples/sala/) | `yerux run` prints the counter page. Set `YARROW_SESSION_KEY` to a private random secret of at least 32 bytes, then `yerux run src/main.yx -- serve 8000` for the counter, to-dos, form and live chat. |
| [yonder/examples/hola](yonder/examples/hola/) | `yerux run` prints a counter after two taps. |
| [yonder/examples/lista](yonder/examples/lista/) | `yerux run` prints a shopping list after a scripted session. |
| [yonder/examples/galeria](yonder/examples/galeria/) | `yerux run` prints every page. `yerux run src/main.yx -- todos svg` emits an SVG of the to-do page. |

Run [`tests/frameworks.sh`](../tests/frameworks.sh) from the repository root to test all framework packages and examples.
See the [test runner options](../tests/README.md#framework-packages).
