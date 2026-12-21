# selfhost/check

Helpers used by the self-hosted type checker and native lowering pipeline.

| Module | Does |
|---|---|
| `type_terms.yx` | canonical type spellings, substitutions (no imports) |
| `ownership.yx` | moved-bits per binding, joined at control-flow merges (no imports) |
| `comptime.yx` | `comptime` evaluation, shared by `types.yx` and `lower.yx` (imports `front.ast`) |
| `names.yx` | **generated** by `selfhost/gen_names.sh >selfhost/check/names.yx`; `tests/selfhost_names.sh` fails when stale |

Order: `type_terms`, `ownership`, `names` first (leaves); `comptime` after `front.ast`; then `types.yx` and `lower.yx` in
`selfhost/`. The folder is `check/`, not `types/`, so it does not collide with `types.yx`.
