import assert from "node:assert/strict";
import { test } from "node:test";
import * as path from "node:path";
import { launchOptions } from "../src/server";

test("the server starts in the folder of its own program", () => {
  // Windows looks for a DLL in the current folder, so it must not be the
  // workspace folder, which somebody else may have filled.
  const folder = path.join(path.sep, "ext", "server", "win32-x64");
  const command = path.join(folder, "pc-lsp.exe");
  const launch = launchOptions(command) as {
    command: string;
    args: string[];
    options?: { cwd?: string };
  };
  assert.equal(launch.command, command);
  assert.deepEqual(launch.args, []);
  assert.equal(launch.options?.cwd, folder);
});
