# selfhost/backend

Parts of the native back ends that are not the emitter itself.

| Module | Does |
|---|---|
| `x64alloc.yx` | linear-scan allocation of integer and XMM registers over the IR (imports `ir`) |

Order: `ir.yx` (in `selfhost/`) -> `x64alloc.yx` -> `x64.yx`. `a64.yx` has its own allocation inside.
