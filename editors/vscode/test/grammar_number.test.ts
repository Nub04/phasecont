// The word that declares a number: only its first letter, n, counts (language.md).
import assert from "node:assert/strict";
import { test } from "node:test";
import * as fs from "node:fs";
import * as path from "node:path";
import { INITIAL, Registry, parseRawGrammar } from "vscode-textmate";
import { createOnigScanner, createOnigString, loadWASM } from "vscode-oniguruma";

const file = path.resolve(__dirname, "..", "..", "syntaxes", "ode.tmLanguage.json");

test("a word that starts with n declares a number", async () => {
  await loadWASM({
    data: fs.readFileSync(require.resolve("vscode-oniguruma/release/onig.wasm")),
  });
  const registry = new Registry({
    onigLib: Promise.resolve({ createOnigScanner, createOnigString }),
    loadGrammar: async () => parseRawGrammar(fs.readFileSync(file, "utf8"), file),
  });
  const grammar = await registry.loadGrammar("source.ode");
  assert.ok(grammar);
  const keyword = (line: string): string | undefined =>
    grammar
      .tokenizeLine(line, INITIAL)
      .tokens.filter((t) => t.scopes.includes("keyword.control.declaration.ode"))
      .map((t) => line.slice(t.startIndex, t.endIndex))[0];
  for (const word of ["n", "N", "nu", "num", "numx", "nx", "number", "numbers2"]) {
    assert.equal(keyword(`${word} c=3`), word, word);
  }
  // A definition, and a left side, are not declarations.
  for (const line of ["n=5", "n = 5", "n'=-n", "n(0)=1", "n(u)=u^2"]) {
    assert.equal(keyword(line), undefined, line);
  }
});
