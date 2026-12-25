# `std.time`: time zones (experimental)

The clocks, `Duration` and the UTC calendar are in [STDLIB_SYSTEM.md](STDLIB_SYSTEM.md). This page is about local
time. It is experimental: names and types may change.

## Getting a zone

| Function | Zone |
|---|---|
| `time.load_zone("Europe/Madrid")` | read from `/usr/share/zoneinfo`, the IANA database the system keeps |
| `time.zone_from_tzif(name, bytes)` | from the bytes of a TZif file (RFC 8536) carried with the program |
| `time.zone_from_rule("CET-1CEST,M3.5.0,M10.5.0/3")` | a POSIX rule, the same every year |
| `time.fixed_zone("IST", 19800)` | a fixed offset, in seconds east of UTC |

All but the last return `Result<time.Zone, io.IoError>`. No zone data is embedded in the compiler: `load_zone`
needs the system's database (the `tzdata` package), and its answers are as recent as that package. A name is
letters, digits, `_ - + .` in parts separated by `/`; anything else, `..` included, is refused before a file is
opened. A POSIX rule counts offsets **west** of Greenwich (`<-05>5` is UTC-5).

## Converting

```yerux
import std.time

fn main() {
  let madrid = time.load_zone("Europe/Madrid").unwrap()
  let there = madrid.local(1774746000)        // a ZonedTime
  print("{there} {there.abbrev} {there.dst}") // 2026-03-29T03:00:00+02:00 CEST true
  print(madrid.offset_at(1774745999))         // 3600

  let wall = time.utc(2026, 10, 25, 2, 30, 0).unwrap() // the fields to read as local time
  match madrid.instant(wall) {
    time.LocalTime.Once(at) => { print(at) }
    time.LocalTime.Twice(earlier, later) => { print("{earlier} or {later}") }
    time.LocalTime.Skipped(earlier, later) => { print("no such time: {earlier} or {later}") }
  }
}
```

- `zone.local(unix_seconds) -> ZonedTime`: `time` (the local fields, a `DateTime`), `offset`, `dst`, `abbrev`.
  Showing it gives ISO 8601 with the offset. Do not show `time` by itself: it would be marked `Z`.
- `zone.instant(wall) -> LocalTime`: the instants at which the zone shows those fields. When the clocks are put
  back an hour happens twice; when they are put forward it does not happen, and `Skipped` gives the instants read
  with the offset after the change (the earlier) and before it.
- Before the first recorded change a zone uses the first type of its file; after the last one, the rule of the file.

Leap seconds are not counted, as in the rest of `std.time`. Windows has no `/usr/share/zoneinfo`; use
`zone_from_tzif` or `zone_from_rule` there.
