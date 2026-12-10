# Request and config binding: `derive FromForm`, `derive FromConfig`

Binding is opt-in and explicit: a `derive` writes only the field mapping, and domain validation stays ordinary
code. See [`examples/35_request_binding.yx`](../examples/35_request_binding.yx).

```
import std.config
import std.validation

struct Signup { email: String, age: Int, newsletter: Option<Bool> }
derive FromForm for Signup      // Signup.from_form(fields) -> Result<Signup, validation.Errors>

struct ServerSettings { port: Int, name: String, debug: Option<Bool> }
derive FromConfig for ServerSettings
// ServerSettings.from_config(config, section, env_prefix) -> Result<ServerSettings, String>
```

## Rules

- A field binds the input of the same name. There is no renaming.
- Field types: `String`, `Int`, `Bool`, `Float` (forms only), and `Option` of one of them.
- A plain field is required. An `Option` field is `None` when absent; the caller chooses the default.
- Every problem is collected: a call reports all bad fields at once.
- The struct has no type parameters, and the file imports `std.validation` (forms) or `std.config` (config)
  under that name.

### Forms

`from_form` takes the pairs of `server.form_urlencoded(req)`, of `server.query_pairs(req)` for a query string (or of
`text.parse_urlencoded`).

- A name used twice (`duplicate field`) and a name the struct does not have (`unknown field`, the first eight)
  are errors.
- `Bool` accepts `true`, `false` and the `on` of a checkbox. A checkbox that is not ticked sends nothing, so it is
  an `Option<Bool>`.
- An empty value is `None` for `Option<Int>`, `Option<Float>` and `Option<Bool>`; `Option<String>` keeps `""`.
- `Float` refuses `inf` and `nan`.

### Config

- `section` is a TOML table (`"server"` reads `server.port`); `""` reads top-level keys.
- Keys the struct does not have are ignored: a document serves several readers.
- A value of another TOML type is an error, never converted.
- `env_prefix` enables environment overrides named `PREFIX_FIELD` (`APP_PORT`). With `""` the environment is not
  read, so a field called `path` or `user` can not pick up `PATH` or `USER`.

## Design decisions

- Inherent associated functions, not `FromForm` / `FromConfig` traits: nothing needs to be generic over them yet,
  and a trait can be added later without changing the call sites.
- No field attributes: the language has none, and `Option` already says which fields may be missing.
- The derived code is small calls to `validation.form_*` and `config.field_*`, which are public and can be used by
  hand for a field the `derive` does not support.
