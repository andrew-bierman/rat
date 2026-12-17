import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import fs from "node:fs";
import { createRequire } from "node:module";
import os from "node:os";
import path from "node:path";

const require = createRequire(import.meta.url);

function loadPlaywright() {
  const candidates = ["playwright"];
  if (process.env.NODE_PATH) {
    for (const dir of process.env.NODE_PATH.split(path.delimiter).filter(Boolean)) {
      candidates.push(path.join(dir, "playwright"));
    }
  }
  for (const mod of candidates) {
    try {
      return require(mod);
    } catch {
      // try next
    }
  }
  throw new Error("Playwright not found. Install playwright before running e2e-real.");
}

function findChromiumExecutable() {
  if (process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH) {
    return process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH;
  }
  const msCache = path.join(os.homedir(), ".cache/ms-playwright");
  if (fs.existsSync(msCache)) {
    const dirs = fs.readdirSync(msCache).filter((d) => d.startsWith("chromium-")).sort().reverse();
    for (const d of dirs) {
      const linuxBin = path.join(msCache, d, "chrome-linux64/chrome");
      if (fs.existsSync(linuxBin)) return linuxBin;
    }
  }
  return undefined;
}

async function waitForBridgeJson(proc) {
  let buf = "";
  return await new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`Timed out waiting for serve JSON. Output: ${buf}`)), 15000);
    proc.stdout.setEncoding("utf8");
    proc.stdout.on("data", (chunk) => {
      buf += chunk;
      const idx = buf.indexOf("\n");
      if (idx >= 0) {
        clearTimeout(timer);
        try {
          resolve(JSON.parse(buf.slice(0, idx).trim()));
        } catch (err) {
          reject(err);
        }
      }
    });
    proc.once("exit", (code) => {
      clearTimeout(timer);
      reject(new Error(`rat-chat serve exited early (${code}). Output: ${buf}`));
    });
  });
}

