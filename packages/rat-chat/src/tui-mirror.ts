import { spawn } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { createAssetResolver } from "./assets";
import type { ReplayTurn } from "./owner";
import type { BridgeServer, ChatStateSnapshot } from "./server";
import { stateSignature } from "./session-controller";

const CSP_HEADER =
  "default-src 'self'; img-src 'self' data:; font-src 'self' data:; style-src 'self' 'unsafe-inline'; connect-src 'self'";

export const AGENT_TO_ATUIN_HARNESS: Record<string, string> = {
  agy: "antigravity",
  claude: "claude-code",
  codex: "codex",
  opencode: "opencode",
  pi: "pi",
  copilot: "copilot",
  kiro: "kiro",
  vibe: "vibe",
};

export interface AtuinThreadSummary {
  atuin_id: string;
  session_id?: string;
  harness: string;
  cwd?: string;
  title?: string;
  preview?: string;
  updated_at?: string;
  message_count?: number;
}

export interface AtuinContentBlock {
  type?: string;
  text?: string;
  name?: string;
  [key: string]: unknown;
}

export interface AtuinMessage {
  id?: string;
  role?: string;
  timestamp?: string;
  content?: AtuinContentBlock[] | string;
  stop_reason?: string;
  [key: string]: unknown;
}

export interface AtuinThreadDetail {
  session?: AtuinThreadSummary;
  messages?: AtuinMessage[];
}

export interface MirrorTranscript {
  threadId: string | null;
  title: string;
  harness: string;
  messages: AtuinMessage[];
}

export interface MirrorTransport {
  paste(text: string): Promise<void>;
  pressEnter(): Promise<void>;
  sendInterrupt(): Promise<void>;
  focusTarget(): Promise<void>;
  readTranscript(): Promise<MirrorTranscript | null>;
}

function buildMirrorPath(existingPath = process.env.PATH ?? ""): string {
  const home = os.homedir();
  const extraDirs = [
    path.join(home, ".local", "bin"),
    path.join(home, ".bun", "bin"),
    path.join(home, ".cargo", "bin"),
    path.join(home, ".opencode", "bin"),
    path.join(home, ".local", "share", "mise", "shims"),
    "/opt/homebrew/bin",
    "/usr/local/bin",
  ];
  const seen = new Set<string>();
  const dirs: string[] = [];
  for (const dir of [...existingPath.split(path.delimiter), ...extraDirs]) {
    if (dir && !seen.has(dir)) {
      seen.add(dir);
      dirs.push(dir);
    }
  }
  return dirs.join(path.delimiter);
}

function resolveBinary(name: string, macAppFallbacks: string[] = []): string {
  const pathEnv = buildMirrorPath();
  for (const dir of pathEnv.split(path.delimiter)) {
    if (!dir) continue;
    const candidate = path.join(dir, name);
    try {
      if (fs.statSync(candidate).isFile()) {
        fs.accessSync(candidate, fs.constants.X_OK);
        return candidate;
      }
    } catch {
      // keep looking
    }
  }
  for (const candidate of macAppFallbacks) {
    try {
      if (fs.statSync(candidate).isFile()) {
        fs.accessSync(candidate, fs.constants.X_OK);
        return candidate;
      }
    } catch {
      // keep looking
    }
  }
  return name;
}

function runProcess(
  bin: string,
  args: string[],
  stdinData?: string,
  timeoutMs = 5_000,
): Promise<string> {
  return new Promise((resolve, reject) => {
    const child = spawn(bin, args, {
      stdio: [stdinData !== undefined ? "pipe" : "ignore", "pipe", "pipe"],
      env: {
        ...process.env,
        PATH: buildMirrorPath(),
      },
    });
    let stdout = "";
    let stderr = "";
    let settled = false;
    const timer = setTimeout(() => {
      if (settled) return;
      settled = true;
      child.kill("SIGTERM");
      reject(new Error(`${path.basename(bin)} timed out after ${timeoutMs}ms`));
    }, timeoutMs);

    child.stdout?.on("data", (chunk: Buffer) => {
      stdout += chunk.toString("utf8");
    });
    child.stderr?.on("data", (chunk: Buffer) => {
      stderr += chunk.toString("utf8");
    });
    child.on("error", (err) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      reject(err);
    });
    child.on("close", (code) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      if (code !== 0) {
        reject(new Error(`${path.basename(bin)} ${args[0] ?? ""} failed (${code}): ${stderr.trim()}`));
        return;
      }
      resolve(stdout);
    });
    if (stdinData !== undefined && child.stdin) {
      child.stdin.write(stdinData);
      child.stdin.end();
    }
  });
}

