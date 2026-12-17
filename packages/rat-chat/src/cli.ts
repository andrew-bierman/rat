#!/usr/bin/env bun
import { execFileSync, spawn, spawnSync, type ChildProcess } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { OwnerClient } from "./owner";
import { startBridgeServer } from "./server";

const VERSION = "0.1.0";

const HELP_TEXT = `rat-chat v${VERSION}

Usage:
  rat-chat new <state-dir> [--owner <bin>] [--session-id <id>] [--transparent] [--theme <name>] [-- <agent> ...]
  rat-chat open <state-dir> [--transparent] [--theme <name>]
  rat-chat serve <state-dir> [--port <n>] [--theme <name>]
  rat-chat setup
  rat-chat --help | --version

Commands:
  new     Start or connect to rat-rex-owner for <state-dir> and open PixelGUI
  open    Connect to an existing rat-rex-owner at <state-dir> and open PixelGUI
  serve   Start the loopback HTTP/SSE bridge and print { url, token, port } JSON
  setup   Install @zenbu-labs/pixel Electron runtime into ~/.local/share/rex-pixel

Options:
  --owner <bin>       Path to rat-rex-owner binary (default: RAT_REX_OWNER or "rat-rex-owner")
  --session-id <id>   Attach to an existing ACP session ID (via session/resume or session/load)
  --transparent       Enable transparent PixelGUI WebView window
  --theme <name>   Theme preset name (default: RAT_THEME or "auto")
  --port <n>       Port for "serve" mode (default: 0 / ephemeral)
  -h, --help       Show this help message
  -v, --version    Show version
`;

interface ParsedArgs {
  command: "new" | "open" | "serve" | "setup" | "help" | "version";
  stateDir?: string;
  ownerBin: string;
  sessionId?: string;
  transparent: boolean;
  theme?: string;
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
  if (cmd === "setup") {
    return { command: "setup", ownerBin: "rat-rex-owner", transparent: false, port: 0, agentArgs: [] };
  }
  if (cmd !== "new" && cmd !== "open" && cmd !== "serve") {
    throw new Error(`Unknown command "${cmd}". Run "rat-chat --help" for usage.`);
  }

  let stateDir: string | undefined;
  let ownerBin = process.env.RAT_REX_OWNER ?? "rat-rex-owner";
  let sessionId: string | undefined;
  let transparent = false;
  let theme = process.env.RAT_THEME || undefined;
  let port = 0;

