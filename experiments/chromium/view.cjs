const { createRoot } = require("@zenbu-labs/pixel");

function openRatView(value) {
  const url = new URL(value);
  if (url.protocol !== "http:" || url.hostname !== "127.0.0.1" || !url.port
      || url.pathname !== "/" || url.search || url.username || url.password
      || !/^#[A-Za-z0-9_-]{32}$/.test(url.hash)) {
    throw new Error("Rat requires a local pane URL with its temporary capability");
  }

  const root = createRoot({ name: "Rat" });
  const view = root.loadURL(url.href);
  const contents = view.webContents;
  contents.setWindowOpenHandler(() => ({ action: "deny" }));
  contents.on("will-navigate", (event, destination) => {
    if (destination !== url.href) event.preventDefault();
  });
  contents.session.webRequest.onBeforeRequest((details, reply) => {
    reply({ cancel: new URL(details.url).origin !== url.origin });
  });
  return { root, view };
}

module.exports = { openRatView };
if (require.main === module) openRatView(process.env.RAT_CHROMIUM_URL);
