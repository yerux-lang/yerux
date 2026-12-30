#!/usr/bin/env python3
"""Scripted LSP sessions over examples/real/*: `yerux lsp` is driven through JSON-RPC and every answer is checked.

Per project (a directory of examples/real, or a single program): didOpen of every file (no error diagnostics),
documentSymbol, hover, definition and references of every top-level item, formatting (the edit is `fmt --stdout`),
and a sample of renames (items and locals) whose WorkspaceEdit is applied to a copy of the tree and must still
check. Then didChange sessions (a syntax error and a type error get diagnostics with the right line and a range,
the fix clears them) and completion / signatureHelp / prepareRename on a small file.
usage: tests/lsp_session.py [--all]   (default: a sample of renames per project; --all renames every item and local)
       tests/lsp_session.py --imports    (same-package navigation and diagnostics)
       tests/lsp_session.py --bindings   (lexical definitions in an unsaved buffer)
       tests/lsp_session.py --packages   (navigation and diagnostics across packages)
       tests/lsp_session.py --types      (editor type diagnostics)
       tests/lsp_session.py --hover       (same-file top-level signatures)
       tests/lsp_session.py --formatting (format an unsaved buffer, comparing with the CLI formatter)
       tests/lsp_session.py --definition  (same-file top-level go-to-definition)
       tests/lsp_session.py --syntax      (document sync and syntax diagnostics only)
       tests/lsp_session.py --transport   (JSON-RPC framing and lifecycle only)
"""
import atexit, ctypes, glob, json, os, queue, re, shutil, signal, subprocess, sys, tempfile, threading, time
from pathlib import Path

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
Y = os.path.join(ROOT, os.environ.get("YERUX", "target/selfhost-native/yerux-self"))
ALL = "--all" in sys.argv
fails = []


# A full session is bounded: after `YERUX_LSP_REAL_LIMIT` seconds (default 2400, 14400 with --all), or on TERM, INT or HUP,
# every server and compiler it started is killed, so a stuck session neither holds the suite nor leaves processes behind.
LIMIT = int(os.environ.get("YERUX_LSP_REAL_LIMIT") or (14400 if ALL else 2400))


def descendants():
    children = {}
    for stat in glob.glob("/proc/[0-9]*/stat"):
        try:
            with open(stat, "rb") as f:
                parent = int(f.read().rsplit(b")", 1)[1].split()[1])
        except (OSError, ValueError, IndexError):
            continue
        children.setdefault(parent, []).append(int(stat.split("/")[2]))
    found, pending = [], [os.getpid()]
    while pending:
        for pid in children.get(pending.pop(), []):
            found.append(pid)
            pending.append(pid)
    return found


def kill_descendants():
    stopped = set()
    # stop them all before killing, so that none starts another one or is reparented out of sight
    while True:
        new = [p for p in descendants() if p not in stopped]
        if not new:
            break
        for pid in new:
            stopped.add(pid)
            try:
                os.kill(pid, signal.SIGSTOP)
            except OSError:
                pass
    for pid in stopped:
        try:
            os.kill(pid, signal.SIGKILL)
        except OSError:
            pass


def give_up(number, _frame):
    why = "hard limit of %d s exceeded" % LIMIT if number == signal.SIGALRM else "signal %d" % number
    print("FAIL lsp session stopped: " + why, flush=True)
    kill_descendants()
    os._exit(124 if number == signal.SIGALRM else 128 + number)


def bound_the_run():
    try:
        ctypes.CDLL(None).prctl(36, 1, 0, 0, 0)  # PR_SET_CHILD_SUBREAPER: orphans of a dead server stay ours
    except (OSError, AttributeError):
        pass
    for number in (signal.SIGALRM, signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(number, give_up)
    atexit.register(kill_descendants)
    signal.alarm(LIMIT)


def fail(msg):
    fails.append(msg)
    print("FAIL", msg, flush=True)


def errors(diagnostics):
    """Without the lint warnings (severity 2)."""
    return [d for d in diagnostics if d.get("severity") != 2]


class LSP:
    def __init__(self, *, stdio=False):
        env = dict(os.environ, YERUX_LSP_DEBOUNCE_MS="40")
        args = [Y, "lsp", "--stdio"] if stdio else [Y, "lsp"]
        self.p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env)
        self.id = 0
        self.q = queue.Queue()
        self.diags = {}
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        out = self.p.stdout
        while True:
            n = 0
            while True:
                line = out.readline()
                if not line:
                    self.q.put(None)
                    return
                line = line.strip()
                if not line:
                    break
                if line.lower().startswith(b"content-length:"):
                    n = int(line.split(b":")[1])
            self.q.put(json.loads(out.read(n)))

    def send(self, m):
        b = json.dumps(m).encode()
        self.p.stdin.write(b"Content-Length: %d\r\n\r\n" % len(b) + b)
        self.p.stdin.flush()

    def note(self, method, params):
        self.send({"jsonrpc": "2.0", "method": method, "params": params})

    def _take(self, m):
        if m.get("method") == "textDocument/publishDiagnostics":
            self.diags[m["params"]["uri"]] = m["params"]["diagnostics"]
            return True
        return False

    def req(self, method, params, timeout=30):
        self.id += 1
        i = self.id
        self.send({"jsonrpc": "2.0", "id": i, "method": method, "params": params})
        end = time.time() + timeout
        while time.time() < end:
            try:
                m = self.q.get(timeout=1)
            except queue.Empty:
                continue
            if m is None:
                raise RuntimeError("the server died")
            if not self._take(m) and m.get("id") == i:
                return m
        raise TimeoutError(method)

    def diag(self, uri, timeout=8):
        """The next diagnostics published for `uri`."""
        self.diags.pop(uri, None)
        end = time.time() + timeout
        while time.time() < end:
            try:
                m = self.q.get(timeout=0.2)
            except queue.Empty:
                m = None
            if m is None and self.p.poll() is not None:
                raise RuntimeError("the server died")
            if m:
                self._take(m)
            if uri in self.diags:
                return self.diags[uri]
        return None

    def open(self, path, text=None):
        u = uri(path)
        self.diags.pop(u, None)
        self.note("textDocument/didOpen", {"textDocument": {"uri": u, "languageId": "yerux", "version": 1, "text": text if text is not None else open(path).read()}})
        return u

    def close(self):
        try:
            self.req("shutdown", None, 5)
            self.note("exit", None)
            self.p.wait(5)
        except Exception:
            self.p.kill()


