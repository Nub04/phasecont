import * as fs from "node:fs";
import * as vscode from "vscode";
import {
  LanguageClient,
  type LanguageClientOptions,
  type ServerOptions,
} from "vscode-languageclient/node";
import { resolveServer } from "./server";

/** How long a stop waits for a server that is still starting. */
const STOP_WAIT_MS = 2000;

let client: LanguageClient | undefined;
/** Settles when `client` has started or has failed to. */
let started: Promise<void> = Promise.resolve();
/** Activation, restarts and deactivation take their turns on this chain. */
let turns: Promise<void> = Promise.resolve();
let output: vscode.LogOutputChannel | undefined;
let fileEvents: vscode.FileSystemWatcher | undefined;

function isFile(file: string): boolean {
  try {
    return fs.statSync(file).isFile();
  } catch {
    return false;
  }
}

/** Runs `step` after the steps before it. */
function inTurn(step: () => void | Promise<void>): Promise<void> {
  turns = turns.then(step).catch((err: unknown) => {
    const text = err instanceof Error ? err.message : String(err);
    output?.appendLine(text);
  });
  return turns;
}

/** Resolves when `work` has settled, or after `ms` milliseconds. */
function atMost(work: Promise<unknown>, ms: number): Promise<void> {
  return new Promise((resolve) => {
    const done = (): void => {
      clearTimeout(timer);
      resolve();
    };
    const timer = setTimeout(done, ms);
    void work.then(done, done);
  });
}

/**
 * Launches a client and returns when it runs or has failed. The chain does
 * not wait for that, so a server that never answers can be restarted.
 */
function startClient(context: vscode.ExtensionContext): Promise<void> {
  const configured = vscode.workspace
    .getConfiguration("phasecont")
    .get<string>("server.path", "");
  const resolution = resolveServer({
    extensionPath: context.extensionPath,
    configured,
    platform: process.platform,
    arch: process.arch,
    isFile,
  });
  if (!resolution.ok) {
    output?.appendLine(resolution.message);
    void vscode.window.showErrorMessage(`PhaseCont: ${resolution.message}`);
    return Promise.resolve();
  }
  output?.appendLine(`Starting ${resolution.command} (${resolution.source})`);

  const serverOptions: ServerOptions = {
    command: resolution.command,
    args: [],
  };
  const clientOptions: LanguageClientOptions = {
    // pc-lsp reads file: URIs only, so unsaved untitled buffers are skipped.
    documentSelector: [{ scheme: "file", language: "ode" }],
    outputChannel: output,
    synchronize: { fileEvents },
  };
  const next = new LanguageClient(
    "phasecont",
    "PhaseCont",
    serverOptions,
    clientOptions,
  );
  client = next;
  started = next.start().catch((err: unknown) => {
    if (client === next) {
      client = undefined;
    }
    const text = err instanceof Error ? err.message : String(err);
    output?.appendLine(`The language server did not start: ${text}`);
    void vscode.window.showErrorMessage(
      `PhaseCont: the language server did not start. ${text}`,
    );
  });
  return started;
}

async function stopClient(): Promise<void> {
  const current = client;
  const ready = started;
  client = undefined;
  if (current === undefined) {
    return;
  }
  // A client can be stopped only once it runs. One that takes longer to
  // start than the wait is still stopped when it gets there.
  const stopped = ready
    .then(() => current.stop())
    .catch(() => {
      // The server already exited or never started. Nothing is left to stop.
    });
  await atMost(stopped, STOP_WAIT_MS);
}

export async function activate(
  context: vscode.ExtensionContext,
): Promise<void> {
  output = vscode.window.createOutputChannel("PhaseCont", { log: true });
  context.subscriptions.push(output);
  // pc-lsp reads included files from disk, whatever their name, so it has to
  // hear when one of them changes.
  fileEvents = vscode.workspace.createFileSystemWatcher("**/*");
  context.subscriptions.push(fileEvents);

  const restart = async (): Promise<void> => {
    let running = Promise.resolve();
    await inTurn(async () => {
      await stopClient();
      running = startClient(context);
    });
    await running;
  };

  context.subscriptions.push(
    vscode.commands.registerCommand("phasecont.restartServer", restart),
    vscode.workspace.onDidChangeConfiguration((event) => {
      if (event.affectsConfiguration("phasecont.server.path")) {
        void restart();
      }
    }),
  );

  await restart();
}

export async function deactivate(): Promise<void> {
  await inTurn(stopClient);
}
