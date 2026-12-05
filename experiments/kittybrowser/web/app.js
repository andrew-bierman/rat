"use strict";

// The one-time bootstrap POST serves this document on the authenticated origin.
if (location.pathname === "/bootstrap") history.replaceState(null, "", "/");

const byId = (id) => document.getElementById(id);
const transcript = byId("transcript");
const permissions = byId("permissions");
const prompt = byId("prompt");
const send = byId("send");
const stop = byId("stop");
let current;
let writing = false;
let uncertain = false;
let localNotice = "";
let awaitingSend = false;
let transcriptKey;
let permissionsKey;
let draftAttachments = [];
let readingAttachments = 0;
const completedTurns = [];

async function request(path, fields) {
  const response = await fetch(path, {
    method: "POST",
    credentials: "same-origin",
    redirect: "error",
    headers: { "Content-Type": "application/json", "X-Rat-Panel": "1" },
    body: JSON.stringify({ history_from: completedTurns.length, live_id: current?.turn?.id, live_cursor: current?.turn?.cursor, ...fields }),
  });
  if (!response.ok) {
    const detail = await response.json().catch(() => ({}));
    const error = new Error(detail.error || "Chat view unavailable. Reopen the panel.");
    error.definitive = response.status < 500;
    throw error;
  }
  return response.json();
}

function element(tag, value, className = "") {
  const node = document.createElement(tag);
  node.textContent = value;
  node.className = className;
  return node;
}

function message(role, text, blocks = null) {
  const article = element("article", "", role === "You" ? "prompt" : "reply");
  article.append(element("h2", role));
  if (blocks) renderBlocks(article, blocks);
  else if (text) article.append(role === "You" ? element("p", text) : markdown(text));
  return article;
}

function renderMessages(state) {
  const turn = state.turn;
  const key = JSON.stringify([completedTurns.length, state.pending, turn?.id, turn?.cursor, turn?.active]);
  if (key === transcriptKey) return;
  transcriptKey = key;
  const atBottom = transcript.scrollHeight - transcript.scrollTop - transcript.clientHeight < 28;
  const messages = [];
  for (const completed of completedTurns) {
    const question = message("You", completed.prompt);
    for (const file of completed.content?.prompt ?? []) renderBlock(question, { source: "user", content: file });
    messages.push(question, message("Rat", completed.reply, completed.content?.reply));
  }
  if (state.pending !== null) {
    const question = message("You", state.pending);
    if (state.pending_files) question.append(element("p", state.pending_files + " attachment(s)", "tool"));
    messages.push(question);
  }
  if (turn?.active) {
    const blocks = [];
    const tools = new Map();
    for (const event of turn.events) {
      if (event.kind === "assistant_text") blocks.push({ source: "assistant", content: { type: "text", text: event.text } });
      if (event.kind === "rich_content") blocks.push(event.block);
      if (event.kind === "tool_call" || event.kind === "tool_call_update") {
        const prior = tools.get(event.tool_call_id);
        tools.set(event.tool_call_id, {
          title: event.title ?? prior?.title ?? "Tool",
          status: event.status ?? prior?.status ?? "",
        });
      }
    }
    const live = message("Rat", "Working…", blocks.length ? blocks : null);
    live.classList.add("live");
    for (const tool of tools.values()) {
      live.append(element("p", [tool.title, tool.status].filter(Boolean).join(" · "), "tool"));
    }
    if (turn.dropped) live.append(element("p", "Earlier live updates omitted.", "tool"));
    messages.push(live);
  }
  transcript.replaceChildren(...messages);
  if (atBottom) transcript.scrollTop = transcript.scrollHeight;
}

function renderOffers(state) {
  const key = JSON.stringify(state.offers);
  if (key === permissionsKey) return;
  permissionsKey = key;
  permissions.hidden = !state.offers.length;
  const groups = new Map();
  for (const [turn, permission, option, label, title] of state.offers) {
    let group = groups.get(permission);
    if (!group) {
      group = element("div", "", "permission");
      group.append(element("p", title));
      groups.set(permission, group);
    }
    const button = element("button", label);
    button.type = "button";
    button.addEventListener("click", (event) => {
      if (event.isTrusted) void act("/permission", { turn, permission, option });
    });
    group.append(button);
  }
  permissions.replaceChildren(...groups.values());
}

function controls() {
  const active = current?.turn?.active;
  prompt.readOnly = writing || awaitingSend;
  for (const id of ["reference", "stage-reference", "attach-text", "attach-image"]) {
    byId(id).disabled = writing || awaitingSend || uncertain;
  }
  send.disabled = writing || awaitingSend || readingAttachments > 0 || uncertain || !current || current.blocked ||
    current.pending !== null || !!active || (!prompt.value.trim() && !draftAttachments.length);
  stop.hidden = !active;
  stop.disabled = writing || uncertain || !!current?.turn?.stopping;
  for (const button of permissions.querySelectorAll("button")) button.disabled = writing || uncertain;
}

