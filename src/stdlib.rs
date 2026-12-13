// The embedded standard-library modules: `import std.io` loads stdlib/std/io.yx from inside the compiler, so no
// file has to exist next to the program. Everything else about a std module is an ordinary module (modules.rs).
// Input: a module key such as `std.io`. Output: its embedded source text. Note: adding a module needs both `MODULES` and
// a `source` arm, and selfhost/bootstrap.sh copies stdlib/std for the self-hosted compiler. Not covered: loading or checking (modules.rs).

/// Every embedded standard-library module.
pub const MODULES: &[&str] = &[
    "std.io",
    "std.text",
    "std.validation",
    "std.sort",
    "std.iter",
    "std.fmt",
    "std.args",
    "std.cli",
    "std.collections",
    "std.time",
    "std.path",
    "std.math",
    "std.fs",
    "std.env",
    "std.net",
    "std.process",
    "std.hex",
    "std.hash",
    "std.crypto",
    "std.rand",
    "std.log",
    "std.config",
    "std.http",
    "std.http.server",
    "std.unicode",
    "std.compress",
    "std.kv",
    "std.sync",
    "std.caps",
];

/// The standard module an `import` binds to `alias` (`io` is `std.io`, `server` is `std.http.server`).
pub fn module_named(alias: &str) -> Option<String> {
    let key = if alias == "server" {
        "std.http.server".to_string()
    } else {
        format!("std.{alias}")
    };
    source(&key).map(|_| key)
}

/// Source text of the standard-library module `key` (`std.io`), if there is one.
pub fn source(key: &str) -> Option<&'static str> {
    match key {
        "std.io" => Some(include_str!("../stdlib/std/io.yx")),
        "std.text" => Some(include_str!("../stdlib/std/text.yx")),
        "std.validation" => Some(include_str!("../stdlib/std/validation.yx")),
        "std.sort" => Some(include_str!("../stdlib/std/sort.yx")),
        "std.iter" => Some(include_str!("../stdlib/std/iter.yx")),
        "std.fmt" => Some(include_str!("../stdlib/std/fmt.yx")),
        "std.args" => Some(include_str!("../stdlib/std/args.yx")),
        "std.cli" => Some(include_str!("../stdlib/std/cli.yx")),
        "std.collections" => Some(include_str!("../stdlib/std/collections.yx")),
        "std.time" => Some(include_str!("../stdlib/std/time.yx")),
        "std.path" => Some(include_str!("../stdlib/std/path.yx")),
        "std.math" => Some(include_str!("../stdlib/std/math.yx")),
        "std.fs" => Some(include_str!("../stdlib/std/fs.yx")),
        "std.env" => Some(include_str!("../stdlib/std/env.yx")),
        "std.net" => Some(include_str!("../stdlib/std/net.yx")),
        "std.process" => Some(include_str!("../stdlib/std/process.yx")),
        "std.hex" => Some(include_str!("../stdlib/std/hex.yx")),
        "std.base64" => Some(include_str!("../stdlib/std/base64.yx")),
        "std.hash" => Some(include_str!("../stdlib/std/hash.yx")),
        "std.crypto" => Some(include_str!("../stdlib/std/crypto.yx")),
        "std.rand" => Some(include_str!("../stdlib/std/rand.yx")),
        "std.log" => Some(include_str!("../stdlib/std/log.yx")),
        "std.config" => Some(include_str!("../stdlib/std/config.yx")),
        "std.http" => Some(include_str!("../stdlib/std/http.yx")),
        "std.http.server" => Some(include_str!("../stdlib/std/http_server.yx")),
        "std.websocket" => Some(include_str!("../stdlib/std/websocket.yx")),
        "std.unicode" => Some(include_str!("../stdlib/std/unicode.yx")),
        "std.compress" => Some(include_str!("../stdlib/std/compress.yx")),
        "std.kv" => Some(include_str!("../stdlib/std/kv.yx")),
        "std.sync" => Some(include_str!("../stdlib/std/sync.yx")),
        "std.caps" => Some(include_str!("../stdlib/std/caps.yx")),
        "std.regex" => Some(include_str!("../stdlib/std/regex.yx")),
        "std.csv" => Some(include_str!("../stdlib/std/csv.yx")),
        "std.toml" => Some(include_str!("../stdlib/std/toml.yx")),
        "std.json" => Some(include_str!("../stdlib/std/json.yx")),
        _ => None,
    }
}
