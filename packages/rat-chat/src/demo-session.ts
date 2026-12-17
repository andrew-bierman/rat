import type { ReplayTurn, TurnSnapshot } from "./owner";
import type { ChatStateSnapshot } from "./server";
import type { HostSseEvent, PresetConfig, SessionLocation, SessionSummary } from "./service-types";
import { buildOffers, extractPreview, type SessionActionResult, type SessionController } from "./session-controller";

export const DEMO_PRESETS: PresetConfig[] = [
  { id: "demo-assistant", label: "Demo Assistant", default_cwd: "/workspace/canal-ai", command: ["demo-assistant"] },
  { id: "demo-reviewer", label: "Code Review Agent", default_cwd: "/workspace/rex-chat", command: ["demo-reviewer"] },
];

export interface DemoSessionOptions {
  id: string;
  name: string;
  cwd?: string;
  acpSessionId?: string;
  history?: ReplayTurn[];
  stepMs?: number;
  hostLocation: SessionLocation;
  onHostEvent?: (event: HostSseEvent) => void;
}

export class DemoSessionController implements SessionController {
  public readonly id: string;
  public readonly name: string;
  public readonly cwd?: string;
  public readonly active = true;

  private readonly acpSessionId: string;
  private readonly stepMs: number;
  private readonly hostLocation: SessionLocation;
  private readonly onHostEvent?: (event: HostSseEvent) => void;

  private history: ReplayTurn[];
  private turn: TurnSnapshot | null = null;
  private status = "Ready";
  private blocked = false;
  private pending: string | null = null;
  private pendingFiles = 0;
  private revision = 0;
  private submission: ChatStateSnapshot["submission"] = null;
  private lastActivityAt = new Date().toISOString();
  private turnSeq = 0;
  private timers = new Set<ReturnType<typeof setTimeout>>();
  private listeners = new Set<() => void>();
  private lastSummaryKey = "";
  private activePromptText = "";
  private waitingForPermission = false;

  constructor(options: DemoSessionOptions) {
    this.id = options.id;
    this.name = options.name;
    this.cwd = options.cwd;
    this.acpSessionId = options.acpSessionId ?? `acp-${options.id}`;
    this.history = options.history ? [...options.history] : [];
    this.stepMs = options.stepMs ?? 40;
    this.hostLocation = options.hostLocation;
    this.onHostEvent = options.onHostEvent;
  }

  private touch(): void {
    this.lastActivityAt = new Date().toISOString();
  }

  private clearTimers(): void {
    for (const t of this.timers) {
      clearTimeout(t);
    }
    this.timers.clear();
  }

  private schedule(ms: number, fn: () => void): void {
    const t = setTimeout(() => {
      this.timers.delete(t);
      fn();
    }, ms);
    this.timers.add(t);
  }

  private notify(): void {
    for (const fn of this.listeners) {
      fn();
    }
    if (!this.onHostEvent) return;
    const summary = this.summary(this.hostLocation);
    const key = `${summary.status}|${summary.blocked}|${summary.pending_permissions}|${summary.preview}|${summary.active}`;
    if (key !== this.lastSummaryKey) {
      this.lastSummaryKey = key;
      this.onHostEvent({ type: "session_updated", session: summary });
    }
  }

  public async sync(): Promise<void> {
    // Deterministic in-memory demo state needs no external sync.
  }

  public snapshot(): ChatStateSnapshot {
    return {
      session: this.acpSessionId,
      capabilities: { image: true, embeddedContext: true },
      status: this.status,
      blocked: this.blocked,
      history: this.history,
      pending: this.pending,
      pending_files: this.pending !== null ? this.pendingFiles : 0,
      turn: this.turn,
      offers: buildOffers(this.turn),
      revision: this.revision,
      submission: this.submission,
    };
  }

  public summary(location: SessionLocation): SessionSummary {
    return {
      id: this.id,
      name: this.name,
      ...(this.cwd ? { cwd: this.cwd } : {}),
      acp_session_id: this.acpSessionId,
      status: this.status,
      blocked: this.blocked,
      pending_permissions: this.turn && this.turn.active && !this.turn.stopping ? (this.turn.permissions?.length ?? 0) : 0,
      last_activity_at: this.lastActivityAt,
      preview: extractPreview(this.history, this.turn, this.pending),
      active: true,
      location: {
        endpoint: location.endpoint,
        host_id: location.host_id,
        session_id: "demo-rex-session",
        block_id: `demo-block-${this.id}`,
      },
    };
  }

