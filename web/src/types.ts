export interface ApiError {
  error: string;
}

export interface User {
  id: number;
  username: string;
  /** `owner`, `admin` or `member`. Older servers do not send it. */
  role?: string;
}

export interface SetupStatus {
  setup_required: boolean;
}

export interface Share {
  id: number;
  name: string;
  path: string;
  writable: boolean;
  online: boolean;
}

export interface Capabilities {
  video_transcoding: boolean;
}

export type ConvertState = "idle" | "queued" | "converting" | "ready" | "failed" | "unsupported";

/** Where the background conversion of one video stands (`GET .../convert-status`). */
export interface ConvertStatus {
  state: ConvertState;
  /** 0 to 100, or null while the length of the video is unknown. */
  percent: number | null;
  eta_seconds: number | null;
  error: string | null;
}

export interface Disk {
  name: string;
  path: string;
  total_bytes: number;
  free_bytes: number;
  kind: "internal" | "external" | "unknown";
  online: boolean;
}

export interface FileEntry {
  name: string;
  path: string;
  is_dir: boolean;
  size: number;
  modified_at: string;
}

export interface FileList {
  path: string;
  entries: FileEntry[];
}

export interface BackupSettings {
  share_id: number | null;
  folder: string | null;
}

export interface BackupAsset {
  asset_id: string;
  device_id: string;
  device_name: string;
  filename: string;
  size: number;
  taken_at: string;
  relative_path: string;
}

export interface BackupLibrary {
  items: BackupAsset[];
}

export interface SetupShareInput {
  name: string;
  path: string;
  writable: boolean;
}

export interface SetupBody {
  username: string;
  password: string;
  shares: SetupShareInput[];
  backup: {
    share_path: string;
    folder: string;
  };
  /** Opt in to the sample folder. The server adds it as one more share. */
  sample_files?: boolean;
}

export interface SampleStatus {
  installed: boolean;
  share_id: number | null;
  /** Only an admin can add or remove the sample files. */
  can_manage: boolean;
}

export interface SampleInstall {
  share: Share;
  created_files: number;
  already_installed: boolean;
}

export interface SampleRemoval {
  share_removed: boolean;
  removed_files: number;
  kept_files: string[];
  folder_removed: boolean;
}

export interface SessionInfo {
  id: string;
  device_name: string;
  ip: string;
  created_at: string;
  last_seen_at: string;
  current: boolean;
}

export interface BackupDevice {
  device_id: string;
  device_name: string;
  photos: number;
  bytes: number;
  last_backup_at: string;
}

export interface TrashItem {
  id: string;
  share_id: number;
  share_name: string;
  name: string;
  original_path: string;
  is_dir: boolean;
  size: number;
  deleted_at: string;
  expires_at: string;
}

export interface TrashList {
  retention_days: number;
  items: TrashItem[];
}

export interface SearchResult {
  share_id: number;
  share_name: string;
  path: string;
  name: string;
  is_dir: boolean;
  size: number;
  modified_at: string;
  kind: string;
  /** Matched text with U+0002 before and U+0003 after each match, or null. */
  snippet: string | null;
}

export interface SearchResponse {
  results: SearchResult[];
  has_more: boolean;
}

export interface IndexStatus {
  files: number;
  scanned_at: string | null;
  scanning: boolean;
}

export interface DatabaseBackupStatus {
  automatic_enabled: boolean;
  keep: number;
  last_automatic_at: string | null;
  automatic_count: number;
  directory: string;
}

export interface KindUsage {
  kind: string;
  files: number;
  bytes: number;
}

export interface FolderUsage {
  name: string;
  files: number;
  bytes: number;
}

export interface ShareUsage {
  share_id: number;
  share_name: string;
  files: number;
  bytes: number;
  folders: FolderUsage[];
}

export interface StorageSummary {
  files: number;
  bytes: number;
  by_kind: KindUsage[];
  shares: ShareUsage[];
}

export interface JunkItem {
  share_id: number;
  share_name: string;
  path: string;
  name: string;
  is_dir: boolean;
  size: number;
}

export interface JunkGroup {
  id: string;
  label: string;
  description: string;
  items: JunkItem[];
  total_bytes: number;
  truncated: boolean;
}

export interface DuplicateFile {
  share_id: number;
  share_name: string;
  path: string;
  name: string;
  modified_at: string;
}

export interface DuplicateGroup {
  size: number;
  wasted: number;
  /** Newest first. */
  files: DuplicateFile[];
}

export interface DuplicateReport {
  scanning: boolean;
  done: number;
  total: number;
  scanned_at: string | null;
  wasted_bytes: number;
  groups: DuplicateGroup[];
}

export interface CleanResult {
  trashed: number;
  failed: { share_id: number; path: string; error: string }[];
}

