# Frameworks written in Yerux

These five libraries recreate parts of familiar frameworks in Yerux. Each includes runnable examples and links
to the language and standard-library issues it exposed. Use a compiler built from this checkout.

| Framework | What it reproduces | Scope | Friction |
| --- | --- | --- | --- |
| [Flask-like](flask-like/README.md) | Routing, blueprints, request hooks, signed sessions, Jinja-style templates and an in-process client. | Flaskr stores data in memory. The toolkit omits a reloader, debugger and built-in CSRF checks. | [355–362](../docs/FRICTION.md#rewriting-flask-frameworksflask-like), including shared function values, raw strings and test discovery. |
| [Axum-like](axum-like/README.md) | A typed router shared by workers, middleware and layers, request helpers, typed rejections and an in-process client. | Handlers request data explicitly. Timeouts replace late responses, and this wrapper serves buffered responses. | [363–365](../docs/FRICTION.md#rewriting-axum-frameworksaxum-like), including cross-module `?` conversions, variant names and HTTP extensions. |
| [Django-like](django-like/README.md) | Named route reversal, function and typed views, in-memory models, chainable queries, migrations, forms, template inheritance, sessions and admin. | Models and migration history live in memory. There is no SQL backend or generated edit UI. | [366–372](../docs/FRICTION.md#rewriting-django-frameworksdjango-like), including model projections, borrowed returns and project CLI flags. |
| [Reflex-like](reflex-like/README.md) | Composable server-rendered components, typed per-session state, page routing and browser events that replace fragments. | The client uses HTTP POST and fragment responses. Chat echoes to the current session. This example does not use server push. | [373–375](../docs/FRICTION.md#rewriting-reflex-frameworksreflex-like), including embedded JavaScript, tuple borrows and transport. The standard library [now supports SSE](../docs/FRICTION.md#365-open-missing-for-a-web-framework). |
| [Flutter-like](flutter-like/README.md) | A widget and element tree, keyed reconciliation, box layout, Material widgets, tap and text input, navigation and SVG/ASCII painting. | Headless gallery with scripted input. Text uses fixed cells and there is no platform window, IME or animation scheduler. | [376–378](../docs/FRICTION.md#rewriting-flutter-frameworksflutter-like), including field visibility, method results in `match move` and temporary String comparisons. |

## Run the examples

Change into each example directory before running its commands. Web servers listen on loopback.

| Directory | Run |
| --- | --- |
| [flask-like/examples/checks](flask-like/examples/checks/) | `yerux test src/main.yx` runs routing, request and upload checks. |
| [flask-like/examples/flaskr](flask-like/examples/flaskr/) | `yerux run` tours the blog. `yerux run src/main.yx -- serve 5000` serves it. |
| [axum-like/examples/auth](axum-like/examples/auth/) | `yerux run` tours JWT authentication. `yerux run src/main.yx -- serve 3000` serves the API. |
| [axum-like/examples/site](axum-like/examples/site/) | `yerux run` shows routing and forms. `yerux run src/main.yx -- serve 3000` serves the site. |
| [axum-like/examples/todos](axum-like/examples/todos/) | `yerux run` creates and lists a task. `yerux run src/main.yx -- serve 3000` serves the REST API. |
| [django-like/examples/polls](django-like/examples/polls/) | `yerux run --locked` renders the index. Set `POLLS_SESSION_KEY` to a private random secret of at least 32 bytes, then run `yerux run src/main.yx -- serve 8000` for the browser version. |
| [reflex-like/examples/workshop](reflex-like/examples/workshop/) | `yerux run --locked` renders the counter. Set `REFLEX_SESSION_KEY` to a private random secret of at least 32 bytes, then run `yerux run src/main.yx -- serve 8000` to use the counter, todos, form and echo chat in a browser. |
| [flutter-like/examples/gallery](flutter-like/examples/gallery/) | `yerux run --locked` prints the counter, to-do and form frames. `yerux run src/main.yx -- todos svg` emits an SVG of the to-do page. |

Run [`tests/frameworks.sh`](../tests/frameworks.sh) from the repository root to test all framework packages and examples.
See the [test runner options](../tests/README.md#framework-packages).
