export interface ApiError {
  error: string;
}

export interface User {
  id: number;
  username: string;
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
