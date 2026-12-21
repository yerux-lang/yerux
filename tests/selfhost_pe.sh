#!/usr/bin/env bash
# Cross-compile the Windows x64 smoke cases from Linux using an installed selfhost.
# Set WINE to a runner path to require execution, or use Wine from PATH if installed.
set -euo pipefail
cd "$(dirname "$0")/.."
driver=$(realpath -e "${1:?usage: $0 /path/to/yerux-self}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/tools" "$tmp/with space" "$tmp/child-dir"
printf supplied >"$tmp/child-dir/marker.txt"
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
  let image = env.current_exe().unwrap().replace("\\", "/")
  assert(image.ends_with("/args.exe"))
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
cat >"$tmp/capture-child.yx" <<'YX'
import std.io
import std.env
import std.fs

fn main() {
  let args = env.args()
  if args.len() > 1 && args.at(1).eq("sleep") { io.sleep_ms(10000); return }
  if args.len() > 1 && args.at(1).eq("early") { env.exit(19) }
  if args.len() > 1 && args.at(1).eq("directory") {
    let marker = fs.read_to_string("marker.txt").unwrap()
    let kept = env.get_or("YX_KEPT", "missing")
    assert(marker == "supplied")
    assert(kept == "雪")
    assert(!env.has("YX_REMOVED"))
    return
  }
  let diagnostic = String.from("error").repeat(20000)
  assert(io.write_stderr(diagnostic).is_ok())
  let data = io.read_all().unwrap()
  assert(io.write_stdout(data).is_ok())
  print(env.get_or("YX_CHILD_MESSAGE", "missing"))
  env.exit(37)
}
YX
build "$tmp/capture-child.yx" -o "$tmp/capture-child.exe"
cat >"$tmp/capture.yx" <<'YX'
import std.env
import std.process

fn main() {
  var command = process.command("capture-child.exe")
  command.set_stdin(process.Stdio.Piped)
  command.set_stdout(process.Stdio.Piped)
  command.set_stderr(process.Stdio.Piped)
  command.set_env("YX_CHILD_MESSAGE", "café")
  var child = process.start(command).unwrap()
  let input = String.from("stdin").repeat(20000)
  let out = child.communicate(input).unwrap()
  assert(out.status.code == 37)
  assert(out.stdout.eq("{input}café\n"))
  assert(out.stderr.eq(String.from("error").repeat(20000)))

  let empty = List<String>.new()
  let captured = process.run("capture-child.exe", empty).unwrap()
  assert(captured.status.code == 37 && captured.stderr.len() == 100000)
  assert(process.run_quiet("capture-child.exe", empty).unwrap().code == 37)

  var args = List<String>.new()
  args.push(String.from("sleep"))
  assert(process.run_timeout("capture-child.exe", args, 100).unwrap().is_none())

  var early = process.command("capture-child.exe")
  early.arg("early")
  early.set_stdin(process.Stdio.Piped)
  var stopped = process.start(early).unwrap()
  let early_output = stopped.communicate(input).unwrap()
  assert(early_output.status.code == 19)

  assert(env.set("YX_REMOVED", "parent").is_ok())
  let current = env.current_dir().unwrap()
  var changed = process.command("{current}/capture-child.exe")
  changed.arg("directory")
  changed.set_dir("child-dir")
  changed.clear_env()
  changed.set_env("YX_KEPT", "雪")
  let changed_output = process.run_command(changed).unwrap()
  assert(changed_output.status.success())
  print("subprocess capture ok")
}
YX
build "$tmp/capture.yx" -o "$tmp/capture.exe"
for binary in "$hello.exe" "$tmp/exit.exe" "$tmp/args.exe" "$tmp/process.exe" "$tmp/capture-child.exe" "$tmp/capture.exe"; do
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
  # Wine decodes Unix argv using the process locale, even when the parent suite uses LC_ALL=native.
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
(cd "$tmp" && execute 0 "$tmp/capture.exe" </dev/null)
diff -u <(printf 'subprocess capture ok\n') "$tmp/out"
[[ ! -s "$tmp/err" ]]
echo 'selfhost PE: 6 executables passed under Wine'