  public async send(payload: Record<string, unknown>): Promise<SessionActionResult> {
    if (
      payload.revision !== undefined &&
      (typeof payload.revision !== "number" || !Number.isInteger(payload.revision) || payload.revision !== this.revision)
    ) {
      return { status: 409, body: { error: "The view changed. Check the chat before trying again." } };
    }

    const text = payload.text;
    const attachments = payload.attachments;
    if (typeof text !== "string" || text.includes("\0")) {
      return { status: 400, body: { error: "Invalid message text." } };
    }
    if (attachments !== undefined && !Array.isArray(attachments)) {
      return { status: 400, body: { error: "Attachments must be an array." } };
    }
    const attachmentList = attachments ?? [];
    if (attachmentList.length > 8) {
      return { status: 400, body: { error: "Attach at most 8 items." } };
    }
    for (const item of attachmentList) {
      if (!item || typeof item !== "object" || Array.isArray(item)) {
        return { status: 400, body: { error: "Invalid attachment item." } };
      }
    }
    if (text.trim().length === 0 && attachmentList.length === 0) {
      return { status: 400, body: { error: "Enter a message or attach a file." } };
    }

    if (this.blocked || this.pending !== null || (this.turn && this.turn.active)) {
      return { status: 409, body: { error: "The owner is busy or the previous send is unconfirmed." } };
    }

    this.turnSeq += 1;
    const turnId = `demo-turn-${this.turnSeq}`;
    this.activePromptText = text;
    this.waitingForPermission = false;
    this.pending = null;
    this.pendingFiles = 0;
    this.submission = null;
    this.status = "Streaming…";
    this.turn = {
      id: turnId,
      active: true,
      stopping: false,
      stop_reason: null,
      error: null,
      cursor: 0,
      dropped: false,
      events: [
        {
          kind: "assistant_text",
          text: "Analyzing request in demo workspace…\n\n",
        },
      ],
      permissions: [],
    };
    this.revision += 1;
    this.touch();
    this.notify();

    const needsPermission = /\b(permission|tool|run|test|edit|approve)\b/i.test(text) || this.id === "demo-review";

    this.schedule(this.stepMs, () => {
      if (!this.turn || this.turn.id !== turnId || !this.turn.active || this.turn.stopping) return;
      if (needsPermission) {
        this.waitingForPermission = true;
        this.status = "Waiting for permission";
        this.turn = {
          ...this.turn,
          cursor: this.turn.cursor + 1,
          events: [
            ...this.turn.events,
            {
              kind: "tool_call",
              tool_call_id: `tc-${turnId}-1`,
              title: "Run tests: bun test",
              status: "pending",
            },
          ],
          permissions: [
            {
              permission_id: 1,
              tool_call: { title: "Run tests: bun test" },
              options: [
                { optionId: "allow_once", name: "Allow once", kind: "allow_once" },
                { optionId: "allow_always", name: "Always allow", kind: "allow_always" },
                { optionId: "reject_once", name: "Reject once", kind: "reject_once" },
              ],
            },
          ],
        };
        this.revision += 1;
        this.touch();
        this.notify();
        if (this.onHostEvent) {
          this.onHostEvent({
            type: "permission_requested",
            session: this.summary(this.hostLocation),
            permission: {
              turn_id: turnId,
              permission_id: 1,
              title: "Run tests: bun test",
            },
          });
        }
        return;
      }

      const reply =
        `Analyzing request in demo workspace…\n\n` +
        `Demo response to: \`${this.activePromptText.trim()}\`\n\n` +
        `Everything is healthy and ready for the next turn.`;
      this.turn = {
        ...this.turn,
        cursor: this.turn.cursor + 1,
        events: [{ kind: "assistant_text", text: reply }],
      };
      this.revision += 1;
      this.touch();
      this.notify();

      this.schedule(this.stepMs, () => {
        if (!this.turn || this.turn.id !== turnId || !this.turn.active || this.turn.stopping) return;
        this.history = [...this.history, { prompt: this.activePromptText, reply }];
        this.turn = {
          ...this.turn,
          active: false,
          stop_reason: "end_turn",
          cursor: this.turn.cursor + 1,
        };
        this.submission = "complete";
        this.status = "Turn complete";
        this.revision += 1;
        this.touch();
        this.notify();
      });
    });

    return { status: 202, body: this.snapshot() };
  }