export interface RexAtuinMirrorOptions {
  sessionId: string;
  blockId: string;
  agent?: string;
  cwd?: string;
  threadId?: string;
}

export class RexAtuinMirrorTransport implements MirrorTransport {
  private readonly sessionId: string;
  private readonly blockId: string;
  private readonly harness?: string;
  private readonly cwd?: string;
  private pinnedThreadId: string | null;

  constructor(options: RexAtuinMirrorOptions) {
    this.sessionId = options.sessionId;
    this.blockId = options.blockId;
    const normalizedAgent = options.agent?.toLowerCase();
    this.harness = normalizedAgent ? AGENT_TO_ATUIN_HARNESS[normalizedAgent] ?? normalizedAgent : undefined;
    this.cwd = options.cwd ? path.resolve(options.cwd) : undefined;
    this.pinnedThreadId = options.threadId ?? null;
  }

  private rexBin(): string {
    const home = os.homedir();
    const fallbacks =
      process.platform === "darwin"
        ? [
            path.join(
              home,
              "Library",
              "Application Support",
              "com.superlogical.rex",
              "RexServer",
              "Versions",
              "Current",
              "Rex Server.app",
              "Contents",
              "MacOS",
              "rex",
            ),
          ]
        : [];
    return resolveBinary("rex", fallbacks);
  }

  private atuinBin(): string {
    return resolveBinary("atuin");
  }

  public async paste(text: string): Promise<void> {
    const body = JSON.stringify({
      session_id: this.sessionId,
      block_id: this.blockId,
      event: { type: "paste", payload: { text } },
    });
    await runProcess(this.rexBin(), ["api", "call", "--session", this.sessionId, "block.event", "-"], body);
  }

  public async pressEnter(): Promise<void> {
    await runProcess(this.rexBin(), ["send-key", "-s", this.sessionId, "-b", this.blockId, "enter"]);
  }

  public async sendInterrupt(): Promise<void> {
    await runProcess(this.rexBin(), ["send-key", "-s", this.sessionId, "-b", this.blockId, "ctrl+c"]);
  }

  public async focusTarget(): Promise<void> {
    const body = JSON.stringify({
      session_id: this.sessionId,
      block_id: this.blockId,
    });
    await runProcess(
      this.rexBin(),
      ["api", "call", "--session", this.sessionId, "session.focus_block", "-"],
      body,
    );
  }

  private pickBestThread(rows: AtuinThreadSummary[]): AtuinThreadSummary | null {
    if (!Array.isArray(rows) || rows.length === 0) return null;
    const targetHarness = this.harness;
    const targetCwd = this.cwd;

    if (targetHarness && targetCwd) {
      const exact = rows.find((r) => r.harness === targetHarness && r.cwd === targetCwd);
      if (exact) return exact;
      const prefix = rows.find(
        (r) =>
          r.harness === targetHarness &&
          typeof r.cwd === "string" &&
          (r.cwd.startsWith(targetCwd + "/") || targetCwd.startsWith(r.cwd + "/")),
      );
      if (prefix) return prefix;
    }
    if (targetHarness) {
      const byHarness = rows.find((r) => r.harness === targetHarness);
      if (byHarness) return byHarness;
    }
    if (targetCwd) {
      const byCwd = rows.find((r) => r.cwd === targetCwd);
      if (byCwd) return byCwd;
    }
    return rows[0] ?? null;
  }

