#!/usr/bin/env python3
"""The integration cases of `yerux lsp`, run against the selfhost driver.

JSON-RPC over the driver's stdin/stdout, answers searched as text like the earlier test cases. One case per earlier test, same
name, same positions and same assertions.

usage: tests/lsp_cases.py [CASE ...]      (default: all)    YERUX_BIN=/path/to/yerux-self overrides the driver

A case that the selfhost server does not satisfy yet is listed in KNOWN with the reason; it is reported and does not fail the
run, and a known case that starts to pass is reported so that it is removed from the list.
"""
import json, os, re, shutil, subprocess, sys, tempfile, threading, queue, time
from pathlib import Path
from urllib.parse import urlparse
from urllib.request import url2pathname

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
Y = os.environ.get("YERUX_BIN") or os.path.join(ROOT, "target/selfhost-native/yerux-self")
KNOWN = {}  # case name -> reason (every case passes against the selfhost server)


class Fail(Exception):
    pass


def check(cond, msg=""):
    if not cond:
        raise Fail(msg)


class Client:
    def __init__(self, args=()):
        env = dict(os.environ, YERUX_LSP_DEBOUNCE_MS="60")
        self.p = subprocess.Popen([Y, "lsp", *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env)
        self.q = queue.Queue()
        self.next_id = 1
        self.diags_seen = 0
        threading.Thread(target=self._pump, daemon=True).start()

    def _pump(self):
        f = self.p.stdout
        while True:
            n = None
            while True:
                line = f.readline()
                if not line:
                    self.q.put(None)
                    return
                line = line.decode().rstrip("\r\n")
                if line == "":
                    break
                if line.startswith("Content-Length: "):
                    n = int(line.split(": ")[1])
            body = f.read(n)
            self.q.put(body.decode())

    def send(self, body):
        data = body.encode()
        self.p.stdin.write(b"Content-Length: %d\r\n\r\n" % len(data) + data)
        self.p.stdin.flush()

    def read(self, timeout=30):
        try:
            m = self.q.get(timeout=timeout)
        except queue.Empty:
            raise Fail("timeout waiting for the server")
        check(m is not None, "server closed the pipe")
        return m

    def request(self, method, params):
        i = self.next_id
        self.next_id += 1
        self.send('{"jsonrpc":"2.0","id":%d,"method":"%s","params":%s}' % (i, method, params))
        while True:
            m = self.read()
            if "publishDiagnostics" in m:
                self.diags_seen += 1
            if ('"id":%d,' % i) in m or m.endswith('"id":%d}' % i):
                return m

    def notify_together(self, method, several):
        """Notifications in one write: no pause of this process falls between them."""
        data = b""
        for params in several:
            body = ('{"jsonrpc":"2.0","method":"%s","params":%s}' % (method, params)).encode()
            data += b"Content-Length: %d\r\n\r\n" % len(body) + body
        self.p.stdin.write(data)
        self.p.stdin.flush()

    def notify(self, method, params):
        self.send('{"jsonrpc":"2.0","method":"%s","params":%s}' % (method, params))

    def diagnostics(self):
        while True:
            m = self.read()
            if "publishDiagnostics" in m:
                self.diags_seen += 1
                return m

    @staticmethod
    def esc(text):
        return text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")

    def open(self, uri, text):
        self.notify("textDocument/didOpen", '{"textDocument":{"uri":"%s","languageId":"yerux","version":1,"text":"%s"}}' % (uri, self.esc(text)))
        return self.diagnostics()

    def change(self, uri, text):
        self.notify("textDocument/didChange", '{"textDocument":{"uri":"%s","version":2},"contentChanges":[{"text":"%s"}]}' % (uri, self.esc(text)))
        return self.diagnostics()

    def at(self, method, uri, line, ch):
        return self.request(method, '{"textDocument":{"uri":"%s"},"position":{"line":%d,"character":%d}}' % (uri, line, ch))

    def finish(self):
        r = self.request("shutdown", "null")
        check('"result":null' in r, r)
        self.notify("exit", "null")
        check(self.p.wait(timeout=30) == 0, "exit after shutdown must be 0")


def fixture(name):
    path = f"{ROOT}/tests/lsp/{name}"
    return Path(path).as_uri(), open(path).read()


def init(c):
    c.request("initialize", "{}")


def symbols(c, uri):
    return c.request("textDocument/documentSymbol", '{"textDocument":{"uri":"%s"}}' % uri)


CASES = {}


def case(f):
    CASES[f.__name__] = f
    return f


@case
def initialize_advertises_the_capabilities():
    c = Client()
    r = c.request("initialize", '{"processId":null,"rootUri":null,"capabilities":{}}')
    for cap in ["documentSymbolProvider", "definitionProvider", "hoverProvider", "documentFormattingProvider", "textDocumentSync"]:
        check(cap in r, f"{cap} missing in {r}")
    c.notify("initialized", "{}")
    c.finish()


@case
def lsp_hover_docs_and_code_actions_work_over_json_rpc():
    c = Client()
    uri = "file:///tmp/yerux_lsp_features.yx"
    c.open(uri, "/// Adds two values.\nfn add(a: Int, b: Int) -> Int { return a + b }\nstruct Pair { a: Int }\nfn main() { print(add(1, 2)) }\n")
    r = c.at("textDocument/hover", uri, 1, 4)
    check("Adds two values." in r, r)
    p = ('{"textDocument":{"uri":"%s"},"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":1}},'
         '"context":{"diagnostics":[{"message":"variable \'read_to_string\' does not exist"},{"message":"Pair does not implement Clone"}]}}' % uri)
    r = c.request("textDocument/codeAction", p)
    check("Import read_to_string from std.fs" in r and "Derive Clone for Pair" in r, r)
    check("import std.fs\\n" in r and "derive Clone for Pair" in r, r)
    c.finish()


@case
def unknown_request_gets_an_error_not_a_hang():
    c = Client()
    init(c)
    r = c.request("workspace/nonsense", "{}")
    check('"error"' in r and "-32601" in r, r)
    c.finish()


@case
def clean_file_has_no_diagnostics_and_errors_have_ranges():
    c = Client()
    init(c)
    uri, text = fixture("main.yx")
    d = c.open(uri, text)
    check('"diagnostics":[]' in d, d)
    broken = text.replace("scale(origin, 2)", "scale(orgin, 2)")
    d = c.change(uri, broken)
    check('"severity":1' in d and '"source":"yerux"' in d, d)
    check("orgin" in d, d)
    check('"start":{"line":29,"character":' in d, "range of the error: " + d)
    d = c.change(uri, text)
    check('"diagnostics":[]' in d, d)
    c.finish()


@case
def parse_error_is_reported_with_its_position():
    c = Client()
    init(c)
    d = c.open("file:///tmp/yerux_lsp_test_parse.yx", "fn main() {\n    let x = \n}\n")
    check('"severity":1' in d, d)
    check('"line":2' in d, d)
    c.finish()


@case
def library_file_without_main_is_not_an_error():
    c = Client()
    init(c)
    uri, text = fixture("helper.yx")
    d = c.open(uri, text)
    check('"diagnostics":[]' in d, d)
    c.finish()


@case
def an_unsaved_import_is_seen_through_the_open_buffer():
    c = Client()
    init(c)
    muri, mtext = fixture("main.yx")
    huri, htext = fixture("helper.yx")
    c.open(huri, htext)
    d = c.open(muri, mtext)
    check('"diagnostics":[]' in d, d)
    c.change(huri, htext.replace("double", "twice"))
    c.notify("textDocument/didSave", '{"textDocument":{"uri":"%s"}}' % muri)
    d = c.diagnostics()
    check("double" in d, d)
    check('"diagnostics":[]' not in d, d)
    c.finish()


@case
def document_symbols_cover_items_and_their_members():
    c = Client()
    init(c)
    uri, text = fixture("main.yx")
    c.open(uri, text)
    r = symbols(c, uri)
    # SymbolKind: Struct 23, Enum 10, Interface 11, Class 5 (impl), Function 12, Method 6, Field 8, EnumMember 22
    for name, kind in [("Point", 23), ("Shape", 10), ("Area", 11), ("scale", 12), ("main", 12), ("area", 6), ("x", 8), ("Circle", 22), ("Dot", 22)]:
        check('"name":"%s","kind":%d' % (name, kind) in r, f"{name}/{kind} in {r}")
    check('"name":"impl Area for Point","kind":5' in r, r)
    check('"selectionRange"' in r, r)
    c.finish()


@case
def definition_finds_locals_params_items_fields_and_module_items():
    c = Client()
    init(c)
    uri, text = fixture("main.yx")
    c.open(uri, text)
    for (line, ch), want in [((24, 25), '"start":{"line":23,"character":8}'), ((24, 34), '"start":{"line":22,"character":19}'),
                             ((29, 13), '"start":{"line":22,"character":3}'), ((22, 15), '"start":{"line":2,"character":7}'),
                             ((23, 18), '"start":{"line":3,"character":4}')]:
        r = c.at("textDocument/definition", uri, line, ch)
        check(want in r, r)
    r = c.at("textDocument/definition", uri, 24, 20)
    check("tests/lsp/helper.yx" in r and '"start":{"line":0,"character":7}' in r, r)
    r = c.at("textDocument/definition", uri, 1, 0)
    check('"result":null' in r, r)
    c.finish()


@case
def hover_shows_checked_types_and_signatures():
    c = Client()
    init(c)
    uri, text = fixture("main.yx")
    c.open(uri, text)
    for (line, ch), want in [((29, 8), "let n: Int"), ((28, 8), "let origin: Point"), ((24, 25), "let total: Int"),
                             ((24, 34), "(parameter) k: Int"), ((29, 12), "fn scale(p: Point, k: Int) -> Int")]:
        r = c.at("textDocument/hover", uri, line, ch)
        check(want in r, r)
    r = c.at("textDocument/hover", uri, 24, 20)
    check("fn double(n: Int) -> Int" in r, r)
    check('"range"' in r, r)
    c.finish()


@case
def hover_and_symbols_survive_a_file_that_does_not_compile():
    c = Client()
    init(c)
    uri, text = fixture("main.yx")
    c.open(uri, text.replace("scale(origin, 2)", "scale(orgin, 2)"))
    r = symbols(c, uri)
    check('"name":"scale"' in r, r)
    r = c.at("textDocument/hover", uri, 29, 12)
    check("fn scale" in r, r)
    c.finish()


@case
def formatting_returns_one_edit_and_nothing_for_formatted_code():
    c = Client()
    init(c)
    uri = "file:///tmp/yerux_lsp_test_fmt.yx"
    c.open(uri, "fn main(){\nlet x=1+2\nprint(x)\n}\n")
    r = c.request("textDocument/formatting", '{"textDocument":{"uri":"%s"},"options":{"tabSize":4,"insertSpaces":true}}' % uri)
    check("newText" in r and "let x = 1 + 2" in r, r)
    check('"start":{"line":0,"character":0}' in r, r)
    c.open(uri, "fn main() {\n  let x = 1 + 2\n  print(x)\n}\n")
    r = c.request("textDocument/formatting", '{"textDocument":{"uri":"%s"},"options":{}}' % uri)
    check('"result":[]' in r, r)
    c.open(uri, "fn main( {\n")
    r = c.request("textDocument/formatting", '{"textDocument":{"uri":"%s"},"options":{}}' % uri)
    check('"error"' in r and "newText" not in r, r)
    c.finish()


@case
def selfhost_formatting_matches_cli_and_rejects_changed_tokens():
    fixture_path = "tests/fmt/ugly.yx"
    cli = subprocess.run([Y, "fmt", "--stdout", fixture_path], capture_output=True)
    check(cli.returncode == 0, cli.stderr.decode())
    expected = open("tests/fmt/ugly.expected").read()
    check(cli.stdout == expected.encode(), "cli output differs from tests/fmt/ugly.expected")
    c = Client(["--stdio"])
    init(c)
    uri = "file:///tmp/yerux_lsp_unsaved_selfhost_fmt.yx"
    params = '{"textDocument":{"uri":"%s"},"options":{}}' % uri
    c.open(uri, open(fixture_path).read())
    edit = c.request("textDocument/formatting", params)
    check('"newText":"%s"' % Client.esc(expected) in edit, edit)
    c.change(uri, expected)
    reply = c.request("textDocument/formatting", params)
    check('"result":[]' in reply, reply)
    # friction 295 (the earlier formatter rewrote the strings of an interpolation and the server had to refuse the edit).
    # The selfhost formatter keeps them, so the edit is accepted; the guard (token comparison in selfhost/lsp.yx) cannot
    # be triggered from here without a broken formatter.
    c.change(uri, 'fn main() { print("a {id("")}|{id("v")}") }')
    reply = c.request("textDocument/formatting", params)
    check("newText" in reply and '{id(\\"\\")}' in reply and "error" not in reply, reply)
    c.finish()


@case
def garbage_message_does_not_end_the_session():
    c = Client()
    c.send("{ this is not json")
    r = c.request("initialize", "{}")
    check("capabilities" in r, r)
    c.finish()


@case
def exit_without_shutdown_is_a_failure_code():
    c = Client()
    init(c)
    c.notify("exit", "null")
    check(c.p.wait(timeout=30) == 1, "exit without shutdown must be 1")


# ───────────────────────── phase 2 ─────────────────────────

def has_label(r, label):
    return '"label":"%s"' % label in r


def open_rich(c):
    init(c)
    uri, text = fixture("rich.yx")
    d = c.open(uri, text)
    check('"diagnostics":[]' in d, "the fixture must compile: " + d)
    return uri, text


def complete_typing(frm, to, line, ch):
    c = Client()
    init(c)
    uri, text = fixture("rich.yx")
    c.open(uri, text.replace(frm, to))
    r = c.at("textDocument/completion", uri, line, ch)
    c.finish()
    return r


TAIL = "    print(total)\n    print(ok)"


@case
def initialize_advertises_phase_two_capabilities():
    c = Client()
    r = c.request("initialize", "{}")
    for cap in ["completionProvider", "referencesProvider", "renameProvider", "prepareProvider", "signatureHelpProvider",
                "semanticTokensProvider", "tokenTypes"]:
        check(cap in r, f"{cap} missing in {r}")
    check('"change":2' in r, "incremental sync: " + r)
    c.finish()


@case
def completion_after_dot_uses_the_type_of_the_receiver():
    r = complete_typing(TAIL, "    p.\n    print(ok)", 46, 6)
    check(has_label(r, "x") and has_label(r, "y") and has_label(r, "sum"), r)
    check(not has_label(r, "push") and not has_label(r, "len"), r)
    r = complete_typing(TAIL, "    p.s\n    print(ok)", 46, 7)
    check(has_label(r, "sum") and not has_label(r, "x"), r)
    r = complete_typing('names.push("a")', "names.", 40, 10)
    for m in ["push", "pop", "len", "insert", "sort"]:
        check(has_label(r, m), f"{m} in {r}")
    check(not has_label(r, "sum"), r)
    r = complete_typing(TAIL, "    names.len().\n    print(ok)", 46, 16)
    check(has_label(r, "show") and not has_label(r, "push"), r)
    r = complete_typing('names.push("a")', "names.", 40, 10)
    check('"insertText":"push(${1:x})"' in r and '"insertTextFormat":2' in r, r)


@case
def completion_of_modules_types_and_scope():
    r = complete_typing(TAIL, "    fs.\n    print(ok)", 46, 7)
    for m in ["exists", "read_to_string", "File", "open"]:
        check(has_label(r, m), f"{m} in {r}")
    r = complete_typing(TAIL, "    Shape.\n    print(ok)", 46, 10)
    for m in ["Circle", "Rect", "Dot"]:
        check(has_label(r, m), f"{m} in {r}")
    r = complete_typing(TAIL, "    \n    print(ok)", 46, 4)
    for m in ["total", "left", "right", "names", "area", "fs", "helper", "Point", "match", "while", "Some"]:
        check(has_label(r, m), f"{m} in {r}")
    check(not has_label(r, "r") and not has_label(r, "w"), "match-arm names of another function leak: " + r)
    check('"kind":15' in r and "match ${1:value}" in r, "snippets: " + r)
    r = complete_typing("import std.fs", "import ", 0, 7)
    check(has_label(r, "std") and has_label(r, "helper"), r)
    r = complete_typing("import std.fs", "import std.", 0, 11)
    check(has_label(r, "fs") and has_label(r, "process") and not has_label(r, "helper"), r)


@case
def definition_and_hover_reach_the_standard_library_and_builtins():
    c = Client()
    uri, _ = open_rich(c)
    r = c.at("textDocument/definition", uri, 44, 21)
    check("fs.yx" in r, r)
    m = re.search(r'file://([^"]*)"', r)
    check(m is not None, r)
    # `file:///D:/..` names `D:/..`
    std_file = open(re.sub(r"^/(?=[A-Za-z]:)", "", m.group(1))).read()
    check("pub fn exists(path: view String) -> Bool" in std_file, "std file content")
    line = [i for i, l in enumerate(std_file.split("\n")) if l.startswith("pub fn exists(")][0]
    check('"start":{"line":%d,"character":7}' % line in r, r)
    r = c.at("textDocument/hover", uri, 44, 21)
    check("pub fn exists(path: view String) -> Bool" in r, r)
    r = c.at("textDocument/definition", uri, 40, 11)
    check("builtins.yx" in r, r)
    r = c.at("textDocument/hover", uri, 40, 11)
    check("fn push(mut self, x: T)" in r, r)
    r = c.at("textDocument/hover", uri, 48, 17)
    check("fn len(view self) -> Int" in r, r)
    r = c.at("textDocument/definition", uri, 42, 27)
    check('"start":{"line":4,"character":4}' in r, "p.x -> the field: " + r)
    r = c.at("textDocument/definition", uri, 45, 18)
    check('"start":{"line":15,"character":7}' in r, "p.sum -> the method: " + r)
    r = c.at("textDocument/hover", uri, 45, 16)
    check("let p: Point" in r, r)
    c.finish()


@case
def definition_finds_match_closure_and_tuple_bindings():
    c = Client()
    uri, _ = open_rich(c)
    for (line, ch), want in [((27, 23), '"start":{"line":26,"character":15}'), ((30, 19), '"start":{"line":29,"character":13}'),
                             ((30, 23), '"start":{"line":29,"character":16}'), ((43, 28), '"start":{"line":43,"character":25}'),
                             ((45, 28), '"start":{"line":42,"character":15}')]:
        r = c.at("textDocument/definition", uri, line, ch)
        check(want in r, r)
    for (line, ch), want in [((27, 23), "(pattern binding) r"), ((43, 28), "(closure parameter) n"), ((45, 28), "(tuple element) right")]:
        r = c.at("textDocument/hover", uri, line, ch)
        check(want in r, r)
    c.finish()


def locations(r):
    return [(int(a), int(b)) for a, b in re.findall(r'"start":\{"line":(\d+),"character":(\d+)', r)]


@case
def references_are_scope_aware():
    c = Client()
    uri, _ = open_rich(c)

    def refs(line, ch, decl):
        return c.request("textDocument/references", '{"textDocument":{"uri":"%s"},"position":{"line":%d,"character":%d},"context":{"includeDeclaration":%s}}'
                         % (uri, line, ch, "true" if decl else "false"))
    r = refs(41, 8, True)
    check(locations(r) == [(41, 8), (42, 25), (42, 30), (45, 16)], r)
    r = refs(45, 16, False)
    check(locations(r) == [(42, 25), (42, 30), (45, 16)], "without the declaration: " + r)
    r = refs(26, 15, True)
    check(len(locations(r)) == 3, r)
    r = refs(3, 8, True)
    check(locations(r) == [(3, 7), (14, 5), (41, 12)], r)
    r = refs(15, 8, True)
    check(locations(r) == [(15, 7), (45, 18)], r)
    c.finish()


@case
def rename_is_safe():
    c = Client()
    uri, _ = open_rich(c)

    def ren(line, ch, name):
        return c.request("textDocument/rename", '{"textDocument":{"uri":"%s"},"position":{"line":%d,"character":%d},"newName":"%s"}' % (uri, line, ch, name))
    r = ren(41, 8, "origin")
    check(r.count('"newText":"origin"') == 4, r)
    r = ren(20, 4, "run")
    check(r.count('"newText":"run"') == 2, r)
    r = ren(3, 8, "Pt")
    check(r.count('"newText":"Pt"') == 3, r)
    r = ren(41, 8, "ok")
    check('"error"' in r and "already exists" in r, r)
    r = ren(41, 8, "total")
    check('"changes"' in r, r)
    r = ren(41, 8, "match")
    check('"error"' in r, r)
    r = ren(41, 8, "9lives")
    check('"error"' in r and "not a valid name" in r, r)
    r = ren(44, 21, "present")
    check('"error"' in r and "standard library" in r, r)
    r = ren(40, 11, "append")
    check('"error"' in r and "standard library" in r, r)
    r = ren(42, 9, "apply")
    check('"error"' in r, r)
    r = c.at("textDocument/prepareRename", uri, 45, 19)
    check('"placeholder":"sum"' in r, r)
    r = c.at("textDocument/prepareRename", uri, 44, 21)
    check('"error"' in r, r)
    c.finish()


@case
def renaming_a_local_keeps_the_field_of_a_struct_shorthand():
    c = Client()
    init(c)
    uri = Path(ROOT, "tests/lsp/shorthand.yx").as_uri()
    text = "struct P { x: Int }\n\nfn id(x: Int) -> Int { return x }\n\nfn main() {\n  let x = 1\n  let p = P { x }\n  let n = if p.x > 0 { id(x) } else { x }\n  print(n)\n}\n"
    c.open(uri, text)
    r = c.request("textDocument/rename", '{"textDocument":{"uri":"%s"},"position":{"line":5,"character":6},"newName":"y"}' % uri)
    check(r.count('"newText":"x: y"') == 1, r)
    check(r.count('"newText":"y"') == 3, r)
    r = c.request("textDocument/rename", '{"textDocument":{"uri":"%s"},"position":{"line":0,"character":11},"newName":"z"}' % uri)
    check(r.count('"newText":"z: x"') == 1, r)
    check(r.count('"newText":"z"') == 2, r)
    c.finish()


@case
def rename_edits_every_open_file_that_uses_the_item():
    c = Client()
    init(c)
    muri, mtext = fixture("main.yx")
    huri, htext = fixture("helper.yx")
    c.open(muri, mtext)
    c.open(huri, htext)
    r = c.request("textDocument/rename", '{"textDocument":{"uri":"%s"},"position":{"line":0,"character":8},"newName":"twice"}' % huri)
    check('"%s"' % muri in r and '"%s"' % huri in r, r)
    check(r.count('"newText":"twice"') == 2, r)
    r = c.request("textDocument/rename", '{"textDocument":{"uri":"%s"},"position":{"line":24,"character":20},"newName":"twice"}' % muri)
    check(r.count('"newText":"twice"') == 2, r)
    c.finish()


@case
def signature_help_names_the_active_parameter():
    c = Client()
    uri, _ = open_rich(c)
    r = c.at("textDocument/signatureHelp", uri, 43, 35)
    check("fn apply(f: fn(Int) -> Int, v: Int) -> Int" in r, r)
    check('"activeParameter":1' in r, r)
    check('{"label":"f: fn(Int) -> Int"}' in r and '{"label":"v: Int"}' in r, r)
    r = c.at("textDocument/signatureHelp", uri, 43, 24)
    check('"activeParameter":0' in r, r)
    r = c.at("textDocument/signatureHelp", uri, 44, 25)
    check("fn exists(path: view String) -> Bool" in r, r)
    r = c.at("textDocument/signatureHelp", uri, 40, 15)
    check("fn push(mut self, x: T)" in r and '{"label":"x: T"}' in r, r)
    r = c.at("textDocument/signatureHelp", uri, 46, 4)
    check('"result":null' in r, r)
    c.finish()


@case
def incremental_changes_are_applied_and_diagnostics_are_debounced():
    c = Client()
    uri, text = open_rich(c)
    before = c.diags_seen
    last = len(text.split("\n")) - 1
    col = 0
    changes = []
    for chunk in ["fn ", "extra", "() ", "{ ", "}"]:
        changes.append('{"textDocument":{"uri":"%s","version":3},"contentChanges":[{"range":{"start":{"line":%d,"character":%d},"end":{"line":%d,"character":%d}},"text":"%s"}]}'
                       % (uri, last, col, last, col, chunk))
        col += len(chunk)
    # the debounce is 60 ms here: typed one write at a time, a stalled client would get two publications
    c.notify_together("textDocument/didChange", changes)
    d = c.diagnostics()
    check('"diagnostics":[]' in d, d)
    check(c.diags_seen == before + 1, f"{c.diags_seen} publications, want {before + 1}")
    r = symbols(c, uri)
    check('"name":"extra"' in r, "ranged edits were applied: " + r)
    time.sleep(0.25)
    symbols(c, uri)
    check(c.diags_seen == before + 1, "no extra publication after the pause")
    c.notify("textDocument/didChange", '{"textDocument":{"uri":"%s","version":4},"contentChanges":[{"range":{"start":{"line":%d,"character":0},"end":{"line":%d,"character":%d}},"text":""},{"range":{"start":{"line":0,"character":0},"end":{"line":2,"character":0}},"text":"import std.fs\\n\\n"}]}'
             % (uri, last, last, col))
    d = c.diagnostics()
    check("helper" in d, "the import of helper was cut out by the second change: " + d)
    r = symbols(c, uri)
    check('"name":"extra"' not in r, r)
    c.finish()


@case
def lint_warnings_have_severity_warning():
    c = Client()
    init(c)
    uri = "file:///tmp/yerux_lsp_test_lint.yx"
    d = c.open(uri, 'fn main() {\n    let spare = 1\n    let quiet = 2 // lint: allow unused-variable\n}\n')
    check('"severity":2' in d and "spare" in d, "no warning for the unused variable: " + d)
    check("quiet" not in d, "the allowed warning was reported: " + d)
    c.finish()


@case
def incremental_edit_offsets_count_utf16_units():
    c = Client()
    init(c)
    uri = "file:///tmp/yerux_lsp_test_utf16.yx"
    c.open(uri, 'fn main() {\n    let s = "é😀"\n    print(s)\n}\n')
    c.notify("textDocument/didChange", '{"textDocument":{"uri":"%s","version":2},"contentChanges":[{"range":{"start":{"line":1,"character":17},"end":{"line":1,"character":17}},"text":"\\n    let t = 1"}]}' % uri)
    d = c.diagnostics()
    check('"severity":1' not in d, "the literal must stay intact: " + d)
    r = c.request("textDocument/hover", '{"textDocument":{"uri":"%s"},"position":{"line":2,"character":8}}' % uri)
    check("let t: Int" in r, r)
    c.finish()


@case
def semantic_tokens_classify_names():
    c = Client()
    uri, _ = open_rich(c)
    r = c.request("textDocument/semanticTokens/full", '{"textDocument":{"uri":"%s"}}' % uri)
    data = [int(x) for x in r.split('"data":[')[1].split("]")[0].split(",")]
    check(len(data) % 5 == 0, "data length")
    line, ch, toks = 0, 0, []
    for i in range(0, len(data), 5):
        t = data[i:i + 5]
        line += t[0]
        ch = ch + t[1] if t[0] == 0 else t[1]
        toks.append((line, ch, t[2], t[3], t[4]))
    types = ["namespace", "type", "struct", "enum", "enumMember", "function", "method", "parameter", "variable", "property", "keyword", "interface"]

    def kind(l, col):
        for t in toks:
            if t[0] == l and t[1] == col:
                return (types[t[3]], t[4])
        return None
    for (l, col), want, why in [((0, 0), ("keyword", 0), "import"), ((0, 7), ("namespace", 0), "fs in the import"),
                                ((3, 7), ("struct", 1), "struct declaration"), ((4, 4), ("property", 1), "field declaration"),
                                ((8, 5), ("enum", 1), "enum"), ((9, 4), ("enumMember", 1), "variant"),
                                ((15, 7), ("method", 1), "method declaration"), ((20, 3), ("function", 1), "function declaration"),
                                ((20, 9), ("parameter", 1), "parameter declaration"), ((21, 11), ("parameter", 0), "parameter use"),
                                ((26, 15), ("variable", 1), "match binding"), ((41, 8), ("variable", 1), "let"),
                                ((44, 13), ("namespace", 0), "fs.exists: the alias"),
                                ((44, 16), ("function", 2), "fs.exists: a standard-library function"),
                                ((45, 18), ("method", 0), "p.sum"), ((42, 25), ("variable", 0), "p"), ((42, 27), ("property", 0), "p.x"),
                                ((43, 18), ("function", 0), "apply(..)"), ((20, 15), ("type", 2), "Int is a library type"),
                                ((25, 4), ("keyword", 0), "match")]:
        check(kind(l, col) == want, f"{why}: ({l},{col}) is {kind(l, col)}, want {want}")
    c.finish()


WORKSPACE = f"{ROOT}/tests/lsp/workspace"


def workspace_client(root=WORKSPACE):
    c = Client()
    params = "{}" if root is None else json.dumps({"rootUri": Path(root).as_uri()})
    r = c.request("initialize", params)
    check('"workspaceSymbolProvider":true' in r and '"inlayHintProvider":true' in r, r)
    return c


def open_file(c, name, root=WORKSPACE):
    path = f"{root}/src/{name}"
    uri = Path(path).as_uri()
    c.open(uri, open(path).read())
    return uri


def places(r):
    """(file name, line, character) of every location of an answer"""
    result = json.loads(r)["result"]
    if isinstance(result, dict):
        result = [result]
    return sorted((x["uri"].rsplit("/", 1)[1], x["range"]["start"]["line"], x["range"]["start"]["character"]) for x in result or [])


def references(c, uri, line, ch, declared=True):
    return places(c.request("textDocument/references", json.dumps({"textDocument": {"uri": uri},
        "position": {"line": line, "character": ch}, "context": {"includeDeclaration": declared}})))


def apply_edits(text, edits):
    lines = text.split("\n")

    def offset(p):
        return sum(len(x) + 1 for x in lines[:p["line"]]) + p["character"]
    for e in sorted(edits, key=lambda e: offset(e["range"]["start"]), reverse=True):
        a, b = offset(e["range"]["start"]), offset(e["range"]["end"])
        text = text[:a] + e["newText"] + text[b:]
    return text


@case
def lsp_definition_crosses_files():
    c = workspace_client()
    main = open_file(c, "main.yx")
    for (line, ch), want in [((4, 22), ("geometry.yx", 15, 7)), ((5, 29), ("geometry.yx", 6, 7)),
                             ((6, 21), ("geometry.yx", 10, 7)), ((5, 24), ("geometry.yx", 0, 11))]:
        got = places(c.at("textDocument/definition", main, line, ch))
        check(got == [want], f"definition at {line}:{ch} is {got}, want {want}")
    c.finish()


@case
def lsp_references_include_closed_files():
    c = workspace_client()
    geometry = open_file(c, "geometry.yx")
    want = [("geometry.yx", 15, 7), ("main.yx", 4, 21), ("report.yx", 4, 23)]
    got = references(c, geometry, 15, 8)
    check(got == want, f"references of double: {got}")
    got = references(c, geometry, 15, 8, declared=False)
    check(got == want[1:], f"without the declaration: {got}")
    got = references(c, geometry, 6, 12)
    check(got == [("geometry.yx", 6, 7), ("main.yx", 5, 28), ("report.yx", 3, 26)], f"references of Rect.square: {got}")
    main = open_file(c, "main.yx")
    got = references(c, main, 4, 22)
    check(got == want, f"from a use through the alias: {got}")
    c.finish()


@case
def lsp_references_without_a_workspace_stay_in_the_file():
    c = workspace_client(None)
    geometry = open_file(c, "geometry.yx")
    got = references(c, geometry, 15, 8)
    check(got == [("geometry.yx", 15, 7)], got)
    c.finish()


@case
def lsp_workspace_symbols():
    c = workspace_client()

    def query(text):
        result = json.loads(c.request("workspace/symbol", json.dumps({"query": text})))["result"]
        return sorted((x["name"], x["containerName"], x["location"]["uri"].rsplit("/", 1)[1]) for x in result)
    got = query("DESC")
    check(got == [("describe", "", "report.yx")], got)
    got = query("are")
    check(got == [("area", "impl Rect", "geometry.yx"), ("square", "impl Rect", "geometry.yx")]
          or got == [("area", "Rect", "geometry.yx"), ("square", "Rect", "geometry.yx")], got)
    check(len(query("")) >= 8, query(""))
    path = f"{WORKSPACE}/src/report.yx"
    c.open(Path(path).as_uri(), open(path).read().replace("describe", "summary"))
    check(query("desc") == [] and query("summ") == [("summary", "", "report.yx")], "the open buffer wins over the file")
    c.finish()


@case
def lsp_rename_edits_closed_files():
    with tempfile.TemporaryDirectory() as temp:
        root = os.path.join(os.path.realpath(temp), "ws")
        shutil.copytree(WORKSPACE, root)
        c = workspace_client(root)
        geometry = open_file(c, "geometry.yx", root)
        r = json.loads(c.request("textDocument/rename", json.dumps({"textDocument": {"uri": geometry},
            "position": {"line": 15, "character": 8}, "newName": "twice"})))
        changes = r["result"]["changes"]
        check(sorted(u.rsplit("/", 1)[1] for u in changes) == ["geometry.yx", "main.yx", "report.yx"], r)
        for uri, edits in changes.items():
            path = url2pathname(urlparse(uri).path)
            text = open(path).read()
            with open(path, "w") as f:
                f.write(apply_edits(text, edits))
        c.finish()
        done = subprocess.run([Y, "check", f"{root}/src/main.yx"], capture_output=True, text=True)
        check(done.returncode == 0, done.stdout + done.stderr)


@case
def lsp_analysis_cache_follows_edits_deletions_and_renames():
    """one long-lived server, asked again after each change, answers what the files say now: the same as a new one"""
    with tempfile.TemporaryDirectory() as temp:
        root = os.path.join(os.path.realpath(temp), "ws")
        shutil.copytree(WORKSPACE, root)
        src = f"{root}/src"

        def write(name, text):
            with open(f"{src}/{name}", "w") as f:
                f.write(text)

        def read(name):
            with open(f"{src}/{name}") as f:
                return f.read()

        old = workspace_client(root)
        geometry = open_file(old, "geometry.yx", root)

        def ask(uri, line, ch, want, what):
            got = references(old, uri, line, ch)
            check(got == want, f"{what}: {got}, want {want}")
            fresh = workspace_client(root)
            fresh.open(uri, buffers.get(uri) or open(url2pathname(urlparse(uri).path)).read())
            again = references(fresh, uri, line, ch)
            fresh.finish()
            check(got == again, f"{what}: a new server answers {again}, the old one {got}")

        buffers = {}
        first = [("geometry.yx", 15, 7), ("main.yx", 4, 21), ("report.yx", 4, 23)]
        ask(geometry, 15, 8, first, "at first")
        ask(geometry, 15, 8, first, "asked twice")

        # an importer edited on disk
        write("report.yx", read("report.yx") + "\npub fn more() -> Int {\n    return geometry.double(3)\n}\n")
        ask(geometry, 15, 8, first + [("report.yx", 9, 20)], "an importer was edited")

        # the imported file edited in its buffer: the declaration moves
        moved = "// moved\n" + read("geometry.yx")
        old.change(geometry, moved)
        buffers[geometry] = moved
        ask(geometry, 16, 8, [("geometry.yx", 16, 7)] + first[1:] + [("report.yx", 9, 20)], "the buffer changed")
        old.change(geometry, read("geometry.yx"))
        buffers.clear()

        # an importer no longer imports it
        write("report.yx", read("report.yx").replace("import geometry", "// import geometry"))
        ask(geometry, 15, 8, first[:2], "an import was removed")

        # an importer renamed, then removed
        os.rename(f"{src}/main.yx", f"{src}/start.yx")
        ask(geometry, 15, 8, [first[0], ("start.yx", 4, 21)], "an importer was renamed")
        os.remove(f"{src}/start.yx")
        ask(geometry, 15, 8, first[:1], "an importer was removed")

        # the imported file renamed: the old import names nothing, the new one counts
        write("start.yx", "import geometry\n\nfn main() {\n    print(geometry.double(1))\n}\n")
        ask(geometry, 15, 8, [first[0], ("start.yx", 3, 19)], "a new importer")
        old.notify("textDocument/didClose", json.dumps({"textDocument": {"uri": geometry}}))
        os.rename(f"{src}/geometry.yx", f"{src}/shapes.yx")
        shapes = open_file(old, "shapes.yx", root)
        ask(shapes, 15, 8, [("shapes.yx", 15, 7)], "the imported file was renamed")
        write("start.yx", read("start.yx").replace("geometry", "shapes"))
        ask(shapes, 15, 8, [("shapes.yx", 15, 7), ("start.yx", 3, 17)], "the importer follows the new name")

        r = json.loads(old.request("textDocument/rename", json.dumps({"textDocument": {"uri": shapes},
            "position": {"line": 15, "character": 8}, "newName": "twice"})))
        changed = sorted(u.rsplit("/", 1)[1] for u in r["result"]["changes"])
        check(changed == ["shapes.yx", "start.yx"], f"rename after the changes: {r}")
        old.finish()


@case
def lsp_inlay_hints_show_checked_types():
    c = workspace_client()
    uri = "file:///tmp/yerux_lsp_test_hints.yx"
    c.open(uri, 'fn main() {\n    let count = 2\n    var names = List<String>.new()\n    let typed: Int = count\n    names.push("a")\n    print(typed + names.len())\n}\n')
    r = json.loads(c.request("textDocument/inlayHint", json.dumps({"textDocument": {"uri": uri},
        "range": {"start": {"line": 0, "character": 0}, "end": {"line": 9, "character": 0}}})))
    got = [(h["position"]["line"], h["position"]["character"], h["label"]) for h in r["result"]]
    check(got == [(1, 13, ": Int"), (2, 13, ": List<String>")], got)
    main = open_file(c, "main.yx")
    r = json.loads(c.request("textDocument/inlayHint", json.dumps({"textDocument": {"uri": main},
        "range": {"start": {"line": 0, "character": 0}, "end": {"line": 20, "character": 0}}})))
    got = [h["label"] for h in r["result"]]
    check(got == [": Int", ": Rect", ": Int"], got)
    r = c.at("textDocument/hover", main, 5, 9)
    check("let box: Rect" in r, r)
    r = json.loads(c.request("textDocument/inlayHint", json.dumps({"textDocument": {"uri": uri},
        "range": {"start": {"line": 2, "character": 0}, "end": {"line": 2, "character": 9}}})))
    check(len(r["result"]) == 1, r)
    c.finish()


@case
def lsp_lint_quick_fixes_remove_unused_code():
    c = Client()
    init(c)
    uri = "file:///tmp/yerux_lsp_test_fixes.yx"
    text = ('import std.path\nimport std.env\n\nfn size() -> Int { return 3 }\n\nfn main() {\n    let spare = 1\n'
            '    let made = size()\n    print(env.get_or("X", "y"))\n}\n')
    published = json.loads(c.open(uri, text))["params"]["diagnostics"]
    check(len(published) == 3, published)
    r = json.loads(c.request("textDocument/codeAction", json.dumps({"textDocument": {"uri": uri},
        "range": published[0]["range"], "context": {"diagnostics": published}})))["result"]
    titles = sorted(a["title"] for a in r)
    check(titles == ["Remove unused import std.path", "Remove unused variable spare", "Rename made to _made",
                     "Rename spare to _spare"], titles)
    edits = [e for a in r if a["title"] != "Rename spare to _spare" for e in a["edit"]["changes"][uri]]
    fixed = apply_edits(text, edits)
    check("std.path" not in fixed and "spare" not in fixed and "let _made = size()" in fixed, fixed)
    d = c.change(uri, fixed)
    check('"diagnostics":[]' in d, d)
    c.finish()


def main():
    names = sys.argv[1:] or list(CASES)
    bad = 0
    for name in names:
        try:
            CASES[name]()
            if name in KNOWN:
                print(f"note {name} passes now: remove it from KNOWN")
            else:
                print(f"ok   {name}")
        except Exception as e:  # a case may fail with Fail, a timeout or a closed pipe
            text = f"{type(e).__name__}: {e}"[:300].replace("\n", " ")
            if name in KNOWN:
                print(f"known {name}: {KNOWN[name]}" + (f" [{text}]" if os.environ.get("LSP_VERBOSE") else ""))
            else:
                print(f"FAIL {name}: {text}")
                bad += 1
    print(f"lsp cases: {len(names) - bad} of {len(names)} as expected")
    sys.exit(1 if bad else 0)


main()
