# selfhost/backend

Parts of the native back ends that are not the emitter itself.

| Module | Does |
|---|---|
| `macho.yx` | macOS arm64 (experimental), used by `a64.yx --macos`: the Mach-O file and its ad-hoc signature, position independent addresses and the layer that runs the system calls of the emitted code over `libSystem` |
| `x64alloc.yx` | linear-scan allocation of integer and XMM registers over the IR (imports `ir`) |

Order: `ir.yx` (in `selfhost/`) -> `x64alloc.yx` -> `x64.yx`. `a64.yx` has its own allocation inside.