async function main() {
  const repoRoot = path.resolve(path.dirname(new URL(import.meta.url).pathname), "../../..");
  const ratChatDist = path.join(repoRoot, "packages/rat-chat/dist/rat-chat");
  const ownerBin = path.join(repoRoot, "rust/rat-core/target/release/rat-rex-owner");
  const acpAgent = path.join(repoRoot, "packages/rat-chat/test/fixtures/real-acp-agent.py");

  assert(fs.existsSync(ratChatDist), `Missing built rat-chat binary: ${ratChatDist}`);
  assert(fs.existsSync(ownerBin), `Missing built rat-rex-owner binary: ${ownerBin}`);

  const cacheHome = process.env.XDG_CACHE_HOME || path.join(os.homedir(), ".cache");
  const e2eRoot = process.env.RAT_E2E_DIR || path.join(cacheHome, "rex-chat-e2e-real");
  fs.rmSync(e2eRoot, { recursive: true, force: true });
  fs.mkdirSync(e2eRoot, { recursive: true });

  const isolatedBin = path.join(e2eRoot, "isolated-bin");
  const rexShimDir = path.join(e2eRoot, "rex-shim-bin");
  const stateDir = path.join(e2eRoot, "state");
  const xdgCache = path.join(e2eRoot, "xdg-cache");
  const xdgData = path.join(e2eRoot, "xdg-data");
  const focusLog = path.join(e2eRoot, "focus.log");
  const screenshotsDir = process.env.RAT_E2E_SCREENSHOTS || path.join(e2eRoot, "screenshots");

  fs.mkdirSync(isolatedBin, { recursive: true });
  fs.mkdirSync(rexShimDir, { recursive: true });
  fs.mkdirSync(stateDir, { recursive: true, mode: 0o700 });
  fs.mkdirSync(xdgCache, { recursive: true });
  fs.mkdirSync(xdgData, { recursive: true });
  fs.mkdirSync(screenshotsDir, { recursive: true });

  // #66: Copy ONLY the compiled rat-chat binary (no pixel-app.cjs alongside it) and symlink rex-chat
  const isolatedRatChat = path.join(isolatedBin, "rat-chat");
  const isolatedRexChat = path.join(isolatedBin, "rex-chat");
  fs.copyFileSync(ratChatDist, isolatedRatChat);
  fs.chmodSync(isolatedRatChat, 0o755);
  fs.symlinkSync("rat-chat", isolatedRexChat);

  // Minimal local rex CLI shim for whoami/focus without REX_SERVER (#64 + Focus)
  const rexShim = path.join(rexShimDir, "rex");
  fs.writeFileSync(
    rexShim,
    `#!/usr/bin/env python3
import json, os, sys
args = sys.argv[1:]
if "whoami" in args:
    print(json.dumps({
        "endpoint": "unix://${path.join(e2eRoot, "rex.sock")}",
        "host_id": "e2e-host",
        "session_id": "session:e2e-1",
        "block_id": os.environ.get("REX_BLOCK", "block:e2e-1"),
    }))
    sys.exit(0)
if "focus" in args:
    with open(${JSON.stringify(focusLog)}, "a") as f:
        f.write(" ".join(args) + "\\n")
    sys.exit(0)
sys.exit(1)
`,
    "utf8",
  );
  fs.chmodSync(rexShim, 0o755);

  const testEnv = {
    ...process.env,
    PATH: `${rexShimDir}:${isolatedBin}:${process.env.PATH || ""}`,
    XDG_CACHE_HOME: xdgCache,
    XDG_DATA_HOME: xdgData,
    TMPDIR: e2eRoot,
    REX_BLOCK: "block:e2e-floater-1",
  };
  delete testEnv.REX_SERVER; // #64: prove rat-rex-owner works with REX_SERVER unset!

  // #65 + #66: Verify standalone copied rex-chat materializes valid CommonJS pixel-app-*.cjs
  const fakePixelPkg = path.join(e2eRoot, "fake-pixel-pkg");
  fs.mkdirSync(path.join(fakePixelPkg, "dist"), { recursive: true });
  fs.mkdirSync(path.join(fakePixelPkg, "electron/dist"), { recursive: true });
  fs.writeFileSync(path.join(fakePixelPkg, "dist/bootstrap.js"), "// stub\n", "utf8");
  const fakeElectron = path.join(e2eRoot, "fake-electron.mjs");
  fs.writeFileSync(
    fakeElectron,
    `#!/usr/bin/env node
import fs from "node:fs";
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const entry = process.argv[3];
assertFile(entry);
function assertFile(p) {
  if (!p || !p.endsWith(".cjs") || !fs.existsSync(p)) {
    console.error("Invalid materialized pixel-app entry:", p);
    process.exit(2);
  }
  const src = fs.readFileSync(p, "utf8");
  if (!src.includes("startPixelApp")) {
    console.error("Materialized pixel-app missing startPixelApp");
    process.exit(3);
  }
}
process.exit(0);
`,
    "utf8",
  );
  fs.chmodSync(fakeElectron, 0o755);

  const python3Bin = execFileSync("which", ["python3"], { encoding: "utf8" }).trim();

  // #64 + #67: Start rat-rex-owner via `rex-chat new` with REX_SERVER unset and --origin-block, then exit rex-chat and verify owner stays alive!
  const newProc = spawn(
    isolatedRexChat,
    ["new", stateDir, "--owner", ownerBin, "--origin-block", "block:e2e-source-1", "--", python3Bin, acpAgent],
    {
      env: {
        ...testEnv,
        PIXEL_PACKAGE_DIR: fakePixelPkg,
        PIXEL_ELECTRON_APP: fakeElectron,
      },
      stdio: ["ignore", "pipe", "pipe"],
    },
  );
  let newStderr = "";
  newProc.stderr.on("data", (d) => {
    newStderr += d.toString();
  });
  const newCode = await new Promise((resolve) => newProc.once("exit", resolve));
  assert.equal(newCode, 0, `rex-chat new failed (${newCode}): ${newStderr}`);
  assert(fs.existsSync(path.join(stateDir, "sock")), "Owner socket should exist after rex-chat new");

  // Verify #66: materialized pixel-app-*.cjs exists in XDG_CACHE_HOME/rex-chat
  const cachedEntries = fs.readdirSync(path.join(xdgCache, "rex-chat")).filter((f) => f.startsWith("pixel-app-") && f.endsWith(".cjs"));
  assert(cachedEntries.length >= 1, "Expected materialized pixel-app-*.cjs in XDG_CACHE_HOME/rex-chat");

  // Verify #67: Owner stayed alive after rex-chat exited!
  const discoverOut = execFileSync(ownerBin, [stateDir, "discover"], { env: testEnv, encoding: "utf8" });
  const discovered = JSON.parse(discoverOut);
  assert.equal(discovered.acp_session_id, "real-e2e-session");
  assert.equal(discovered.rex.block_id, "block:e2e-source-1");
  console.log("PASS #64 #65 #66 #67: REX_SERVER optional, --origin-block bound, standalone pixel-app.cjs materialized, owner detached & alive");

  // Start real bridge server via isolated rex-chat serve --theme dark
  let serveProc = spawn(isolatedRexChat, ["serve", stateDir, "--owner", ownerBin, "--theme", "dark"], {
    env: testEnv,
    stdio: ["ignore", "pipe", "pipe"],
  });
  let bridge = await waitForBridgeJson(serveProc);
  const bridgeOrigin = new URL(bridge.url).origin;

  try {
    // Verify #69 at HTTP level: cookie-only reload + X-Rat-Panel CSRF check + /favicon.ico 204
    const rootRes = await fetch(bridge.url);
    assert.equal(rootRes.status, 200);
    const cookieVal = (rootRes.headers.get("set-cookie") || "").match(/rat_panel=([^;]+)/)?.[1];
    assert.equal(cookieVal, bridge.token);
    const cookieHdr = `rat_panel=${cookieVal}`;
    assert.equal((await fetch(`${bridgeOrigin}/api/state`, { headers: { Cookie: cookieHdr } })).status, 403);
    assert.equal((await fetch(`${bridgeOrigin}/api/state`, { headers: { Cookie: cookieHdr, "X-Rat-Panel": "1" } })).status, 200);
    const sseCtrl = new AbortController();
    assert.equal((await fetch(`${bridgeOrigin}/api/events`, { headers: { Cookie: cookieHdr }, signal: sseCtrl.signal })).status, 200);
    sseCtrl.abort();
    assert.equal((await fetch(`${bridgeOrigin}/favicon.ico`)).status, 204);
    console.log("PASS #69 (HTTP): cookie auth on /api/state and /api/events + favicon 204");

    // Drive real UI in headless Playwright Chromium
    const { chromium } = loadPlaywright();
    const executablePath = findChromiumExecutable();
    const browser = await chromium.launch({ headless: true, ...(executablePath ? { executablePath } : {}) });
    const context = await browser.newContext({ viewport: { width: 960, height: 720 } });
    const page = await context.newPage();

    const consoleErrors = [];
    page.on("pageerror", (e) => consoleErrors.push(String(e)));
    page.on("console", (m) => {
      if (m.type() === "error") consoleErrors.push(m.text());
    });

    await page.goto(bridge.url, { waitUntil: "domcontentloaded" });
    await page.waitForSelector("textarea", { timeout: 10000 });
    await page.waitForFunction(() => !document.body.innerText.includes("Connecting…"), null, { timeout: 10000 });

    // Theme check (--theme dark)
    assert.equal(
      await page.evaluate(() => document.documentElement.classList.contains("dark")),
      true,
      "Expected dark theme class from serve --theme dark",
    );

    // 1. Send message + streaming
    const textarea = page.locator("textarea");
    await textarea.fill("Hello real ACP");
    await textarea.press("Enter");
    await page.waitForFunction(
      () => document.body.innerText.includes("ECHO_START: Hello real ACP") && document.body.innerText.includes("Turn complete"),
      null,
      { timeout: 30000 },
    );
    await page.screenshot({ path: path.join(screenshotsDir, "e2e-01-send-stream.png") });
    console.log("PASS UI: Send + Streaming");

    // 2. Reload page (#69 browser E2E)
    await page.reload({ waitUntil: "domcontentloaded" });
    await page.waitForFunction(() => document.body.innerText.includes("ECHO_START: Hello real ACP"), null, { timeout: 10000 });
    await page.screenshot({ path: path.join(screenshotsDir, "e2e-02-reload.png") });
    console.log("PASS #69 (Browser): page.reload() stays authenticated and replays history");

    // 3. Tool permission APPROVE
    await textarea.fill("PERMISSION_APPROVE");
    await textarea.press("Enter");
    const allowBtn = page.getByRole("button", { name: "Allow once" }).first();
    await allowBtn.waitFor({ state: "visible", timeout: 10000 });
    await page.screenshot({ path: path.join(screenshotsDir, "e2e-03-permission-offer.png") });
    await allowBtn.click();
    await page.waitForFunction(
      () => document.body.innerText.includes("APPROVED_TOOL_OK") && document.body.innerText.includes("Turn complete"),
      null,
      { timeout: 30000 },
    );
    await page.screenshot({ path: path.join(screenshotsDir, "e2e-04-permission-approved.png") });
    console.log("PASS UI: Tool permission Approve");

    // 4. Tool permission DENY
    await textarea.fill("PERMISSION_DENY");
    await textarea.press("Enter");
    const rejectBtn = page.getByRole("button", { name: "Reject once" }).first();
    await rejectBtn.waitFor({ state: "visible", timeout: 10000 });
    await rejectBtn.click();
    await page.waitForFunction(
      () => document.body.innerText.includes("DENIED_TOOL_OK") && document.body.innerText.includes("Turn complete"),
      null,
      { timeout: 30000 },
    );
    await page.screenshot({ path: path.join(screenshotsDir, "e2e-05-permission-denied.png") });
    console.log("PASS UI: Tool permission Deny");

    // 5. Stop active turn
    await textarea.fill("SLOW_STREAM");
    await textarea.press("Enter");
    const stopBtn = page.getByRole("button", { name: /stop/i });
    await stopBtn.waitFor({ state: "visible", timeout: 10000 });
    await page.waitForFunction(() => document.body.innerText.includes("STREAM_CHUNK_"), null, { timeout: 10000 });
    await stopBtn.click();
    await page.waitForFunction(() => document.body.innerText.includes("Stopped"), null, { timeout: 10000 });
    await page.screenshot({ path: path.join(screenshotsDir, "e2e-06-stopped.png") });
    console.log("PASS UI: Stop active turn");

    // 6. Focus original terminal
    const [focusRes] = await Promise.all([
      page.waitForResponse((r) => r.url().endsWith("/api/focus") && r.request().method() === "POST"),
      page.getByRole("button", { name: "Focus original terminal" }).click(),
    ]);
    assert.equal(focusRes.status(), 200);
    const focusTxt = fs.readFileSync(focusLog, "utf8");
    assert(focusTxt.includes("focus -s session:e2e-1 block:e2e-source-1"), `Unexpected focus log: ${focusTxt}`);
    console.log("PASS UI: Focus original terminal (targets source block)");

    // 7. ?theme=catppuccin-mocha
    const themePage = await context.newPage();
    await themePage.goto(`${bridgeOrigin}/?token=${bridge.token}&theme=catppuccin-mocha`, { waitUntil: "domcontentloaded" });
    await themePage.waitForSelector("textarea", { timeout: 10000 });
    const bgVal = await themePage.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue("--bg").trim());
    assert.equal(bgVal, "#1e1e2e");
    await themePage.screenshot({ path: path.join(screenshotsDir, "e2e-07-theme-catppuccin.png") });
    console.log("PASS UI: ?theme=catppuccin-mocha");

    assert.deepEqual(consoleErrors, [], `Unexpected console errors: ${consoleErrors.join(" | ")}`);
    await browser.close();
  } finally {
    serveProc.kill("SIGTERM");
    await new Promise((r) => serveProc.once("exit", r));
  }

  // #68: Kill rat-rex-owner (leaving stale sock + launch.json + journal) and verify rex-chat serve auto-resumes from a DIFFERENT floater block!
  execFileSync("pkill", ["-f", `${stateDir} create`], { stdio: "ignore" });
  await new Promise((r) => setTimeout(r, 400));
  assert(fs.existsSync(path.join(stateDir, "launch.json")), "launch.json must exist for resume");

  const resumedServe = spawn(isolatedRexChat, ["serve", stateDir, "--owner", ownerBin, "--origin-block", "block:e2e-source-1"], {
    env: { ...testEnv, REX_BLOCK: "block:e2e-floater-2" },
    stdio: ["ignore", "pipe", "pipe"],
  });
  try {
    const resumedBridge = await waitForBridgeJson(resumedServe);
    const resumedOrigin = new URL(resumedBridge.url).origin;
    const stateRes = await fetch(`${resumedOrigin}/api/state`, {
      headers: { "X-Rat-Token": resumedBridge.token, "X-Rat-Panel": "1" },
    });
    assert.equal(stateRes.status, 200);
    const snap = await stateRes.json();
    assert(
      snap.history.some((t) => t.reply.includes("APPROVED_TOOL_OK")),
      "Resumed session must replay prior history",
    );
    console.log("PASS #68: Cross-floater auto-resume after owner exit recovers saved session and history");
  } finally {
    resumedServe.kill("SIGTERM");
    await new Promise((r) => resumedServe.once("exit", r));
    try {
      execFileSync("pkill", ["-f", `${stateDir} resume`], { stdio: "ignore" });
    } catch {
      // ignore if already exited
    }
  }

  // Exact --session-id attach E2E
  const attachStateDir = path.join(e2eRoot, "state-attach");
  const attachProc = spawn(
    isolatedRexChat,
    [
      "new",
      attachStateDir,
      "--owner",
      ownerBin,
      "--session-id",
      discovered.acp_session_id,
      "--origin-block",
      "block:e2e-source-2",
      "--",
      python3Bin,
      acpAgent,
    ],
    {
      env: {
        ...testEnv,
        REX_BLOCK: "block:e2e-floater-3",
        PIXEL_PACKAGE_DIR: fakePixelPkg,
        PIXEL_ELECTRON_APP: fakeElectron,
      },
      stdio: ["ignore", "pipe", "pipe"],
    },
  );
  let attachStderr = "";
  attachProc.stderr.on("data", (d) => {
    attachStderr += d.toString();
  });
  try {
    const attachCode = await new Promise((resolve) => attachProc.once("exit", resolve));
    assert.equal(attachCode, 0, `rex-chat new --session-id failed (${attachCode}): ${attachStderr}`);
    const attachDiscover = JSON.parse(
      execFileSync(ownerBin, [attachStateDir, "discover"], { env: testEnv, encoding: "utf8" }),
    );
    assert.equal(attachDiscover.acp_session_id, discovered.acp_session_id);
    assert.equal(attachDiscover.rex.block_id, "block:e2e-source-2");
    console.log("PASS attach: --session-id attaches to exact ACP session ID");
  } finally {
    try {
      execFileSync("pkill", ["-f", `${attachStateDir} attach`], { stdio: "ignore" });
    } catch {
      // ignore
    }
  }

  // Minimal launchd PATH (/usr/bin:/bin:/usr/sbin:/sbin) + #!/usr/bin/env node wrapper E2E
  const minHome = path.join(e2eRoot, "min-home");
  const minLocalBin = path.join(minHome, ".local/bin");
  fs.mkdirSync(minLocalBin, { recursive: true });
  fs.symlinkSync(process.execPath, path.join(minLocalBin, "node"));
  fs.symlinkSync(rexShim, path.join(minLocalBin, "rex"));

  const nodeAcpWrapper = path.join(e2eRoot, "node-acp-wrapper.mjs");
  fs.writeFileSync(
    nodeAcpWrapper,
    `#!/usr/bin/env node
import { spawnSync } from "node:child_process";
const res = spawnSync(${JSON.stringify(python3Bin)}, [${JSON.stringify(acpAgent)}], { stdio: "inherit" });
process.exit(res.status ?? 1);
`,
    "utf8",
  );
  fs.chmodSync(nodeAcpWrapper, 0o755);

  const minPathStateDir = path.join(e2eRoot, "state-minpath");
  const minPathEnv = {
    HOME: minHome,
    PATH: "/usr/bin:/bin:/usr/sbin:/sbin",
    XDG_CACHE_HOME: xdgCache,
    XDG_DATA_HOME: xdgData,
    TMPDIR: e2eRoot,
    REX_BLOCK: "block:e2e-floater-4",
    PIXEL_PACKAGE_DIR: fakePixelPkg,
    PIXEL_ELECTRON_APP: fakeElectron,
  };
  const minPathProc = spawn(
    isolatedRexChat,
    ["new", minPathStateDir, "--owner", ownerBin, "--origin-block", "block:e2e-source-3", "--", nodeAcpWrapper],
    { env: minPathEnv, stdio: ["ignore", "pipe", "pipe"] },
  );
  let minPathStderr = "";
  minPathProc.stderr.on("data", (d) => {
    minPathStderr += d.toString();
  });
  try {
    const minPathCode = await new Promise((resolve) => minPathProc.once("exit", resolve));
    assert.equal(minPathCode, 0, `minimal-PATH rex-chat new failed (${minPathCode}): ${minPathStderr}`);
    const minDiscover = JSON.parse(
      execFileSync(ownerBin, [minPathStateDir, "discover"], { env: minPathEnv, encoding: "utf8" }),
    );
    assert.equal(minDiscover.acp_session_id, "real-e2e-session");
    console.log("PASS min-PATH: #!/usr/bin/env node ACP adapter works under /usr/bin:/bin:/usr/sbin:/sbin");
  } finally {
    try {
      execFileSync("pkill", ["-f", `${minPathStateDir} create`], { stdio: "ignore" });
    } catch {
      // ignore
    }
  }

  // #72: Verify Python presenters accept Linux in PTY (no darwin-only error)
  if (process.platform === "linux") {
    const out = execFileSync(
      "python3",
      [
        "-c",
        `import pty, os, subprocess, sys
for script in [
    ${JSON.stringify(path.join(repoRoot, "experiments/kittybrowser/rex_chat.py"))},
    ${JSON.stringify(path.join(repoRoot, "experiments/kittybrowser/html_chat.py"))},
]:
    if not os.path.exists(script):
        continue
    master, slave = pty.openpty()
    env = {**os.environ, "REX_BLOCK": "block:e2e-1"}
    env.pop("REX_SERVER", None)
    args = ["python3", script] + (["open", "/nonexistent-state"] if script.endswith("rex_chat.py") else ["--help"])
    res = subprocess.run(args, stdin=slave, stdout=slave, stderr=subprocess.PIPE, text=True, env=env)
    os.close(slave); os.close(master)
    assert "macOS" not in res.stderr, f"{script}: {res.stderr}"
print("LINUX_PRESENTER_OK")`,
      ],
      { env: testEnv, encoding: "utf8" },
    );
    assert(out.includes("LINUX_PRESENTER_OK"));
    console.log("PASS #72: Linux enabled in Python presenters");
  }

