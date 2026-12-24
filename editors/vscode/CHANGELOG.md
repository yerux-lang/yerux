# Changelog

## 0.5.0

- Inlay hints and *Go to Symbol in Workspace*, with a `yerux` newer than 3.3.0.
- New settings `yerux.lint.enable` and `yerux.inlayHints.enable`; changing them or `yerux.serverPath` restarts the server.
- The extension also starts in a workspace that has `.yx` files, before one is opened.

## 0.4.1

- README: how to install the `.vsix` no longer names an old release. No change to the extension itself.
- Ready to publish on the Visual Studio Marketplace and Open VSX.

## 0.4.0

- Language server client for `yerux lsp` (diagnostics, completion, outline, go to definition, references, rename, hover,
  signature help, semantic tokens, formatting) and the `Yerux: Restart language server` command.