  public async permission(payload: Record<string, unknown>): Promise<SessionActionResult> {
    if (typeof payload.revision !== "number" || !Number.isInteger(payload.revision) || payload.revision !== this.revision) {
      return { status: 409, body: { error: "The view changed. Check the chat before trying again." } };
    }
    const turnId = payload.turn_id;
    const permissionId = payload.permission_id;
    const optionId = payload.option_id;
    if (
      typeof turnId !== "string" ||
      typeof permissionId !== "number" ||
      !Number.isInteger(permissionId) ||
      typeof optionId !== "string"
    ) {
      return { status: 400, body: { error: "Invalid permission payload." } };
    }
    if (!this.turn || !this.turn.active || this.turn.stopping || this.turn.id !== turnId) {
      return { status: 409, body: { error: "That turn is no longer active." } };
    }
    const offers = buildOffers(this.turn);
    const valid = offers.find(
      (o) => o.turn_id === turnId && o.permission_id === permissionId && o.option_id === optionId,
    );
    if (!valid) {
      return { status: 409, body: { error: "That permission option is no longer offered." } };
    }

    this.waitingForPermission = false;
    this.status = "Permission response queued";
    const approved = optionId.startsWith("allow");
    const outcomeText = approved
      ? "Tool approved (`bun test`): 42 passed, 0 failed."
      : "Tool execution was rejected by the user.";
    const fullReply =
      `Analyzing request in demo workspace…\n\n` +
      `${outcomeText}\n\nDemo turn complete.`;

    this.turn = {
      ...this.turn,
      cursor: this.turn.cursor + 1,
      permissions: [],
      events: [
        { kind: "assistant_text", text: "Analyzing request in demo workspace…\n\n" },
        {
          kind: "tool_call_update",
          tool_call_id: `tc-${turnId}-1`,
          title: "Run tests: bun test",
          status: approved ? "completed" : "rejected",
        },
        { kind: "assistant_text", text: `${outcomeText}\n\nDemo turn complete.` },
      ],
    };
    this.revision += 1;
    this.touch();
    this.notify();

    this.schedule(this.stepMs, () => {
      if (!this.turn || this.turn.id !== turnId || !this.turn.active || this.turn.stopping) return;
      this.history = [...this.history, { prompt: this.activePromptText, reply: fullReply }];
      this.turn = {
        ...this.turn,
        active: false,
        stop_reason: "end_turn",
        cursor: this.turn.cursor + 1,
      };
      this.submission = "complete";
      this.status = "Turn complete";
      this.revision += 1;
      this.touch();
      this.notify();
    });

    return { status: 202, body: this.snapshot() };
  }

  public async stop(payload: Record<string, unknown>): Promise<SessionActionResult> {
    if (typeof payload.revision !== "number" || !Number.isInteger(payload.revision) || payload.revision !== this.revision) {
      return { status: 409, body: { error: "The view changed. Check the chat before trying again." } };
    }
    const turnId = payload.turn_id;
    if (typeof turnId !== "string" || !turnId) {
      return { status: 400, body: { error: "Invalid turn_id." } };
    }
    if (!this.turn || !this.turn.active || this.turn.stopping || this.turn.id !== turnId) {
      return { status: 409, body: { error: "That turn is no longer active." } };
    }

    this.clearTimers();
    this.waitingForPermission = false;
    this.turn = {
      ...this.turn,
      active: false,
      stopping: false,
      stop_reason: "cancelled",
      permissions: [],
      cursor: this.turn.cursor + 1,
    };
    this.submission = "stopped";
    this.status = "Stopped";
    this.revision += 1;
    this.touch();
    this.notify();
    return { status: 202, body: this.snapshot() };
  }

  public subscribe(fn: () => void): () => void {
    this.listeners.add(fn);
    return () => {
      this.listeners.delete(fn);
    };
  }

  public dispose(): void {
    this.clearTimers();
    this.listeners.clear();
  }
}

export function createDemoSessions(
  hostLocation: SessionLocation,
  stepMs = 40,
  onHostEvent?: (event: HostSseEvent) => void,
): DemoSessionController[] {
  return [
    new DemoSessionController({
      id: "demo-welcome",
      name: "Welcome to Canal AI",
      cwd: "/workspace/canal-ai",
      stepMs,
      hostLocation,
      onHostEvent,
      history: [
        {
          prompt: "Summarize what this Rex Chat host service provides.",
          reply:
            "This host exposes the **v1 multi-session HTTP + SSE API** over Tailscale Serve / HTTPS:\n\n" +
            "- `GET /v1/health` for host & preset discovery\n" +
            "- `GET /v1/sessions` & `GET /v1/events` for live session lists\n" +
            "- Per-session `state`, `events`, `send`, `permission`, and `stop` with optimistic `revision` concurrency.",
        },
        {
          prompt: "Show a quick Swift health check snippet.",
          reply:
            "```swift\n" +
            "var req = URLRequest(url: baseURL.appendingPathComponent(\"/v1/health\"))\n" +
            "req.setValue(\"Bearer \\(token)\", forHTTPHeaderField: \"Authorization\")\n" +
            "```",
        },
      ],
    }),
    new DemoSessionController({
      id: "demo-review",
      name: "PR Review & Tool Permissions",
      cwd: "/workspace/rex-chat",
      stepMs,
      hostLocation,
      onHostEvent,
      history: [
        {
          prompt: "Send any message here to trigger a synthetic tool permission card.",
          reply: "Ready! Send a prompt to test streaming, **Allow / Reject** permission cards, and **Stop**.",
        },
      ],
    }),
  ];
}
