# selfhost/backend

Parts of the native back ends that are not the emitter itself.

| Module | Does |
|---|---|
| `macho.yx` | Mach-O arm64 files with an ad-hoc signature for programs that only print literals (experimental; used by `a64.yx --macos`) |
| `x64alloc.yx` | linear-scan allocation of integer and XMM registers over the IR (imports `ir`) |

Order: `ir.yx` (in `selfhost/`) -> `x64alloc.yx` -> `x64.yx`. `a64.yx` has its own allocation inside.
