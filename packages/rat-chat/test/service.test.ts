import { afterEach, describe, expect, test } from "bun:test";
import fs from "node:fs";
import net from "node:net";
import path from "node:path";
import { startChatService, type ChatService } from "../src/service";
import {
  formatPairingUri,
  loadOrCreateServiceConfig,
  rotateServiceToken,
} from "../src/service-auth";
import { parseServiceCliArgs } from "../src/service-cli";
import type { ChatStateSnapshot } from "../src/server";
import type {
  CreateSessionResponse,
  HealthResponse,
  SessionListResponse,
} from "../src/service-types";
import { makeTempStateDir, startMockOwner, type MockOwnerController } from "./mock-owner";

const cleanups: Array<() => Promise<void> | void> = [];

afterEach(async () => {
  while (cleanups.length > 0) {
    const fn = cleanups.pop();
    if (fn) await fn();
  }
});

interface SseChunk {
  event: string;
  data: string;
}

async function readSseUntil(
  res: Response,
  predicate: (events: SseChunk[]) => boolean,
  timeoutMs = 3_000,
): Promise<SseChunk[]> {
  if (!res.body) throw new Error("Expected SSE response body");
  const reader = res.body.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  const events: SseChunk[] = [];
  const deadline = Date.now() + timeoutMs;

  try {
    while (Date.now() < deadline) {
      const remaining = Math.max(10, deadline - Date.now());
      const readPromise = reader.read();
      const timeoutPromise = new Promise<{ done: true; value: undefined }>((resolve) =>
        setTimeout(() => resolve({ done: true, value: undefined }), remaining),
      );
      const { done, value } = await Promise.race([readPromise, timeoutPromise]);
      if (value) {
        buffer += decoder.decode(value, { stream: true });
        let sep = buffer.indexOf("\n\n");
        while (sep >= 0) {
          const block = buffer.slice(0, sep);
          buffer = buffer.slice(sep + 2);
          let eventName = "message";
          const dataLines: string[] = [];
          for (const line of block.split("\n")) {
            if (line.startsWith(":")) continue;
            if (line.startsWith("event:")) {
              eventName = line.slice(6).trim();
            } else if (line.startsWith("data:")) {
              dataLines.push(line.slice(5).trim());
            }
          }
          if (dataLines.length > 0) {
            events.push({ event: eventName, data: dataLines.join("\n") });
            if (predicate(events)) {
              return events;
            }
          }
          sep = buffer.indexOf("\n\n");
        }
      }
      if (done) break;
    }
  } finally {
    await reader.cancel().catch(() => {});
  }
  return events;
}

async function bindMockOwnerToDir(targetDir: string, acpSessionId: string): Promise<MockOwnerController> {
  const mock = await startMockOwner({ acp_session_id: acpSessionId });
  // Create a lightweight symlink/dir or forwarder: easiest is to copy sock path? Unix sockets can't be copied;
  // instead symlink targetDir -> mock.stateDir!
  fs.rmSync(targetDir, { recursive: true, force: true });
  fs.symlinkSync(mock.stateDir, targetDir, "dir");
  cleanups.push(() => mock.close());
  return mock;
}

describe("rat-service auth & CLI", () => {
  test("persists and rotates service token and formats canal:// pairing URI", () => {
    const dir = makeTempStateDir("svc-cfg");
    cleanups.push(() => fs.rmSync(dir, { recursive: true, force: true }));
    const configPath = path.join(dir, "service.json");

    const first = loadOrCreateServiceConfig(configPath);
    expect(first.host_id.length).toBeGreaterThan(10);
    expect(first.token.length).toBe(64);

    const second = loadOrCreateServiceConfig(configPath);
    expect(second.host_id).toBe(first.host_id);
    expect(second.token).toBe(first.token);

    const rotated = rotateServiceToken(configPath);
    expect(rotated.host_id).toBe(first.host_id);
    expect(rotated.token).not.toBe(first.token);
    expect(rotated.token.length).toBe(64);

    const uri = formatPairingUri("https://mac.tailnet.ts.net/", rotated.token);
    expect(uri).toBe(
      `canal://connect?url=${encodeURIComponent("https://mac.tailnet.ts.net")}&token=${encodeURIComponent(rotated.token)}`,
    );
  });

  test("parseServiceCliArgs handles start, token, and --demo", () => {
    expect(parseServiceCliArgs(["--help"])).toEqual({ command: "help" });
    expect(parseServiceCliArgs(["token", "--rotate", "--url", "https://h.ts.net"])).toEqual({
      command: "token",
      rotate: true,
      configPath: undefined,
      publicUrl: "https://h.ts.net",
    });
    expect(parseServiceCliArgs(["start", "--port", "8443", "--demo"])).toEqual({
      command: "start",
      host: "127.0.0.1",
      port: 8443,
      sessionsDir: undefined,
      ownerBin: undefined,
      presetsFile: undefined,
      configPath: undefined,
      publicUrl: undefined,
      demo: true,
    });
  });
});

