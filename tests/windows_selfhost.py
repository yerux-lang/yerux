#!/usr/bin/env python3
"""Smoke-test the Windows PE compiler on Windows or through Wine on Linux."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path, PureWindowsPath
import shutil
import subprocess
import tempfile


def check_lsp(command, env, directory, windows_sources):
    uri = (windows_sources / "buffer café.yx").as_uri()
    source = "import message\nfn main(){print(message.number())}\n"
    messages = [
        {"id": 1, "method": "initialize", "params": {}},
        {"method": "textDocument/didOpen", "params": {"textDocument": {
            "uri": uri, "version": 1, "languageId": "yerux", "text": source}}},
        {"id": 2, "method": "textDocument/definition", "params": {
            "textDocument": {"uri": uri}, "position": {"line": 1, "character": 25}}},
        {"id": 3, "method": "textDocument/formatting", "params": {
            "textDocument": {"uri": uri}, "options": {"tabSize": 2, "insertSpaces": True}}},
        {"id": 4, "method": "shutdown"},
        {"method": "exit"},
    ]
    frames = bytearray()
    for message in messages:
        body = json.dumps({"jsonrpc": "2.0", **message}).encode()
        frames.extend(f"Content-Length: {len(body)}\r\n\r\n".encode() + body)
    result = subprocess.run([*command, "lsp", "--stdio"], cwd=directory, env=env, input=frames,
                            capture_output=True, timeout=60, check=True)
    replies = {}
    diagnostics = []
    data = result.stdout
    while data:
        header, data = data.split(b"\r\n\r\n", 1)
        size = int(header.removeprefix(b"Content-Length: "))
        response = json.loads(data[:size])
        data = data[size:]
        if "id" in response:
            replies[response["id"]] = response["result"]
        elif response["method"] == "textDocument/publishDiagnostics":
            diagnostics.append(response["params"]["diagnostics"])
    assert replies[1]["capabilities"]["definitionProvider"] and replies[4] is None
    assert diagnostics == [[]], diagnostics
    assert replies[2]["uri"] == (windows_sources / "message.yx").as_uri(), replies[2]
    assert "fn main() {" in replies[3][0]["newText"], replies[3]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--wine", help="Wine executable or wrapper on a Linux host")
    parser.add_argument("--rebuild", action="store_true",
                        help="rebuild the bundled stages twice and smoke-test the second generation")
    parser.add_argument("--git", action="store_true",
                        help="also test Git dependencies under Wine with Git for Windows on WINEPATH")
    args = parser.parse_args()
    if os.name != "nt" and not args.wine:
        parser.error("use --wine outside Windows")

    env = os.environ.copy()
    if os.name == "nt":
        system_root = os.environ.get("SystemRoot") or os.environ.get("SYSTEMROOT") or r"C:\Windows"
        env["PATH"] = str(Path(system_root) / "System32")
    env["YERUX_CC"] = "yerux-test-missing-tool.exe"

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
        windows_root = PureWindowsPath(binary).parent.parent
        windows_sources = windows_root / sources.name

        if args.rebuild:
            checkout = Path(__file__).resolve().parent.parent
            executables = sorted(image.name for image in compiler.glob("*.exe"))
            first = root / "generation 1 café"
            second = root / "generation 2 café"
            env["YERUX_SELFHOST_STAGE_STACK"] = "1"
            for number, generation in enumerate((first, second), 1):
                shutil.copytree(compiler / "runtime", generation / "runtime")
                for image in executables:
                    stage = "yerux-self" if image == "yerux.exe" else Path(image).stem
                    print(f"Windows selfhost generation {number}: {stage}", flush=True)
                    run(yerux, "build", f"selfhost/{stage}.yx", "-o",
                        windows_root / generation.name / image, timeout=240, cwd=checkout)
                yerux = generation / "yerux.exe"
            del env["YERUX_SELFHOST_STAGE_STACK"]
            for image in executables:
                assert (first / image).read_bytes() == (second / image).read_bytes(), (
                    f"Windows selfhost generations differ in {image}")
            print(f"Windows selfhost fixed point: {len(executables)} identical executables")
            assert run(yerux, "--version").stdout.strip() == f"yerux {version}"

        (sources / "hello café.yx").write_text(
            'fn main() { print("hola mundo") }\n', encoding="utf-8"
        )
        run(yerux, "build", r".\hello café.yx")
        hello = sources / "hello café.exe"
        with hello.open("rb") as image:
            assert image.read(2) == b"MZ"
        assert run(hello).stdout == "hola mundo\n"

        # A relative name: the files land next to the input, and messages name it as typed.
        nested = sources / "relative café"
        nested.mkdir()
        (nested / "rel.yx").write_text('fn main() { let n = [1]\n print(n.len()) }\n', encoding="utf-8")
        run(yerux, "build", r"relative café\rel.yx")
        assert run(nested / "rel.exe").stdout == "1\n"
        assert run(yerux, "run", r"relative café\rel.yx").stdout == "1\n"
        run(yerux, "build", "rel.yx", cwd=nested)
        run(yerux, "obj", "build", r"relative café\rel.yx")
        assert (nested / "rel.yxo").is_file()
        (nested / "bad.yx").write_text('fn main() { let n: Int = "one" }\n', encoding="utf-8")
        for command in ("check", "build"):
            result = run(yerux, command, r"relative café\bad.yx", status=1)
            assert " --> relative café/bad.yx:1:" in result.stderr, result.stderr
        (nested / "boom.yx").write_text('fn main() { panic("boom") }\n', encoding="utf-8")
        result = run(yerux, "run", r"relative café\boom.yx", status=101)
        assert "relative café/boom.yx:1" in result.stderr, result.stderr

        tools = sources / "tools café"
        tools.mkdir()
        example = tools / "demo.yx"
        example.write_text("fn main(){let answer=42;print(answer)}\n", encoding="utf-8")
        file = r"tools café\demo.yx"
        assert "Id:666e" in run(yerux, "tokens", file).stdout
        assert "1:Id:666e" in run(yerux, "tokens-positioned", file).stdout
        assert "File([Item" in run(yerux, "ast-file", file).stdout
        assert "symbol:@:main:function:private:main" in run(yerux, "resolve-file", file).stdout
        assert "type:answer:Int" in run(yerux, "types-file", file).stdout
        (sources / "expression.yx").write_text("1+2\n", encoding="utf-8")
        (sources / "statement.yx").write_text("while true { break }\n", encoding="utf-8")
        assert "Bin(2b,Int(1),Int(2))" in run(yerux, "ast-expr", "expression.yx").stdout
        assert "While(" in run(yerux, "ast-stmt", "statement.yx").stdout
        assert "answer" in run(yerux, "locals-file", file).stdout
        assert "fn f0 main(" in run(yerux, "ir", file, "--full", "--no-opt").stdout
        formatted = run(yerux, "fmt", "--stdout", file).stdout
        assert "let answer = 42" in formatted
        run(yerux, "fmt", "--check", tools.name, status=1)
        run(yerux, "fmt", tools.name)
        assert example.read_text(encoding="utf-8") == formatted
        run(yerux, "fmt", "--check", tools.name)
        module = tools / "message.yx"
        module.write_text("/// A number.\npub fn number() -> Int { return 42 }\n", encoding="utf-8")
        run(yerux, "doc", tools.name, "-o", r"docs\md")
        assert "A number." in (sources / "docs/md/message.md").read_text(encoding="utf-8")
        run(yerux, "doc", "--html", r"tools café\message.yx", "-o", r"docs\html")
        assert "message.html" in (sources / "docs/html/index.html").read_text(encoding="utf-8")
        archive = r"tools café\message.yxo"
        run(yerux, "obj", "build", r"tools café\message.yx", "-o", archive)
        assert "entry message.yx" in run(yerux, "obj", "info", archive).stdout
        assert "up to date" in run(yerux, "obj", "check", archive).stdout
        (sources / "app.yx").write_text("import message\nfn main() { print(message.number()) }\n",
                                         encoding="utf-8")
        assert run(yerux, "run", "app.yx", "--obj", archive).stdout == "42\n"
        shutil.copyfile(module, sources / "message.yx")
        command = [str(yerux)] if not args.wine else [args.wine, str(yerux)]
        check_lsp(command, env, sources, windows_sources)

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

        # The project runner must discover fixtures and resolve locked imports using only Win32 tools.
        tests = project / "tests"
        nested = tests / "sub café"
        nested.mkdir(parents=True)
        (tests / "math café.yx").write_text(
            'import middle\ntest "locked path dependency" { assert(middle.number() == 42) }\n',
            encoding="utf-8",
        )
        (nested / "measure.yx").write_text(
            'import middle\ntest "excluded nested test" { assert(false) }\n'
            'bench "nested dependency" { assert(middle.number() == 42) }\n',
            encoding="utf-8",
        )
        for skipped in (".hidden", "target", "node_modules"):
            hidden = tests / skipped
            hidden.mkdir()
            (hidden / "invalid.yx").write_text('bench "must skip" { missing() }\n', encoding="utf-8")
        result = run(yerux, "test", "--locked", cwd=project)
        assert "test result: ok. 1 passed; 0 failed" in result.stdout, result.stdout
        result = run(yerux, "test", r".\tests\math café.yx", cwd=project)
        assert "test result: ok. 1 passed; 0 failed" in result.stdout, result.stdout
        result = run(yerux, "bench", "--locked", "--runs", "1", cwd=project)
        assert "nested dependency" in result.stdout and "1 measured; 0 failed" in result.stdout
        assert lockfile.read_bytes() == crlf_lock

        # Manifest commands must accept backslashes/Unicode, publish consistent locks and leave
        # the previous manifest and lock intact after an unsuccessful resolution.
        generated = sources / "starter"
        run(yerux, "new", r".\starter", "--template", "lib")
        assert run(yerux, "run", cwd=generated).stdout == "5\n"
        result = run(yerux, "test", "--locked", cwd=generated)
        assert "test result: ok. 1 passed; 0 failed" in result.stdout
        app = sources / "app"
        app.mkdir()
        run(yerux, "init", cwd=app)
        app_manifest = app / "yerux.toml"
        app_lock = app / "yerux.lock"
        original = app_manifest.read_bytes()
        failed = run(yerux, "init", cwd=app, status=1)
        assert "project files already exist" in failed.stderr
        assert app_manifest.read_bytes() == original
        app_manifest.write_bytes(original.replace(b"\n", b"\r\n"))
        run(yerux, "add", "leaf", "--path", r"..\..\leaf café", "--version", "=0.1.0", cwd=app)
        manifest_bytes = app_manifest.read_bytes()
        lock_bytes = app_lock.read_bytes()
        assert b'name = "leaf"' in lock_bytes
        failed = run(yerux, "add", "leaf", "--path", r"..\..\leaf café", "--version", "=9.0.0",
                     cwd=app, status=1)
        assert "does not satisfy" in failed.stderr
        assert app_manifest.read_bytes() == manifest_bytes and app_lock.read_bytes() == lock_bytes
        run(yerux, "check", "yerux.toml", "--locked", cwd=app)
        run(yerux, "remove", "leaf", cwd=app)
        assert b'name = "leaf"' not in app_lock.read_bytes()
        assert b"leaf =" not in app_manifest.read_bytes()
        run(yerux, "lock", "--locked", cwd=app)
        windows_app = windows_sources / "app"
        run(yerux, "check", windows_app / "yerux.toml", "--locked")
        for package in (project, generated, app):
            assert not list(package.glob(".yerux.toml.*"))
            assert not list(package.glob(".yerux.lock.*"))

        if os.name == "nt" or args.git:
            git = shutil.which("git")
            assert git, "Git is required for the Git dependency smoke test"
            if os.name == "nt":
                env["PATH"] += os.pathsep + str(Path(git).parent)
            # Keep the transitive path dependency inside the Git checkout.
            shutil.copytree(leaf, middle / "leaf")
            manifest(middle, "middle", "leaf = './leaf'\n")
            commit = ["-c", "user.name=Yerux", "-c", "user.email=yerux@example.invalid",
                      "commit", "--quiet", "-m", "fixture"]
            commands = [
                ["init", "--quiet"], ["add", "."], commit,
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

            # SemVer updates must be explicit. A locked build continues using the old Git revision.
            run(yerux, "add", "middle", "--git", r"..\..\middle", "--version", "^0.1", cwd=app)
            first_lock = app_lock.read_bytes()
            assert b'tag = "v0.1.0"' in first_lock
            (app / "src" / "main.yx").write_text(
                'import middle\nfn main() { print(middle.number()) }\n', encoding="utf-8"
            )
            (middle / "leaf" / "src" / "lib.yx").write_text(
                'pub fn number() -> Int { return 43 }\n', encoding="utf-8"
            )
            middle_manifest = middle / "yerux.toml"
            middle_manifest.write_text(
                middle_manifest.read_text(encoding="utf-8").replace('0.1.0', '0.1.1'), encoding="utf-8"
            )
            for command in (["add", "."], commit, ["tag", "v0.1.1"]):
                subprocess.run([git, "-C", str(middle), *command], check=True,
                               capture_output=True, timeout=30)
            run(yerux, "lock", "--locked", cwd=app)
            run(yerux, "lock", cwd=app)
            assert app_lock.read_bytes() == first_lock
            assert run(yerux, "run", "--locked", cwd=app).stdout == "42\n"
            run(yerux, "update", cwd=app)
            assert b'tag = "v0.1.1"' in app_lock.read_bytes()
            assert run(yerux, "run", "--locked", cwd=app).stdout == "43\n"

        assert not list(sources.glob(".yerux-self.*"))
        if os.name == "nt":
            assert not list(scratch.iterdir())

    print("Windows selfhost: standalone and locked project commands passed")


if __name__ == "__main__":
    main()