  for (let i = 1; i < mainArgs.length; i += 1) {
    const arg = mainArgs[i];
    if (arg === "--owner") {
      if (i + 1 >= mainArgs.length) throw new Error("--owner requires a binary path.");
      ownerBin = mainArgs[++i];
    } else if (arg === "--session-id") {
      if (i + 1 >= mainArgs.length) throw new Error("--session-id requires a session ID.");
      sessionId = mainArgs[++i];
    } else if (arg === "--transparent") {
      transparent = true;
    } else if (arg === "--theme") {
      if (i + 1 >= mainArgs.length) throw new Error("--theme requires a theme name.");
      theme = mainArgs[++i];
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

  return { command: cmd, stateDir, ownerBin, sessionId, transparent, theme, port, agentArgs };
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

export function getPixelBootstrapDir(): string {
  const dataHome = process.env.XDG_DATA_HOME || path.join(os.homedir(), ".local", "share");
  return path.join(dataHome, "rex-pixel");
}

export function getLegacyPixelBootstrapDir(): string {
  const dataHome = process.env.XDG_DATA_HOME || path.join(os.homedir(), ".local", "share");
  return path.join(dataHome, "rat-chat", "pixel");
}

function hasPixelPackage(pkgDir: string): boolean {
  return fs.existsSync(path.join(pkgDir, "dist", "bootstrap.js"));
}

export function findPixelPackageDir(
  roots: string[] = [path.dirname(process.execPath), import.meta.dir, process.cwd()],
): string {
  if (process.env.PIXEL_PACKAGE_DIR) {
    return path.resolve(process.env.PIXEL_PACKAGE_DIR);
  }
  for (const start of roots) {
    const found = findDirUpwards(start, (dir) =>
      hasPixelPackage(path.join(dir, "node_modules", "@zenbu-labs", "pixel")),
    );
    if (found) {
      return path.join(found, "node_modules", "@zenbu-labs", "pixel");
    }
  }

  const extraCandidates = [
    path.join(getPixelBootstrapDir(), "node_modules", "@zenbu-labs", "pixel"),
    path.join(getLegacyPixelBootstrapDir(), "node_modules", "@zenbu-labs", "pixel"),
    path.join(os.homedir(), ".bun", "install", "global", "node_modules", "@zenbu-labs", "pixel"),
    "/opt/homebrew/lib/node_modules/@zenbu-labs/pixel",
    "/usr/local/lib/node_modules/@zenbu-labs/pixel",
  ];
  for (const candidate of extraCandidates) {
    if (hasPixelPackage(candidate)) {
      return candidate;
    }
  }

  throw new Error(
    "Could not locate @zenbu-labs/pixel runtime. Run `rat-chat setup` or set PIXEL_PACKAGE_DIR / PIXEL_ELECTRON_APP.",
  );
}

function runSetup(): number {
  const dir = getPixelBootstrapDir();
  fs.mkdirSync(dir, { recursive: true });
  const manifestPath = path.join(dir, "package.json");
  if (!fs.existsSync(manifestPath)) {
    fs.writeFileSync(
      manifestPath,
      JSON.stringify(
        {
          name: "rex-pixel-runtime",
          private: true,
          trustedDependencies: ["@zenbu-labs/pixel"],
        },
        null,
        2,
      ) + "\n",
      "utf8",
    );
  }
  process.stdout.write(`Installing @zenbu-labs/pixel runtime into ${dir}...\n`);
  const res = spawnSync("bun", ["add", "@zenbu-labs/pixel"], {
    cwd: dir,
    stdio: "inherit",
  });
  if (res.status !== 0) {
    return res.status ?? 1;
  }
  const postinstall = path.join(dir, "node_modules", "@zenbu-labs", "pixel", "scripts", "postinstall.mjs");
  const marker = path.join(dir, "node_modules", "@zenbu-labs", "pixel", "electron", "dist", ".zenbu-electron-sha256");
  if (fs.existsSync(postinstall) && !fs.existsSync(marker)) {
    const postRes = spawnSync("node", [postinstall], { cwd: dir, stdio: "inherit" });
    if (postRes.status !== 0) {
      return postRes.status ?? 1;
    }
  }
  process.stdout.write("PixelGUI runtime is ready.\n");
  return 0;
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
  sessionId?: string,
): Promise<ChildProcess | null> {
  try {
    await owner.discover();
    return null;
  } catch {
    const canResume =
      fs.existsSync(path.join(owner.stateDir, "launch.json")) &&
      fs.existsSync(path.join(owner.stateDir, "journal"));
    if (!canResume && agentArgs.length === 0) {
      throw new Error(
        `No running rat-rex-owner at ${owner.socketPath}. Pass "-- <agent> ..." to start one.`,
      );
    }
  }

  fs.mkdirSync(path.dirname(owner.stateDir), { recursive: true });
  const canResume =
    fs.existsSync(path.join(owner.stateDir, "launch.json")) &&
    fs.existsSync(path.join(owner.stateDir, "journal"));
  const ownerArgs = canResume
    ? [owner.stateDir, "resume"]
    : sessionId
      ? [owner.stateDir, "attach", sessionId, ...agentArgs]
      : [owner.stateDir, "create", ...agentArgs];
  const child = spawn(ownerBin, ownerArgs, {
    stdio: ["ignore", "ignore", "pipe"],
    detached: false,
    env: {
      ...process.env,
      PATH: buildAugmentedPath(),
    },
  });

  let spawnError: Error | null = null;
  let exitedInfo: { code: number | null; signal: NodeJS.Signals | null } | null = null;
  let stderrTail = "";
  child.stderr?.on("data", (chunk: Buffer | string) => {
    stderrTail += typeof chunk === "string" ? chunk : chunk.toString("utf8");
    if (stderrTail.length > 4096) {
      stderrTail = stderrTail.slice(-4096);
    }
  });
  child.once("error", (err) => {
    spawnError = err;
  });
  child.once("exit", (code, signal) => {
    exitedInfo = { code, signal };
  });

  const deadline = Date.now() + 25_000;
  while (Date.now() < deadline) {
    if (spawnError) {
      throw new Error(`Failed to spawn ${ownerBin}: ${(spawnError as Error).message}`);
    }
    if (exitedInfo) {
      const info = exitedInfo as { code: number | null; signal: NodeJS.Signals | null };
      const detail = stderrTail.trim() ? `: ${stderrTail.trim()}` : "";
      throw new Error(
        `${ownerBin} exited early (code=${info.code ?? "null"}, signal=${info.signal ?? "null"})${detail}`,
      );
    }
    try {
      await owner.discover();
      return child;
    } catch {
      await new Promise((r) => setTimeout(r, 100));
    }
  }

  child.kill("SIGTERM");
  const tail = stderrTail.trim() ? ` (${stderrTail.trim()})` : "";
  throw new Error(`Timed out waiting for ${ownerBin} at ${owner.socketPath}${tail}.`);
}

function isExecutableFile(filePath: string): boolean {
  try {
    if (!fs.statSync(filePath).isFile()) return false;
    fs.accessSync(filePath, fs.constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

export function buildAugmentedPath(existingPath = process.env.PATH ?? ""): string {
  const home = os.homedir();
  const extraDirs = [
    path.join(home, ".local", "bin"),
    path.join(home, ".bun", "bin"),
    path.join(home, ".opencode", "bin"),
    path.join(home, ".local", "share", "mise", "shims"),
    "/opt/homebrew/bin",
    "/usr/local/bin",
  ];
  const seen = new Set<string>();
  const dirs: string[] = [];
  for (const dir of [...existingPath.split(path.delimiter), ...extraDirs]) {
    if (dir && !seen.has(dir)) {
      seen.add(dir);
      dirs.push(dir);
    }
  }
  return dirs.join(path.delimiter);
}

export function findJsRuntime(): string | null {
  const pathDirs = (process.env.PATH ?? "").split(path.delimiter).filter(Boolean);
  for (const name of ["bun", "node"]) {
    for (const dir of pathDirs) {
      const candidate = path.join(dir, name);
      if (isExecutableFile(candidate)) {
        return candidate;
      }
    }
  }

  const home = os.homedir();
  const fallbackCandidates = [
    path.join(home, ".bun", "bin", "bun"),
    "/opt/homebrew/bin/bun",
    "/opt/homebrew/bin/node",
    "/usr/local/bin/node",
    path.join(home, ".local", "share", "mise", "shims", "bun"),
    path.join(home, ".local", "share", "mise", "shims", "node"),
  ];
  for (const candidate of fallbackCandidates) {
    if (isExecutableFile(candidate)) {
      return candidate;
    }
  }

  return null;
}

export function resolvePixelBinPath(pixelPkgDir: string): string | null {
  const binPath = path.join(pixelPkgDir, "dist", "bin.js");
  return fs.existsSync(binPath) ? binPath : null;
}

function waitForChildExit(child: ChildProcess): Promise<number> {
  return new Promise<number>((resolve, reject) => {
    child.on("error", (err) => reject(err));
    child.on("close", (code, signal) => {
      resolve(code ?? (signal ? 128 : 0));
    });
  });
}

async function runPixelHost(bridgeUrl: string, transparent: boolean, theme?: string): Promise<number> {
  const pixelPkgDir = findPixelPackageDir();
  const entry = resolvePixelAppEntry();

  const env: Record<string, string | undefined> = {
    ...process.env,
    PATH: buildAugmentedPath(),
    RAT_BRIDGE_URL: bridgeUrl,
    RAT_TRANSPARENT: transparent ? "1" : "0",
    ...(theme ? { RAT_THEME: theme } : {}),
  };
  delete env.ELECTRON_RUN_AS_NODE;

  const pixelBin = resolvePixelBinPath(pixelPkgDir);
  const jsRuntime = findJsRuntime();

  if (pixelBin && jsRuntime) {
    const args = [pixelBin, entry, "--", "--url", bridgeUrl];
    if (transparent) args.push("--transparent");
    if (theme) args.push("--theme", theme);

    const child = spawn(jsRuntime, args, {
      stdio: "inherit",
      env,
    });
    return waitForChildExit(child);
  }

  if (process.stdin.isTTY && !env.PIXEL_TTY) {
    try {
      const tty = execFileSync("tty", {
        stdio: ["inherit", "pipe", "ignore"],
        encoding: "utf8",
      }).trim();
      if (tty.startsWith("/dev/")) {
        env.PIXEL_TTY = tty;
      }
    } catch {
      // Ignore tty detection failures when stdin has no controlling tty
    }
  }

  const electronBin = resolveElectronBinary(pixelPkgDir);
  const bootstrap = path.join(pixelPkgDir, "dist", "bootstrap.js");
  const stateHome = process.env.XDG_STATE_HOME || path.join(os.homedir(), ".local", "state");
  const logPath = path.join(stateHome, "pixel", "logs", "rat-chat.stderr.log");
  fs.mkdirSync(path.dirname(logPath), { recursive: true });
  const stderrFd = fs.openSync(logPath, "a");

  try {
    const args = [bootstrap, entry, "--url", bridgeUrl];
    if (transparent) args.push("--transparent");
    if (theme) args.push("--theme", theme);

    const child = spawn(electronBin, args, {
      stdio: ["inherit", "inherit", stderrFd],
      env,
    });
    return await waitForChildExit(child);
  } finally {
    fs.closeSync(stderrFd);
  }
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
  if (parsed.command === "setup") {
    return runSetup();
  }

  const stateDir = parsed.stateDir!;
  const owner = new OwnerClient(stateDir);
  let ownerChild: ChildProcess | null = null;

  if (parsed.command === "new") {
    ownerChild = await ensureOwnerReady(owner, parsed.ownerBin, parsed.agentArgs, parsed.sessionId);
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
    return await runPixelHost(bridge.url, parsed.transparent, parsed.theme);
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
