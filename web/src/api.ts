import type {
  ApiError,
  BackupLibrary,
  BackupSettings,
  Disk,
  FileList,
  SetupBody,
  SetupStatus,
  Share,
  User,
} from "./types";

const API = "/api/v1";

async function parseError(res: Response): Promise<string> {
  try {
    const body = (await res.json()) as ApiError;
    if (body.error) return body.error;
  } catch {
    /* ignore */
  }
  return res.statusText || `HTTP ${res.status}`;
}

export class ApiException extends Error {
  readonly status: number;

  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

async function request<T>(
  path: string,
  init?: RequestInit,
): Promise<{ data: T; res: Response }> {
  const res = await fetch(`${API}${path}`, {
    credentials: "include",
    ...init,
    headers: {
      ...(init?.body instanceof FormData ? {} : { "Content-Type": "application/json" }),
      ...init?.headers,
    },
  });
  if (!res.ok) {
    throw new ApiException(res.status, await parseError(res));
  }
  if (res.status === 204) {
    return { data: undefined as T, res };
  }
  const data = (await res.json()) as T;
  return { data, res };
}

export function getSetupStatus(): Promise<SetupStatus> {
  return request<SetupStatus>("/setup/status").then((r) => r.data);
}

export function postSetup(body: SetupBody): Promise<void> {
  return request("/setup", {
    method: "POST",
    body: JSON.stringify(body),
  }).then(() => undefined);
}

export function postLogin(username: string, password: string): Promise<void> {
  return request("/login", {
    method: "POST",
    body: JSON.stringify({ username, password }),
  }).then(() => undefined);
}

export function postLogout(): Promise<void> {
  return fetch(`${API}/logout`, {
    method: "POST",
    credentials: "include",
  }).then(() => undefined);
}

export function getMe(): Promise<User> {
  return request<User>("/me").then((r) => r.data);
}

export function getDisks(): Promise<Disk[]> {
  return request<Disk[]>("/disks").then((r) => r.data);
}

export function getShares(): Promise<Share[]> {
  return request<Share[]>("/shares").then((r) => r.data);
}

export function postShare(body: {
  name: string;
  path: string;
  writable: boolean;
}): Promise<Share> {
  return request<Share>("/shares", {
    method: "POST",
    body: JSON.stringify(body),
  }).then((r) => r.data);
}

export function patchShare(
  id: number,
  body: Partial<{ name: string; path: string; writable: boolean }>,
): Promise<Share> {
  return request<Share>(`/shares/${id}`, {
    method: "PATCH",
    body: JSON.stringify(body),
  }).then((r) => r.data);
}

export function deleteShare(id: number): Promise<void> {
  return request(`/shares/${id}`, { method: "DELETE" }).then(() => undefined);
}

export function getShareFiles(shareId: number, path: string): Promise<FileList> {
  const q = new URLSearchParams();
  if (path) q.set("path", path);
  const suffix = q.toString() ? `?${q}` : "";
  return request<FileList>(`/shares/${shareId}/files${suffix}`).then((r) => r.data);
}

export function mkdir(shareId: number, path: string): Promise<{ path: string }> {
  return request<{ path: string }>(`/shares/${shareId}/mkdir`, {
    method: "POST",
    body: JSON.stringify({ path }),
  }).then((r) => r.data);
}

export function renameFile(
  shareId: number,
  from: string,
  to: string,
): Promise<{ from: string; to: string }> {
  return request<{ from: string; to: string }>(`/shares/${shareId}/rename`, {
    method: "POST",
    body: JSON.stringify({ from, to }),
  }).then((r) => r.data);
}

export function deleteFile(shareId: number, path: string): Promise<void> {
  const q = new URLSearchParams({ path });
  return request(`/shares/${shareId}/files?${q}`, {
    method: "DELETE",
  }).then(() => undefined);
}

export async function uploadFile(
  shareId: number,
  directory: string,
  file: File,
): Promise<void> {
  const q = new URLSearchParams();
  if (directory) q.set("path", directory);
  const suffix = q.toString() ? `?${q}` : "";
  const form = new FormData();
  form.append("file", file);
  const res = await fetch(`${API}/shares/${shareId}/upload${suffix}`, {
    method: "POST",
    credentials: "include",
    body: form,
  });
  if (!res.ok) {
    throw new ApiException(res.status, await parseError(res));
  }
}

export function downloadUrl(shareId: number, path: string): string {
  const q = new URLSearchParams({ path });
  return `${API}/shares/${shareId}/download?${q}`;
}

export function getBackupSettings(): Promise<BackupSettings> {
  return request<BackupSettings>("/settings/backup").then((r) => r.data);
}

export function putBackupSettings(body: {
  share_id: number;
  folder: string;
}): Promise<BackupSettings> {
  return request<BackupSettings>("/settings/backup", {
    method: "PUT",
    body: JSON.stringify(body),
  }).then((r) => r.data);
}

export function getBackupLibrary(): Promise<BackupLibrary> {
  return request<BackupLibrary>("/backup/library").then((r) => r.data);
}