  public async readTranscript(): Promise<MirrorTranscript | null> {
    const atuin = this.atuinBin();
    try {
      if (!this.pinnedThreadId) {
        const listRaw = await runProcess(atuin, [
          "threads",
          "list",
          "--this-host",
          "--exclude-subagents",
          "--limit",
          "50",
          "--style",
          "json",
        ]);
        const rows = JSON.parse(listRaw) as unknown;
        if (!Array.isArray(rows)) return null;
        const best = this.pickBestThread(rows as AtuinThreadSummary[]);
        if (!best?.atuin_id) return null;
        this.pinnedThreadId = best.atuin_id;
      }

      const showRaw = await runProcess(atuin, [
        "threads",
        "show",
        this.pinnedThreadId,
        "--style",
        "json",
      ]);
      const detail = JSON.parse(showRaw) as AtuinThreadDetail;
      const messages = Array.isArray(detail.messages) ? detail.messages : [];
      return {
        threadId: this.pinnedThreadId,
        title: detail.session?.title ?? this.pinnedThreadId,
        harness: detail.session?.harness ?? this.harness ?? "tui",
        messages,
      };
    } catch {
      return null;
    }
  }
}

export function extractAtuinMessageText(msg: AtuinMessage): string {
  if (typeof msg.content === "string") {
    return msg.content.trim();
  }
  if (!Array.isArray(msg.content)) {
    return "";
  }
  const textParts: string[] = [];
  const toolNotes: string[] = [];
  for (const blk of msg.content) {
    if (!blk || typeof blk !== "object") continue;
    if ((blk.type === "text" || blk.type === "summary") && typeof blk.text === "string" && blk.text.trim()) {
      textParts.push(blk.text.trim());
    } else if (blk.type === "tool_call" && typeof blk.name === "string" && blk.name.trim()) {
      toolNotes.push(`> Tool: \`${blk.name.trim()}\``);
    }
  }
  if (textParts.length > 0) {
    return textParts.join("\n\n");
  }
  return toolNotes.join("\n");
}

export function convertAtuinMessagesToHistory(messages: AtuinMessage[]): {
  history: ReplayTurn[];
  trailingUserPrompt: string | null;
} {
  const history: ReplayTurn[] = [];
  let currentPrompt: string | null = null;
  let replyChunks: string[] = [];

  const flushTurn = () => {
    if (currentPrompt !== null) {
      history.push({
        prompt: currentPrompt,
        reply: replyChunks.join("\n\n"),
      });
      currentPrompt = null;
      replyChunks = [];
    }
  };

  for (const msg of messages) {
    if (!msg || typeof msg !== "object") continue;
    const role = msg.role;
    if (role === "attachment" || role === "system" || role === "ai-title" || role === "tool") {
      continue;
    }
    const text = extractAtuinMessageText(msg);
    if (!text) continue;

    if (role === "user") {
      flushTurn();
      currentPrompt = text;
    } else if (role === "assistant" || role === "away_summary") {
      if (currentPrompt === null) {
        currentPrompt = "(session)";
      }
      replyChunks.push(text);
    }
  }

  if (currentPrompt !== null && replyChunks.length === 0) {
    return { history, trailingUserPrompt: currentPrompt };
  }
  flushTurn();
  return { history, trailingUserPrompt: null };
}

export function sanitizeMirrorText(text: string): string {
  let clean = "";
  for (const ch of text.replaceAll("\r\n", "\n").replaceAll("\r", "\n")) {
    const code = ch.codePointAt(0)!;
    const isC0 = code < 0x20 && ch !== "\n" && ch !== "\t";
    const isDelOrC1 = code === 0x7f || (code >= 0x80 && code <= 0x9f);
    if (!isC0 && !isDelOrC1) {
      clean += ch;
    }
  }
  return clean.replace(/[ \t\n]+$/, "");
}

function securityHeaders(extra: Record<string, string> = {}): Record<string, string> {
  return {
    "Cache-Control": "no-store",
    "Content-Security-Policy": CSP_HEADER,
    "Referrer-Policy": "no-referrer",
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    ...extra,
  };
}

function jsonResponse(
  status: number,
  body: unknown,
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: securityHeaders({
      "Content-Type": "application/json; charset=utf-8",
      ...extraHeaders,
    }),
  });
}

