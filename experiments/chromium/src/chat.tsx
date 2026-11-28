import { memo, useEffect, useLayoutEffect, useRef, useState, useTransition } from "react";
import type { FormEvent } from "react";
import { createRoot } from "react-dom/client";
import { Streamdown } from "streamdown";
import "./chat.css";

interface Turn {
  id: number;
  role: "user" | "assistant";
  text: string;
}

interface Snapshot {
  schema: "rat.transcript.v1";
  thread: string;
  turns: Turn[];
}

declare global {
  interface Window { ratInitialSnapshot?: Promise<Response | undefined> }
}

const HISTORY_BATCH = 24;
const token = window.location.hash.slice(1);
const auth = { Authorization: "Bearer " + token };

function isSnapshot(value: unknown): value is Snapshot {
  if (!value || typeof value !== "object") return false;
  const snapshot = value as Partial<Snapshot>;
  return snapshot.schema === "rat.transcript.v1" && typeof snapshot.thread === "string"
    && Array.isArray(snapshot.turns) && snapshot.turns.every(turn => turn
      && Number.isInteger(turn.id) && typeof turn.text === "string"
      && (turn.role === "user" || turn.role === "assistant"));
}

const Message = memo(function Message({ role, text }: Turn) {
  return (
    <article className={role}>
      <h2>{role === "user" ? "You" : "Codex"}</h2>
      {role === "assistant" ? (
        <Streamdown mode="static" controls={{
          code: { copy: true, download: false }, image: false, table: false, mermaid: false,
        }} components={{
          a: ({ children }) => <span>{children}</span>,
          img: ({ alt }) => <span>{alt}</span>,
        }}>{text}</Streamdown>
      ) : <p className="prompt">{text}</p>}
    </article>
  );
});

function App() {
  const [snapshot, setSnapshot] = useState<Snapshot>();
  const [draft, setDraft] = useState("");
  const [loading, setLoading] = useState(true);
  const [visibleCount, setVisibleCount] = useState(HISTORY_BATCH);
  const [loadingHistory, startHistory] = useTransition();
  const [sending, setSending] = useState(false);
  const [status, setStatus] = useState("Loading conversation…");
  const [sendError, setSendError] = useState("");
  const timeline = useRef<HTMLElement>(null);
  const follow = useRef(true);
  const historyAnchor = useRef<{ row: HTMLElement; top: number; offset: number; visibleCount: number }>();
  const visibleTurns = snapshot?.turns.slice(-visibleCount) ?? [];
  const olderCount = (snapshot?.turns.length ?? 0) - visibleTurns.length;

  useEffect(() => {
    const controller = new AbortController();
    let retry: ReturnType<typeof setTimeout>;
    let last = "";
    let initial = window.ratInitialSnapshot;
    delete window.ratInitialSnapshot;
    async function refresh() {
      try {
        const bootstrap = initial;
        initial = undefined;
        const response = await bootstrap ?? await fetch("/messages", { headers: auth, signal: controller.signal });
        if (controller.signal.aborted) return;
        if (!response.ok) throw response.status;
        const next = await response.text();
        if (last !== next) {
          const value: unknown = JSON.parse(next);
          if (!isSnapshot(value)) throw new Error("Unsupported snapshot");
          setSnapshot(value);
          last = next;
        }
        setStatus("");
        setLoading(false);
      } catch (error) {
        if (controller.signal.aborted) return;
        setLoading(true);
        setStatus(error === 409 ? "Codex changed threads. Open a new Rat pane."
          : error === 403 ? "Open Rat again from Rex." : "Waiting for the local transcript…");
      } finally {
        if (!controller.signal.aborted) retry = setTimeout(refresh, 1000);
      }
    }
    if (token) void refresh();
    else setStatus("Open Rat from Rex.");
    return () => {
      controller.abort();
      clearTimeout(retry);
    };
  }, []);

  useLayoutEffect(() => {
    const node = timeline.current;
    if (!node) return;
    const anchor = historyAnchor.current;
    if (anchor && anchor.visibleCount !== visibleCount) {
      historyAnchor.current = undefined;
      if (anchor.row.isConnected) {
        const readerMovement = node.scrollTop - anchor.offset;
        node.scrollTop += anchor.row.getBoundingClientRect().top - anchor.top + readerMovement;
      }
    } else if (follow.current) {
      node.scrollTop = node.scrollHeight;
    }
  }, [snapshot, visibleCount]);

  function showEarlier() {
    if (loadingHistory) return;
    const node = timeline.current;
    const first = node?.querySelector("article");
    if (node && first) {
      historyAnchor.current = {
        row: first, top: first.getBoundingClientRect().top, offset: node.scrollTop, visibleCount,
      };
    }
    follow.current = false;
    startHistory(() => setVisibleCount(count => count + HISTORY_BATCH));
  }

  async function send(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (sending || loading || !draft.trim()) return;
    setSending(true);
    setSendError("");
    try {
      const response = await fetch("/send", {
        method: "POST",
        headers: { ...auth, "Content-Type": "application/json" },
        body: JSON.stringify({ text: draft }),
      });
      if (!response.ok) throw response.status;
      setDraft("");
    } catch (error) {
      setSendError(error === 400 ? "Use a shorter message without control characters."
        : "Check the Codex pane in Rex before retrying.");
    } finally {
      setSending(false);
    }
  }

  return (
    <>
      <header><h1>Rat</h1><span>Codex in Rex</span></header>
      <main ref={timeline} aria-label="Conversation" onScroll={({ currentTarget: node }) => {
        follow.current = node.scrollHeight - node.scrollTop - node.clientHeight < 48;
      }}>
        {olderCount > 0 && (
          <button className="history" type="button" onClick={showEarlier} disabled={loadingHistory}>
            {loadingHistory ? "Loading earlier messages…" : "Show earlier messages"}
          </button>
        )}
        {visibleTurns.map(turn => <Message key={turn.id} {...turn} />)}
      </main>
      <footer>
        <div role="status">{sendError || status}</div>
        <form onSubmit={send}>
          <textarea aria-label="Message Codex" placeholder="Message Codex" rows={2} value={draft}
            disabled={sending} onChange={event => setDraft(event.target.value)} />
          <button disabled={sending || loading || !draft.trim()}>Send</button>
        </form>
      </footer>
    </>
  );
}

createRoot(document.getElementById("root")!).render(<App />);
