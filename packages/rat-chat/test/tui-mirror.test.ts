import { afterEach, describe, expect, test } from "bun:test";
import { parseCliArgs } from "../src/cli";
import type { ChatStateSnapshot } from "../src/server";
import {
  convertAtuinMessagesToHistory,
  startMirrorBridgeServer,
  type MirrorTranscript,
  type MirrorTransport,
} from "../src/tui-mirror";

const cleanups: Array<() => void> = [];

afterEach(() => {
  while (cleanups.length > 0) {
    cleanups.pop()?.();
  }
});

describe("Live TUI Mirror (tui-mirror)", () => {
  test("convertAtuinMessagesToHistory pairs user & assistant turns and tracks trailing user prompt", () => {
    const completed = convertAtuinMessagesToHistory([
      { role: "attachment", content: [] },
      { role: "system", content: [] },
      { role: "user", content: [{ type: "text", text: "First prompt" }] },
      {
        role: "assistant",
        content: [
          { type: "thinking", text: "hidden" },
          { type: "tool_call", name: "Bash" },
          { type: "text", text: "First reply" },
        ],
      },
      { role: "user", content: [{ type: "text", text: "Second prompt" }] },
      { role: "assistant", content: [{ type: "tool_call", name: "Read" }] },
    ]);
    expect(completed.trailingUserPrompt).toBeNull();
    expect(completed.history).toEqual([
      { prompt: "First prompt", reply: "First reply" },
      { prompt: "Second prompt", reply: "> Tool: `Read`" },
    ]);

    const pending = convertAtuinMessagesToHistory([
      { role: "user", content: [{ type: "text", text: "Done prompt" }] },
      { role: "assistant", content: [{ type: "text", text: "Done reply" }] },
      { role: "user", content: [{ type: "text", text: "Waiting prompt" }] },
    ]);
    expect(pending.history).toEqual([{ prompt: "Done prompt", reply: "Done reply" }]);
    expect(pending.trailingUserPrompt).toBe("Waiting prompt");
  });

  test("parseCliArgs parses mirror subcommand flags", () => {
    const parsed = parseCliArgs([
      "mirror",
      "--session",
      "session:1",
      "--block",
      "block:2",
      "--agent",
      "agy",
      "--cwd",
      "/tmp/repo",
      "--thread",
      "01a2",
      "--transparent",
      "--theme",
      "nord",
      "--port",
      "4567",
      "--serve-only",
    ]);
    expect(parsed.command).toBe("mirror");
    expect(parsed.rexSession).toBe("session:1");
    expect(parsed.rexBlock).toBe("block:2");
    expect(parsed.agentName).toBe("agy");
    expect(parsed.cwd).toBe("/tmp/repo");
    expect(parsed.threadId).toBe("01a2");
    expect(parsed.transparent).toBe(true);
    expect(parsed.theme).toBe("nord");
    expect(parsed.port).toBe(4567);
    expect(parsed.serveOnly).toBe(true);
  });

  test("startMirrorBridgeServer reads existing history, relays send/stop/focus, and streams updates over SSE", async () => {
    const pasted: string[] = [];
    let enters = 0;
    let interrupts = 0;
    let focuses = 0;

    let transcript: MirrorTranscript = {
      threadId: "thread-1",
      title: "Canal AI",
      harness: "antigravity",
      messages: [
        { role: "user", content: [{ type: "text", text: "Hello TUI" }] },
        { role: "assistant", content: [{ type: "text", text: "Hi from TUI" }] },
      ],
    };

    const transport: MirrorTransport = {
      async paste(text) {
        pasted.push(text);
      },
      async pressEnter() {
        enters += 1;
      },
      async sendInterrupt() {
        interrupts += 1;
      },
      async focusTarget() {
        focuses += 1;
      },
      async readTranscript() {
        return transcript;
      },
    };

    const bridge = await startMirrorBridgeServer({
      transport,
      activePollMs: 20,
      idlePollMs: 40,
      enterDelayMs: 5,
    });
    cleanups.push(() => bridge.stop(true));

    const headers = {
      "X-Rat-Token": bridge.token,
      "X-Rat-Panel": "1",
      "Content-Type": "application/json",
    };

    const stateRes = await fetch(`${bridge.origin}/api/state`, { headers });
    expect(stateRes.status).toBe(200);
    const snap = (await stateRes.json()) as ChatStateSnapshot;
    expect(snap.session).toBe("antigravity: Canal AI");
    expect(snap.history).toEqual([{ prompt: "Hello TUI", reply: "Hi from TUI" }]);

    // Send via mirror bridge -> pastes & presses enter in live TUI
    const sendRes = await fetch(`${bridge.origin}/api/send`, {
      method: "POST",
      headers,
      body: JSON.stringify({ text: "Check status\u001b[31m", revision: snap.revision }),
    });
    expect(sendRes.status).toBe(202);
    await new Promise((r) => setTimeout(r, 40));
    expect(pasted).toEqual(["Check status[31m"]);
    expect(enters).toBe(1);

    // Simulate TUI responding in Atuin transcript
    transcript = {
      ...transcript,
      messages: [
        ...transcript.messages,
        { role: "user", content: [{ type: "text", text: "Check status[31m" }] },
        { role: "assistant", content: [{ type: "text", text: "All green!" }] },
      ],
    };

    await new Promise((r) => setTimeout(r, 70));
    const afterRes = await fetch(`${bridge.origin}/api/state`, { headers });
    const afterSnap = (await afterRes.json()) as ChatStateSnapshot;
    expect(afterSnap.history.length).toBe(2);
    expect(afterSnap.history[1].reply).toBe("All green!");

    const stopRes = await fetch(`${bridge.origin}/api/stop`, { method: "POST", headers });
    expect(stopRes.status).toBe(202);
    expect(interrupts).toBe(1);

    const focusRes = await fetch(`${bridge.origin}/api/focus`, { method: "POST", headers });
    expect(focusRes.status).toBe(200);
    expect(focuses).toBe(1);
  });
});
