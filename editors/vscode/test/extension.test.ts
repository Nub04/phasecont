// extension.ts with a mocked "vscode" and LanguageClient: how many language
// servers are running after restarts that overlap.

import assert from "node:assert/strict";
import { test, beforeEach } from "node:test";
import Module = require("node:module");

const sleep = (ms: number): Promise<void> =>
  new Promise((resolve) => setTimeout(resolve, ms));

/** Set to make the next clients never finish starting. */
let hang = false;
const clients: FakeClient[] = [];
const watched: string[] = [];
let lastOptions: { synchronize?: { fileEvents?: unknown } } | undefined;
let restart: () => Promise<void>;

/** Behaves like the real client: `stop` throws unless the client runs. */
class FakeClient {
  state = "new";
  constructor(
    _id: string,
    _name: string,
    _server: unknown,
    options: typeof lastOptions,
  ) {
    lastOptions = options;
    clients.push(this);
  }
  async start(): Promise<void> {
    this.state = "starting";
    if (hang) {
      await new Promise<void>(() => {});
    }
    await sleep(50);
    this.state = "running";
  }
  async stop(): Promise<void> {
    if (this.state !== "running") {
      throw new Error(`Client is not running: ${this.state}`);
    }
    await sleep(20);
    this.state = "stopped";
  }
}

const vscode = {
  window: {
    createOutputChannel: () => ({ appendLine() {}, dispose() {} }),
    showErrorMessage: () => undefined,
  },
  workspace: {
    getConfiguration: () => ({ get: () => process.execPath }),
    onDidChangeConfiguration: () => ({ dispose() {} }),
    createFileSystemWatcher: (glob: string) => {
      watched.push(glob);
      return { glob, dispose() {} };
    },
  },
  commands: {
    registerCommand: (_name: string, run: () => Promise<void>) => {
      restart = run;
      return { dispose() {} };
    },
  },
};

type Load = (request: string, ...rest: unknown[]) => unknown;
const loader = Module as unknown as { _load: Load };
const load = loader._load;
loader._load = function (this: unknown, request: string, ...rest: unknown[]) {
  if (request === "vscode") {
    return vscode;
  }
  if (request === "vscode-languageclient/node") {
    return { LanguageClient: FakeClient };
  }
  return load.call(this, request, ...rest);
};

// eslint-disable-next-line @typescript-eslint/no-require-imports
const extension = require("../src/extension") as typeof import("../src/extension");
const context = {
  extensionPath: __dirname,
  subscriptions: [],
} as unknown as Parameters<typeof extension.activate>[0];

const live = (): number =>
  clients.filter((c) => c.state !== "stopped").length;

beforeEach(async () => {
  await extension.deactivate();
  hang = false;
  clients.length = 0;
  watched.length = 0;
});

test("restarts close together leave one server, and none after deactivate", async () => {
  await extension.activate(context);
  assert.equal(live(), 1);
  await Promise.all([restart(), restart()]);
  assert.equal(live(), 1, "two restarts at once");

  const first = restart();
  await sleep(30);
  const second = restart();
  await Promise.all([first, second]);
  assert.equal(live(), 1, "a restart while the server starts");

  await extension.deactivate();
  assert.equal(live(), 0, "after deactivate");
});

test("a server that never starts does not block the next restart", async () => {
  await extension.activate(context);
  hang = true;
  void restart();
  await sleep(30);
  hang = false;
  await restart();
  const running = clients.filter((c) => c.state === "running");
  assert.equal(running.length, 1, "the restart after the hung one started");
});

test("the server is told about files that change on disk", async () => {
  await extension.activate(context);
  assert.deepEqual(watched, ["**/*"]);
  assert.ok(lastOptions?.synchronize?.fileEvents);
});