function render(state) {
  if (current && state.revision < current.revision) return;
  if (state.history_from <= completedTurns.length) {
    completedTurns.push(...state.history.slice(completedTurns.length - state.history_from));
  }
  if (state.turn?.events === null) {
    if (state.turn.id !== current?.turn?.id || state.turn.cursor !== current?.turn?.cursor) return;
    state.turn.events = current.turn.events;
  }
  current = state;
  if (awaitingSend && state.submission && state.pending === null) {
    awaitingSend = false;
    if (["complete", "stopped"].includes(state.submission)) {
      prompt.value = "";
      draftAttachments = [];
      showAttachments();
    }
  }
  const caps = state.capabilities;
  byId("attachment-controls").hidden = !(caps.resourceLink || caps.embeddedContext || caps.image);
  byId("reference-controls").hidden = !caps.resourceLink;
  byId("attach-text").hidden = !caps.embeddedContext;
  byId("attach-image").hidden = !caps.image;
  byId("session").textContent = state.session;
  if (!uncertain) byId("status").textContent = localNotice || state.status;
  renderMessages(state);
  renderOffers(state);
  controls();
}

async function act(path, fields) {
  if (writing || uncertain || !current) return;
  writing = true;
  localNotice = "";
  controls();
  try {
    const next = await request(path, { ...fields, revision: current.revision });
    if (path === "/send") awaitingSend = true;
    render(next);
  } catch (error) {
    uncertain = !error.definitive;
    notice(uncertain
      ? "Action unconfirmed. Check the transcript before reopening to continue."
      : error.message);
  } finally {
    writing = false;
    controls();
  }
}

async function refresh() {
  try {
    if (!writing) render(await request("/state", {}));
  } catch (error) {
    byId("status").textContent = error.message;
  } finally {
    setTimeout(refresh, 300);
  }
}

byId("composer").addEventListener("submit", (event) => {
  event.preventDefault();
  if (event.isTrusted && !send.disabled) void act("/send", { text: prompt.value, attachments: draftAttachments.map((item) => item.payload) });
});
prompt.addEventListener("input", controls);
stop.addEventListener("click", (event) => {
  if (event.isTrusted && !stop.disabled && current?.turn) void act("/stop", { turn: current.turn.id });
});
function showAttachments() {
  byId("attachments").replaceChildren(...draftAttachments.map(({ label }, index) => {
    const row = element("li", label);
    const remove = element("button", "Remove");
    remove.type = "button";
    remove.setAttribute("aria-label", "Remove " + label);
    remove.addEventListener("click", (event) => {
      if (event.isTrusted && !writing && !awaitingSend) {
        draftAttachments.splice(index, 1);
        showAttachments();
      }
    });
    row.append(remove);
    return row;
  }));
  controls();
}

function notice(text) {
  localNotice = text;
  byId("status").textContent = text;
}

function stage(label, payload) {
  if (writing || awaitingSend || uncertain) return;
  if (draftAttachments.length >= 8) {
    notice("Attach at most eight items.");
    return;
  }
  notice(current?.status ?? "");
  localNotice = "";
  draftAttachments.push({ label, payload });
  showAttachments();
}

byId("stage-reference").addEventListener("click", (event) => {
  if (!event.isTrusted) return;
  const value = byId("reference");
  if (!value.value.trim()) return;
  stage("Reference: " + value.value, { type: "reference", path: value.value });
  value.value = "";
});

for (const kind of ["text", "image"]) {
  const picker = byId(kind + "-picker");
  byId("attach-" + kind).addEventListener("click", (event) => {
    if (event.isTrusted && !writing) picker.click();
  });
  picker.addEventListener("change", async (event) => {
    if (!event.isTrusted) return;
    const file = picker.files[0];
    picker.value = "";
    if (!file) return;
    readingAttachments++;
    controls();
    try {
      if (kind === "text") {
        if (file.size > 65536 || !/\.(txt|md|csv|json|log)$/i.test(file.name)) throw new Error("Select a UTF-8 text file up to 64 KiB.");
        const text = new TextDecoder("utf-8", { fatal: true }).decode(await file.arrayBuffer());
        stage("Embed: " + file.name, { type: "text", name: file.name, text });
      } else {
        if (file.size > 1048576 || !["image/png", "image/jpeg"].includes(file.type)) throw new Error("Select a PNG or JPEG up to 1 MiB.");
        const blob = new Uint8Array(await file.arrayBuffer());
        let bytes = "";
        for (let i = 0; i < blob.length; i += 8192) bytes += String.fromCharCode(...blob.subarray(i, i + 8192));
        const data = btoa(bytes);
        const size = imageDimensions(data, file.type);
        if (!size || size.some((value) => value < 1 || value > 4096)) throw new Error("Select an image up to 4,096 pixels per side.");
        const decoded = await createImageBitmap(file);
        decoded.close();
        stage("Image: " + file.name, { type: "image", mimeType: file.type, data });
      }
    } catch (error) {
      notice(error.message);
    } finally {
      readingAttachments--;
      controls();
    }
  });
}

void refresh();
