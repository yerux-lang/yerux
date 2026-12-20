#!/usr/bin/env bash
# The VS Code extension's static files are valid JSON, its grammar's regexes compile, and its client parses.
set -euo pipefail
cd "$(dirname "$0")/../editors/vscode"
node -e '
const fs = require("fs");
for (const f of ["package.json", "language-configuration.json", "syntaxes/yerux.tmLanguage.json"]) JSON.parse(fs.readFileSync(f, "utf8"));
const g = require("./syntaxes/yerux.tmLanguage.json");
let n = 0;
const rules = [];
(function walk(o) {
  if (o && typeof o === "object") for (const k in o) {
    if (["match", "begin", "end"].includes(k) && typeof o[k] === "string") { new RegExp(o[k]); rules.push(o[k]); n++; } else walk(o[k]);
  }
})(g);
if (n < 20) throw new Error("grammar looks empty");
// every keyword of the language is highlighted by some rule: the reserved words come from the
// compiler (the `KW` list of the former previous compiler parser, frozen here) and the contextual ones from the specification (docs/SPEC.md 1.2)
const kw = "fn let var if else while return move view mut true false struct enum match defer trait dyn impl for in break continue unsafe spawn parallel scope";
const spec = fs.readFileSync("../../docs/SPEC.md", "utf8");
const ctx = (spec.match(/Contextual words:([^.]*)/) || [])[1];
if (!ctx) throw new Error("cannot read the contextual words from docs/SPEC.md");
const words = [...new Set([...kw.split(" "), ...[...ctx.matchAll(/`([a-z_]+)`/g)].map((m) => m[1])])];
if (words.length < 35) throw new Error("the keyword lists read as only " + words.length + " words");
for (const w of words)
  if (!rules.some((r) => new RegExp(r).test(w) || new RegExp(r).test("a " + w)))
    throw new Error("keyword not highlighted by any rule: " + w);
const p = require("./package.json");
if (p.main !== "./src/extension.js" || !p.contributes.grammars.length) throw new Error("bad package.json");
'
node --check src/extension.js
# the client must not append `--stdio` to the command (older yerux binaries reject it), and `yerux lsp --stdio` itself works
! grep -q "TransportKind" src/extension.js
Y="${Y:-../../target/selfhost-native/yerux-self}"
a="$("$Y" lsp </dev/null 2>&1; echo $?)"; b="$("$Y" lsp --stdio </dev/null 2>&1; echo $?)"
[ "$a" = "$b" ] || { echo "yerux lsp --stdio differs from yerux lsp: [$a] vs [$b]"; exit 1; }
# store metadata: license, repository link, and the probe that tells a missing `yerux` from a real one
node -e '
const p = require("./package.json");
if (p.license !== "MIT OR Apache-2.0") throw new Error("license must match the project: " + p.license);
if (!p.repository || !/github\.com\/yerux-lang\/yerux/.test(p.repository.url)) throw new Error("repository link missing");
if (!p.bugs || !p.homepage || !p.icon) throw new Error("bugs, homepage and icon are required");
const fs = require("fs");
for (const f of [p.icon, "LICENSE", "LICENSE-APACHE", "README.md"]) if (!fs.existsSync(f)) throw new Error("missing file: " + f);
const { probe } = require("./src/server");
if (probe("/no/such/yerux-binary").reason !== "missing") throw new Error("a missing binary must be reported as missing");
const real = probe(process.env.Y || "../../target/selfhost-native/yerux-self");
if (!real.ok || !/^yerux(-self)? /.test(real.version)) throw new Error("probe cannot recognise yerux: " + JSON.stringify(real));
'
echo "vscode extension files ok"
