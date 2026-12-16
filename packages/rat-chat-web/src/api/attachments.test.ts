import { describe, expect, it } from "bun:test";
import {
  canAddAttachment,
  estimatePayloadBytes,
  imageDimensions,
  MAX_ATTACHMENTS,
  MAX_TOTAL_ATTACHMENT_BYTES,
} from "./attachments";

describe("attachment limits and image validation", () => {
  it("enforces at most 8 attachments", () => {
    const eightItems = Array.from({ length: MAX_ATTACHMENTS }, () => ({
      sizeBytes: 100,
    }));
    const res = canAddAttachment(eightItems, 100);
    expect(res.ok).toBe(false);
    if (!res.ok) {
      expect(res.reason).toContain("8");
    }
  });

  it("enforces the 2 MiB total attachment byte limit", () => {
    const existing = [{ sizeBytes: MAX_TOTAL_ATTACHMENT_BYTES - 512 }];
    expect(canAddAttachment(existing, 512).ok).toBe(true);
    const over = canAddAttachment(existing, 513);
    expect(over.ok).toBe(false);
    if (!over.ok) {
      expect(over.reason).toContain("2 MiB");
    }
  });

  it("estimates payload byte sizes accurately", () => {
    expect(estimatePayloadBytes({ type: "reference", path: "src/app.ts" })).toBe(10);
    expect(
      estimatePayloadBytes({ type: "text", name: "a.txt", text: "hello" }),
    ).toBe(5);
    expect(
      estimatePayloadBytes({ type: "image", mimeType: "image/png", data: "AAAA" }),
    ).toBe(3);
  });

  it("parses valid PNG IHDR dimensions and rejects malformed data", () => {
    // Minimal 1x1 PNG header + IHDR chunk (24 bytes)
    const bytes = new Uint8Array([
      0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
      0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
      0x00, 0x00, 0x00, 0x20, // width = 32
      0x00, 0x00, 0x00, 0x10, // height = 16
    ]);
    const b64 = btoa(String.fromCharCode(...bytes));
    expect(imageDimensions(b64, "image/png")).toEqual([32, 16]);
    expect(imageDimensions("not-base64!!!", "image/png")).toBeNull();
  });
});
