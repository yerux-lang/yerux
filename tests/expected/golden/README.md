# Selfhost goldens

Expected outputs of the selfhost stages (lexer, parser, resolve, types, fmt), one line per source file
(`sha256` prefix of the stage output plus exit status). They replace the pre-3.0.0 differential comparison with the retired compiler compiler.
Generated with the native selfhost stages; regenerate after an intended change with
`UPDATE_GOLDEN=1 bash tests/selfhost_<stage>.sh` and review the diff.

Corpus: every tracked `.yx` except `selfhost/` (it changes daily). Only files present in both the golden and the run are compared, so adding or removing a `.yx` does not break the tests. Stages are built from the sources into `target/golden-stages` unless `SELFHOST_BIN_DIR` is set.
