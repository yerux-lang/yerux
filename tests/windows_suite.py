#!/usr/bin/env python3
"""The suite of tests/run_all.sh, run natively on Windows with the Windows build of the compiler.

    python tests/windows_suite.py BUNDLE [PATTERN...]      BUNDLE: output of tools/build_windows_selfhost.sh

Programs: every program of run_all.sh is built with yerux.exe, run with the same stdin and arguments and compared with
the same goldens; every e#### must say what its golden says. Scripts: the auxiliary checks of run_all.sh, under Git
Bash. What Windows does not support is listed with its reason in tests/windows.skip. A listed program still runs: one
that passes is an error, so the list cannot keep what works. It needs Git for Windows (bash).
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
EXPECTED = ROOT / "tests/expected"
SKIP = ROOT / "tests/windows.skip"


def skip_list():
    listed = {"program": {}, "script": {}}
    for number, line in enumerate(SKIP.read_text(encoding="utf-8").splitlines(), 1):
        if not line or line.startswith("#"):
            continue
        parts = line.split("|", 2)
        if len(parts) != 3 or parts[0] not in listed or not parts[2].strip() or parts[1] in listed[parts[0]]:
            raise SystemExit(f"{SKIP.name}:{number}: not a new `program|name|reason` or `script|name|reason`")
        listed[parts[0]][parts[1]] = parts[2]
    return listed


def programs():
    found = [*sorted((ROOT / "examples").glob("*.yx")), *sorted((ROOT / "examples/real").glob("*.yx")),
             ROOT / "examples/real/minilang/minilang.yx", ROOT / "examples/real/jql/jql.yx",
             *sorted((ROOT / "tests").glob("*.yx"))]
    return [path.relative_to(ROOT).as_posix() for path in found]


def scripts():
    text = (ROOT / "tests/run_all.sh").read_text(encoding="utf-8")
    block = text.split("\nAUX=(\n", 1)[1].split("\n)\n", 1)[0]
    found = []
    for line in block.splitlines():
        entry = line.strip()
        if not entry or entry.startswith("#"):
            continue
        name, command = entry[1:-1].split("|", 1)
        found.append((name, command))
    return found


def run(command, seconds, **options):
    """(status, stdout, stderr); status None when it ran out of time, with its whole process tree ended."""
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        stdin = options.pop("stdin", subprocess.DEVNULL)
        process = subprocess.Popen(command, stdin=stdin, stdout=out, stderr=err, **options)
        try:
            status = process.wait(timeout=seconds)
        except subprocess.TimeoutExpired:
            subprocess.run(["taskkill", "/T", "/F", "/PID", str(process.pid)], capture_output=True)
            process.kill()
            process.wait()
            status = None
        out.seek(0)
        err.seek(0)
        return status, out.read(), err.read()


def head(data, lines=8):
    return "\n".join("    " + line for line in data.decode("utf-8", "replace").splitlines()[:lines])


def difference(label, want, got):
    want_lines, got_lines = want.split(b"\n"), got.split(b"\n")
    at = next((i for i, (a, b) in enumerate(zip(want_lines, got_lines)) if a != b), min(len(want_lines), len(got_lines)))
    expected = want_lines[at] if at < len(want_lines) else b"<end>"
    actual = got_lines[at] if at < len(got_lines) else b"<end>"
    return f"  {label} differs at line {at + 1}: expected {expected[:200]!r}, got {actual[:200]!r}"


def check_program(yerux, env, work, source):
    """None when it matches its golden, else what differs."""
    name = Path(source).stem
    if re.match(r"e[0-9]", name):
        status, _, err = run([yerux, "check", source], 120, cwd=ROOT, env=env)
        golden = EXPECTED / (name + ".err")
        if status == 0:
            return "  check accepted it"
        if not golden.exists():
            return "  no golden"
        want = golden.read_bytes()
        return None if err == want else difference("diagnostic", want, err) + f"\n  status {status}\n" + head(err)
    golden = EXPECTED / (name + ".out")
    code = EXPECTED / (name + ".code")
    exe = work / (name + ".exe")
    flags = ["--no-opt"] if name == "ra_shrinkwrap" else []
    status, out, err = run([yerux, "build", source, *flags, "-o", str(exe)], 180, cwd=ROOT, env=env)
    if status != 0:
        return f"  build failed (status {status})\n" + head(err or out)
    if not golden.exists() or not code.exists():
        return "  no golden"
    arguments = ROOT / "tests" / (name + ".args")
    arguments = arguments.read_text(encoding="utf-8").splitlines() if arguments.exists() else []
    feed = ROOT / "tests" / (name + ".stdin")
    with open(feed if feed.exists() else os.devnull, "rb") as stdin:
        status, out, err = run([str(exe), *arguments], 60, cwd=ROOT, env=env, stdin=stdin)
    exe.unlink(missing_ok=True)
    problems = []
    if status != int(code.read_text()):
        problems.append(f"  status {status}, expected {code.read_text().strip()}")
    if out != golden.read_bytes():
        problems.append(difference("stdout", golden.read_bytes(), out))
    stderr = golden.with_suffix(".stderr")
    if stderr.exists() and err != stderr.read_bytes():
        problems.append(difference("stderr", stderr.read_bytes(), err))
    elif problems and err:
        problems.append(head(err))
    return "\n".join(problems) or None


# The scripts and their Python helpers were written for Linux. Python here writes text with LF, as there.
SITE = """\
import builtins, io, sys
_open = io.open
def open(file, mode="r", buffering=-1, encoding=None, errors=None, newline=None, closefd=True, opener=None):
    if newline is None and "b" not in mode and any(letter in mode for letter in "wax+"):
        newline = "\\n"
    return _open(file, mode, buffering, encoding, errors, newline, closefd, opener)
