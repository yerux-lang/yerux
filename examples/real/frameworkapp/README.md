# Framework style HTTP application

A runnable composition of `std.http.server`, `std.config`, `std.validation` and `std.log`: TOML defaults with environment overrides, route dispatch, required-name validation, HMAC signed session cookies and generic logging middleware. The demo uses the in-process handler client, so it does not bind a port.

```sh
bash tools/native_from_seed.sh target/selfhost-native   # then use target/selfhost-native/yerux-self as `yerux`
yerux run examples/real/frameworkapp/main.yx
YERUX_APP_PORT=9090 YERUX_APP_LOG=warn YERUX_APP_SESSION_KEY=dev-secret yerux run examples/real/frameworkapp/main.yx
bash tests/framework_app.sh
```

Configuration starts in `app.toml`. The environment variables override `server.port`, `logging.level` and `session.key`. Routes are `GET /health`, `POST /login?name=...` and `GET /profile`; a successful login sets a signed `sid` cookie which the profile route verifies. The supplied key is for local demonstration only; deployments should provide a protected secret and configure cookie transport policy appropriate to their environment.
