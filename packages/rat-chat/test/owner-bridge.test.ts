import { afterEach, describe, expect, test } from "bun:test";
import { OwnerClient, OwnerError, STANDARD_REQUEST_LIMIT } from "../src/owner";
import { startBridgeServer, type BridgeServer, type ChatStateSnapshot } from "../src/server";
import { startMockOwner, type MockOwnerController } from "./mock-owner";

let mockOwner: MockOwnerController | null = null;
let bridge: BridgeServer | null = null;

afterEach(async () => {
  if (bridge) {
    bridge.stop(true);
    bridge = null;
  }
  if (mockOwner) {
    await mockOwner.close();
    mockOwner = null;
  }
});

describe("OwnerClient", () => {
  test("discover, replay, events, submit, selectPermission, and stop", async () => {
    mockOwner = await startMockOwner();
    mockOwner.addHistory({ prompt: "hi", reply: "hello" });

    const client = new OwnerClient(mockOwner.stateDir, { timeoutMs: 2000, submitTimeoutMs: 5000 });
    const disc = await client.discover();
    expect(disc.acp_session_id).toBe("acp-test-123");

    const rep = await client.replay(0);
    expect(rep.cursor).toBe(1);
    expect(rep.turns).toEqual([{ prompt: "hi", reply: "hello" }]);

    const evEmpty = await client.events();
    expect(evEmpty.turn).toBeNull();

    // Test request size cap for standard ops
    await expect(client.call("events", { pad: "x".repeat(STANDARD_REQUEST_LIMIT + 100) })).rejects.toBeInstanceOf(
      OwnerError,
    );

    // Submit in flight + permission + stop
    const submitPromise = client.submit("run tool");
    await new Promise((r) => setTimeout(r, 20));

    const permRes = await client.selectPermission("turn-1", 1, "allow-1");
    expect(permRes.result).toEqual({ queued: true });

    const stopRes = await client.stop("turn-1");
    expect(stopRes.result).toEqual({ queued: true });

    mockOwner.resolveSubmit({ result: { cursor: 2 } });
    const submitRes = await submitPromise;
    expect(submitRes.result).toEqual({ cursor: 2 });
  });
});