io.open = builtins.open = open
# and names are joined with `/`, as the programs under test are given them and print them back
import os.path
_join = os.path.join
def join(*parts):
    joined = _join(*parts)
    return joined.replace(bytes([92]), b"/") if isinstance(joined, bytes) else joined.replace(chr(92), "/")
os.path.join = join
for stream in (sys.stdout, sys.stderr):
    if stream is not None:
        stream.reconfigure(newline="\\n")
"""


def msys(path):
    """`D:/a/b` as the shell names it, `/d/a/b`: scripts take a name without the slash in front as relative."""
    text = Path(path).as_posix()
    return f"/{text[0].lower()}{text[2:]}" if text[1:2] == ":" else text


def script_environment(env, work, home):
    """PATH with `python3`, temporary files named as Windows names them (so the shell does not rewrite them when it
    passes them to a program) and Python text files with LF."""
    shim, temporary = work / "shim", work / "tmp"
    shim.mkdir()
    temporary.mkdir()
    python = Path(sys.executable).as_posix()
    (shim / "python3").write_text(f'#!/bin/sh\nexec "{python}" "$@"\n', encoding="utf-8", newline="\n")
    (shim / "sitecustomize.py").write_text(SITE, encoding="utf-8")
    # As in run_all.sh, the scripts find the compiler by themselves (no YERUX_BIN); `$Y` is only for the command line
    # of one of them.
    return dict(env, Y=msys(home / "yerux-self.exe"), YERUX_CI_PREBUILT="1", YERUX_NO_REBUILD="1", LC_ALL="C.UTF-8",
                PYTHONUTF8="1", PYTHONPATH=str(shim), SUITE_TMPDIR=temporary.as_posix(),
                # the limits of the fuzzers: a process takes longer to start here, and the scripts run side by side
                MUTATE_TIMEOUT="60", DIAG_TIMEOUT="180",
                PATH=str(shim) + os.pathsep + env["PATH"])


# Run in the shell before each script. TMPDIR is set there: a variable bash inherits is rewritten to `/tmp/..`, which it
# rewrites again in the arguments of a program. The same for a `/tmp/..` template of `mktemp`.
PRELUDE = """\
export TMPDIR="$SUITE_TMPDIR"
mktemp() {
  local argument arguments=()
  for argument in "$@"; do
    [[ $argument != /tmp/* ]] || argument="$SUITE_TMPDIR/${argument#/tmp/}"
    arguments+=("$argument")
  done
  command mktemp "${arguments[@]}"
}
export -f mktemp
"""


def git_bash():
    """The bash of Git for Windows: the one in System32 starts another system."""
    git = shutil.which("git")
    for parent in Path(git).resolve().parents if git else []:
        if (parent / "bin/bash.exe").is_file():
            return str(parent / "bin/bash.exe")
    raise SystemExit("Git for Windows (bash.exe) is required")


def install(bundle):
    """The bundle where the scripts look for the compiler, also under the name they use."""
    home = ROOT / "target/selfhost-native"
    if home.exists():
        raise SystemExit(f"{home} already exists")
    shutil.copytree(bundle, home)
    shutil.copyfile(home / "yerux.exe", home / "yerux-self.exe")
    return home


def check_script(bash, env, command, seconds):
    """(problem or None, what a passing script says it left out, seconds)."""
    began = time.monotonic()
    status, out, err = run([bash, "-c", PRELUDE + command], seconds, cwd=ROOT, env=env)
    took = time.monotonic() - began
    if status == 0:
        lines = (out + b"\n" + err).decode("utf-8", "replace").splitlines()
        return None, [line[:200] for line in lines if re.search(r"\bskip", line, re.IGNORECASE)][:5], took
    reason = f"  ran out of {seconds} s" if status is None else f"  status {status}"
    lines = (out + b"\n" + err).decode("utf-8", "replace").splitlines()
    marked = [line for line in lines if re.search(r"FAIL|[Ee]rror|not supported|not found|No such", line)][:12]
    tail = [line for line in lines if line.strip()][-30:]
    return "\n".join([reason, *("    " + line[:300] for line in [*marked, "...", *tail])]), [], took


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("patterns", nargs="*", help="only the programs and scripts whose name matches one")
    parser.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 2)
    parser.add_argument("--script-deadline", type=int, default=2700, help="seconds for one script")
    args = parser.parse_args()
    if os.name != "nt":
        parser.error("this suite runs on Windows")
    sys.stdout.reconfigure(encoding="utf-8", errors="replace", line_buffering=True)
    listed = skip_list()
    wanted = lambda name: not args.patterns or any(re.search(pattern, name) for pattern in args.patterns)
    all_programs, all_scripts = programs(), scripts()
    known = {"program": {Path(p).stem for p in all_programs}, "script": {name for name, _ in all_scripts}}
    failures = [f"tests/windows.skip lists an unknown {kind}: {name}"
                for kind in listed for name in listed[kind] if name not in known[kind]]

    # `/tmp/..` in a test is `\tmp` of the current drive for a Windows program
    for folder in (Path(ROOT.anchor) / "tmp", Path(os.environ.get("SystemDrive", "C:") + "\\") / "tmp"):
        folder.mkdir(exist_ok=True)
    home = install(args.bundle.resolve())
    env = os.environ.copy()
    env.update(YERUX_LOCS="1", YX_IO_TEST="hello_env")
    yerux = str(home / "yerux.exe")
    with tempfile.TemporaryDirectory(prefix="yerux-suite-") as directory:
        # the long name: the compiler prints it, and TEMP may hold the 8.3 one (RUNNER~1)
        work = Path(os.path.realpath(directory))
        chosen = [p for p in all_programs if wanted(Path(p).stem)]
        start = time.monotonic()
        with ThreadPoolExecutor(args.jobs) as pool:
            results = list(pool.map(lambda p: check_program(yerux, env, work, p), chosen))
        matched = skipped = 0
        for source, problem in zip(chosen, results):
            name = Path(source).stem
            reason = listed["program"].get(name)
            if reason and problem:
                skipped += 1
                print(f"UNSUPPORTED {name}: {reason}")
            elif reason:
                failures.append(f"{name}: passes, remove it from tests/windows.skip")
            elif problem:
                failures.append(f"{name}:\n{problem}")
                print(f"FAIL {name}\n{problem}")
            else:
                matched += 1
        print(f"programs: {matched} match, {skipped} unsupported, "
              f"{len(chosen) - matched - skipped} fail, in {time.monotonic() - start:.0f} s")

        bash = git_bash()
        script_env = script_environment(env, work, home)
        chosen = [(name, command) for name, command in all_scripts if wanted(name)]
        passed = skipped = 0
        for name, _ in chosen:
            if name in listed["script"]:
                skipped += 1
                print(f"UNSUPPORTED script {name}: {listed['script'][name]}")
        ready = [(name, command) for name, command in chosen if name not in listed["script"]]
        with ThreadPoolExecutor(min(args.jobs, 4)) as pool:
            done = pool.map(lambda entry: check_script(bash, script_env, entry[1], args.script_deadline), ready)
            for (name, _), (problem, left_out, took) in zip(ready, done):
                print(f"{'FAIL' if problem else 'PASS'} script {name} ({took:.0f} s)")
                for line in left_out:
                    print(f"    (says) {line}")
                if problem:
                    failures.append(f"script {name}:\n{problem}")
                    print(problem)
                else:
                    passed += 1
        print(f"scripts: {passed} pass, {skipped} unsupported, {len(chosen) - passed - skipped} fail")
    if failures:
        print(f"\nFAILED ({len(failures)}):")
        for failure in failures:
            print(failure.splitlines()[0])
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
