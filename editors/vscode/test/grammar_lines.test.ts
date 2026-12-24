// Colouring of lines that the reader takes together with the line before them:
// lines swallowed by a comment, lines after `done`, and continued lines.

import assert from "node:assert/strict";
import { test, before } from "node:test";
import * as fs from "node:fs";
import * as path from "node:path";
import {
  INITIAL,
  Registry,
  parseRawGrammar,
  type IGrammar,
} from "vscode-textmate";
import { createOnigScanner, createOnigString, loadWASM } from "vscode-oniguruma";

const root = path.resolve(__dirname, "..", "..");
const grammarFile = path.join(root, "syntaxes", "ode.tmLanguage.json");

let grammar: IGrammar;

before(async () => {
  const wasm = fs.readFileSync(
    require.resolve("vscode-oniguruma/release/onig.wasm"),
  );
  await loadWASM({ data: wasm });
  const registry = new Registry({
    onigLib: Promise.resolve({ createOnigScanner, createOnigString }),
    loadGrammar: async () =>
      parseRawGrammar(fs.readFileSync(grammarFile, "utf8"), grammarFile),
  });
  const g = await registry.loadGrammar("source.ode");
  assert.ok(g, "grammar source.ode did not load");
  grammar = g;
});

/** The innermost scope at the first `needle` of line `line` (0-based). */
function scopeAt(lines: string[], line: number, needle: string): string {
  let state = INITIAL;
  for (let i = 0; i <= line; i++) {
    const text = lines[i]!;
    const r = grammar.tokenizeLine(text, state);
    state = r.ruleStack;
    if (i === line) {
      const column = text.indexOf(needle);
      assert.ok(column >= 0, `no ${needle} in ${text}`);
      const token = r.tokens.filter((t) => t.startIndex <= column).pop()!;
      return token.scopes[token.scopes.length - 1]!;
    }
  }
  throw new Error("no such line");
}

const isComment = (scope: string): boolean => scope.startsWith("comment.");
const KEYWORD = "keyword.control.declaration.ode";

function comment(lines: string[], line: number, needle: string): void {
  const scope = scopeAt(lines, line, needle);
  assert.ok(isComment(scope), `${scope} for ${needle} in ${lines.join(" | ")}`);
}

function scope(
  lines: string[],
  line: number,
  needle: string,
  want: string,
): void {
  assert.equal(scopeAt(lines, line, needle), want, lines.join(" | "));
}

test("a comment with a backslash takes the next line with it", () => {
  comment(["x'=-x", "# note \\", "par a=1"], 2, "par");
  comment(["x'=-x", "# note \\ more", "par a=1"], 2, "par");
  comment(["x'=-x", '" note \\', "x'=1"], 2, "1");
  comment(["x'=-x", "# note \\", "more \\", "par a=1"], 3, "par");
  // The line after the swallowed ones is read again.
  scope(["x'=-x", "# note \\", "gone", "par a=1"], 3, "par", KEYWORD);
  scope(["x'=-x", "# note \\", "", "par a=1"], 3, "par", KEYWORD);
});

test("on the first line a comment keeps its backslash", () => {
  scope(["# note \\", "par a=1"], 1, "par", KEYWORD);
  scope(['" note \\', "par a=1"], 1, "par", KEYWORD);
});

test("nothing after done is coloured as code", () => {
  comment(["x'=-x", "done", "par a=1 free text"], 2, "par");
  comment(["d", "x'=1"], 1, "1");
  comment(["DONE", "", "x'=1"], 2, "x");
  scope(["done", "x"], 0, "done", KEYWORD);
  // An assignment and a derivative are not `done`.
  scope(["d=1", "par a=1"], 1, "par", KEYWORD);
  scope(["dx/dt=-x", "par a=1"], 1, "par", KEYWORD);
});

test("a continued line does not start a statement", () => {
  scope(["x'=a+ \\", "b + 1"], 1, "b", "variable.other.ode");
  scope(["x'=a+ \\", "done"], 1, "done", "variable.other.ode");
  scope(["x'=a+ \\", "d+1", "par a=1"], 2, "par", KEYWORD);
  scope(["x'=a+ \\", "b+ \\", "i", "par a=1"], 2, "i", "variable.other.ode");
  scope(["x'=a+ \\", "b+ \\", "i", "par a=1"], 3, "par", KEYWORD);
  scope(["par a=1, \\", "b = 2"], 1, "b", "variable.other.ode");
  scope(["x'=a \\", " + 2"], 1, "2", "constant.numeric.ode");
  // Text after the backslash is dropped.
  comment(["x'=a+ \\ lost", "1"], 0, "lost");
  // A comment on the continuation line.
  comment(["x'=a+ \\", "1 # c"], 1, "c");
});

test("a continued @ line keeps its option colours", () => {
  const lines = ["@ total=5, \\", "dt=.1", "par a=1"];
  scope(lines, 1, "dt", "entity.other.attribute-name.option.ode");
  scope(lines, 1, ".1", "constant.numeric.ode");
  scope(lines, 2, "par", KEYWORD);
  // The value of an option whose = is on the line before.
  scope(["@ total=1,dt=\\", ".5"], 1, ".5", "constant.numeric.ode");
});

test("a blank may stand between a function name and its parenthesis", () => {
  scope(["x'=sin (x)"], 0, "sin", "support.function.builtin.ode");
  scope(["x'=foo (x)"], 0, "foo", "entity.name.function.call.ode");
});

test("a trailing comment on the first line takes no line with it", () => {
  const first = ["x'=-x # n \\", "par a=1"];
  comment(first, 0, "n");
  scope(first, 1, "par", KEYWORD);
  assert.ok(!isComment(scopeAt(first, 0, "x")), "the code of line 1");
  scope(["par a=1 # n \\", "par b=2"], 0, "par", KEYWORD);
  scope(["par a=1 # n \\", "par b=2"], 1, "par", KEYWORD);
  // Past the first line the same comment does take the next line.
  comment(["x'=-x", "y'=1 # n \\", "par a=1"], 2, "par");
  // A backslash before the comment still joins the next line.
  scope(["x'=-x \\ # n \\", "par a=1"], 1, "par", "variable.other.ode");
  // A `done` on line 1 still ends the file, with a comment behind it too.
  comment(["done # n \\", "par a=1"], 1, "par");
  comment(["d # n \\", "par a=1"], 1, "par");
  comment(["done x # n \\", "par a=1"], 1, "par");
  // A first word that only starts with d does not.
  scope(["dummy = 1 # n \\", "par a=1"], 1, "par", KEYWORD);
  scope(["dx/dt=-x # n \\", "par a=1"], 1, "par", KEYWORD);
  scope(["d=1 # n \\", "par a=1"], 1, "par", KEYWORD);
});
