import type { AttachmentPayload, DraftAttachment } from "./types";

export const MAX_ATTACHMENTS = 8;
export const MAX_TOTAL_ATTACHMENT_BYTES = 2 * 1024 * 1024; // 2 MiB
export const MAX_TEXT_FILE_BYTES = 65_536; // 64 KiB
export const MAX_IMAGE_FILE_BYTES = 1_048_576; // 1 MiB
export const MAX_IMAGE_DIMENSION = 4096;

const TEXT_FILE_PATTERN = /\.(txt|md|csv|json|log)$/i;

export function estimatePayloadBytes(payload: AttachmentPayload): number {
  if (payload.type === "reference") {
    return new TextEncoder().encode(payload.path).byteLength;
  }
  if (payload.type === "text") {
    return new TextEncoder().encode(payload.text).byteLength;
  }
  // Base64 encoded image: ~3/4 of base64 length
  return Math.ceil((payload.data.length * 3) / 4);
}

export function totalAttachmentBytes(attachments: Pick<DraftAttachment, "sizeBytes">[]): number {
  return attachments.reduce((sum, item) => sum + item.sizeBytes, 0);
}

export function canAddAttachment(
  existing: Pick<DraftAttachment, "sizeBytes">[],
  nextBytes: number,
): { ok: true } | { ok: false; reason: string } {
  if (existing.length >= MAX_ATTACHMENTS) {
    return { ok: false, reason: `Attach at most ${MAX_ATTACHMENTS} items.` };
  }
  if (totalAttachmentBytes(existing) + nextBytes > MAX_TOTAL_ATTACHMENT_BYTES) {
    return { ok: false, reason: "Attachments exceed the 2 MiB total limit." };
  }
  return { ok: true };
}

/**
 * Parses PNG IHDR or JPEG SOF0/SOF1/SOF2 dimensions from base64 image data.
 * Matches the validation in experiments/kittybrowser/web/rich.js.
 */
export function imageDimensions(data: string, mime: string): [number, number] | null {
  if (data.length > 1_398_104) return null;
  let bytes: string;
  try {
    bytes = atob(data);
  } catch {
    return null;
  }
  if (bytes.length > MAX_IMAGE_FILE_BYTES) return null;
  const byte = (index: number) => bytes.charCodeAt(index);
  const short = (index: number) => byte(index) * 256 + byte(index + 1);

  if (
    mime === "image/png" &&
    bytes.startsWith("\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR") &&
    bytes.length >= 24
  ) {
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
      if ([192, 193, 194].includes(marker) && length >= 8) {
        return [short(i + 5), short(i + 3)];
      }
      i += length;
    }
  }
  return null;
}

export async function readTextAttachment(file: File): Promise<DraftAttachment> {
  if (file.size > MAX_TEXT_FILE_BYTES || !TEXT_FILE_PATTERN.test(file.name)) {
    throw new Error("Select a UTF-8 text file (.txt, .md, .csv, .json, .log) up to 64 KiB.");
  }
  const buffer = await file.arrayBuffer();
  const text = new TextDecoder("utf-8", { fatal: true }).decode(buffer);
  return {
    id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
    label: `Embed: ${file.name}`,
    sizeBytes: buffer.byteLength,
    payload: { type: "text", name: file.name, text },
  };
}

export async function readImageAttachment(file: File): Promise<DraftAttachment> {
  if (file.size > MAX_IMAGE_FILE_BYTES || (file.type !== "image/png" && file.type !== "image/jpeg")) {
    throw new Error("Select a PNG or JPEG image up to 1 MiB.");
  }
  const blob = new Uint8Array(await file.arrayBuffer());
  let binary = "";
  for (let i = 0; i < blob.length; i += 8192) {
    binary += String.fromCharCode(...blob.subarray(i, i + 8192));
  }
  const data = btoa(binary);
  const size = imageDimensions(data, file.type);
  if (!size || size.some((v) => v < 1 || v > MAX_IMAGE_DIMENSION)) {
    throw new Error("Select an image up to 4,096 pixels per side.");
  }
  if (typeof createImageBitmap === "function") {
    const decoded = await createImageBitmap(file);
    decoded.close();
  }
  return {
    id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
    label: `Image: ${file.name}`,
    sizeBytes: blob.byteLength,
    payload: { type: "image", mimeType: file.type, data },
  };
}
