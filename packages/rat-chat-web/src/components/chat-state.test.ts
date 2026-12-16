import { describe, expect, it } from "bun:test";
import type { ChatState } from "../api/types";
import {
  canSendPrompt,
  canStopTurn,
  extractLiveTurnView,
  isTrustedClick,
  mapToolStatusToPartState,
  mergeChatState,
} from "./chat-state";

function makeState(overrides: Partial<ChatState> = {}): ChatState {
  return {
    session: "s-1",
    capabilities: { resourceLink: true, embeddedContext: true, image: true },
    status: "Ready",
    blocked: false,
    history: [],
    history_from: 0,
    pending: null,
    pending_files: 0,
    turn: null,
    offers: [],
    revision: 1,
    submission: null,
    ...overrides,
  };
}

describe("permission & UI state gating", () => {
  it("strictly requires event.isTrusted === true", () => {
    expect(isTrustedClick({ isTrusted: true })).toBe(true);
    expect(isTrustedClick({ isTrusted: false })).toBe(false);
    expect(isTrustedClick({})).toBe(false);
    expect(isTrustedClick(null)).toBe(false);
  });

  it("gates send and stop buttons correctly", () => {
    const idle = makeState();
    expect(
      canSendPrompt({
        state: idle,
        text: "hello",
        attachmentsCount: 0,
        writing: false,
        awaitingSend: false,
        readingAttachments: 0,
        uncertain: false,
      }),
    ).toBe(true);

    expect(
      canSendPrompt({
        state: idle,
        text: "   ",
        attachmentsCount: 0,
        writing: false,
        awaitingSend: false,
        readingAttachments: 0,
        uncertain: false,
      }),
    ).toBe(false);

    const active = makeState({
      turn: { id: "t-1", cursor: 1, active: true, events: [] },
    });
    expect(
      canSendPrompt({
        state: active,
        text: "hello",
        attachmentsCount: 0,
        writing: false,
        awaitingSend: false,
        readingAttachments: 0,
        uncertain: false,
      }),
    ).toBe(false);

    expect(canStopTurn({ state: active, writing: false, uncertain: false })).toBe(true);
    expect(canStopTurn({ state: active, writing: true, uncertain: false })).toBe(false);
    expect(
      canStopTurn({
        state: makeState({
          turn: { id: "t-1", cursor: 1, active: true, stopping: true, events: [] },
        }),
        writing: false,
        uncertain: false,
      }),
    ).toBe(false);
  });

  it("ignores stale revisions and reuses unchanged turn events when events === null", () => {
    const prev = makeState({
      revision: 5,
      turn: {
        id: "t-1",
        cursor: 2,
        active: true,
        events: [{ kind: "assistant_text", text: "partial" }],
      },
    });

    expect(mergeChatState(prev, makeState({ revision: 4 }), [])).toBeNull();

    const unchanged = mergeChatState(
      prev,
      makeState({
        revision: 6,
        turn: { id: "t-1", cursor: 2, active: true, events: null },
      }),
      [],
    );
    expect(unchanged?.state.turn?.events).toEqual([
      { kind: "assistant_text", text: "partial" },
    ]);
  });

  it("extracts thoughts, tools, and streaming assistant text from live turn events", () => {
    const view = extractLiveTurnView({
      id: "t-2",
      cursor: 3,
      active: true,
      events: [
        {
          kind: "rich_content",
          block: { source: "thought", content: { type: "text", text: "Thinking step" } },
        },
        {
          kind: "tool_call",
          tool_call_id: "tc-1",
          title: "Read file",
          status: "running",
        },
        {
          kind: "tool_call_update",
          tool_call_id: "tc-1",
          status: "completed",
        },
        { kind: "assistant_text", text: "Hello " },
        { kind: "assistant_text", text: "world" },
      ],
    });

    expect(view.thoughts).toEqual(["Thinking step"]);
    expect(view.assistantText).toBe("Hello world");
    expect(view.tools).toEqual([
      {
        tool_call_id: "tc-1",
        title: "Read file",
        status: "completed",
        content: undefined,
        rawInput: undefined,
        rawOutput: undefined,
      },
    ]);
    expect(mapToolStatusToPartState("completed")).toBe("output-available");
    expect(mapToolStatusToPartState("approval-requested")).toBe("approval-requested");
  });
});