function findRealRex() {
  const pathDirs = (process.env.PATH || "").split(path.delimiter).filter(Boolean);
  for (const dir of pathDirs) {
    const candidate = path.join(dir, "rex");
    if (fs.existsSync(candidate)) {
      return candidate;
    }
  }
  return null;
}

async function runRealRexTests({ repoRoot, e2eRoot, isolatedRatChat, ownerBin, python3Bin, acpAgent, fakePixelPkg, fakeElectron }) {
  // R8 (#71): Verify docs/PIXEL_CHAT.md build commands and documented action names
  const pixelDoc = fs.readFileSync(path.join(repoRoot, "docs/PIXEL_CHAT.md"), "utf8");
  const buildSection = pixelDoc.split("## Building the `rat-chat` Binary")[1]?.split("## ")[0] || "";
  assert(buildSection.includes("bun install --cwd packages/rat-chat-web"), "docs/PIXEL_CHAT.md missing bun install --cwd packages/rat-chat-web");
  assert(buildSection.includes("bun run --cwd packages/rat-chat-web build"), "docs/PIXEL_CHAT.md missing bun run --cwd packages/rat-chat-web build");
  assert(!buildSection.includes("bun --cwd packages/rat-chat-web install"), "docs/PIXEL_CHAT.md has stale bun --cwd ... install");
  for (const actionName of ["rex_chat", "rex_chat_new", "rex_chat_open"]) {
    assert(pixelDoc.includes(`\`${actionName}\``), `docs/PIXEL_CHAT.md missing action ${actionName}`);
  }
  console.log("PASS #71 (R8): docs/PIXEL_CHAT.md commands and action names verified");

  const realRex = findRealRex();
  if (!realRex) {
    if (process.env.RAT_REAL_REX_REQUIRED === "1") {
      throw new Error("Real rex binary not found on PATH");
    }
    console.log("SKIP H1/H2/R1: rex binary not found on PATH");
    return;
  }

  const rexRoot = path.join(e2eRoot, "rex-real");
  const rexHome = path.join(rexRoot, "home");
  const rexConfig = path.join(rexRoot, "cfg");
  const rexData = path.join(rexRoot, "data");
  const rexCache = path.join(rexRoot, "cache");
  const rexState = path.join(rexRoot, "state");
  const rexRuntime = path.join(rexRoot, "run");
  const realPaneState = path.join(rexRoot, "pane-chat-state");
  for (const dir of [rexRoot, rexHome, path.join(rexConfig, "rex"), rexData, rexCache, rexState, rexRuntime, realPaneState]) {
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  }

  const initLua = path.join(rexConfig, "rex/init.lua");
  fs.writeFileSync(
    initLua,
    `package.path = ${JSON.stringify(path.join(repoRoot, "rex/?.lua"))} .. ";" .. ${JSON.stringify(path.join(repoRoot, "?.lua"))} .. ";" .. package.path
require("rat").setup({
  renderer = "pixel",
  placement = "split",
  bin = ${JSON.stringify(isolatedRatChat)},
  owner = ${JSON.stringify(ownerBin)},
  agent = { ${JSON.stringify(python3Bin)}, ${JSON.stringify(acpAgent)} },
})
`,
    "utf8",
  );

  // Use real rex binary WITHOUT rexShimDir on PATH and WITHOUT REX_SERVER
  const cleanPath = (process.env.PATH || "")
    .split(path.delimiter)
    .filter((d) => d && !d.includes("rex-shim-bin"))
    .join(path.delimiter);

  const realEnv = {
    ...process.env,
    PATH: cleanPath,
    HOME: rexHome,
    XDG_CONFIG_HOME: rexConfig,
    XDG_DATA_HOME: rexData,
    XDG_CACHE_HOME: rexCache,
    XDG_STATE_HOME: rexState,
    XDG_RUNTIME_DIR: rexRuntime,
    PIXEL_PACKAGE_DIR: fakePixelPkg,
    PIXEL_ELECTRON_APP: fakeElectron,
  };
  delete realEnv.REX_SERVER;
  delete realEnv.REX_BLOCK;
  delete realEnv.REX_SESSION;

  // H1: rex config check on init.lua
  const checkJson = JSON.parse(
    execFileSync(realRex, ["config", "check", initLua, "--json"], { env: realEnv, encoding: "utf8" }),
  );
  const checkErrors = (checkJson.diagnostics || []).filter((d) => d.severity === "error");
  assert.deepEqual(checkErrors, [], `rex config check errors: ${JSON.stringify(checkErrors)}`);

  const srvProc = spawn(
    realRex,
    ["server", "run", "--no-fs", "--restore=false", "--config", initLua, "--state-dir", rexState],
    { env: realEnv, stdio: ["ignore", "pipe", "pipe"] },
  );
  let srvLogs = "";
  srvProc.stderr.on("data", (d) => { srvLogs += d.toString(); });
  srvProc.stdout.on("data", (d) => { srvLogs += d.toString(); });

  try {
    // Wait for real Rex server readiness
    const deadline = Date.now() + 15000;
    let ready = false;
    while (Date.now() < deadline) {
      try {
        execFileSync(realRex, ["--autostart=false", "whoami", "--json"], { env: realEnv, stdio: "ignore" });
        ready = true;
        break;
      } catch {
        await new Promise((r) => setTimeout(r, 150));
      }
    }
    assert(ready, `Real rex server failed to start:\n${srvLogs}`);

    // H1: Verify rex actions lists rex_chat, rex_chat_new, rex_chat_open
    const actionsOut = execFileSync(realRex, ["--autostart=false", "actions"], { env: realEnv, encoding: "utf8" });
    for (const actionName of ["rex_chat", "rex_chat_new", "rex_chat_open"]) {
      assert(actionsOut.includes(actionName), `rex actions missing ${actionName}:\n${actionsOut}`);
    }
    console.log("PASS H1: Real rex server loaded plugin and exposed rex_chat actions");

    // H2 + R1 (#64): Run `rex do rex_chat_new` from inside a real Rex pane with REX_SERVER unset
    const paneMarker = path.join(rexRoot, "pane-do.txt");
    const paneCmd = [
      "unset REX_SERVER",
      `${JSON.stringify(realRex)} --autostart=false do rex_chat_new state=${JSON.stringify(realPaneState)} > ${JSON.stringify(paneMarker)} 2>&1 || echo DO_FAILED:$? >> ${JSON.stringify(paneMarker)}`,
      "sleep 20",
    ].join("; ");

    execFileSync(realRex, ["--autostart=false", "new", "--session", "qa-e2e", "--", "/bin/sh", "-c", paneCmd], {
      env: realEnv,
      stdio: "pipe",
    });

    const sockPath = path.join(realPaneState, "sock");
    const sockDeadline = Date.now() + 20000;
    while (Date.now() < sockDeadline && !fs.existsSync(sockPath)) {
      await new Promise((r) => setTimeout(r, 200));
    }
    const paneDoOut = fs.existsSync(paneMarker) ? fs.readFileSync(paneMarker, "utf8") : "(no output)";
    assert(fs.existsSync(sockPath), `R1 (#64): owner sock not created from real Rex pane. rex do output: ${paneDoOut}\nServer logs:\n${srvLogs}`);

    const discoverReal = JSON.parse(execFileSync(ownerBin, [realPaneState, "discover"], { env: realEnv, encoding: "utf8" }));
    assert.equal(discoverReal.acp_session_id, "real-e2e-session");
    console.log("PASS H2 + R1 (#64): rex_chat_new started rat-rex-owner from real Rex pane with REX_SERVER unset");
  } finally {
    try {
      execFileSync(realRex, ["--autostart=false", "kill", "qa-e2e"], { env: realEnv, stdio: "ignore" });
    } catch {
      // ignore if already gone
    }
    try {
      execFileSync("pkill", ["-f", `${realPaneState} create`], { stdio: "ignore" });
    } catch {
      // ignore
    }
    srvProc.kill("SIGTERM");
    await new Promise((r) => srvProc.once("exit", r));
  }
}

  await runRealRexTests({
    repoRoot,
    e2eRoot,
    isolatedRatChat,
    ownerBin,
    python3Bin,
    acpAgent,
    fakePixelPkg,
    fakeElectron,
  });

  console.log("ALL REAL E2E CHECKS PASSED");
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
