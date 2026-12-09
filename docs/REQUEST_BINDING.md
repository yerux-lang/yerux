# Request and config binding design

This is a design note, not a compiler commitment. Keep binding opt-in and explicit so validation and defaults remain visible.

- A future `FromForm` trait would expose `from_form(fields: view List<(String, String)>) -> Result<Self, validation.Errors>`. Implementations would map named fields, reject duplicate/unknown fields according to an explicit policy, and accumulate validation errors. A `#[derive(FromForm)]` could generate only the field mapping; field constraints would stay in user code or explicit attributes.
- A future `FromConfig` trait would expose `from_config(config: view std.config.Config) -> Result<Self, String>`. Derive output would require a field-name/key convention and explicit override/default annotations; it should never silently coerce a TOML type.
- Compiler derive support is a separate step. The stdlib can first provide request decoding and lookup helpers, leaving concrete struct construction to ordinary implementations.

Currently `std.http.server.form_urlencoded(req)` validates the media type and decodes pairs through `std.text.parse_urlencoded`. Callers still map those pairs and config getters into their structs, then run domain validation. See `examples/real/frameworkapp/` and `tests/http_server_form.yx`.
