# Migrating from 3.x to 4.0

4.0 is **not released**: `VERSION` is still 3.x and nothing below is implemented yet. This document is the plan, so that
programs can be prepared now. Levels and change rules are in [COMPATIBILITY.md](COMPATIBILITY.md).

## Summary

| Change | Breaking | What to do |
|---|---|---|
| The values returned by `Int.hash()` change | Yes (the only one planned) | Do not store or compare hash values; see below |
| New tools and modules ([ROADMAP.md](ROADMAP.md), "4.0") | No (additions) | Nothing |

The language, the Stable library signatures, the CLI, the diagnostic format and `yerux.lock` are planned to stay as
they are. A 3.x program that does not depend on the numeric result of a hash builds and behaves the same on 4.0.

## `Int.hash()`

### Today (3.x)

`impl Hash for Int` is a fixed, public arithmetic function with a result in `0..2147483646`
(`stdlib/prelude_map.yx`). `Bool`, `Char` and the sized integers go through the same function, so their values are
part of this change too.

### Why it changes

- The result has 31 bits for a 64-bit input, so different integers share a hash by construction.
- The function is fixed and public. Whoever chooses the keys of a `Map` or `Set` (request parameters, record ids) can
  choose keys that fall in the same slots and turn lookups into linear scans.
- It costs several multiplications and remainders on every insert and lookup.

The replacement function is **not decided yet**. Do not assume any particular value, range or distribution, beyond
what [SPEC.md](../SPEC.md) promises for `Hash`: the result is non-negative and deterministic.

### What is not affected

- `Map` and `Set` results, and their iteration order: entries are kept in insertion order, whatever their hashes are.
- `std.hash` (`fnv1a32`, `crc32`, `sha256`): published algorithms, unchanged.
- Hashes you write yourself in an `impl Hash` that do not call `.hash()` on an integer, `Bool` or `Char`.

### How to find affected code

Search your sources for `.hash()`. Each use is one of these:

| Use | On 4.0 |
|---|---|
| Inside your own `impl Hash` (`return self.x.hash() * 31 + self.y.hash()`) | Still correct: the values change, the map behaves the same. Check that the combination cannot overflow for any non-negative input |
| Written to a file, a database or the network and compared later | Breaks: stored values will not match. Switch to `std.hash` now, over the text of the value |
| Used to choose a shard, bucket or worker that must be the same across runs of different compiler versions | Breaks: use `std.hash.fnv1a32` |
| Printed in a test with an expected number | Update the expected output, or test a property (equal inputs give equal hashes) |

A replacement that is stable across versions, available today:

```yerux
import std.hash

fn main() {
  let id = 42
  print(hash.fnv1a32("{id}"))
}
```

### Deprecation

[COMPATIBILITY.md](COMPATIBILITY.md) asks for a deprecation before a Stable item changes. The signature of `hash` does
not change, only its values, which no document promises; there is nothing for the compiler to warn about at a call
site. This notice and the changelog of the last 3.x release are the announcement.

## Before you upgrade

1. Build and test with the last 3.x release.
2. Search for `.hash()` and apply the table above.
3. After upgrading, rebuild everything, including module objects (`.yxo`).
4. To go back, install the previous release with `YERUX_VERSION` (see [RELEASING.md](RELEASING.md#install)); `yerux.lock`
   files stay as they are.
