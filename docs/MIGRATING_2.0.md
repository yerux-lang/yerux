> **Historical migration guide.** The before/after states below describe the 2.0 migration and do not define the 3.x toolchain. For current behavior see [TOOLCHAIN_FREE.md](TOOLCHAIN_FREE.md) and [BACKEND.md](BACKEND.md).

# Migrating from Yerux 1.x to 2.0

This is a draft for a future 2.0 release candidate. The baseline commands
below work with Yerux 1.x. The proposed 2.0 behavior needs verification with
an actual release candidate before this guide becomes a release guide.

## Record a 1.x baseline

Keep your current compiler available and record its absolute path and version
in your CI configuration. Commit or save a clean copy of your source files,
`yerux.toml`, and `yerux.lock`. If a project has dependencies, keep the
existing dependency cache or ensure the locked Git revisions are reachable.
Git dependencies still need Git when a fetch is required.

From the project root, use the pinned 1.x executable. Substitute your
project's entry file or use `src/main.yx` for a project created by `yerux new`.

```sh
yerux1="$(command -v yerux)"
"$yerux1" --version
"$yerux1" doctor
"$yerux1" check src/main.yx
"$yerux1" build --locked
"$yerux1" test --locked
"$yerux1" fmt --check src
```

Record any files already flagged by `fmt --check` so you can distinguish
existing formatting differences from changes introduced by the RC.
Record your application's output and exit status for representative inputs.
For single-file programs, use `yerux run FILE.yx -- ARGS...`. On Linux,
`yerux build FILE.yx --native` can establish a baseline for existing native
support, including any FFI or platform-specific APIs your program uses.

## Evaluate a 2.0 RC in parallel

After an RC is published, use the pinned installation procedure with a new
prefix such as `$HOME/.local/yerux-2rc`. Run `bin/yerux --version` from that
prefix and check that it reports the intended RC. Point your editor at the same
absolute binary path (the VS Code setting is `yerux.serverPath`) and reload
the editor. [Pinned installation instructions](RELEASING.md#install).

Use a separate checkout of your project to keep build outputs from both
versions apart. Repeat the baseline commands with the RC executable. Check
that `yerux.toml` and `yerux.lock` are unchanged after the locked build and test,
and that your application output and exit status agree with 1.x. Check editor
diagnostics and navigation on an imported module. Review any formatter changes
separately from your compiler upgrade.

The RC is intended to preserve Stable source syntax, standard-library
behavior, and the documented diagnostic format. The release notes will confirm
the supported platforms and options. [1.x compatibility policy](COMPATIBILITY.md).

| Area | Yerux 1.x | Proposed 2.0 behavior to verify |
| --- | --- | --- |
| Linux x86-64 and AArch64 | The Rust driver normally uses C and supports an explicit `--native` build. | The Yerux driver defaults to its own native backend and builds programs without Rust or cc, though [not yet every program](TOOLCHAIN_FREE.md#limits). `--native` continues to select that behavior. |
| Backend-specific options | `--selfhost` opts into the experimental front end. `yerux c` emits C; `YERUX_CC` selects a C compiler. | Check the RC notes before carrying over `--selfhost`, `YERUX_CC`, or C export steps in CI. |
| Packages and build artifacts | `--locked` uses the checked-in lockfile. | A valid 1.x lock remains readable in locked mode without a rewrite. Rebuild cached outputs and `.yxo` artifacts with the selected compiler. |
| Windows native PE | Experimental. | Consult the RC target matrix before changing a Windows build. |

Report migration failures with both compiler versions, the target, the
command, and a minimal source or manifest that reproduces the behavior.
Include the error code and main diagnostic when the failure is a source error.

## Switch or roll back

After the RC checks pass and an appropriate release is available, point CI,
your shell, and your editor at the new pinned executable. Keep the known-good
1.x pin and its checkout until deployment checks pass. To roll back, reselect
the 1.x executable in all three places. Use the saved 1.x manifest and lockfile
if you deliberately changed them for 2.0, and rebuild with the 1.x compiler.

[2.0 tooling plan](plan-2.0/tooling-docs-migracion.md) ·
[2.0 bootstrap and release plan](plan-2.0/bootstrap-y-release.md)
