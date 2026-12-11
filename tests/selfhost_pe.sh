#!/usr/bin/env bash
# Cross-compile the Windows x64 smoke cases from Linux using an installed selfhost.
# Set WINE to a runner path to require execution, or use Wine from PATH if installed.
set -euo pipefail
cd "$(dirname "$0")/.."
driver=$(realpath -e "${1:?usage: $0 /path/to/yerux-self}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/tools" "$tmp/with space"
for utility in pwd mkdir mv mktemp rm uname realpath; do
  ln -s "$(type -P "$utility")" "$tmp/tools/$utility"
done
build() { PATH="$tmp/tools" YERUX_CC=/no/existe "$driver" build --target windows "$@"; }

hello="$tmp/with space/hello"
printf 'fn main() {\r\n  print("hola mundo")\r\n}\r\n' >"$hello.yx"
build "$hello.yx"
build tests/io_exit.yx -o "$tmp/exit.exe"
cat >"$tmp/args.yx" <<'YX'
import std.env

fn main() {
  let args = env.args()
  assert(args.len() == 6)
  for i in 1..args.len() { print("[{args.at(i)}]") }
  env.exit(37)
}
YX
build "$tmp/args.yx" -o "$tmp/args.exe"
cat >"$tmp/process.yx" <<'YX'
import std.process
import std.io

fn main() {
  var args = List<String>.new()
  args.push(String.from("dos palabras"))
  args.push(String.new())
  args.push(String.from("café 東京"))
  args.push(String.from("C:\\con espacios\\"))
  args.push(String.from("literal \"quoted\""))
  let status = process.run_inherited("args.exe", args).unwrap()
  assert(status.code == 37)
  assert(status.signal == 0)
  match process.run_inherited("yerux-file-does-not-exist.exe", args) {
    Ok(_) => { panic("started a missing program") }
    Err(e) => { assert(e.kind == io.IoErrorKind.NotFound) }
  }
}
YX
build "$tmp/process.yx" -o "$tmp/process.exe"
for binary in "$hello.exe" "$tmp/exit.exe" "$tmp/args.exe" "$tmp/process.exe"; do
  python3 tests/pe_check.py --selfhost-stage1 "$binary"
done
if build tests/native_linux_memory.yx -o "$tmp/linux.exe" >"$tmp/linux.log" 2>&1; then
  echo 'Windows build accepted Linux memory syscalls' >&2
  exit 1
fi
grep -Eq 'raw system call 9 .*Windows target' "$tmp/linux.log"
[[ ! -e "$tmp/linux.exe" ]]

wine=${WINE:-$(command -v wine || command -v wine64 || true)}
if [[ -z "$wine" ]]; then
  echo 'selfhost PE: layout and Linux syscall rejection ok; Wine unavailable'
  exit 0
fi
export WINEDEBUG=${WINEDEBUG:--all}
execute() {
  local expected=$1 status=0
  shift
  # Wine decodes Unix argv using the process locale, even when the parent suite uses LC_ALL=C.
  LC_ALL=C.UTF-8 timeout 60 "$wine" "$@" >"$tmp/out" 2>"$tmp/err" || status=$?
  if [[ $status != "$expected" ]]; then
    cat "$tmp/out" "$tmp/err" >&2
    echo "exit status $status, expected $expected" >&2
    return 1
  fi
}
execute 0 "$hello.exe"
diff -u <(printf 'hola mundo\n') "$tmp/out"
execute "$(cat tests/expected/io_exit.code)" "$tmp/exit.exe"
diff -u tests/expected/io_exit.out "$tmp/out"
diff -u tests/expected/io_exit.stderr "$tmp/err"
execute 37 "$tmp/args.exe" 'dos palabras' '' 'café 東京' 'C:\con espacios\' 'literal "quoted"'
diff -u <(printf '%s\n' '[dos palabras]' '[]' '[café 東京]' '[C:\con espacios\]' '[literal "quoted"]') "$tmp/out"
cp "$tmp/out" "$tmp/args.out"
(cd "$tmp" && execute 0 "$tmp/process.exe")
diff -u "$tmp/args.out" "$tmp/out"
[[ ! -s "$tmp/err" ]]
echo 'selfhost PE: 4 executables passed under Wine'
