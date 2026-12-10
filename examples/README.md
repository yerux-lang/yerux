# `examples/`: language examples

- `01_*.yx` onward are small, numbered programs illustrating core language features; `e*.yx` files are intentionally rejected.
- Other standalone `.yx` files demonstrate library and concurrency use; larger applications live in [`real/`](real/README.md).
- `26_http_router.yx` through `37_bearer_json_api.yx` are framework-shaped examples for HTTP routing, ORM mapping, CLI parsing, text templates, worker pools, test runners, typed form validation, middleware/configuration, cookie sessions, request binding, server-side sessions and a JSON API with bearer tokens.
- `wip/` contains incomplete or exploratory examples and documents their status in its own README.
- Run a program with `yerux run examples/FILE.yx` or `yerux run examples/FILE.yx --native` from the repository root.
- The numbered examples are exercised by `tests/run_all.sh`; use `tests/run_all.sh '^(0[1-9]|1[0-9]|2[0-5])_'` for those programs.
- New syntax examples can also be added to the [guide](../docs/GUIDE.md) or [book](../docs/book/README.md), where doctests check them.
