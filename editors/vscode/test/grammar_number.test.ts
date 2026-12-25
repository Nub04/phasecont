// The word that declares a number: only its first letter, n, counts (language.md).
import assert from "node:assert/strict";
import { before, test } from "node:test";
import * as fs from "node:fs";
import * as path from "node:path";
import { INITIAL, Registry, parseRawGrammar } from "vscode-textmate";
import { createOnigScanner, createOnigString, loadWASM } from "vscode-oniguruma";

const file = path.resolve(__dirname, "..", "..", "syntaxes", "ode.tmLanguage.json");

/** The word of `line` that is coloured as a declaration, if there is one. */
let keyword: (line: string) => string | undefined;

before(async () => {
  await loadWASM({
    data: fs.readFileSync(require.resolve("vscode-oniguruma/release/onig.wasm")),
  });
  const registry = new Registry({
    onigLib: Promise.resolve({ createOnigScanner, createOnigString }),
    loadGrammar: async () => parseRawGrammar(fs.readFileSync(file, "utf8"), file),
  });
  const grammar = await registry.loadGrammar("source.ode");
  assert.ok(grammar);
  keyword = (line) =>
    grammar
      .tokenizeLine(line, INITIAL)
      .tokens.filter((t) => t.scopes.includes("keyword.control.declaration.ode"))
      .map((t) => line.slice(t.startIndex, t.endIndex))[0];
});

test("a word that starts with n declares a number", () => {
  for (const word of ["n", "N", "nu", "num", "numx", "nx", "number", "numbers2"]) {
    assert.equal(keyword(`${word} c=3`), word, word);
  }
  // A definition, and a left side, are not declarations.
  for (const line of ["n=5", "n = 5", "n'=-n", "n(0)=1", "n(u)=u^2"]) {
    assert.equal(keyword(line), undefined, line);
  }
});

test("solv is read from its first two letters", () => {
  for (const word of ["so", "sol", "solv", "solve", "SOLVE"]) {
    assert.equal(keyword(`${word} y=1`), word, word);
  }
  for (const line of ["so=1", "so = 3", "soma'=-soma", "sodium(0)=1"]) {
    assert.equal(keyword(line), undefined, line);
  }
});
