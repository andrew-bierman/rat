#!/usr/bin/env bun
import { execFileSync, spawn, type ChildProcess } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { OwnerClient } from "./owner";
import { startBridgeServer } from "./server";

const VERSION = "0.1.0";

const HELP_TEXT = `rat-chat v${VERSION}

Usage:
  rat-chat new <state-dir> [--owner <bin>] [--transparent] [-- <agent> ...]
  rat-chat open <state-dir> [--transparent]
  rat-chat serve <state-dir> [--port <n>]
  rat-chat --help | --version

Commands:
  new     Start or connect to rat-rex-owner for <state-dir> and open PixelGUI
  open    Connect to an existing rat-rex-owner at <state-dir> and open PixelGUI
  serve   Start the loopback HTTP/SSE bridge and print { url, token, port } JSON

Options:
  --owner <bin>    Path to rat-rex-owner binary (default: RAT_REX_OWNER or "rat-rex-owner")
  --transparent    Enable transparent PixelGUI WebView window
  --port <n>       Port for "serve" mode (default: 0 / ephemeral)
  -h, --help       Show this help message
  -v, --version    Show version
`;

interface ParsedArgs {
  command: "new" | "open" | "serve" | "help" | "version";
  stateDir?: string;
  ownerBin: string;
  transparent: boolean;
  port: number;
  agentArgs: string[];
}

export function parseCliArgs(argv: string[]): ParsedArgs {
  if (argv.length === 0 || argv.includes("--help") || argv.includes("-h")) {
    return { command: "help", ownerBin: "rat-rex-owner", transparent: false, port: 0, agentArgs: [] };
  }
  if (argv.includes("--version") || argv.includes("-v")) {
    return { command: "version", ownerBin: "rat-rex-owner", transparent: false, port: 0, agentArgs: [] };
  }

  const dashDash = argv.indexOf("--");
  const mainArgs = dashDash >= 0 ? argv.slice(0, dashDash) : argv;
  const agentArgs = dashDash >= 0 ? argv.slice(dashDash + 1) : [];

  const cmd = mainArgs[0];
  if (cmd !== "new" && cmd !== "open" && cmd !== "serve") {
    throw new Error(`Unknown command "${cmd}". Run "rat-chat --help" for usage.`);
  }

  let stateDir: string | undefined;
  let ownerBin = process.env.RAT_REX_OWNER ?? "rat-rex-owner";
  let transparent = false;
  let port = 0;

  for (let i = 1; i < mainArgs.length; i += 1) {
    const arg = mainArgs[i];
    if (arg === "--owner") {
      if (i + 1 >= mainArgs.length) throw new Error("--owner requires a binary path.");
      ownerBin = mainArgs[++i];
    } else if (arg === "--transparent") {
      transparent = true;
    } else if (arg === "--port") {
      if (i + 1 >= mainArgs.length) throw new Error("--port requires a port number.");
      const parsed = Number(mainArgs[++i]);
      if (!Number.isInteger(parsed) || parsed < 0 || parsed > 65535) {
        throw new Error(`Invalid port: ${mainArgs[i]}`);
      }
      port = parsed;
    } else if (arg.startsWith("-")) {
      throw new Error(`Unknown option: ${arg}`);
    } else if (!stateDir) {
      stateDir = path.resolve(arg);
    } else {
      throw new Error(`Unexpected argument: ${arg}`);
    }
  }

  if (!stateDir) {
    throw new Error(`Missing <state-dir> for "${cmd}".`);
  }

  return { command: cmd, stateDir, ownerBin, transparent, port, agentArgs };
}

function findDirUpwards(startDir: string, predicate: (dir: string) => boolean): string | null {
  let dir = path.resolve(startDir);
  while (true) {
    if (predicate(dir)) return dir;
    const parent = path.dirname(dir);
    if (parent === dir) return null;
    dir = parent;
  }
}

function findPixelPackageDir(): string {
  if (process.env.PIXEL_PACKAGE_DIR) {
    return path.resolve(process.env.PIXEL_PACKAGE_DIR);
  }
  const roots = [path.dirname(process.execPath), import.meta.dir, process.cwd()];
  for (const start of roots) {
    const found = findDirUpwards(start, (dir) =>
      fs.existsSync(path.join(dir, "node_modules", "@zenbu-labs", "pixel", "dist", "bootstrap.js")),
    );
    if (found) {
      return path.join(found, "node_modules", "@zenbu-labs", "pixel");
    }
  }
  throw new Error(
    "Could not locate @zenbu-labs/pixel in node_modules. Run `bun install` in packages/rat-chat.",
  );
}

function resolveAppExecutable(appPath: string): string {
  if (!appPath.endsWith(".app")) {
    if (!fs.existsSync(appPath)) {
      throw new Error(`PIXEL_ELECTRON_APP does not exist: ${appPath}`);
    }
    return appPath;
  }
  const plist = path.join(appPath, "Contents", "Info.plist");
  let executableName: string;
  try {
    executableName = execFileSync(
      "plutil",
      ["-extract", "CFBundleExecutable", "raw", "-o", "-", plist],
      { encoding: "utf8" },
    ).trim();
  } catch {
    throw new Error(`Invalid .app bundle (missing CFBundleExecutable in ${plist}).`);
  }
  const bin = path.join(appPath, "Contents", "MacOS", executableName);
  if (!fs.existsSync(bin)) {
    throw new Error(`Electron executable not found inside bundle: ${bin}`);
  }
  return bin;
}

