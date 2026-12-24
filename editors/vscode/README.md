# Yerux for VS Code

Support for [Yerux](https://github.com/yerux-lang/yerux), a compiled language with ownership and borrow checking.

![Yerux](https://raw.githubusercontent.com/yerux-lang/yerux/main/editors/vscode/icons/yerux.png)

## What you get

* **Syntax highlighting** for `.yx` files (TextMate grammar plus semantic tokens). It works as soon as the
  extension is installed.
* **Language server** (`yerux lsp`): live errors and lint warnings (with quick fixes for unused imports and variables),
  completion, outline, go to definition (also into the standard library), find references, safe rename, hover types,
  signature help and formatting.
* **Across the workspace** (experimental): references and rename reach the files that import a declaration, and
  *Go to Symbol in Workspace* (`Ctrl+T`) searches all of them.
* **Inlay hints** (experimental): the type of each `let`/`var` without an annotation.

The workspace features, inlay hints and the lint quick fixes need a `yerux` newer than 3.3.0; with an older one the
rest keeps working.

## Requirements

The extension does **not** include the compiler. Install `yerux` (Linux x86-64 and AArch64):

```sh
curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | sh
yerux doctor        # checks the installation
```

Without `yerux` on your `PATH` you still get the colors; the language server is off and the extension tells you so.

If VS Code cannot see `yerux` (typical when it is started from the application launcher), set **Yerux: Server Path**
(`yerux.serverPath`) to the full path of the executable, for example `/home/me/.local/bin/yerux`.

## Commands and settings

| | |
|---|---|
| `Yerux: Restart language server` | Command palette. Use it after installing `yerux` or changing the path. |
| `yerux.serverPath` | The `yerux` executable that is started as `yerux lsp`. Default: `yerux`. |
| `yerux.lint.enable` | Show the `yerux lint` warnings. Default: on. |
| `yerux.inlayHints.enable` | Show inlay hints. Default: on. |
| `yerux.trace.server` | `off`, `messages` or `verbose`: trace the traffic with the server. |

## Troubleshooting

* **No colors, and the status bar says Plain Text:** choose *Yerux* as the language of the file.
* **"the yerux compiler was not found":** install it (above) or set `yerux.serverPath`, then run
  *Yerux: Restart language server*.
* **Anything else:** open *View → Output → Yerux Language Server* and include what it says when you
  [report a problem](https://github.com/yerux-lang/yerux/issues).

## Install without a marketplace

Each [release](https://github.com/yerux-lang/yerux/releases) of Yerux has the `.vsix` among its files. Download
`yerux-<version>.vsix` from the latest release and install it:

```sh
code --install-extension yerux-<version>.vsix
```

## Building it yourself

From `editors/vscode` in the Yerux repository (needs Node.js 18+):

```sh
npm install
npm run package                 # writes yerux-<version>.vsix
code --install-extension yerux-*.vsix
```

The language server itself is documented in [docs/LSP.md](https://github.com/yerux-lang/yerux/blob/main/docs/LSP.md).

## License

MIT OR Apache-2.0, at your option. See `LICENSE` and `LICENSE-APACHE`.
