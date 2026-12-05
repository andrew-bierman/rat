const { contextBridge, ipcRenderer } = require("electron");

if (process.isMainFrame) {
  contextBridge.exposeInMainWorld("rat", {
    replay: (cursor) => ipcRenderer.invoke("rat:replay", cursor),
  });
}
