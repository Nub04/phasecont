# PhaseCont for VS Code

Syntax highlighting and a language server for XPP/XPPAUT `.ode` files, as PhaseCont reads them. The server is `pc-lsp`, written in Rust. It runs the same parser as the PhaseCont engine, so the squiggles in the editor are the errors that PhaseCont reports when it loads the model.

## Install

1. Build the server from a PhaseCont checkout: `cargo build --release -p pc-lsp`. The binary is `target/release/pc-lsp` (`pc-lsp.exe` on Windows).
2. Build the extension: `cd editors/vscode && npm ci --ignore-scripts && npm run bundle`.
3. Put the server where the extension looks for it: copy the binary to `editors/vscode/server/<platform>-<arch>/pc-lsp`, for example `server/linux-x64/pc-lsp`. The platforms are `linux-x64`, `win32-x64`, `darwin-arm64` and `darwin-x64`.
4. Run the extension from the checkout: open `editors/vscode` in VS Code and press F5.

To install it as a normal extension, run `npm run package -- --target <platform>` in `editors/vscode` after step 3, then `code --install-extension phasecont-ode-<platform>-0.1.0.vsix`. The command builds one `.vsix` for the platform you name, with the server for that platform inside.

To keep the server somewhere else, set `phasecont.server.path` to the absolute path of the binary. A non-empty setting never falls back to the bundled server, so a wrong path is reported instead of ignored. The setting has machine scope, so a workspace cannot choose the executable that VS Code starts.

## What it does

- Highlighting for the ten declaration words (first letter only, as XPPAUT reads them), the full-word keywords, `@` options, array blocks, `#include`, builtins, `pi`, `t` and `arg1` to `arg9`.
- Lines that the parser does not read are coloured as comments: everything after `done`, the line that a backslash in a comment takes with it, and text after a backslash.
- Diagnostics from the PhaseCont parser, with the code (`ODE0001` and so on), related notes, and fix-its as code actions.
- When an included file changes on disk, the open models that read it are checked again. VS Code reports such changes for the workspace folders only. For an included file outside them, for example next to a model opened without a folder, a change that another program makes is seen after the next edit of the model.
- Hover for builtins and for declared names, with the line that defines the name.
- Completion for builtins, declared names, `@` option names, statement words, and `pi`, `t`, `if`, `then` and `else` in a formula.
- Go to definition, the outline view, and links from the file names after `#include`.
- Find All References lists the places of a name. Places that an array line such as `x[j]` makes are not listed.
- Rename Symbol changes every place in the model and its included files, or says why it cannot.
- `#include` is read from the workspace folders and the folder of the open file. Anything outside them, and anything that is not a regular file (a named pipe, a device, a folder; tested on Unix only), is reported as an unresolved include.

Only files on disk are served (`file:` URIs), so an untitled buffer gets highlighting but no diagnostics until it is saved.

## Commands and settings

- `PhaseCont: Restart Language Server` (`phasecont.restartServer`).
- `phasecont.server.path`: absolute path to `pc-lsp`. Empty uses the bundled server.
- `phasecont.trace.server`: `off`, `messages` or `verbose`. The output goes to the "PhaseCont" output channel, and only while that channel's log level is Trace: run `Developer: Set Log Level...` and pick PhaseCont. At Trace, `off` logs the messages, the same as `messages`.

## Tests

`npm test` compiles the TypeScript and runs `node --test`. The tests tokenize sample models with the grammar, check the grammar against every builtin in `crates/pc-ode/src/builtins.rs`, and cover the server lookup. VS Code itself is not started by the tests.

## License

Apache-2.0. The npm packages bundled into `dist/extension.js` are listed in `THIRD_PARTY_LICENSES.txt`.
