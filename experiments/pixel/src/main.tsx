import { readFileSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { Box, Text, createRoot, setBinding } from "@zenbu-labs/pixel/core";
import type { NativeBinding } from "@zenbu-labs/pixel/core";

type Turn = { id: number; role: "user" | "assistant"; text: string };
type Snapshot = { schema: "rat.transcript.v1"; thread: string; turns: Turn[] };

function readSnapshot(): Snapshot {
  const input = JSON.parse(readFileSync(new URL("../fixtures/conversation.json", import.meta.url), "utf8"));
  if (input?.schema !== "rat.transcript.v1" || typeof input.thread !== "string" || !Array.isArray(input.turns)
      || input.turns.some((turn: Partial<Turn> | null) =>
        !turn || !Number.isInteger(turn.id) || (turn.role !== "user" && turn.role !== "assistant")
        || typeof turn.text !== "string")) {
    throw new Error("Expected a rat.transcript.v1 snapshot.");
  }
  return input;
}

function Timeline({ snapshot }: { snapshot: Snapshot }) {
  return (
    <Box style={{ width: "100%", height: "100%", flexDirection: "column", background: "#191d23", padding: 20, gap: 13 }}>
      <Box style={{ flexDirection: "column", gap: 4, flexShrink: 0 }}>
        <Text style={{ color: "#f4f0e8", fontSize: 23, fontWeight: "bold" }}>Rat</Text>
        <Text style={{ color: "#9ca8b9", fontSize: 12 }}>Synthetic conversation</Text>
      </Box>
      <Box style={{ flexDirection: "column", gap: 10, flexGrow: 1, flexShrink: 1, overflow: "scroll" }}>
        {snapshot.turns.map((turn) => (
          <Box key={turn.id} style={{ flexDirection: "column", flexShrink: 0, gap: 5, padding: 11,
                                     background: turn.role === "user" ? "#27364a" : "#22272f", cornerRadius: 8 }}>
            <Text style={{ color: "#a8caf4", fontSize: 12, fontWeight: "bold" }}>
              {turn.role === "user" ? "You" : "Codex"}
            </Text>
            <Text style={{ color: "#f4f0e8", fontSize: 14, wrap: true }}>{turn.text}</Text>
          </Box>
        ))}
      </Box>
      <Text style={{ color: "#a8b2c1", fontSize: 12, flexShrink: 0 }}>Ctrl+C to close</Text>
    </Box>
  );
}

const snapshot = readSnapshot();
if (!process.stdin.isTTY || !process.stdout.isTTY) throw new Error("Open the Pixel preview in a terminal pane.");

const require = createRequire(import.meta.url);
const pixelPath = require.resolve("@zenbu-labs/pixel/package.json");
const pixelRequire = createRequire(pixelPath);
const nativeName = "@zenbu-labs/pixel-native-" + process.platform + "-" + process.arch + "/pixel.node";
const binding: NativeBinding = pixelRequire(nativeName);
setBinding(binding);
const engine = new binding.PixelEngine("/dev/tty", undefined, process.env as Record<string, string>);
const root = createRoot({
  engine,
  onKey(event) {
    if (event.kind === "press" && event.mods.ctrl && event.key === "c") stop(0);
  },
  onEngineExit(error) {
    if (error) console.error(error);
    stop(error ? 1 : 0);
  },
});
let stopping = false;
let probe: ReturnType<typeof setInterval> | undefined;
function stop(code: number) {
  if (stopping) return;
  stopping = true;
  clearInterval(probe);
  root.stop();
  process.exitCode = code;
}
process.once("SIGINT", () => stop(0));
process.once("SIGTERM", () => stop(0));
root.render(<Timeline snapshot={snapshot} />);

const evidence = process.env.RAT_PIXEL_PROOF;
if (evidence) {
  const deadline = Date.now() + 12_000;
  probe = setInterval(() => {
    const frames = root.framesPresented();
    if (!frames && Date.now() < deadline) return;
    const renderer = root.info.renderer ?? null;
    writeFileSync(evidence, JSON.stringify({ renderer, frames }) + "\n", { mode: 0o600 });
    stop(renderer === "kitty" && frames > 0 ? 0 : 1);
  }, 250);
}
