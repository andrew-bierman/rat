const timeline = document.querySelector("main");
const refreshButton = document.querySelector("button");
const status = document.querySelector("[role=status]");
let cursor = 0;

function message(role, text) {
  const article = document.createElement("article");
  article.className = role === "You" ? "user" : "assistant";
  const label = document.createElement("h2");
  label.textContent = role;
  const body = document.createElement("p");
  body.textContent = text;
  article.append(label, body);
  return article;
}

async function refresh() {
  refreshButton.disabled = true;
  try {
    const result = await window.rat.replay(cursor);
    const { session, turns } = result;
    for (const { prompt, reply } of turns) {
      timeline.append(message("You", prompt), message("Assistant", reply));
    }
    cursor = result.cursor;
    status.textContent = timeline.childElementCount
      ? `Attached to ${session}` : `Attached to ${session}. No completed turns yet.`;
  } catch {
    status.textContent = "Replay unavailable. Refresh or reopen the Rat panel.";
  } finally {
    refreshButton.disabled = false;
  }
}

refreshButton.addEventListener("click", refresh);
void refresh();