describe("BridgeServer HTTP + SSE + Auth", () => {
  test("enforces token and X-Rat-Panel security invariants", async () => {
    mockOwner = await startMockOwner();
    const client = new OwnerClient(mockOwner.stateDir);
    bridge = await startBridgeServer({ owner: client, activePollMs: 30, idlePollMs: 80 });

    // Root without token -> 401
    const rootNoAuth = await fetch(`${bridge.origin}/`);
    expect(rootNoAuth.status).toBe(401);

    // Root with token -> 200 + CSP
    const rootOk = await fetch(bridge.url);
    expect(rootOk.status).toBe(200);
    expect(rootOk.headers.get("content-security-policy")).toContain("default-src 'self'");
    expect(rootOk.headers.get("x-frame-options")).toBe("DENY");

    // /api/state without token -> 401
    const stateNoToken = await fetch(`${bridge.origin}/api/state`);
    expect(stateNoToken.status).toBe(401);

    // /api/state with token but without X-Rat-Panel: 1 -> 403
    const stateNoPanel = await fetch(`${bridge.origin}/api/state`, {
      headers: { "X-Rat-Token": bridge.token },
    });
    expect(stateNoPanel.status).toBe(403);

    // /api/events without token -> 401
    const sseNoToken = await fetch(`${bridge.origin}/api/events`);
    expect(sseNoToken.status).toBe(401);

    // /api/send without token -> 401
    const sendNoToken = await fetch(`${bridge.origin}/api/send`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ text: "hello", revision: 0 }),
    });
    expect(sendNoToken.status).toBe(401);
  });

  test("handles /api/state, SSE /api/events, /api/send, /api/permission, and /api/stop", async () => {
    mockOwner = await startMockOwner();
    const client = new OwnerClient(mockOwner.stateDir);
    bridge = await startBridgeServer({ owner: client, activePollMs: 25, idlePollMs: 60 });

    const authHeaders = {
      "X-Rat-Token": bridge.token,
      "X-Rat-Panel": "1",
      "Content-Type": "application/json",
    };

    const stateRes = await fetch(`${bridge.origin}/api/state`, { headers: authHeaders });
    expect(stateRes.status).toBe(200);
    const initial = (await stateRes.json()) as ChatStateSnapshot;
    expect(initial.session).toBe("acp-test-123");
    expect(initial.revision).toBe(0);
    expect(initial.blocked).toBe(false);

    // Open SSE stream with ?token=
    const sseController = new AbortController();
    const sseRes = await fetch(`${bridge.origin}/api/events?token=${bridge.token}`, {
      signal: sseController.signal,
    });
    expect(sseRes.status).toBe(200);
    expect(sseRes.headers.get("content-type")).toContain("text/event-stream");

    const reader = sseRes.body!.getReader();
    const decoder = new TextDecoder();
    const receivedSnapshots: ChatStateSnapshot[] = [];

    const readEvents = (async () => {
      try {
        let buffer = "";
        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          buffer += decoder.decode(value, { stream: true });
          const frames = buffer.split("\n\n");
          buffer = frames.pop() ?? "";
          for (const frame of frames) {
            if (frame.startsWith("data: ")) {
              receivedSnapshots.push(JSON.parse(frame.slice(6)) as ChatStateSnapshot);
            }
          }
        }
      } catch {
        // Aborted on test teardown
      }
    })();

    // Wait for initial SSE frame
    await new Promise((r) => setTimeout(r, 60));
    expect(receivedSnapshots.length).toBeGreaterThanOrEqual(1);

    // Reject too many attachments (> 8)
    const tooManyAtt = await fetch(`${bridge.origin}/api/send`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({
        text: "hi",
        attachments: Array.from({ length: 9 }, () => ({ type: "text", name: "a.txt", text: "1" })),
        revision: initial.revision,
      }),
    });
    expect(tooManyAtt.status).toBe(400);

    // Reject stale revision
    const staleRev = await fetch(`${bridge.origin}/api/send`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ text: "hi", revision: 999 }),
    });
    expect(staleRev.status).toBe(409);

    // Valid POST /api/send
    const sendRes = await fetch(`${bridge.origin}/api/send`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ text: "check status", attachments: [], revision: initial.revision }),
    });
    expect(sendRes.status).toBe(202);
    const afterSend = (await sendRes.json()) as ChatStateSnapshot;
    expect(afterSend.pending).toBe("check status");
    expect(afterSend.revision).toBe(1);

    // Simulate active turn with a permission request
    mockOwner.setTurn({
      id: "turn-42",
      active: true,
      stopping: false,
      stop_reason: null,
      error: null,
      cursor: 1,
      dropped: false,
      events: [{ kind: "assistant_text", text: "Checking..." }],
      permissions: [
        {
          permission_id: 7,
          tool_call: { title: "Run shell" },
          options: [{ optionId: "opt-allow", name: "Allow once", kind: "allow_once" }],
        },
      ],
    });

    await new Promise((r) => setTimeout(r, 80));
    const latestMid = receivedSnapshots[receivedSnapshots.length - 1];
    expect(latestMid.turn?.id).toBe("turn-42");
    expect(latestMid.offers.length).toBe(1);
    expect(latestMid.offers[0].option_id).toBe("opt-allow");

    // Select permission
    const permRes = await fetch(`${bridge.origin}/api/permission`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({
        turn_id: "turn-42",
        permission_id: 7,
        option_id: "opt-allow",
        revision: latestMid.revision,
      }),
    });
    expect(permRes.status).toBe(202);
    const afterPerm = (await permRes.json()) as ChatStateSnapshot;

    // Duplicate permission on same (turn_id, permission_id) must be rejected (409)
    const dupPermRes = await fetch(`${bridge.origin}/api/permission`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({
        turn_id: "turn-42",
        permission_id: 7,
        option_id: "opt-allow",
        revision: afterPerm.revision,
      }),
    });
    expect(dupPermRes.status).toBe(409);

    // Stop turn
    const stopRes = await fetch(`${bridge.origin}/api/stop`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ turn_id: "turn-42", revision: afterPerm.revision }),
    });
    expect(stopRes.status).toBe(202);
    const afterStop = (await stopRes.json()) as ChatStateSnapshot;

    // Duplicate stop must be rejected (409)
    const dupStopRes = await fetch(`${bridge.origin}/api/stop`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ turn_id: "turn-42", revision: afterStop.revision }),
    });
    expect(dupStopRes.status).toBe(409);

    // Complete turn and resolve submit
    mockOwner.addHistory({ prompt: "check status", reply: "Done!" });
    mockOwner.setTurn({
      id: "turn-42",
      active: false,
      stopping: false,
      stop_reason: "end_turn",
      error: null,
      cursor: 2,
      dropped: false,
      events: [{ kind: "assistant_text", text: "Done!" }],
      permissions: [],
    });
    mockOwner.resolveSubmit({ result: { cursor: 1 } });

    await new Promise((r) => setTimeout(r, 100));
    const finalSnap = receivedSnapshots[receivedSnapshots.length - 1];
    expect(finalSnap.pending).toBeNull();
    expect(finalSnap.submission).toBe("complete");
    expect(finalSnap.history).toEqual([{ prompt: "check status", reply: "Done!" }]);

    sseController.abort();
    await readEvents.catch(() => {});
  });

  test("POST /api/focus invokes focusTerminal with discovered rex location", async () => {
    mockOwner = await startMockOwner();
    const owner = new OwnerClient(mockOwner.stateDir);
    let focusedLocation: { session_id?: string; block_id?: string } | null = null;

    bridge = await startBridgeServer({
      owner,
      focusTerminal: async (loc) => {
        focusedLocation = loc;
      },
    });

    const unauthRes = await fetch(`${bridge.origin}/api/focus`, { method: "POST" });
    expect(unauthRes.status).toBe(401);

    const focusRes = await fetch(`${bridge.origin}/api/focus`, {
      method: "POST",
      headers: {
        "X-Rat-Token": bridge.token,
        "X-Rat-Panel": "1",
      },
    });
    expect(focusRes.status).toBe(200);
    expect(await focusRes.json()).toEqual({ ok: true });
    const focused = focusedLocation as { session_id?: string; block_id?: string } | null;
    expect(focused?.session_id).toBe("sess-1");
    expect(focused?.block_id).toBe("blk-1");
  });

  test("accepts rat_panel HttpOnly cookie on /api/state (with X-Rat-Panel) and /api/events after reload", async () => {
    mockOwner = await startMockOwner();
    const owner = new OwnerClient(mockOwner.stateDir);
    bridge = await startBridgeServer({ owner });

    const rootRes = await fetch(bridge.url);
    expect(rootRes.status).toBe(200);
    const setCookie = rootRes.headers.get("set-cookie") ?? "";
    const cookieMatch = setCookie.match(/rat_panel=([^;]+)/);
    expect(cookieMatch?.[1]).toBe(bridge.token);
    const cookieHeader = `rat_panel=${cookieMatch![1]}`;

    // Cookie without X-Rat-Panel must still be rejected (403 CSRF check)
    const noPanelRes = await fetch(`${bridge.origin}/api/state`, {
      headers: { Cookie: cookieHeader },
    });
    expect(noPanelRes.status).toBe(403);

    // Cookie + X-Rat-Panel: 1 succeeds without X-Rat-Token
    const stateRes = await fetch(`${bridge.origin}/api/state`, {
      headers: { Cookie: cookieHeader, "X-Rat-Panel": "1" },
    });
    expect(stateRes.status).toBe(200);

    // SSE /api/events succeeds with Cookie alone
    const sseController = new AbortController();
    const eventsRes = await fetch(`${bridge.origin}/api/events`, {
      headers: { Cookie: cookieHeader },
      signal: sseController.signal,
    });
    expect(eventsRes.status).toBe(200);
    sseController.abort();

    // /favicon.ico returns 204 instead of 404
    const favRes = await fetch(`${bridge.origin}/favicon.ico`);
    expect(favRes.status).toBe(204);
  });
});
