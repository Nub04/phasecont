import assert from "node:assert/strict";
import { test } from "node:test";
import { resolveServer } from "../src/server";

test("a missing bundled server says what to do", () => {
  const r = resolveServer({
    extensionPath: "/opt/ext",
    configured: "",
    platform: "linux",
    arch: "x64",
    isFile: () => false,
  });
  assert.equal(r.ok, false);
  if (!r.ok) {
    assert.match(r.message, /The bundled language server is missing: /);
    assert.match(r.message, /cargo build --release -p pc-lsp/);
    assert.match(r.message, /phasecont\.server\.path/);
  }
});