export type TagColor = "cobalt" | "sky" | "violet" | "emerald" | "rose" | "amber" | "slate";

export interface Tag {
  id: number;
  name: string;
  color: TagColor;
  count: number;
}

export interface TagSummary {
  id: number;
  name: string;
  color: TagColor;
}

export interface FavoriteItem {
  share_id: number;
  share_name: string;
  path: string;
  name: string;
  is_dir: boolean;
  size: number;
  modified_at: string;
  created_at: string;
}

export interface FolderMeta {
  favorites: string[];
  item_tags: Record<string, TagSummary[]>;
}

export interface ConnectUrl {
  label: string;
  kind: string;
  url: string;
}

export type TunnelState = "off" | "starting" | "on" | "error";

/** One-click public link (Cloudflare quick tunnel). Absent on older servers. */
export interface TunnelInfo {
  state: TunnelState;
  url: string | null;
  error: string | null;
  cloudflared_installed: boolean;
}

export interface ConnectInfo {
  primary_url: string;
  port: number;
  hostname: string;
  mdns: string;
  lan_ip: string | null;
  tailscale: { installed: boolean; ip: string | null; url: string | null };
  shares: number;
  urls: ConnectUrl[];
  // Remote-access fields; absent on older servers.
  public_url?: string | null;
  trust_proxy?: boolean;
  cloudflared?: { installed: boolean };
  remote_warnings?: string[];
  tunnel?: TunnelInfo;
}

export interface HealthAlert {
  level: "critical" | "warning" | "info";
  kind: string;
  title: string;
  detail: string;
}

export interface HealthReport {
  status: "healthy" | "warning" | "critical";
  alerts: HealthAlert[];
  summary: {
    disks_total: number;
    disks_online: number;
    shares_total: number;
    shares_online: number;
    trash_items: number;
    trash_bytes: number;
    version_snapshots: number;
  };
}

export interface ShareLink {
  token: string;
  share_id: number;
  share_name: string;
  path: string;
  mode: "download" | "upload";
  has_password: boolean;
  expires_at: string | null;
  downloads: number;
  created_at: string;
}

export interface ActivityEvent {
  id: number;
  actor: string;
  action: string;
  target: string;
  detail: string;
  created_at: string;
}

export interface UserAccount {
  id: number;
  username: string;
  role: string;
  created_at: string;
}

export interface AiSettings {
  provider: "openai" | "anthropic" | "gemini" | "compatible";
  model: string;
  base_url: string;
  has_api_key: boolean;
  allowed_share_ids: number[];
  providers: { id: string; label: string; default_model: string }[];
}

export interface AiProposedOp {
  op: "mkdir" | "rename" | "trash";
  share_id: number;
  path: string;
  to?: string;
  reason?: string;
}

export interface AiChatResponse {
  reply: string;
  matches: { share_id: number; share_name: string; path: string; name: string; size: number; kind: string; is_dir: boolean }[];
  proposals: AiProposedOp[];
  provider: string;
}

export interface Album {
  id: number;
  name: string;
  description: string;
  created_at: string;
  count: number;
}

export interface Playlist {
  id: number;
  name: string;
  created_at: string;
  count: number;
}

export interface TextPreview {
  name: string;
  path: string;
  size: number;
  truncated: boolean;
  content: string;
}

export interface FileVersion {
  id: string;
  share_id: number;
  path: string;
  size: number;
  note: string;
  created_at: string;
}

export type SpaceCategory = "image" | "video" | "audio" | "doc" | "sheet" | "archive" | "code" | "other";

export interface SpaceItem {
  name: string;
  path: string;
  is_dir: boolean;
  size: number;
  /** Files inside a folder at any depth; `1` for a file. */
  files: number;
  category: SpaceCategory;
  modified_at: string;
}

export interface SpaceFolder {
  share_id: number;
  share_name: string;
  path: string;
  /** `null` at the share root, `""` for a top-level folder. */
  parent: string | null;
  total_bytes: number;
  total_files: number;
  items: SpaceItem[];
  truncated: boolean;
  other: { items: number; bytes: number; files: number };
  read_only: boolean;
  online: boolean;
  indexed: boolean;
  scanned_at: string | null;
}

export interface McpSettings {
  enabled: boolean;
  path: string;
}

export interface McpToken {
  id: string;
  name: string;
  access: "read" | "read-write";
  shares: { id: number; name: string }[];
  created_by: string;
  created_at: string;
  expires_at: string | null;
  expired: boolean;
  last_used_at: string | null;
  last_used_ip: string | null;
}

/** Returned once, when a token is created. `token` is never available again. */
export interface McpTokenCreated extends McpToken {
  token: string;
}
