# Module objects (`.yxo`)

A module object packs a module and its imports with their public interfaces and content hashes. The compiler
checks the dependency tree using the embedded sources. The hashes can detect whether the copies on disk have
changed. The compiler supplies `std`.

## Commands

```
yerux obj build geom.yx [-o geom.yxo]     type-check geom.yx (a library needs no `main`) and write the object
yerux obj info geom.yxo                   modules, hashes and the public interface of each
yerux obj check geom.yxo [--root DIR]     integrity + freshness against the sources under DIR (default: next to the object)
yerux build|run|check app.yx --obj geom.yxo [--obj other.yxo]
```

`obj check` exits 0 (fresh or no sources to compare), 1 (a source changed: it says whether only a body changed, so
importers need no change, or the interface changed, so the object and the objects importing it must be rebuilt),
2 (unreadable or corrupt object).

## Format (version 1, text framing)

```
YXO1
entry geom.yx
files N
file <rel-path> src <bytes> <fnv1a64 hex> iface <lines> <fnv1a64 hex>
<one public declaration per line, sorted>      (lines = iface count)
<source bytes>\n
... (N times)
```

`rel-path` is relative to the directory of the entry module, so `import util` inside `geom` resolves the same way
from the application. The interface is the sorted list of public declarations (from `yerux doc`), without doc
comments or bodies. Hashes are FNV-1a 64: they detect change and corruption, not tampering. Reading verifies the
magic/version, the framing, and both hashes of every file.

## How `--obj` works

The driver registers the embedded sources in the module loader's overlay at
`<dir of app.yx>/<rel-path>`. Selfhost stores the buffers in the temporary build directory and compiles through
the usual parser, resolver and checker. `obj build` collects imports relative to the entry file. Two objects carrying the same
module name with different bytes are rejected (`module 'util.yx' differs between a.yxo and b.yxo`); identical
copies are shared. A file on disk is shadowed by the object.

## Separate compilation (`--separate` was removed in 3.0.0)

`--separate` cached C objects per module and needed the C backend, which no longer exists: the driver rejects the flag (exit 2).
The native backend emits one image in a single pass (fast enough that caching buys little), and the separate-compilation
workflow that remains is the explicit one of the sections above: `yerux obj build MOD.yx -o MOD.yxo` once per module, then
`yerux build app.yx --obj MOD.yxo`. A per-module cache of native code is not planned.