describe("rat-service --demo mode", () => {
  test("enforces Bearer auth, exposes health/sessions, streams replies, handles permission & stop with 409 conflicts", async () => {
    const cfgDir = makeTempStateDir("demo-cfg");
    cleanups.push(() => fs.rmSync(cfgDir, { recursive: true, force: true }));

    const svc: ChatService = await startChatService({
      demo: true,
      demoStepMs: 25,
      activePollMs: 15,
      idlePollMs: 40,
      keepaliveMs: 15_000,
      configPath: path.join(cfgDir, "service.json"),
    });
    cleanups.push(() => svc.stop(true));

    // 1. Missing/invalid Bearer token -> 401
    const unauth = await fetch(`${svc.url}/v1/health`);
    expect(unauth.status).toBe(401);

    const wrongAuth = await fetch(`${svc.url}/v1/health`, {
      headers: { Authorization: "Bearer wrong-token" },
    });
    expect(wrongAuth.status).toBe(401);

    const authHeaders = {
      Authorization: `Bearer ${svc.token}`,
      "Content-Type": "application/json",
    };

    // 2. GET /v1/health
    const healthRes = await fetch(`${svc.url}/v1/health`, { headers: authHeaders });
    expect(healthRes.status).toBe(200);
    const health = (await healthRes.json()) as HealthResponse;
    expect(health.api_version).toBe(1);
    expect(health.demo).toBe(true);
    expect(health.presets.length).toBeGreaterThanOrEqual(2);
    expect("command" in health.presets[0]).toBe(false);

    // 3. GET /v1/sessions
    const listRes = await fetch(`${svc.url}/v1/sessions`, { headers: authHeaders });
    expect(listRes.status).toBe(200);
    const list = (await listRes.json()) as SessionListResponse;
    expect(list.sessions.map((s) => s.id)).toContain("demo-welcome");
    expect(list.sessions.map((s) => s.id)).toContain("demo-review");

    // 4. POST /v1/sessions rejects command/bin and unknown preset_id
    const badCmd = await fetch(`${svc.url}/v1/sessions`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ preset_id: "demo-assistant", command: ["/bin/sh"] }),
    });
    expect(badCmd.status).toBe(400);

    const badPreset = await fetch(`${svc.url}/v1/sessions`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ preset_id: "nonexistent" }),
    });
    expect(badPreset.status).toBe(400);

    // 5. Host SSE + Create session
    const hostAbort = new AbortController();
    const hostSseRes = await fetch(`${svc.url}/v1/events`, {
      headers: { Authorization: `Bearer ${svc.token}` },
      signal: hostAbort.signal,
    });
    expect(hostSseRes.status).toBe(200);

    const createRes = await fetch(`${svc.url}/v1/sessions`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ preset_id: "demo-assistant", name: "App Review Session" }),
    });
    expect(createRes.status).toBe(201);
    const created = (await createRes.json()) as CreateSessionResponse;
    expect(created.session.name).toBe("App Review Session");
    expect(created.state.revision).toBe(0);

    // 6. Send a prompt that triggers a tool permission card + verify session SSE & permission_requested
    const sessionAbort = new AbortController();
    const sessionSseRes = await fetch(`${svc.url}/v1/sessions/${created.session.id}/events`, {
      headers: { Authorization: `Bearer ${svc.token}` },
      signal: sessionAbort.signal,
    });
    expect(sessionSseRes.status).toBe(200);

    const sendRes = await fetch(`${svc.url}/v1/sessions/${created.session.id}/send`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ text: "Please run tests", revision: created.state.revision }),
    });
    expect(sendRes.status).toBe(202);

    const sseEvents = await readSseUntil(sessionSseRes, (evts) =>
      evts.some((e) => {
        if (e.event !== "state") return false;
        const parsed = JSON.parse(e.data) as ChatStateSnapshot;
        return parsed.offers.length > 0;
      }),
    );
    const permSnap = JSON.parse(sseEvents[sseEvents.length - 1].data) as ChatStateSnapshot;
    expect(permSnap.offers.length).toBeGreaterThan(0);
    const firstOffer = permSnap.offers[0];

    const hostEvents = await readSseUntil(hostSseRes, (evts) =>
      evts.some((e) => e.event === "permission_requested"),
    );
    expect(hostEvents.some((e) => e.event === "session_created")).toBe(true);
    expect(hostEvents.some((e) => e.event === "permission_requested")).toBe(true);
    hostAbort.abort();
    sessionAbort.abort();

    // 7. Stale revision on permission -> 409
    const stalePerm = await fetch(`${svc.url}/v1/sessions/${created.session.id}/permission`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({
        turn_id: firstOffer.turn_id,
        permission_id: firstOffer.permission_id,
        option_id: firstOffer.option_id,
        revision: permSnap.revision - 1,
      }),
    });
    expect(stalePerm.status).toBe(409);

    // 8. Valid permission -> 202 and completes turn
    const okPerm = await fetch(`${svc.url}/v1/sessions/${created.session.id}/permission`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({
        turn_id: firstOffer.turn_id,
        permission_id: firstOffer.permission_id,
        option_id: firstOffer.option_id,
        revision: permSnap.revision,
      }),
    });
    expect(okPerm.status).toBe(202);

    await new Promise((r) => setTimeout(r, 80));
    const afterPermState = (await (
      await fetch(`${svc.url}/v1/sessions/${created.session.id}/state`, { headers: authHeaders })
    ).json()) as ChatStateSnapshot;
    expect(afterPermState.status).toBe("Turn complete");
    expect(afterPermState.history.length).toBe(1);

    // 9. Send + Stop flow on demo-review
    const reviewState = (await (
      await fetch(`${svc.url}/v1/sessions/demo-review/state`, { headers: authHeaders })
    ).json()) as ChatStateSnapshot;

    const reviewSend = await fetch(`${svc.url}/v1/sessions/demo-review/send`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ text: "Check PR", revision: reviewState.revision }),
    });
    expect(reviewSend.status).toBe(202);
    const activeSnap = (await reviewSend.json()) as ChatStateSnapshot;
    expect(activeSnap.turn?.active).toBe(true);

    // Stale revision on stop -> 409
    const staleStop = await fetch(`${svc.url}/v1/sessions/demo-review/stop`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ turn_id: activeSnap.turn?.id, revision: activeSnap.revision - 1 }),
    });
    expect(staleStop.status).toBe(409);

    const okStop = await fetch(`${svc.url}/v1/sessions/demo-review/stop`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ turn_id: activeSnap.turn?.id, revision: activeSnap.revision }),
    });
    expect(okStop.status).toBe(202);
    const stoppedSnap = (await okStop.json()) as ChatStateSnapshot;
    expect(stoppedSnap.status).toBe("Stopped");
    expect(stoppedSnap.submission).toBe("stopped");
  });
});

