# `scripts/`: repository automation

- `gen_api.py` builds the versioned public stdlib API snapshot; `tests/api_check.sh` verifies it.
- `api_coverage.py` reports stdlib functions called from `tests/` and `examples/`, with uncovered names grouped by module.
- `gen_cli_doc.py` generates the CLI reference and book table from `data/cli_commands.tsv`.
- `release.sh` builds and packages release artifacts; see [release documentation](../docs/RELEASING.md).
- Generators provide `--check` where supported so CI can detect stale generated documentation.
- Run lightweight checks from the repository root: `python3 scripts/gen_cli_doc.py --check`, `tests/api_check.sh`, and `tests/docs_links.sh`, and `python3 scripts/api_coverage.py`.
- Compiler regression suites are described in [`tests/README.md`](../tests/README.md).