function timingSafeEqualStr(a: string, b: string): boolean {
  const bufA = Buffer.from(a, "utf8");
  const bufB = Buffer.from(b, "utf8");
  if (bufA.length !== bufB.length) return false;
  return crypto.timingSafeEqual(bufA, bufB);
}

function parseCookies(header: string | null): Record<string, string> {
  const out: Record<string, string> = {};
  if (!header) return out;
  for (const part of header.split(";")) {
    const idx = part.indexOf("=");
    if (idx <= 0) continue;
    out[part.slice(0, idx).trim()] = part.slice(idx + 1).trim();
  }
  return out;
}

export interface MirrorBridgeOptions {
  transport: MirrorTransport;
  port?: number;
  token?: string;
  webDistDir?: string;
  activePollMs?: number;
  idlePollMs?: number;
  keepaliveMs?: number;
  enterDelayMs?: number;
}

export async function startMirrorBridgeServer(options: MirrorBridgeOptions): Promise<BridgeServer> {
  const transport = options.transport;
  const token = options.token ?? crypto.randomBytes(32).toString("hex");
  const resolveAsset = createAssetResolver(options.webDistDir);
  const activePollMs = options.activePollMs ?? 350;
  const idlePollMs = options.idlePollMs ?? 900;
  const keepaliveMs = options.keepaliveMs ?? 15_000;
  const enterDelayMs = options.enterDelayMs ?? 60;

  let sessionLabel = "Live TUI Mirror";
  let history: ReplayTurn[] = [];
  let pending: string | null = null;
  let status = "Mirrored to live TUI";
  let revision = 0;
  let submission: ChatStateSnapshot["submission"] = null;
  let localSentBaselineCount = -1;
  const listeners = new Set<() => void>();

  function notifyListeners(): void {
    for (const fn of listeners) {
      fn();
    }
  }

  function snapshot(): ChatStateSnapshot {
    return {
      session: sessionLabel,
      capabilities: {},
      status,
      blocked: false,
      history,
      pending,
      pending_files: 0,
      turn: null,
      offers: [],
      revision,
      submission,
    };
  }

  let syncInFlight: Promise<void> | null = null;
  async function syncFromTranscript(): Promise<void> {
    if (syncInFlight) return syncInFlight;
    syncInFlight = (async () => {
      try {
        const transcript = await transport.readTranscript();
        if (!transcript) return;
        sessionLabel = `${transcript.harness}: ${transcript.title}`;
        const converted = convertAtuinMessagesToHistory(transcript.messages);
        const changed =
          converted.history.length !== history.length ||
          converted.history[converted.history.length - 1]?.reply !== history[history.length - 1]?.reply;
        history = converted.history;

        if (converted.trailingUserPrompt !== null) {
          pending = converted.trailingUserPrompt;
          status = "Waiting for TUI reply…";
        } else if (pending !== null && localSentBaselineCount >= 0 && history.length > localSentBaselineCount) {
          pending = null;
          localSentBaselineCount = -1;
          submission = "complete";
          status = "Mirrored to live TUI";
        } else if (changed && pending === null) {
          status = "Mirrored to live TUI";
        }
        if (changed) {
          revision += 1;
        }
      } finally {
        syncInFlight = null;
      }
    })();
    return syncInFlight;
  }

  await syncFromTranscript().catch(() => {});

  function isApiAuthorized(
    req: Request,
    url: URL,
    allowQueryToken: boolean,
    allowCookie = false,
  ): { ok: true } | { ok: false; status: 401 | 403; error: string } {
    const headerToken = req.headers.get("x-rat-token");
    const panelHeader = req.headers.get("x-rat-panel");
    const queryToken = allowQueryToken ? url.searchParams.get("token") : null;
    const cookies = allowCookie ? parseCookies(req.headers.get("cookie")) : {};
    const cookieToken = cookies.rat_panel ?? null;

    if (allowQueryToken && queryToken !== null) {
      if (!timingSafeEqualStr(queryToken, token)) {
        return { ok: false, status: 401, error: "Invalid token." };
      }
      return { ok: true };
    }

    const effectiveToken = headerToken ?? (allowCookie ? cookieToken : null);
    if (!effectiveToken || !timingSafeEqualStr(effectiveToken, token)) {
      return { ok: false, status: 401, error: "Missing or invalid X-Rat-Token." };
    }
    if (allowCookie && !headerToken && !allowQueryToken && panelHeader !== "1") {
      return { ok: false, status: 403, error: "Missing X-Rat-Panel header." };
    }
    if (headerToken && panelHeader !== "1") {
      return { ok: false, status: 403, error: "Missing X-Rat-Panel header." };
    }
    return { ok: true };
  }

  const server = Bun.serve({
    hostname: "127.0.0.1",
    port: options.port ?? 0,
    idleTimeout: 255,
    async fetch(req) {
      const url = new URL(req.url);
      const pathname = url.pathname;

      if (pathname === "/api/state" && req.method === "GET") {
        const auth = isApiAuthorized(req, url, false, true);
        if (!auth.ok) return jsonResponse(auth.status, { error: auth.error });
        await syncFromTranscript().catch(() => {});
        return jsonResponse(200, snapshot());
      }

      if (pathname === "/api/events" && req.method === "GET") {
        const auth = isApiAuthorized(req, url, true, true);
        if (!auth.ok) return jsonResponse(auth.status, { error: auth.error });

        let closed = false;
        let pollTimer: ReturnType<typeof setTimeout> | null = null;
        let keepaliveTimer: ReturnType<typeof setInterval> | null = null;
        let wakeResolve: (() => void) | null = null;

        const cleanup = () => {
          if (closed) return;
          closed = true;
          if (pollTimer) clearTimeout(pollTimer);
          if (keepaliveTimer) clearInterval(keepaliveTimer);
          listeners.delete(onNotify);
          if (wakeResolve) {
            wakeResolve();
            wakeResolve = null;
          }
        };
        const onNotify = () => {
          if (wakeResolve) {
            wakeResolve();
            wakeResolve = null;
          }
        };
        listeners.add(onNotify);
        req.signal.addEventListener("abort", cleanup);

        const encoder = new TextEncoder();
        const stream = new ReadableStream<Uint8Array>({
          start(controller) {
            let lastSig = "";
            const pushSnapshot = () => {
              if (closed) return;
              const snap = snapshot();
              const sig = stateSignature(snap);
              if (sig !== lastSig) {
                lastSig = sig;
                controller.enqueue(encoder.encode(`data: ${JSON.stringify(snap)}\n\n`));
              }
            };

            keepaliveTimer = setInterval(() => {
              if (closed) return;
              try {
                controller.enqueue(encoder.encode(": keepalive\n\n"));
              } catch {
                cleanup();
              }
            }, keepaliveMs);

            const loop = async () => {
              while (!closed) {
                await syncFromTranscript().catch(() => {});
                pushSnapshot();
                if (closed) break;
                const delay = pending !== null ? activePollMs : idlePollMs;
                await new Promise<void>((resolve) => {
                  wakeResolve = resolve;
                  pollTimer = setTimeout(() => {
                    wakeResolve = null;
                    resolve();
                  }, delay);
                });
                if (pollTimer) {
                  clearTimeout(pollTimer);
                  pollTimer = null;
                }
              }
            };

            void loop().catch(() => {
              cleanup();
              try {
                controller.close();
              } catch {
                // ignore
              }
            });
          },
          cancel() {
            cleanup();
          },
        });

        return new Response(stream, {
          status: 200,
          headers: securityHeaders({
            "Content-Type": "text/event-stream; charset=utf-8",
            Connection: "keep-alive",
          }),
        });
      }

      if (pathname === "/api/send" && req.method === "POST") {
        const auth = isApiAuthorized(req, url, false, true);
        if (!auth.ok) return jsonResponse(auth.status, { error: auth.error });

        let payload: Record<string, unknown>;
        try {
          const parsed = (await req.json()) as unknown;
          if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
            return jsonResponse(400, { error: "Expected JSON object." });
          }
          payload = parsed as Record<string, unknown>;
        } catch {
          return jsonResponse(400, { error: "Invalid JSON body." });
        }

        if (typeof payload.revision !== "number" || !Number.isInteger(payload.revision) || payload.revision !== revision) {
          return jsonResponse(409, { error: "The view changed. Check the chat before trying again." });
        }
        if (typeof payload.text !== "string" || payload.text.includes("\0")) {
          return jsonResponse(400, { error: "Invalid message text." });
        }
        const clean = sanitizeMirrorText(payload.text);
        if (clean.trim().length === 0) {
          return jsonResponse(400, { error: "Enter a message." });
        }

        localSentBaselineCount = history.length;
        pending = clean;
        submission = null;
        status = "Sent to live TUI…";
        revision += 1;
        notifyListeners();

        void (async () => {
          try {
            await transport.paste(clean);
            if (enterDelayMs > 0) {
              await new Promise((r) => setTimeout(r, enterDelayMs));
            }
            await transport.pressEnter();
          } catch (err) {
            pending = null;
            localSentBaselineCount = -1;
            submission = "rejected";
            status = err instanceof Error ? err.message : "Failed to send to TUI";
            revision += 1;
          }
          notifyListeners();
        })();

        return jsonResponse(202, snapshot());
      }

      if (pathname === "/api/stop" && req.method === "POST") {
        const auth = isApiAuthorized(req, url, false, true);
        if (!auth.ok) return jsonResponse(auth.status, { error: auth.error });
        try {
          await transport.sendInterrupt();
          status = "Interrupt sent to live TUI";
          submission = "stopped";
          pending = null;
          revision += 1;
          notifyListeners();
          return jsonResponse(202, snapshot());
        } catch (err) {
          return jsonResponse(502, {
            error: err instanceof Error ? err.message : "Failed to interrupt TUI.",
          });
        }
      }

      if (pathname === "/api/focus" && req.method === "POST") {
        const auth = isApiAuthorized(req, url, false, true);
        if (!auth.ok) return jsonResponse(auth.status, { error: auth.error });
        try {
          await transport.focusTarget();
          return jsonResponse(200, { ok: true });
        } catch (err) {
          return jsonResponse(502, {
            error: err instanceof Error ? err.message : "Failed to focus TUI pane.",
          });
        }
      }

      if (pathname.startsWith("/api/")) {
        return jsonResponse(404, { error: "Not found." });
      }

      if (req.method !== "GET" && req.method !== "HEAD") {
        return new Response("Method Not Allowed", { status: 405, headers: securityHeaders() });
      }

      if (pathname === "/favicon.ico") {
        return new Response(null, { status: 204, headers: securityHeaders() });
      }

      if (pathname === "/") {
        const queryToken = url.searchParams.get("token");
        const headerToken = req.headers.get("x-rat-token");
        const cookies = parseCookies(req.headers.get("cookie"));
        const provided = queryToken ?? headerToken ?? cookies.rat_panel ?? null;
        if (!provided || !timingSafeEqualStr(provided, token)) {
          return new Response("Unauthorized", { status: 401, headers: securityHeaders() });
        }
        const asset = resolveAsset("/");
        if (!asset) {
          return new Response("Not Found", { status: 404, headers: securityHeaders() });
        }
        return new Response(req.method === "HEAD" ? null : (asset.body as BodyInit), {
          status: 200,
          headers: securityHeaders({
            "Content-Type": asset.mime,
            "Set-Cookie": `rat_panel=${token}; Path=/; HttpOnly; SameSite=Strict`,
          }),
        });
      }

      const asset = resolveAsset(pathname);
      if (!asset) {
        return new Response("Not Found", { status: 404, headers: securityHeaders() });
      }
      return new Response(req.method === "HEAD" ? null : (asset.body as BodyInit), {
        status: 200,
        headers: securityHeaders({ "Content-Type": asset.mime }),
      });
    },
  });

  const port = server.port ?? 0;
  const origin = `http://127.0.0.1:${port}`;
  return {
    port,
    token,
    url: `${origin}/?token=${token}`,
    origin,
    stop(closeActiveConnections = true) {
      for (const fn of listeners) {
        fn();
      }
      server.stop(closeActiveConnections);
    },
  };
}