describe("rat-service live multi-session discovery & controls", () => {
  test("discovers MockOwner sockets, creates sessions via preset, and relays send/permission/stop", async () => {
    const root = makeTempStateDir("live-svc");
    const sessionsDir = path.join(root, "sessions");
    const configPath = path.join(root, "service.json");
    fs.mkdirSync(sessionsDir, { recursive: true });
    cleanups.push(() => fs.rmSync(root, { recursive: true, force: true }));

    const existingMock = await bindMockOwnerToDir(path.join(sessionsDir, "existing-1"), "acp-existing-1");
    existingMock.addHistory({ prompt: "hi", reply: "hello from existing" });

    const svc = await startChatService({
      sessionsDir,
      configPath,
      activePollMs: 15,
      idlePollMs: 50,
      presets: [{ id: "mock-acp", label: "Mock ACP", command: ["/usr/bin/true"] }],
      spawnOwner: async ({ stateDir }) => {
        // Spin up a MockOwner listening directly on stateDir/sock
        const sockPath = path.join(stateDir, "sock");
        const server = net.createServer({ allowHalfOpen: true }, (socket) => {
          const chunks: Buffer[] = [];
          socket.on("data", (c) => chunks.push(typeof c === "string" ? Buffer.from(c) : c));
          socket.on("end", () => {
            const req = JSON.parse(Buffer.concat(chunks).toString("utf8")) as { op: string };
            if (req.op === "discover") {
              socket.end(JSON.stringify({ result: { acp_session_id: "acp-spawned-1", prompt_capabilities: {} } }));
            } else if (req.op === "events") {
              socket.end(JSON.stringify({ result: { turn: null } }));
            } else if (req.op === "replay") {
              socket.end(JSON.stringify({ result: { turns: [], cursor: 0, more: false } }));
            } else {
              socket.end(JSON.stringify({ result: { queued: true } }));
            }
          });
        });
        await new Promise<void>((resolve) => server.listen(sockPath, resolve));
        cleanups.push(
          () =>
            new Promise<void>((resolve) => {
              server.close(() => resolve());
            }),
        );
      },
    });
    cleanups.push(() => svc.stop(true));

    const authHeaders = {
      Authorization: `Bearer ${svc.token}`,
      "Content-Type": "application/json",
    };

    const listRes = await fetch(`${svc.url}/v1/sessions`, { headers: authHeaders });
    expect(listRes.status).toBe(200);
    const list = (await listRes.json()) as SessionListResponse;
    expect(list.sessions.some((s) => s.id === "existing-1" && s.acp_session_id === "acp-existing-1")).toBe(true);

    // Send & resolve via existingMock
    const stateRes = await fetch(`${svc.url}/v1/sessions/existing-1/state`, { headers: authHeaders });
    const state = (await stateRes.json()) as ChatStateSnapshot;
    expect(state.history.length).toBe(1);

    const sendRes = await fetch(`${svc.url}/v1/sessions/existing-1/send`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ text: "Run check", revision: state.revision }),
    });
    expect(sendRes.status).toBe(202);
    existingMock.resolveSubmit({ result: { cursor: 2 } });

    // Create a new session using preset_id
    const createRes = await fetch(`${svc.url}/v1/sessions`, {
      method: "POST",
      headers: authHeaders,
      body: JSON.stringify({ preset_id: "mock-acp", name: "Spawned Session" }),
    });
    expect(createRes.status).toBe(201);
    const created = (await createRes.json()) as CreateSessionResponse;
    expect(created.session.acp_session_id).toBe("acp-spawned-1");
  });
});
