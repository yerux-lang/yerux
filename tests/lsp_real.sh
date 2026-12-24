#!/usr/bin/env bash
# Scripted LSP sessions over examples/real/* (see tests/lsp_session.py); --all renames every item and local.
# The server is the selfhost one (`yerux-self lsp`); `YERUX_BIN` picks the driver. A full session takes ~30 min and is stopped
# after 40 (YERUX_LSP_REAL_LIMIT, in seconds).
cd "$(dirname "$0")/.." || exit 2
. tests/native_bin.sh
YERUX="${YERUX:-$(native_bin)}"
export YERUX
exec python3 -I tests/lsp_session.py "$@"