function resolveElectronBinary(pixelPkgDir: string): string {
  const override = process.env.PIXEL_ELECTRON_APP;
  if (override) {
    return resolveAppExecutable(override);
  }
  const distDir = path.join(pixelPkgDir, "electron", "dist");
  const marker = path.join(distDir, ".zenbu-electron-sha256");
  const bin =
    process.platform === "darwin"
      ? path.join(distDir, "Electron.app", "Contents", "MacOS", "pixel")
      : path.join(distDir, "pixel");

  if (!fs.existsSync(marker) || !fs.existsSync(bin)) {
    throw new Error(
      `PixelGUI Electron binary is not installed at ${distDir}.\n` +
        `Run \`node ${path.join(pixelPkgDir, "scripts", "postinstall.mjs")}\` or set PIXEL_ELECTRON_APP=/path/to/Electron.app.`,
    );
  }
  return bin;
}

function resolvePixelAppEntry(): string {
  const candidates = [
    path.join(path.dirname(process.execPath), "pixel-app.js"),
    path.resolve(import.meta.dir, "../dist/pixel-app.js"),
    path.resolve(process.cwd(), "dist/pixel-app.js"),
  ];
  for (const candidate of candidates) {
    if (fs.existsSync(candidate)) return candidate;
  }
  throw new Error(
    "Could not find dist/pixel-app.js. Run `bun run build` in packages/rat-chat first.",
  );
}

async function ensureOwnerReady(
  owner: OwnerClient,
  ownerBin: string,
  agentArgs: string[],
): Promise<ChildProcess | null> {
  try {
    await owner.discover();
    return null;
  } catch {
    if (agentArgs.length === 0) {
      throw new Error(
        `No running rat-rex-owner at ${owner.socketPath}. Pass "-- <agent> ..." to start one.`,
      );
    }
  }

  fs.mkdirSync(path.dirname(owner.stateDir), { recursive: true });
  const child = spawn(ownerBin, [owner.stateDir, "create", ...agentArgs], {
    stdio: "ignore",
    detached: false,
  });

  let spawnError: Error | null = null;
  child.once("error", (err) => {
    spawnError = err;
  });

  const deadline = Date.now() + 10_000;
  while (Date.now() < deadline) {
    if (spawnError) {
      throw new Error(`Failed to spawn ${ownerBin}: ${(spawnError as Error).message}`);
    }
    try {
      await owner.discover();
      return child;
    } catch {
      await new Promise((r) => setTimeout(r, 100));
    }
  }

  child.kill("SIGTERM");
  throw new Error(`Timed out waiting for ${ownerBin} at ${owner.socketPath}.`);
}

async function runPixelHost(bridgeUrl: string, transparent: boolean): Promise<number> {
  const pixelPkgDir = findPixelPackageDir();
  const electronBin = resolveElectronBinary(pixelPkgDir);
  const bootstrap = path.join(pixelPkgDir, "dist", "bootstrap.js");
  const entry = resolvePixelAppEntry();

  const env: Record<string, string | undefined> = {
    ...process.env,
    RAT_BRIDGE_URL: bridgeUrl,
    RAT_TRANSPARENT: transparent ? "1" : "0",
  };
  delete env.ELECTRON_RUN_AS_NODE;

  const args = [bootstrap, entry, "--url", bridgeUrl];
  if (transparent) args.push("--transparent");

  const child = spawn(electronBin, args, {
    stdio: "inherit",
    env,
  });

  return new Promise<number>((resolve, reject) => {
    child.on("error", (err) => reject(err));
    child.on("close", (code, signal) => {
      resolve(code ?? (signal ? 128 : 0));
    });
  });
}

async function main(): Promise<number> {
  const parsed = parseCliArgs(process.argv.slice(2));
  if (parsed.command === "help") {
    process.stdout.write(HELP_TEXT);
    return 0;
  }
  if (parsed.command === "version") {
    process.stdout.write(`rat-chat ${VERSION}\n`);
    return 0;
  }

  const stateDir = parsed.stateDir!;
  const owner = new OwnerClient(stateDir);
  let ownerChild: ChildProcess | null = null;

  if (parsed.command === "new") {
    ownerChild = await ensureOwnerReady(owner, parsed.ownerBin, parsed.agentArgs);
  } else {
    await owner.discover();
  }

  const bridge = await startBridgeServer({ owner, port: parsed.port });

  const shutdown = () => {
    bridge.stop(true);
    if (ownerChild && !ownerChild.killed) {
      ownerChild.kill("SIGTERM");
    }
  };

  process.on("SIGINT", () => {
    shutdown();
    process.exit(130);
  });
  process.on("SIGTERM", () => {
    shutdown();
    process.exit(143);
  });

  if (parsed.command === "serve") {
    process.stdout.write(
      JSON.stringify({ url: bridge.url, token: bridge.token, port: bridge.port }) + "\n",
    );
    await new Promise(() => {
      // Keep running until SIGINT / SIGTERM
    });
    return 0;
  }

  try {
    return await runPixelHost(bridge.url, parsed.transparent);
  } finally {
    shutdown();
  }
}

if (import.meta.main) {
  main().then(
    (code) => process.exit(code),
    (err) => {
      process.stderr.write(`rat-chat: ${err instanceof Error ? err.message : String(err)}\n`);
      process.exit(1);
    },
  );
}
