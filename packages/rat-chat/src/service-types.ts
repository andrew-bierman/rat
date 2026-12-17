import type {
  DiscoverResult,
  PermissionItem,
  PermissionOption,
  ReplayTurn,
  TurnEvent,
  TurnSnapshot,
} from "./owner";
import type { ChatStateSnapshot, OfferItem } from "./server";

export type {
  ChatStateSnapshot,
  DiscoverResult,
  OfferItem,
  PermissionItem,
  PermissionOption,
  ReplayTurn,
  TurnEvent,
  TurnSnapshot,
};

export interface PresetInfo {
  id: string;
  label: string;
  default_cwd?: string;
}

export interface PresetConfig extends PresetInfo {
  command: string[];
}

export interface HealthResponse {
  api_version: 1;
  host_id: string;
  hostname: string;
  rex_endpoint: string;
  presets: PresetInfo[];
  demo?: boolean;
}

export interface SessionLocation {
  endpoint: string;
  host_id: string;
  session_id?: string;
  block_id?: string;
}

export interface SessionSummary {
  id: string;
  name: string;
  cwd?: string;
  acp_session_id: string;
  status: string;
  blocked: boolean;
  pending_permissions: number;
  last_activity_at: string;
  preview: string;
  active: boolean;
  location: SessionLocation;
}

export interface SessionListResponse {
  sessions: SessionSummary[];
}

export interface CreateSessionRequest {
  preset_id: string;
  cwd?: string;
  name?: string;
}

export interface CreateSessionResponse {
  session: SessionSummary;
  state: ChatStateSnapshot;
}

export interface HostSseEvent {
  type: "session_created" | "session_updated" | "permission_requested";
  session: SessionSummary;
  permission?: {
    turn_id: string;
    permission_id: number;
    title: string;
  };
}
