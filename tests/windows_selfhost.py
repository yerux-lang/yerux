#!/usr/bin/env python3
"""Smoke-test the Windows PE compiler on Windows or through Wine on Linux."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path, PureWindowsPath
import shutil
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--wine", help="Wine executable or wrapper on a Linux host")
    parser.add_argument("--git", action="store_true",
                        help="also test Git dependencies under Wine with Git for Windows on WINEPATH")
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

        def run(executable, *arguments, status=0, timeout=60, cwd=sources):
            command = [str(executable), *map(str, arguments)]
            if args.wine:
                command.insert(0, args.wine)
            result = subprocess.run(command, cwd=cwd, env=env, timeout=timeout,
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
        (project, middle, leaf) = (root / name for name in ("app café", "middle", "leaf café"))
        for directory in (project, middle, leaf):
            (directory / "src").mkdir(parents=True)

        def manifest(directory, name, dependencies=""):
            (directory / "yerux.toml").write_text(
                f'[package]\nname = "{name}"\nversion = "0.1.0"\n[dependencies]\n{dependencies}',
                encoding="utf-8",
            )

        manifest(project, "app", "middle = '../middle'\n")
        manifest(middle, "middle", "leaf = '..\\leaf café'\n")
        manifest(leaf, "leaf")
        (leaf / "src" / "lib.yx").write_text(
            'pub fn number() -> Int { return 42 }\n', encoding="utf-8")
        (middle / "src" / "lib.yx").write_text(
            'import leaf\npub fn number() -> Int { return leaf.number() }\n', encoding="utf-8")
        (project / "src" / "main.yx").write_text(
            'import middle\nfn main() { print(middle.number()) }\n', encoding="utf-8")

        missing = run(yerux, "check", "--locked", cwd=project, status=1)
        assert "missing or legacy yerux.lock" in missing.stderr
        with ThreadPoolExecutor(max_workers=2) as executor:
            pending = [executor.submit(run, yerux, "lock", cwd=project) for _ in range(2)]
            for task in pending:
                task.result()
        lockfile = project / "yerux.lock"
        lock = lockfile.read_bytes()
        assert b'name = "leaf"' in lock and b'name = "middle"' in lock
        run(yerux, "check", r"src\main.yx", "--locked", cwd=project)
        run(yerux, "build", "--locked", cwd=project)
        assert run(project / "target" / "app.exe").stdout == "42\n"
        assert run(yerux, "run", "--locked", cwd=project).stdout == "42\n"
        assert lockfile.read_bytes() == lock
        crlf_lock = lock.replace(b"\n", b"\r\n")
        lockfile.write_bytes(crlf_lock)
        run(yerux, "lock", "--locked", cwd=project)
        assert lockfile.read_bytes() == crlf_lock
        assert not list(project.glob(".yerux.lock.*"))

        if os.name == "nt" or args.git:
            git = shutil.which("git")
            assert git, "Git is required for the Git dependency smoke test"
            if os.name == "nt":
                env["PATH"] += os.pathsep + str(Path(git).parent)
            # Keep the transitive path dependency inside the Git checkout.
            shutil.copytree(leaf, middle / "leaf")
            manifest(middle, "middle", "leaf = './leaf'\n")
            commands = [
                ["init", "--quiet"], ["add", "."],
                ["-c", "user.name=Yerux", "-c", "user.email=yerux@example.invalid",
                 "commit", "--quiet", "-m", "fixture"],
                ["tag", "v0.1.0"],
            ]
            for command in commands:
                subprocess.run([git, "-C", str(middle), *command], check=True,
                               capture_output=True, timeout=30)
            manifest(project, "app", 'middle = { git = "../middle", tag = "v0.1.0" }\n')
            stale = run(yerux, "check", "--locked", cwd=project, status=1)
            assert "yerux.lock" in stale.stderr
            run(yerux, "lock", cwd=project)
            assert b'kind = "git-local"' in lockfile.read_bytes()
            assert run(yerux, "run", "--locked", cwd=project).stdout == "42\n"

        assert not list(sources.glob(".yerux-self.*"))
        if os.name == "nt":
            assert not list(scratch.iterdir())

    print("Windows selfhost: version, doctor, check, build, run, and project dependencies passed")


if __name__ == "__main__":
    main()
