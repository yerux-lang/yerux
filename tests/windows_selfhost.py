#!/usr/bin/env python3
"""Smoke-test the Windows PE compiler on Windows or through Wine on Linux."""
import argparse
import os
from pathlib import Path, PureWindowsPath
import shutil
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--wine", help="Wine executable or wrapper on a Linux host")
    args = parser.parse_args()
    if os.name != "nt" and not args.wine:
        parser.error("use --wine outside Windows")

    env = os.environ.copy()
    if os.name == "nt":
        system_root = os.environ.get("SystemRoot") or os.environ.get("SYSTEMROOT") or r"C:\Windows"
        env["PATH"] = str(Path(system_root) / "System32")
    env["YERUX_CC"] = "yerux-test-missing-c-compiler.exe"

    with tempfile.TemporaryDirectory(prefix="yerux-windows-") as directory:
        root = Path(directory)
        sources = root / "source café"
        sources.mkdir()
        compiler = root / "compiler café"
        shutil.copytree(args.bundle, compiler)
        if os.name == "nt":
            scratch = root / "tmp café"
            scratch.mkdir()
            env["TEMP"] = env["TMP"] = str(scratch)

        def run(executable, *arguments, status=0, timeout=60):
            command = [str(executable), *map(str, arguments)]
            if args.wine:
                command.insert(0, args.wine)
            result = subprocess.run(command, cwd=sources, env=env, timeout=timeout,
                                    stdin=subprocess.DEVNULL, capture_output=True,
                                    encoding="utf-8", errors="replace")
            assert result.returncode == status, (
                f"{command!r}: status {result.returncode}, expected {status}\n"
                f"stdout: {result.stdout}\nstderr: {result.stderr}"
            )
            if status == 0:
                assert not result.stderr, f"{command!r}: {result.stderr}"
            return result

        yerux = compiler / "yerux.exe"
        version = (compiler / "runtime" / "VERSION").read_text(encoding="utf-8").strip()
        assert version and run(yerux, "--version").stdout.strip() == f"yerux {version}"
        doctor = run(yerux, "doctor").stdout
        assert "native:      ok" in doctor
        binary = next(line.split(":", 1)[1].strip()
                      for line in doctor.splitlines() if line.strip().startswith("binary:"))
        windows_sources = PureWindowsPath(binary).parent.parent / sources.name

        (sources / "hello café.yx").write_text(
            'fn main() { print("hola mundo") }\n', encoding="utf-8"
        )
        run(yerux, "build", r".\hello café.yx")
        hello = sources / "hello café.exe"
        with hello.open("rb") as image:
            assert image.read(2) == b"MZ"
        assert run(hello).stdout == "hola mundo\n"

        (sources / "message.yx").write_text(
            'pub fn greeting() -> String { return String.from("café 東京") }\n', encoding="utf-8"
        )
        (sources / "arguments.yx").write_text(
            "import message\nimport std.env\n"
            "fn main() {\n"
            "  print(message.greeting())\n"
            "  let args = env.args()\n"
            "  for i in 1..args.len() { print(args.at(i)) }\n"
            "  env.exit(37)\n"
            "}\n",
            encoding="utf-8",
        )
        entry = windows_sources / "arguments.yx"
        run(yerux, "check", entry)
        arguments = ["dos palabras", "", 'literal "quoted"', "café", "C:\\trailing\\"]
        expected = "café 東京\n" + "\n".join(arguments) + "\n"
        run(yerux, "build", entry, "-o", "programa café.exe")
        result = run(sources / "programa café.exe", *arguments, status=37)
        assert result.stdout == expected and not result.stderr, result
        result = run(yerux, "run", entry, "--", *arguments, status=37)
        assert result.stdout == expected and not result.stderr, result

        (sources / "invalid.yx").write_text(
            'fn wrong() -> Int { return "text" }\nfn main() {}\n', encoding="utf-8"
        )
        result = run(yerux, "check", "invalid.yx", status=1)
        assert "error:" in result.stderr and "Int" in result.stderr, result.stderr
        assert not list(sources.glob(".yerux-self.*"))
        if os.name == "nt":
            assert not list(scratch.iterdir())

    print("Windows selfhost: version, doctor, check, build, and run passed")


if __name__ == "__main__":
    main()
