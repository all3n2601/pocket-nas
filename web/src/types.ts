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