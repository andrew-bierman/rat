export type MessageSource = "thought" | "tool" | "assistant" | "user" | "user_echo";

export interface Capabilities {
  resourceLink: boolean;
  embeddedContext: boolean;
  image: boolean;
}

export type ContentBlock =
  | { type: "text"; text: string }
  | { type: "image"; mimeType: string; data: string }
  | { type: "resource_link"; name?: string; uri: string }
  | {
      type: "resource";
      resource?: { uri?: string; text?: string; mimeType?: string };
      uri?: string;
      text?: string;
    }
  | { type: string; [key: string]: unknown };

export interface ToolContent {
  type: string;
  path?: string;
  oldText?: string;
  newText?: string;
}

export interface RichEntry {
  source?: MessageSource;
  content?: ContentBlock;
  tool_content?: ToolContent;
  notice?: string;
}

export type TurnEvent =
  | { kind: "assistant_text"; text: string }
  | { kind: "rich_content"; block: RichEntry }
  | {
      kind: "tool_call" | "tool_call_update";
      tool_call_id: string;
      title?: string;
      status?: string;
      content?: ToolContent[];
      rawInput?: unknown;
      rawOutput?: unknown;
    };

export interface ActiveTurn {
  id: string;
  cursor: number;
  active: boolean;
  stopping?: boolean;
  dropped?: boolean;
  events: TurnEvent[] | null;
}

export interface CompletedTurn {
  prompt: string;
  reply: string;
  content?: {
    prompt?: RichEntry[];
    reply?: RichEntry[];
  };
}

export type PermissionOptionId =
  | "allow_once"
  | "allow_always"
  | "reject_once"
  | "reject_always"
  | string;

/**
 * Bridge offers can arrive either as 5-tuples `[turn_id, permission_id, option_id, label, title]`
 * (matching kittybrowser/web/app.js) or as structured objects.
 */
export type PermissionOfferTuple = [
  turn_id: string,
  permission_id: string,
  option_id: PermissionOptionId,
  label: string,
  title: string,
];

export interface PermissionOfferObject {
  turn_id: string;
  permission_id: string;
  option_id: PermissionOptionId;
  label: string;
  title: string;
}

export type PermissionOffer = PermissionOfferTuple | PermissionOfferObject;

export interface NormalizedPermissionOption {
  option_id: PermissionOptionId;
  label: string;
}

export interface NormalizedPermissionGroup {
  turn_id: string;
  permission_id: string;
  title: string;
  options: NormalizedPermissionOption[];
}

export interface ChatState {
  session: string;
  capabilities: Capabilities;
  status: string;
  blocked: boolean;
  history: CompletedTurn[];
  history_from?: number;
  pending: string | null;
  pending_files: number;
  turn: ActiveTurn | null;
  offers: PermissionOffer[];
  revision: number;
  submission: string | null;
}

export type AttachmentPayload =
  | { type: "reference"; path: string }
  | { type: "text"; name: string; text: string }
  | { type: "image"; mimeType: "image/png" | "image/jpeg"; data: string };

export interface DraftAttachment {
  id: string;
  label: string;
  sizeBytes: number;
  payload: AttachmentPayload;
}

export interface SendRequest {
  text: string;
  attachments: AttachmentPayload[];
  revision: number;
}

export interface PermissionRequest {
  turn_id: string;
  permission_id: string;
  option_id: PermissionOptionId;
  revision: number;
}

export interface StopRequest {
  turn_id: string;
  revision: number;
}

export function normalizeOffers(offers: PermissionOffer[]): NormalizedPermissionGroup[] {
  const groups = new Map<string, NormalizedPermissionGroup>();
  for (const offer of offers) {
    const [turn_id, permission_id, option_id, label, title] = Array.isArray(offer)
      ? offer
      : [offer.turn_id, offer.permission_id, offer.option_id, offer.label, offer.title];
    const key = `${turn_id}:${permission_id}`;
    let group = groups.get(key);
    if (!group) {
      group = { turn_id, permission_id, title, options: [] };
      groups.set(key, group);
    }
    group.options.push({ option_id, label });
  }
  return Array.from(groups.values());
}
