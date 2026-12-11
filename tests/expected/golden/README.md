# Selfhost goldens

Expected outputs of the selfhost stages (lexer, parser, resolve, types, fmt), one line per source file
(`sha256` prefix of the stage output plus exit status). They replace the old comparison with the Rust compiler.
Generated with the native selfhost stages; regenerate after an intended change with
`UPDATE_GOLDEN=1 bash tests/selfhost_<stage>.sh` and review the diff.

Stages come from `SELFHOST_BIN_DIR` (default `target/selfhost`, built by `selfhost/bootstrap-native.sh`).
