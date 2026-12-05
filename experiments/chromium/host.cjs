const { execFile } = require("node:child_process");
const { isAbsolute, join } = require("node:path");
const { pathToFileURL } = require("node:url");

const page = pathToFileURL(join(__dirname, "index.html")).href;
const webPreferences = {
  preload: join(__dirname, "preload.cjs"),
  sandbox: true,
  contextIsolation: true,
  nodeIntegration: false,
  nodeIntegrationInSubFrames: false,
  webviewTag: false,
  devTools: false,
};

function runJSON(binary, args, input, timeout) {
  return new Promise((resolve, reject) => {
    const child = execFile(binary, args, { timeout, maxBuffer: 16 * 1024 * 1024 }, (error, stdout) => {
      if (error) return reject(new Error("Local Rat or Rex request failed"));
      try {
        resolve(JSON.parse(stdout));
      } catch {
        reject(new Error("Invalid local Rat or Rex response"));
      }
    });
    child.stdin.on("error", () => reject(new Error("Local Rat or Rex request failed")));
    child.stdin.end(input);
  });
}

async function currentPresenter() {
  const { REX_SERVER: server, REX_BLOCK: block } = process.env;
  if (!server?.startsWith("unix://") || !block?.startsWith("block:")) {
    throw new Error("Rat requires a local Rex presenter block");
  }
  const location = await runJSON("rex", [
    "--autostart=false", "--timeout", "3s", "-S", server, "whoami", "--json",
  ], undefined, 4000);
  if (location?.block_id !== block) throw new Error("Rex did not confirm the presenter block");
  return location;
}

function validLocation(rex) {
  return typeof rex?.endpoint === "string" && rex.endpoint.startsWith("unix://")
    && typeof rex.host_id === "string" && rex.host_id.length > 0
    && typeof rex.session_id === "string" && rex.session_id.startsWith("session:")
    && typeof rex.block_id === "string" && rex.block_id.startsWith("block:");
}

async function mount(contents, { owner, directory }) {
  if (typeof owner !== "string" || !isAbsolute(owner)
      || typeof directory !== "string" || !isAbsolute(directory)) {
    throw new Error("Rat requires absolute owner paths");
  }

  const presenter = await currentPresenter();
  if (!validLocation(presenter)) throw new Error("Invalid local Rex presenter binding");

  const request = (payload) => runJSON(owner, [directory, "request"], JSON.stringify(payload), 20_000);
  async function discover() {
    const binding = await request({ op: "discover" });
    if (binding?.version !== 1 || typeof binding.acp_session_id !== "string"
        || !binding.acp_session_id || !validLocation(binding.rex)) {
      throw new Error("Unsupported Rat owner binding");
    }
    return binding;
  }

  const binding = await discover();
  const location = binding.rex;
  if (["endpoint", "host_id", "session_id"].some(key => location[key] !== presenter[key])) {
    throw new Error("Rat owner and presenter must be in the same Rex session");
  }
  if (location.block_id === presenter.block_id) throw new Error("Rat requires a separate Rex block");

  let pending;
  async function replay(cursor) {
    const live = await discover();
    if (live.acp_session_id !== binding.acp_session_id
        || ["endpoint", "host_id", "session_id", "block_id"].some(key => live.rex[key] !== location[key])) {
      throw new Error("Rat owner binding changed. Close this panel and reattach.");
    }
    const response = await request({ op: "replay", cursor });
    if (!Array.isArray(response?.turns) || response.cursor !== cursor + response.turns.length
        || !response.turns.every(turn => typeof turn?.prompt === "string" && typeof turn?.reply === "string")) {
      throw new Error("Invalid Rat owner replay");
    }
    return { session: location.session_id, cursor: response.cursor, turns: response.turns };
  }

  contents.setWindowOpenHandler(() => ({ action: "deny" }));
  for (const event of ["will-frame-navigate", "will-redirect", "will-attach-webview"]) {
    contents.on(event, event => event.preventDefault());
  }
  contents.ipc.handle("rat:replay", async (event, ...args) => {
    if (!event.senderFrame || event.senderFrame !== contents.mainFrame || event.senderFrame.url !== page) {
      throw new Error("Untrusted Rat IPC request");
    }
    const [cursor] = args;
    if (args.length !== 1 || !Number.isSafeInteger(cursor) || cursor < 0) {
      throw new Error("Invalid Rat replay cursor");
    }
    if (pending) throw new Error("Rat replay already in progress");
    pending = replay(cursor);
    try {
      return await pending;
    } finally {
      pending = undefined;
    }
  });
  await contents.loadURL(page);
}

module.exports = { mount, webPreferences };
