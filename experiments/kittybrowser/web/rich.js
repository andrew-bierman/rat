"use strict";

function inline(parent, source) {
  // Recognize an intentionally small Markdown subset. Never parse raw HTML.
  const tokens = /`([^`\n]+)`|\*\*([^*\n]+)\*\*|\[([^\]\n]+)\]\(([^)\n]+)\)/g;
  let end = 0;
  for (const match of source.matchAll(tokens)) {
    parent.append(document.createTextNode(source.slice(end, match.index)));
    const node = document.createElement(match[1] ? "code" : match[2] ? "strong" : "span");
    node.textContent = match[1] ?? match[2] ?? match[3];
    if (match[4]) {
      node.append(document.createTextNode(" (" + match[4] + ")"));
      node.className = "resource-link";
    }
    parent.append(node);
    end = match.index + match[0].length;
  }
  parent.append(document.createTextNode(source.slice(end)));
}

function markdown(source) {
  const output = document.createDocumentFragment();
  const lines = source.replace(/\r\n?/g, "\n").split("\n");
  for (let i = 0; i < lines.length;) {
    const line = lines[i++];
    if (!line.trim()) continue;
    if (/^```/.test(line)) {
      const code = [];
      while (i < lines.length && !/^```\s*$/.test(lines[i])) code.push(lines[i++]);
      if (i < lines.length) i++;
      const pre = document.createElement("pre");
      const body = document.createElement("code");
      body.textContent = code.join("\n");
      pre.append(body);
      output.append(pre);
      continue;
    }
    const heading = /^(#{1,6}) (.+)$/.exec(line);
    if (heading) {
      const title = document.createElement("h" + Math.min(6, heading[1].length + 2));
      inline(title, heading[2]);
      output.append(title);
      continue;
    }
    if (/^[-*] /.test(line)) {
      const list = document.createElement("ul");
      let entry = line;
      do {
        const item = document.createElement("li");
        inline(item, entry.slice(2));
        list.append(item);
        entry = lines[i];
        if (!/^[-*] /.test(entry)) break;
        i++;
      } while (i <= lines.length);
      output.append(list);
      continue;
    }
    const paragraph = document.createElement("p");
    inline(paragraph, line);
    output.append(paragraph);
  }
  return output;
}

function imageDimensions(data, mime) {
  if (data.length > 1398104) return null;
  let bytes;
  try { bytes = atob(data); } catch { return null; }
  if (bytes.length > 1048576) return null;
  const byte = (index) => bytes.charCodeAt(index);
  const short = (index) => byte(index) * 256 + byte(index + 1);
  if (mime === "image/png" && bytes.startsWith("\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR") && bytes.length >= 24) {
    return [short(16) * 65536 + short(18), short(20) * 65536 + short(22)];
  }
  if (mime === "image/jpeg" && bytes.startsWith("\xff\xd8")) {
    let i = 2;
    while (i + 3 < bytes.length && byte(i++) === 255) {
      while (i < bytes.length && byte(i) === 255) i++;
      const marker = byte(i++);
      if (marker === 218 || marker === 217) break;
      const length = short(i);
      if (length < 2 || i + length > bytes.length) break;
      if ([192, 193, 194].includes(marker) && length >= 8) return [short(i + 5), short(i + 3)];
      i += length;
    }
  }
  return null;
}

function renderBlock(parent, entry) {
  const block = entry.content;
  const note = (value) => parent.append(element("p", value, "tool"));
  if (entry.notice) return note(entry.notice);
  if (entry.tool_content) {
    const tool = entry.tool_content;
    note(tool.path ? "Tool " + tool.type + " · " + tool.path : "Tool " + tool.type);
    if (tool.type === "diff") {
      const output = element("pre", [tool.oldText, tool.newText].filter(Boolean).join("\n→\n"));
      if (output.textContent) parent.append(output);
    }
    return;
  }
  if (!block) return;
  if (block.type === "text") {
    if (entry.source === "tool") {
      parent.append(element("pre", block.text, "tool-output"));
    } else if (entry.source === "thought") {
      const noteBox = document.createElement("details");
      noteBox.append(element("summary", "Agent note"), markdown(block.text));
      parent.append(noteBox);
    } else {
      parent.append(markdown(block.text));
    }
  } else if (block.type === "image") {
    const dimensions = typeof block.data === "string" && imageDimensions(block.data, block.mimeType);
    if (!dimensions || dimensions.some((size) => size < 1 || size > 4096)) return note("Image unavailable");
    const image = document.createElement("img");
    image.alt = entry.source === "user" ? "Attached image" : "Agent image";
    [image.width, image.height] = dimensions;
    image.src = "data:" + block.mimeType + ";base64," + block.data;
    parent.append(image);
  } else if (block.type === "resource_link") {
    note([block.name || "File reference", block.uri].filter(Boolean).join(" · "));
  } else if (block.type === "resource") {
    const resource = block.resource ?? block;
    note(resource.uri || "Embedded file");
    if (typeof resource.text === "string") parent.append(element("pre", resource.text));
  } else {
    note("Unsupported content: " + block.type);
  }
}

function renderBlocks(parent, blocks) {
  let text = "";
  const flush = () => {
    if (text) parent.append(markdown(text));
    text = "";
  };
  for (const entry of blocks) {
    if (entry.source === "user_echo") continue;
    if (entry.source === "assistant" && entry.content?.type === "text") {
      text += entry.content.text;
    } else {
      flush();
      renderBlock(parent, entry);
    }
  }
  flush();
}