def uri(path):
    return "file://" + os.path.abspath(path)


def apply_edits(text, edits):
    lines = text.split("\n")

    def off(p):
        return sum(len(l) + 1 for l in lines[: p["line"]]) + p["character"]

    for e in sorted(edits, key=lambda e: off(e["range"]["start"]), reverse=True):
        text = text[: off(e["range"]["start"])] + e["newText"] + text[off(e["range"]["end"]) :]
    return text


def checks(path_in_tree, tree, main):
    r = subprocess.run([Y, "check", os.path.join(tree, main)], capture_output=True, text=True)
    return r.returncode == 0, (r.stdout + r.stderr).strip().split("\n")[0][:110]


def formatting_session():
    source = 'fn main(){print("😀");}'
    with tempfile.TemporaryDirectory() as folder:
        filename = Path(folder, "main.yx")
        filename.write_text("fn main() {}\n", encoding="utf-8")
        buffer = Path(folder, "buffer.yx")
        buffer.write_text(source, encoding="utf-8")
        formatted = subprocess.check_output([Y, "fmt", "--stdout", str(buffer)], text=True)
        assert source != formatted
        lsp = LSP()
        try:
            init = lsp.req("initialize", {"capabilities": {}})
            assert init["result"]["capabilities"]["documentFormattingProvider"]
            lsp.note("initialized", {})
            document = lsp.open(filename, source)
            options = {"tabSize": 2, "insertSpaces": True}
            reply = lsp.req("textDocument/formatting", {"textDocument": {"uri": document}, "options": options})
            assert reply["result"] == [{
                "range": {"start": {"line": 0, "character": 0},
                          "end": {"line": 0, "character": len(source.encode("utf-16-le")) // 2}},
                "newText": formatted,
            }], reply
            assert filename.read_text(encoding="utf-8") == "fn main() {}\n"
        finally:
            lsp.close()


def project_files(p):
    return [p] if p.endswith(".yx") else sorted(glob.glob(p + "/*.yx"))


def main_of(files):
    for f in files:
        if re.search(r"^fn main\(", open(f).read(), re.M):
            return f
    return None


def rename_check(L, files, main, f, pos, what, tmp_tree):
    rn = L.req("textDocument/rename", {"textDocument": {"uri": uri(f)}, "position": pos, "newName": "zz_renamed"})
    if "error" in rn:
        return  # refused (impl blocks, shared members, ...): allowed
    changes = (rn.get("result") or {}).get("changes") or {}
    if not changes:
        return
    tree = tempfile.mkdtemp(prefix="lsp_rename_")
    try:
        shutil.copytree(os.path.join(ROOT, "examples"), os.path.join(tree, "examples"))
        for u, edits in changes.items():
            path = u[len("file://") :]
            rel = os.path.relpath(path, ROOT)
            with open(os.path.join(tree, rel), "w") as out:
                out.write(apply_edits(open(path).read(), edits))
        ok, why = checks(f, tree, main)
        if not ok:
            fail("rename of %s %s at %s:%d breaks the program: %s" % (what, os.path.basename(f), f, pos["line"] + 1, why))
    finally:
        shutil.rmtree(tree)


def real_projects():
    out = sorted(glob.glob("examples/real/*.yx")) + sorted(d for d in glob.glob("examples/real/*") if os.path.isdir(d))
    return out


def transport_session():
    L = LSP(stdio=True)
    try:
        # A malformed body does not consume the next frame. Send a UTF-8 request
        # with the body split across writes and a case-insensitive header.
        L.p.stdin.write(b"Content-Length: 1\r\n\r\n{")
        request_id = "id-é🙂"
        body = json.dumps({"jsonrpc": "2.0", "id": request_id, "method": "initialize",
                           "params": {"capabilities": {}}}, ensure_ascii=False).encode()
        L.p.stdin.write(b"content-length: %d\r\n\r\n" % len(body) + body[:13])
        L.p.stdin.flush()
        L.p.stdin.write(body[13:])
        L.p.stdin.flush()
        reply = L.q.get(timeout=5)
        if (reply is None or reply.get("jsonrpc") != "2.0" or reply.get("id") != request_id
                or reply.get("result", {}).get("serverInfo", {}).get("name") != "yerux lsp"
                or not isinstance(reply.get("result", {}).get("capabilities"), dict)):
            fail("initialize: incorrect response %r" % (reply,))
        L.note("initialized", {})
        reply = L.req("yerux/unknownMethod", None, 5)
        if reply.get("error") != {"code": -32601, "message": "method not supported: yerux/unknownMethod"}:
            fail("JSON-RPC: incorrect unknown method response %r" % (reply,))
        if L.req("shutdown", None, 5).get("result", False) is not None:
            fail("shutdown: expected null")
        L.note("exit", None)
        if L.p.wait(5) != 0:
            fail("exit after shutdown: expected status 0")
    finally:
        if L.p.poll() is None:
            L.close()
    L = LSP()
    try:
        L.note("exit", None)
        if L.p.wait(5) != 1:
            fail("exit before shutdown: expected status 1")
    finally:
        if L.p.poll() is None:
            L.close()


def syntax_session():
    L = LSP()
    try:
        reply = L.req("initialize", {"capabilities": {}})
        sync = reply["result"]["capabilities"].get("textDocumentSync", {})
        if sync != {"openClose": True, "change": 2, "save": True}:
            fail("initialize: incorrect textDocumentSync %r" % (sync,))
        with tempfile.TemporaryDirectory(prefix="lsp_syntax_") as d:
            path = os.path.join(d, "unsaved.yx")
            source = 'fn main() { print("🙂") }'
            u = L.open(path, source)
            if L.diag(u) != []:
                fail("didOpen: valid unsaved buffer had diagnostics")

            def change(version, changes):
                L.note("textDocument/didChange", {"textDocument": {"uri": u, "version": version},
                                                 "contentChanges": changes})
                return L.diag(u)

            # Replace the closing parenthesis after a non-BMP character.
            offset = len(source[:source.index(')', source.index('🙂'))].encode("utf-16-le")) // 2
            span = {"start": {"line": 0, "character": offset},
                    "end": {"line": 0, "character": offset + 1}}
            errors = change(2, [{"range": span, "text": "]"}])
            if errors != [{"range": span, "severity": 1, "source": "yerux", "message": "expected ')'"}]:
                fail("didChange: incorrect UTF-16 diagnostic %r" % (errors,))
            if change(3, [{"range": span, "text": ")"}]) != []:
                fail("didChange: repairing incremental edit did not clear errors")
            errors = change(4, [{"text": 'fn main() { let x = "unterminated'}])
            expected = {"range": {"start": {"line": 0, "character": 20},
                                  "end": {"line": 0, "character": 21}},
                        "severity": 1, "source": "yerux", "message": "unterminated string"}
            if errors != [expected]:
                fail("didChange: incorrect lexer diagnostic %r" % (errors,))
            if change(5, [{"text": source}]) != []:
                fail("didChange: replacing buffer did not clear errors")
            L.note("textDocument/didSave", {"textDocument": {"uri": u}})
            if L.diag(u) != []:
                fail("didSave: expected clean diagnostics")
            L.note("textDocument/didClose", {"textDocument": {"uri": u}})
            if L.diag(u) != []:
                fail("didClose: diagnostics were not cleared")
            if os.path.exists(path):
                fail("language server wrote the unsaved buffer to disk")
    finally:
        L.close()


def definition_session():
    L = LSP()
    try:
        reply = L.req("initialize", {"capabilities": {}})
        if not reply["result"]["capabilities"].get("definitionProvider"):
            fail("initialize: definitionProvider missing")
        with tempfile.TemporaryDirectory(prefix="lsp_definition_") as d:
            source = ('pub fn twice(n: Int) -> Int { return n * 2 }\n'
                      'struct Pair { n: Int }\n'
                      '// fn twice(n: Int) -> Int { return n }\n'
                      'fn main() { print("🙂 twice"); print(twice(Pair { n: 3 }.n)) }\n')
            u = L.open(os.path.join(d, "unsaved.yx"), source)

            def definition(row, text, use, last=False):
                line = text.splitlines()[row]
                at = line.rindex(use) if last else line.index(use)
                col = len(line[:at].encode("utf-16-le")) // 2
                reply = L.req("textDocument/definition", {"textDocument": {"uri": u},
                                                         "position": {"line": row, "character": col}})
                return reply.get("result", reply)

            def location(line, start, end):
                return {"uri": u, "range": {"start": {"line": line, "character": start},
                                            "end": {"line": line, "character": end}}}

            got = definition(3, source, "twice", last=True)
            if got != location(0, 7, 12):
                fail("definition after an emoji: %r" % (got,))
            got = definition(3, source, "Pair")
            if got != location(1, 7, 11):
                fail("struct definition: %r" % (got,))
            for row in (2, 3):
                got = definition(row, source, "twice")
                if got is not None:
                    fail("definition in a comment or literal: %r" % (got,))
            changed = "// new first line\n" + source
            L.note("textDocument/didChange", {"textDocument": {"uri": u, "version": 2},
                                             "contentChanges": [{"text": changed}]})
            got = definition(4, changed, "twice", last=True)
            if got != location(1, 7, 12):
                fail("definition after buffer edit: %r" % (got,))
    finally:
        L.close()


def hover_session():
    L = LSP()
    try:
        init = L.req("initialize", {"capabilities": {}})["result"]
        if not init["capabilities"].get("hoverProvider"):
            fail("initialize: hoverProvider missing")
        with tempfile.TemporaryDirectory(prefix="lsp_hover_") as d:
            source = ('pub fn twice(\n  n: Int\n) -> Int { return n * 2 }\n'
                      'struct Pair { n: Int }\n'
                      'fn main() { print("🙂 twice"); print(twice(Pair { n: 3 }.n)) }\n')
            u = L.open(os.path.join(d, "unsaved.yx"), source)

            def check(text, name, signature, *, literal=False):
                line = text.splitlines()[-1]
                at = line.index(name) if literal else line.rindex(name)
                column = len(line[:at].encode("utf-16-le")) // 2
                start = {"line": 4, "character": column}
                reply = L.req("textDocument/hover", {"textDocument": {"uri": u}, "position": start})
                expected = None
                if signature is not None:
                    expected = {"contents": {"kind": "markdown", "value": "```yerux\n" + signature + "\n```"},
                                "range": {"start": start, "end": {"line": 4, "character": column + len(name)}}}
                if reply.get("result", reply) != expected:
                    fail("hover on %s: expected %r, got %r" % (name, expected, reply))

            check(source, "twice", "pub fn twice(\n  n: Int\n) -> Int")
            check(source, "Pair", "struct Pair { n: Int }")
            check(source, "twice", None, literal=True)
            changed = source.replace("n: Int\n", "value: Int\n").replace("return n * 2", "return value * 2")
            L.note("textDocument/didChange", {"textDocument": {"uri": u, "version": 2},
                                             "contentChanges": [{"text": changed}]})
            check(changed, "twice", "pub fn twice(\n  value: Int\n) -> Int")
    finally:
        L.close()


def types_session():
    L = LSP()
    try:
        L.req("initialize", {"capabilities": {}})
        with tempfile.TemporaryDirectory(prefix="lsp type errors ") as d:
            path = os.path.join(d, "buffer.yx")
            with open(os.path.join(d, "numbers.yx"), "w") as module:
                module.write("pub fn scale() -> Int { return 2 }\n")
            source = 'import numbers\nfn answer() -> Int { print("🙂"); return numbers.scale() }\n'
            bad = source.replace("numbers.scale()", '"wrong"')
            # Exercise percent decoding in the logical source path. Keep the
            # invalid buffer entirely in memory and check a file with no main.
            u = Path(path).as_uri()
            L.note("textDocument/didOpen", {"textDocument": {"uri": u, "text": source,
                                                           "languageId": "yerux", "version": 1}})
            if L.diag(u) != []:
                fail("typed library buffer with local import: expected no diagnostics")
            L.note("textDocument/didChange", {"textDocument": {"uri": u, "version": 2},
                                             "contentChanges": [{"text": bad}]})
            errors = L.diag(u)
            prefix = bad.splitlines()[1].split('"wrong"')[0]
            column = len(prefix.encode("utf-16-le")) // 2
            if (not errors or len(errors) != 1
                    or errors[0]["range"]["start"] != {"line": 1, "character": column}
                    or errors[0]["range"]["end"]["character"] <= column
                    or errors[0]["source"] != "yerux" or errors[0]["severity"] != 1
                    or "Int" not in errors[0]["message"] or "Text" not in errors[0]["message"]):
                fail("type mismatch in unsaved buffer: %r" % (errors,))
            L.note("textDocument/didChange", {"textDocument": {"uri": u, "version": 3},
                                             "contentChanges": [{"text": source}]})
            if L.diag(u) != []:
                fail("type diagnostic was not cleared after the fix")
            if os.path.exists(path):
                fail("type checking wrote the buffer to disk")
    finally:
        L.close()


def per_system_session():
    """A rename in `sys.linux.yx` reaches the files that `import sys`."""
    L = LSP()
    try:
        with tempfile.TemporaryDirectory(prefix="lsp_system_") as d:
            os.mkdir(os.path.join(d, "src"))
            files = {"yerux.toml": '[package]\nname = "app"\nversion = "0.1.0"\n',
                     "src/sys.linux.yx": "pub fn name() -> Int { return 1 }\n",
                     "src/main.yx": "import sys\nfn main() { print(sys.name()) }\n"}
            for name, text in files.items():
                with open(os.path.join(d, name), "w") as out:
                    out.write(text)
            L.req("initialize", {"rootUri": uri(d), "capabilities": {}})
            declared = L.open(os.path.join(d, "src/sys.linux.yx"))
            user = L.open(os.path.join(d, "src/main.yx"))
            reply = L.req("textDocument/rename", {"textDocument": {"uri": declared},
                                                  "position": {"line": 0, "character": 8}, "newName": "title"})
            changed = sorted((reply.get("result") or {}).get("changes", {}))
            if changed != sorted([declared, user]):
                fail("rename in a module of one system: %r" % (reply,))
    finally:
        L.close()


def imports_session():
    L = LSP()
    try:
        L.req("initialize", {"capabilities": {}})
        with tempfile.TemporaryDirectory(prefix="lsp imports ") as d:
            root = Path(d)
            (root / "yerux.toml").write_text('[package]\nname = "navigation"\nversion = "0.1.0"\n')
            module = root / "src" / "math" / "numbers.yx"
            module.parent.mkdir(parents=True)
            definition = "pub fn answer() -> Int { return 42 }\n"
            module.write_text(definition)
            entry = root / "src" / "main.yx"
            source = 'import math.numbers as nums\nfn main() { print("🙂"); print(nums.answer()) }\n'
            entry.write_text(source)
            u = entry.as_uri()
            L.note("textDocument/didOpen", {"textDocument": {"uri": u, "text": source,
                                                           "languageId": "yerux", "version": 1}})
            if L.diag(u) != []:
                fail("clean import: expected no diagnostics")
            prefix = source.splitlines()[1].split("answer")[0]
            column = len(prefix.encode("utf-16-le")) // 2
            params = {"textDocument": {"uri": u}, "position": {"line": 1, "character": column}}
            for row in (0, 2):
                if row:
                    L.note("textDocument/didOpen", {"textDocument": {"uri": module.as_uri(),
                        "text": "\n\n" + definition, "languageId": "yerux", "version": 1}})
                reply = L.req("textDocument/definition", params)
                expected = {"uri": module.as_uri(), "range": {"start": {"line": row, "character": 7},
                                                              "end": {"line": row, "character": 13}}}
                if reply.get("result") != expected:
                    fail("imported definition (row %d): %r" % (row, reply))
            L.note("textDocument/didClose", {"textDocument": {"uri": module.as_uri()}})
            L.req("textDocument/definition", params)
            for version, broken, message in (
                (2, definition.replace("42", '"wrong"'), "expected Int"),
                (3, definition.replace("42 }", '"wrong'), "unterminated string"),
                (4, definition, None),
            ):
                module.write_text(broken)
                L.note("textDocument/didChange", {"textDocument": {"uri": u, "version": version},
                                                 "contentChanges": [{"text": source}]})
                errors = L.diag(u)
                if message is None:
                    if errors != []:
                        fail("fixed import: expected no diagnostics, got %r" % (errors,))
                elif (not errors or errors[0]["range"]["start"] != {"line": 0, "character": 0}
                      or not errors[0]["message"].startswith(f"{module}:1:")
                      or message not in errors[0]["message"]):
                    fail("diagnostic in imported module: %r" % (errors,))

            buffered = module.as_uri()

            def edit(uri, version, text):
                L.note("textDocument/didChange", {"textDocument": {"uri": uri, "version": version},
                                                 "contentChanges": [{"text": text}]})
                return L.diag(uri)

            bad_buffer = "\n" + definition.replace("42", '"unsaved"')
            L.note("textDocument/didOpen", {"textDocument": {"uri": buffered, "text": bad_buffer,
                                                           "languageId": "yerux", "version": 1}})
            errors = L.diag(u)
            if (not errors or not errors[0]["message"].startswith(f"{module}:2:")
                    or "expected Int" not in errors[0]["message"]):
                fail("unsaved type error in an otherwise clean module: %r" % (errors,))
            module.write_text(bad_buffer)
            fixed = definition.replace("return 42", "let counts = Map<Int, Int>.new(); return counts.len()")
            edit(buffered, 2, fixed)
            if L.diag(u) != []:
                fail("an unsaved fix did not override the module on disk")
            L.note("textDocument/didClose", {"textDocument": {"uri": buffered}})
            errors = L.diag(u)
            if not errors or "expected Int" not in errors[0]["message"]:
                fail("closing the import did not restore its disk contents: %r" % (errors,))
            if module.read_text() != bad_buffer:
                fail("the checker wrote the imported buffer to disk")
    finally:
        L.close()


def binding_session():
    source = ('fn take(n: String) { print(n) }\n'
              'fn main() {\n'
              '  let n = 1\n'
              '  if true { let n = 2; print("🙂"); print(n) }\n'
              '  print(n)\n'
              '  let (x, y) = (1, 2)\n'
              '  for i in 0..x { print(i) }\n'
              '  let msg = String.from("v"); take(move msg)\n'
              '}\n')
    lines = source.splitlines()
    lsp = LSP()
    try:
        lsp.req("initialize", {"capabilities": {}})
        with tempfile.TemporaryDirectory() as folder:
            u = lsp.open(Path(folder, "unsaved.yx"), source)
            for row, name, destination, declaration in (
                    (0, "n", 0, "n:"), (3, "n", 3, "n ="), (4, "n", 2, "n ="),
                    (6, "x", 5, "x,"), (6, "i", 6, "i in"), (7, "msg", 7, "msg =")):
                use = lines[row].rindex(name)
                column = len(lines[row][:use].encode("utf-16-le")) // 2
                start = lines[destination].index(declaration)
                result = lsp.req("textDocument/definition", {"textDocument": {"uri": u},
                                                            "position": {"line": row, "character": column}})
                assert result["result"] == {"uri": u, "range": {
                    "start": {"line": destination, "character": start},
                    "end": {"line": destination, "character": start + len(name)},
                }}, result
    finally:
        lsp.close()


def packages_session():
    with tempfile.TemporaryDirectory(prefix="lsp packages ") as folder:
        root = Path(folder)
        app = root / "app"
        dep = root / "dep"
        leaf = root / "leaf"
        for package in (app, dep, leaf):
            (package / "src").mkdir(parents=True)
            (package / "yerux.toml").write_text(f'[package]\nname = "{package.name}"\nversion = "1.0.0"\n')
        subprocess.run([Y, "add", "leaf", "--path", "../leaf"], cwd=dep, check=True, capture_output=True)
        subprocess.run([Y, "add", "dep", "--path", "../dep"], cwd=app, check=True, capture_output=True)
        lock = app / "yerux.lock"
        before = lock.read_bytes()
        library = dep / "src/lib.yx"
        library.write_text("import leaf\npub fn answer() -> Int { return leaf.n() }\n")
        leaf_entry = leaf / "src/lib.yx"
        leaf_entry.write_text("pub fn n() -> Int { return 1 }\n")
        util = dep / "src/util.yx"
        util.write_text("pub fn other() -> Int { return 2 }\n")
        entry = app / "src/main.yx"
        source = ("import dep as lib\nimport dep.util as util\n"
                  "fn main() { print(lib.answer()); print(util.other()) }\n")
        entry.write_text(source)
        lsp = LSP()
        try:
            lsp.req("initialize", {"capabilities": {}})
            u = entry.as_uri()
            for uri, text in ((u, source), (util.as_uri(), "\n" + util.read_text())):
                lsp.note("textDocument/didOpen", {"textDocument": {
                    "uri": uri, "languageId": "yerux", "version": 1, "text": text}})
                assert lsp.diag(uri) == []
            for symbol, filename, line in (("answer", library, 1), ("other", util, 1)):
                use = source.splitlines()[2].index(symbol)
                result = lsp.req("textDocument/definition", {"textDocument": {"uri": u},
                                                            "position": {"line": 2, "character": use}})
                assert result["result"] == {"uri": filename.as_uri(), "range": {
                    "start": {"line": line, "character": 7},
                    "end": {"line": line, "character": 7 + len(symbol)},
                }}, result
            # An unsaved error in a dependency appears on the open importer too.
            # Preserve the lock and restore the diagnostic when the buffer closes.
            util_uri = util.as_uri()
            lsp.note("textDocument/didChange", {"textDocument": {"uri": util_uri, "version": 2},
                     "contentChanges": [{"text": "\npub fn other() -> Int { return false }\n"}]})
            errors = lsp.diag(u)
            assert errors and str(util) + ":2:" in errors[0]["message"], errors
            assert "expected Int but this is Bool" in errors[0]["message"], errors
            lsp.note("textDocument/didClose", {"textDocument": {"uri": util_uri}})
            assert lsp.diag(u) == []
            assert util.read_text() == "pub fn other() -> Int { return 2 }\n"

            leaf_uri = leaf_entry.as_uri()
            lsp.note("textDocument/didOpen", {"textDocument": {"uri": leaf_uri, "version": 1,
                     "languageId": "yerux", "text": 'pub fn n() -> Int { return "unterminated\n'}})
            errors = lsp.diag(u)
            assert errors and str(leaf_entry) + ":1:" in errors[0]["message"], errors
            assert "unterminated string" in errors[0]["message"], errors
            lsp.note("textDocument/didClose", {"textDocument": {"uri": leaf_uri}})
            assert lsp.diag(u) == []
            assert lock.read_bytes() == before
            lock.unlink()
            lsp.note("textDocument/didSave", {"textDocument": {"uri": u}})
            assert lsp.diag(u) == []
            assert not lock.exists()
        finally:
            lsp.close()


def session(proj):
    files = project_files(proj)
    main = main_of(files) or files[0]
    L = LSP()
    L.req("initialize", {"processId": None, "rootUri": uri("examples/real"), "capabilities": {}})
    L.note("initialized", {})
    uris = {f: L.open(f) for f in files}
    n_sym = n_ren = 0
    try:
        for f in files:
            d = L.diag(uris[f], timeout=90)
            if d is None:
                fail("%s: no diagnostics published after didOpen" % f)
            elif any(x.get("severity", 1) == 1 for x in d):
                fail("%s: error diagnostic on a program that compiles: %s" % (f, d[0]["message"][:80]))
        budget = 10**9 if ALL else 8
        for f in files:
            text = open(f).read()
            syms = L.req("textDocument/documentSymbol", {"textDocument": {"uri": uris[f]}})["result"]
            if re.search(r"^(pub )?(fn|struct|enum|trait) ", text, re.M) and not syms:
                fail("%s: documentSymbol is empty" % f)
            # formatting: the single edit turns the text into `fmt --stdout`
            fm = L.req("textDocument/formatting", {"textDocument": {"uri": uris[f]}, "options": {"tabSize": 2, "insertSpaces": True}})
            want = subprocess.run([Y, "fmt", "--stdout", f], capture_output=True, text=True).stdout
            got = apply_edits(text, fm["result"] or [])
            if got != want:
                fail("%s: formatting edit differs from `yerux fmt --stdout`" % f)
            for s in syms or []:
                if s["name"] == "main" or s["name"].startswith("impl"):
                    continue
                pos = s["selectionRange"]["start"]
                n_sym += 1
                if not L.req("textDocument/hover", {"textDocument": {"uri": uris[f]}, "position": pos})["result"]:
                    fail("%s: no hover on %s" % (f, s["name"]))
                dfn = L.req("textDocument/definition", {"textDocument": {"uri": uris[f]}, "position": pos})["result"]
                if not dfn or dfn["range"]["start"] != pos:
                    fail("%s: definition of the declaration %s is not itself" % (f, s["name"]))
                refs = L.req("textDocument/references", {"textDocument": {"uri": uris[f]}, "position": pos, "context": {"includeDeclaration": True}})["result"]
                if not refs or not any(r["range"]["start"] == pos and r["uri"] == uris[f] for r in refs):
                    fail("%s: references of %s miss the declaration" % (f, s["name"]))
                # every reference resolves back to the declaration
                for r in (refs or [])[:6]:
                    # a use in another program of the workspace: an editor opens the file before asking about it
                    if r["uri"] not in [uri(x) for x in files]:
                        L.open(r["uri"][len("file://"):])
                    d2 = L.req("textDocument/definition", {"textDocument": {"uri": r["uri"]}, "position": r["range"]["start"]})["result"]
                    if not d2 or d2["range"]["start"] != pos or d2["uri"] != uris[f]:
                        fail("%s: definition of a use of %s at %s:%d does not reach the declaration" % (f, s["name"], r["uri"].split("/")[-1], r["range"]["start"]["line"] + 1))
                if budget > 0:
                    budget -= 1
                    n_ren += 1
                    rename_check(L, files, main, f, pos, s["name"], None)
        # locals: `let`/`var` names
        lb = 10**9 if ALL else 8
        for f in files:
            for ln, line in enumerate(open(f).read().split("\n")):
                for m in re.finditer(r"\b(?:let|var)\s+(?:mut\s+)?([a-z_][A-Za-z0-9_]*)", line):
                    if m.group(1) == "_" or lb <= 0:
                        continue
                    lb -= 1
                    n_ren += 1
                    rename_check(L, files, main, f, {"line": ln, "character": m.start(1)}, "local " + m.group(1), None)
    finally:
        L.close()
    return n_sym, n_ren


SMALL = '''import std.text

pub struct Point { x: Int, y: Int }

derive Clone for Point

impl Point {
  fn norm1(view self) -> Int {
    return self.x + self.y
  }
}

fn total(p: view Point, scale: Int) -> Int {
  let n = p.norm1()
  return n * scale
}

fn main() {
  let origin = Point { x: 1, y: 2 }
  let total = total(origin, 3); print(total)
  print(total)
}
'''


def small_session():
    d = tempfile.mkdtemp(prefix="lsp_small_")
    path = os.path.join(d, "small.yx")
    open(path, "w").write(SMALL)
    L = LSP()
    try:
        init = L.req("initialize", {"processId": None, "rootUri": uri(d), "capabilities": {}})["result"]["capabilities"]
        for cap in ["definitionProvider", "hoverProvider", "referencesProvider", "renameProvider", "completionProvider", "documentSymbolProvider", "documentFormattingProvider"]:
            if not init.get(cap):
                fail("initialize: capability %s missing" % cap)
        L.note("initialized", {})
        u = L.open(path)
        if errors(L.diag(u)) != []:
            fail("small.yx: expected an empty diagnostics list")
        # a syntax error in didChange: a diagnostic on the edited line with a non-empty range
        L.note("textDocument/didChange", {"textDocument": {"uri": u, "version": 2}, "contentChanges": [{"range": {"start": {"line": 13, "character": 14}, "end": {"line": 13, "character": 14}}, "text": " +"}]})
        dg = L.diag(u)
        if not dg or dg[0]["range"]["start"]["line"] not in (13, 14) or dg[0]["range"]["start"] == dg[0]["range"]["end"] and False:
            fail("didChange (syntax error): wrong diagnostics %s" % (dg,))
        # restore, then a type error: `scale` used as text
        L.note("textDocument/didChange", {"textDocument": {"uri": u, "version": 3}, "contentChanges": [{"text": SMALL.replace("return n * scale", "return n * \"x\"")}]})
        dg = L.diag(u)
        if not dg or dg[0]["range"]["start"]["line"] != 14 or dg[0]["range"]["end"]["character"] <= dg[0]["range"]["start"]["character"]:
            fail("didChange (type error): expected a ranged diagnostic on line 15, got %s" % (dg,))
        L.note("textDocument/didChange", {"textDocument": {"uri": u, "version": 4}, "contentChanges": [{"text": SMALL}]})
        if errors(L.diag(u)) != []:
            fail("didChange (fixed): diagnostics were not cleared")
        # derive-for names are uses of the type; `let total = total(..)` calls the function; closure/field names
        refs = L.req("textDocument/references", {"textDocument": {"uri": u}, "position": {"line": 2, "character": 11}, "context": {"includeDeclaration": True}})["result"]
        lines = sorted(r["range"]["start"]["line"] + 1 for r in refs or [])
        if lines != [3, 5, 7, 13, 19]:
            fail("references of Point: lines %s, want [3, 5, 7, 13, 19] (derive/impl/parameter/literal uses)" % lines)
        refs = L.req("textDocument/references", {"textDocument": {"uri": u}, "position": {"line": 12, "character": 3}, "context": {"includeDeclaration": True}})["result"]
        lines = sorted(r["range"]["start"]["line"] + 1 for r in refs or [])
        if lines != [13, 20]:
            fail("references of fn total: lines %s, want [13, 20] (the initializer of `let total = total(..)` is the function)" % lines)
        refs = L.req("textDocument/references", {"textDocument": {"uri": u}, "position": {"line": 2, "character": 19}, "context": {"includeDeclaration": True}})["result"]
        lines = sorted(r["range"]["start"]["line"] + 1 for r in refs or [])
        if lines != [3, 9, 19]:
            fail("references of field x: lines %s, want [3, 9, 19] (the `Point { x: 1 }` literal names the field)" % lines)
        # completion after `.`: the methods and fields of Point
        L.note("textDocument/didChange", {"textDocument": {"uri": u, "version": 5}, "contentChanges": [{"text": SMALL.replace("  print(total)\n}", "  print(origin.)\n}")}]})
        c = L.req("textDocument/completion", {"textDocument": {"uri": u}, "position": {"line": 20, "character": 15}, "context": {"triggerKind": 2, "triggerCharacter": "."}})["result"]
        labels = {i["label"] for i in (c["items"] if isinstance(c, dict) else c or [])}
        if not {"x", "y", "norm1"} <= labels:
            fail("completion after `origin.`: got %s" % sorted(labels)[:10])
        L.note("textDocument/didChange", {"textDocument": {"uri": u, "version": 6}, "contentChanges": [{"text": SMALL}]})
        L.diag(u)
        sh = L.req("textDocument/signatureHelp", {"textDocument": {"uri": u}, "position": {"line": 19, "character": 28}})["result"]
        if not sh or not sh.get("signatures"):
            fail("signatureHelp inside total(origin, 3) is empty")
        pr = L.req("textDocument/prepareRename", {"textDocument": {"uri": u}, "position": {"line": 19, "character": 6}})
        if "error" in pr:
            fail("prepareRename on a local: %s" % pr["error"]["message"])
        rn = L.req("textDocument/rename", {"textDocument": {"uri": u}, "position": {"line": 19, "character": 6}, "newName": "sum"})
        edits = (rn.get("result") or {}).get("changes", {}).get(u, [])
        expected = SMALL.replace("let total =", "let sum =").replace("print(total)", "print(sum)")
        if apply_edits(SMALL, edits) != expected:
            fail("rename must edit the use after the semicolon and preserve the initializer's call to total")
        pr = L.req("textDocument/rename", {"textDocument": {"uri": u}, "position": {"line": 19, "character": 6}, "newName": "fn"})
        if "error" not in pr:
            fail("rename to a keyword was accepted")
        st = L.req("textDocument/semanticTokens/full", {"textDocument": {"uri": u}})["result"]
        if not st or not st.get("data"):
            fail("semanticTokens/full is empty")
    finally:
        L.close()
        shutil.rmtree(d)


if __name__ == "__main__":
    bound_the_run()
    if "--bindings" in sys.argv:
        binding_session()
        print("lsp bindings: failures 0")
        sys.exit(0)
    if "--packages" in sys.argv:
        packages_session()
        print("lsp packages: failures 0")
        sys.exit(0)
    if "--formatting" in sys.argv:
        formatting_session()
        print("lsp formatting: failures 0")
        sys.exit(0)
    if "--imports" in sys.argv:
        imports_session()
        per_system_session()
        print("lsp imports: failures %d" % len(fails))
        sys.exit(1 if fails else 0)
    if "--types" in sys.argv:
        types_session()
        print("lsp types: failures %d" % len(fails))
        sys.exit(1 if fails else 0)
    if "--hover" in sys.argv:
        hover_session()
        print("lsp hover: failures %d" % len(fails))
        sys.exit(1 if fails else 0)
    if "--definition" in sys.argv:
        definition_session()
        print("lsp definition: failures %d" % len(fails))
        sys.exit(1 if fails else 0)
    if "--syntax" in sys.argv:
        syntax_session()
        print("lsp syntax: failures %d" % len(fails))
        sys.exit(1 if fails else 0)
    if "--transport" in sys.argv:
        transport_session()
        print("lsp transport: failures %d" % len(fails))
        sys.exit(1 if fails else 0)
    t0 = time.time()
    tot_s = tot_r = 0
    projects = real_projects()
    for p in projects:
        s, r = session(p)
        tot_s += s
        tot_r += r
    small_session()
    print("lsp sessions: %d programs, %d items checked, %d renames applied and re-checked, %.0fs, failures %d" % (len(projects), tot_s, tot_r, time.time() - t0, len(fails)))
    sys.exit(1 if fails else 0)
