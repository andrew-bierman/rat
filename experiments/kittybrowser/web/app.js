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
let transcriptKey;
let permissionsKey;

async function request(path, fields) {
  const response = await fetch(path, {
    method: "POST",
    credentials: "same-origin",
    redirect: "error",
    headers: { "Content-Type": "application/json", "X-Rat-Panel": "1" },
    body: JSON.stringify(fields),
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

function message(role, text) {
  const article = element("article", "", role === "You" ? "prompt" : "reply");
  article.append(element("h2", role), element("p", text));
  return article;
}

function renderMessages(state) {
  const turn = state.turn;
  const key = JSON.stringify([state.history, state.pending, turn]);
  if (key === transcriptKey) return;
  transcriptKey = key;
  const atBottom = transcript.scrollHeight - transcript.scrollTop - transcript.clientHeight < 28;
  const messages = [];
  for (const completed of state.history) {
    messages.push(message("You", completed.prompt), message("Rat", completed.reply));
  }
  if (state.pending) messages.push(message("You", state.pending));
  if (turn?.active) {
    const chunks = [];
    const tools = new Map();
    for (const event of turn.events) {
      if (event.kind === "assistant_text") chunks.push(event.text);
      if (event.kind === "tool_call" || event.kind === "tool_call_update") {
        const prior = tools.get(event.tool_call_id);
        tools.set(event.tool_call_id, {
          title: event.title ?? prior?.title ?? "Tool",
          status: event.status ?? prior?.status ?? "",
        });
      }
    }
    const live = message("Rat", chunks.join("") || "Working…");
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
  send.disabled = writing || uncertain || !current || current.blocked ||
    !!current.pending || !!active || !prompt.value.trim();
  stop.hidden = !active;
  stop.disabled = writing || uncertain || !!current?.turn?.stopping;
  for (const button of permissions.querySelectorAll("button")) button.disabled = writing || uncertain;
}

function render(state) {
  if (current && state.revision < current.revision) return;
  current = state;
  byId("session").textContent = state.session;
  if (!uncertain) byId("status").textContent = state.status;
  renderMessages(state);
  renderOffers(state);
  controls();
}

async function act(path, fields) {
  if (writing || uncertain || !current) return;
  writing = true;
  controls();
  try {
    render(await request(path, { ...fields, revision: current.revision }));
    if (path === "/send") prompt.value = "";
  } catch (error) {
    uncertain = !error.definitive;
    byId("status").textContent = uncertain
      ? "Action unconfirmed. Check the transcript before reopening to continue."
      : error.message;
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
  if (event.isTrusted && !send.disabled) void act("/send", { text: prompt.value });
});
prompt.addEventListener("input", controls);
stop.addEventListener("click", (event) => {
  if (event.isTrusted && !stop.disabled && current?.turn) void act("/stop", { turn: current.turn.id });
});
void refresh();
