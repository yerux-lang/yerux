#!/usr/bin/env bash
# Smoke the Windows selfhost bundle on Windows (Git Bash) or Linux (Wine). Builds each program with the bundled
# yerux.exe, runs it with the same stdin/args as run_all.sh and checks the saved goldens.
# Programs the native backend does not support yet are skipped. Also checks --version/doctor, `yerux run`, the
# default `.exe` output name, CRLF sources and a path with spaces.
#   tests/win_smoke.sh            examples + tests/fast.list
#   tests/win_smoke.sh --all      every program that has a golden
set -uo pipefail
cd "$(dirname "$0")/.."
source tests/windows_bundle.sh
windows_bundle || exit 2
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0; pass=0; skip=0
fail() { echo "FAIL: $*"; fails=$((fails+1)); }

# `/tmp/...` in a test is `\tmp` of the current drive for a PE: the runner does not have it
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) mkdir -p /c/tmp "/$(pwd | cut -d/ -f2)/tmp" ;; esac
[ "$("${windows_compiler[@]}" --version | tr -d '\r')" = "yerux $(cat VERSION)" ] || fail "--version"
"${windows_compiler[@]}" doctor >"$T/doctor.txt" 2>&1 || { cat "$T/doctor.txt"; fail "doctor"; }

# hello, default output name, `run`, CRLF source, path with spaces
mkdir "$T/with space"
printf 'fn main() {\r\n  print("hi")\r\n  print(6 * 7)\r\n}\r\n' >"$T/with space/hello crlf.yx"
hello=$(windows_path "$T/with space/hello crlf.yx") || exit 2
out="$("${windows_compiler[@]}" run "$hello" 2>&1 | tr -d '\r')"
[ "$out" = "$(printf 'hi\n42')" ] || fail "run with CRLF source and spaces in the path: '$out'"
"${windows_compiler[@]}" build "$hello" >/dev/null 2>&1 || fail "build with default output name"
[ -f "$T/with space/hello crlf.exe" ] || fail "default output should be hello crlf.exe"

# These must execute on Windows CI, including panic location and explicit exit.
required='^(io_prompt|io_stdin_bytes|io_exit|panic_option_expect|conc_spawn|conc_runtime|conc_channel_worker_panic|drop_worker|pe_fs|pe_fs_metadata|pe_net|pe_directory|pe_file_position|pe_remove_tree|pe_ffi|pe_flock|pe_process|process_detached|process_session|pe_stack|std_sql_basic|std_sql_txn|std_crypto|conc_thread_stack_overflow|stack_overflow_main|stack_overflow_frames|pe_path|std_path_native|std_path_windows|http_server_spool|std_net_unix)$'
names=""
if [ "${1:-}" = "--all" ]; then
  for f in examples/*.yx examples/real/*.yx tests/*.yx; do names="$names $f"; done
else
  for f in examples/*.yx; do names="$names $f"; done
  while read -r n; do [ -f "tests/$n.yx" ] && names="$names tests/$n.yx"; done <tests/fast.list
  names="$names tests/io_prompt.yx tests/io_stdin_bytes.yx tests/io_exit.yx tests/panic_option_expect.yx"
fi
if [ "${1:-}" != "--all" ]; then
  names="$names tests/conc_runtime.yx tests/conc_channel_worker_panic.yx tests/drop_worker.yx tests/pe_fs.yx tests/pe_fs_metadata.yx tests/pe_net.yx tests/pe_directory.yx tests/pe_file_position.yx tests/pe_remove_tree.yx tests/pe_ffi.yx tests/pe_flock.yx tests/pe_process.yx tests/process_detached.yx tests/process_session.yx tests/pe_stack.yx tests/std_sql_basic.yx tests/std_sql_txn.yx tests/std_crypto.yx tests/conc_thread_stack_overflow.yx tests/stack_overflow_main.yx tests/stack_overflow_frames.yx tests/pe_path.yx tests/std_path_native.yx tests/std_path_windows.yx tests/http_server_spool.yx tests/std_net_unix.yx"
fi
output=$(windows_path "$T/p.exe") || exit 2
for f in $names; do
  n="$(basename "$f" .yx)"
  # std_time_zone reads the zone database of the system (/usr/share/zoneinfo), which Windows does not have
  case "$n" in e[0-9]*|std_time_zone) continue;; esac
  [ -f "tests/expected/$n.out" ] && [ -f "tests/expected/$n.code" ] || continue
  if ! "${windows_compiler[@]}" build "$f" -o "$output" >/dev/null 2>"$T/err"; then
    if ! [[ "$n" =~ $required ]] && grep -Eq '^x64: unsupported: .*Windows target' "$T/err"; then skip=$((skip+1)); continue; fi
    fail "$n: native build"; head -n 3 "$T/err"; continue
  fi
  in=/dev/null; av=()
  [ -f "tests/$n.stdin" ] && in="tests/$n.stdin"
  [ -f "tests/$n.args" ] && mapfile -t av <"tests/$n.args"
  YX_IO_TEST=hello_env timeout 60 "${windows_runner[@]}" "$T/p.exe" "${av[@]}" >"$T/out" 2>"$T/errout" <"$in"; code=$?
  tr -d '\r' <"$T/out" >"$T/out.lf"
  if cmp -s "$T/out.lf" "tests/expected/$n.out" && [ "$code" = "$(cat "tests/expected/$n.code")" ]; then
    if [[ "$n" =~ $required ]] && [ -f "tests/expected/$n.stderr" ]; then
      # A native Windows build records the absolute source path in panic locations.
      sed -E 's@^  at [A-Za-z]:/.*/tests/@  at tests/@' "$T/errout" >"$T/err.relative"
      if ! cmp -s "$T/err.relative" "tests/expected/$n.stderr"; then
        fail "$n: stderr differs"; diff "tests/expected/$n.stderr" "$T/err.relative" | head -n 5
        continue
      fi
    fi
    pass=$((pass+1))
  else
    fail "$n: output or exit code differs (code $code)"; diff "tests/expected/$n.out" "$T/out.lf" | head -n 5
  fi
done

# functions of the system DLLs, which only Windows has
dll=$(windows_path "$T/dll.exe") || exit 2
if "${windows_compiler[@]}" build tests/windows/dll.yx -o "$dll" >/dev/null 2>"$T/err"; then
  out="$(timeout 60 "${windows_runner[@]}" "$T/dll.exe" 2>&1 | tr -d '\r')"
  if [ "$out" = "$(tr -d '\r' <tests/windows/dll.out)" ]; then pass=$((pass+1)); else fail "system DLL imports: '$out'"; fi
else
  fail "system DLL imports: build"; head -n 5 "$T/err"
fi

minidb=$(windows_path "$T/minidb.exe") || exit 2
if ! { "${windows_compiler[@]}" build examples/real/minidb/main.yx -o "$minidb" &&
         (cd "$T" && timeout 60 "${windows_runner[@]}" ./minidb.exe store.db put keep old &&
          timeout 60 "${windows_runner[@]}" ./minidb.exe store.db put keep new && timeout 60 "${windows_runner[@]}" ./minidb.exe store.db compact &&
          [ "$(timeout 60 "${windows_runner[@]}" ./minidb.exe store.db get keep | tr -d '\r')" = new ]); } >"$T/minidb.log" 2>&1; then
    cat "$T/minidb.log"
  fail "minidb compaction"
fi
echo "win_smoke: $pass passed, $skip skipped (native backend limits), $fails failed"
[ $fails -eq 0 ]
