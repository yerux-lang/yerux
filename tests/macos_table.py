#!/usr/bin/env python3
"""The programs of the tests/macos*.list tables built with a macOS `--target` (experimental; MACOS_TARGET, default macos-arm64).

Usage: macos_table.py YERUX --build DIR      build them into DIR with their expected results (for tests/macos_run.sh)
       macos_table.py YERUX --emulate QEMU   build them and run them under tests/macho_run.py (not macOS)

Run from the repository root. Every program of the lists has to build and to match tests/expected.
"""
import concurrent.futures
import os
import shutil
import subprocess
import sys
import tempfile


# the macOS target built: macos-arm64 or macos-x86_64
TARGET = os.environ.get("MACOS_TARGET", "macos-arm64")


def expected(name, kind):
    path = "tests/expected/%s.%s" % (name, kind)
    if os.path.exists(path):
        with open(path, "rb") as file:
            return file.read()
    return None


def side_file(name, kind):
    path = "tests/%s.%s" % (name, kind)
    return path if os.path.exists(path) else None


# table, how many times tests/macos_run.sh runs each of its programs, and whether the emulator can run them
TABLES = (("tests/macos.list", 1, True), ("tests/macos_threads.list", 20, True), ("tests/macos_net.list", 3, True),
          ("tests/macos_process.list", 3, True), ("tests/macos_sql.list", 1, True),
          ("tests/macos_ffi.list", 1, False), ("tests/macos_runtime.list", 5, True),
          ("tests/macos_debug.list", 1, True))


# the programs of this table are built with --debug; tests/NAME.symbols lists the names their symbol table must have
DEBUG_TABLE = "tests/macos_debug.list"


def build(yerux, source, directory, flags=()):
    name = os.path.basename(source)[:-3]
    out = os.path.join(directory, name)
    result = subprocess.run([yerux, "build", source, "--target", TARGET, "-o", out, *flags],
                            capture_output=True, timeout=300)
    if result.returncode:
        return name, "does not build: " + result.stderr.decode(errors="replace")[:300]
    for kind in ("out", "code", "stderr"):
        content = expected(name, kind)
        if content is not None:
            with open("%s.%s" % (out, kind), "wb") as file:
                file.write(content)
    for kind in ("args", "stdin", "symbols"):
        if side_file(name, kind):
            shutil.copy(side_file(name, kind), "%s.%s" % (out, kind))
    return name, None


def emulate(yerux, source, directory, qemu, flags=()):
    name, problem = build(yerux, source, directory, flags)
    if problem:
        return name, problem
    out = os.path.join(directory, name)
    args = []
    if side_file(name, "args"):
        with open(side_file(name, "args")) as file:
            args = file.read().splitlines()
    stdin = b""
    if side_file(name, "stdin"):
        with open(side_file(name, "stdin"), "rb") as file:
            stdin = file.read()
    try:
        result = subprocess.run([sys.executable, "tests/macho_run.py", out, out + ".elf", qemu] + args,
                                input=stdin, capture_output=True, timeout=600)  # std_sql_crash takes two minutes emulated
    except subprocess.TimeoutExpired:
        return name, "timeout"
    code = result.returncode if result.returncode >= 0 else 128 - result.returncode
    wrong = []
    if result.stdout != expected(name, "out"):
        wrong.append("stdout")
    if code != int(expected(name, "code")):
        wrong.append("exit code %d" % code)
    if expected(name, "stderr") not in (None, result.stderr):
        wrong.append("stderr")
    for path in (out, out + ".elf"):
        os.remove(path)
    return name, ("differs: " + ", ".join(wrong)) if wrong else None


def main():
    yerux, mode, where = sys.argv[1], sys.argv[2], sys.argv[3]
    sources, repeats, flags = [], {}, {}
    for table, times, emulated in TABLES:
        if mode == "--emulate" and not emulated:
            continue
        with open(table) as file:
            for line in file:
                if line.strip() and not line.startswith("#"):
                    sources.append(line.strip())
                    repeats[line.strip()] = times
                    flags[line.strip()] = ("--debug",) if table == DEBUG_TABLE else ()
    os.environ["YX_IO_TEST"] = "hello_env"
    with tempfile.TemporaryDirectory(prefix="yerux_macos.") as temporary:
        if mode == "--build":
            os.makedirs(where, exist_ok=True)
            def job(source):
                name, problem = build(yerux, source, where, flags[source])
                if not problem and repeats[source] > 1:
                    with open(os.path.join(where, name + ".repeat"), "w") as file:
                        file.write("%d\n" % repeats[source])
                return name, problem
        else:
            job = lambda source: emulate(yerux, source, temporary, where, flags[source])
        with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("MACOS_JOBS", "2"))) as pool:
            results = list(pool.map(job, sources))
    failed = [(name, problem) for name, problem in results if problem]
    for name, problem in failed:
        print("FAIL: %s %s" % (name, problem))
    print("macos table: %d programs, %d failures" % (len(results), len(failed)))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
