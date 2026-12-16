import type {
  CleanResult,
  DuplicateReport,
  JunkGroup,
  StorageSummary,
  IndexStatus,
  SearchResponse,
  ApiError,
  BackupLibrary,
  BackupSettings,
  BackupDevice,
  Disk,
  FileList,
  SessionInfo,
  TrashList,
  SetupBody,
  SetupStatus,
  Share,
  User,
} from "./types";

const API = "/api/v1";

async function parseError(res: Response): Promise<{ message: string; retryAfter?: number }> {
  try {
    const body = (await res.json()) as ApiError & { retry_after_seconds?: number };
    if (body.error) {
      const retry = body.retry_after_seconds;
      return { message: body.error, retryAfter: typeof retry === "number" ? retry : undefined };
    }
  } catch {
    /* ignore */
  }
  return { message: res.statusText || `HTTP ${res.status}` };
}

function failure(status: number, parsed: { message: string; retryAfter?: number }): ApiException {
  return new ApiException(status, parsed.message, parsed.retryAfter);
}

let onUnauthorized: (() => void) | null = null;

/**
 * Called when a signed-in call is refused with 401, which means the session ended (for example it
 * was signed out from another device). The app uses it to return to the login screen.
 */
export function setUnauthorizedHandler(handler: (() => void) | null): void {
  onUnauthorized = handler;
}

// Wrong passwords and "who am I" checks also answer 401 but are not an ended session.
const NOT_SESSION_CALLS = ["/login", "/setup", "/logout", "/me"];

function sessionEnded(path: string, status: number): void {
  if (status === 401 && !NOT_SESSION_CALLS.some((p) => path.startsWith(p))) onUnauthorized?.();
}

export class ApiException extends Error {
  readonly status: number;
  /** Seconds to wait before trying again (sent with a 429). */
  readonly retryAfter?: number;

  constructor(status: number, message: string, retryAfter?: number) {
    super(message);
    this.status = status;
    this.retryAfter = retryAfter;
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
    sessionEnded(path, res.status);
    throw failure(res.status, await parseError(res));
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
    sessionEnded("/upload", res.status);
    throw failure(res.status, await parseError(res));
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
export function getSessions(): Promise<SessionInfo[]> {
  return request<{ sessions: SessionInfo[] }>("/sessions").then((r) => r.data.sessions);
}

export function revokeSession(id: string): Promise<void> {
  return request(`/sessions/${encodeURIComponent(id)}`, { method: "DELETE" }).then(() => undefined);
}

export function revokeOtherSessions(): Promise<number> {
  return request<{ revoked: number }>("/sessions/revoke-others", { method: "POST" }).then((r) => r.data.revoked);
}

export function getBackupDevices(): Promise<BackupDevice[]> {
  return request<{ devices: BackupDevice[] }>("/backup/devices").then((r) => r.data.devices);
}

export function getTrash(): Promise<TrashList> {
  return request<TrashList>("/trash").then((r) => r.data);
}

export function restoreTrash(id: string): Promise<{ path: string }> {
  return request<{ path: string }>(`/trash/${encodeURIComponent(id)}/restore`, { method: "POST" }).then((r) => r.data);
}

export function deleteTrashItem(id: string): Promise<void> {
  return request(`/trash/${encodeURIComponent(id)}`, { method: "DELETE" }).then(() => undefined);
}

export function emptyTrash(): Promise<number> {
  return request<{ deleted: number }>("/trash", { method: "DELETE" }).then((r) => r.data.deleted);
}

export function searchFiles(params: {
  q?: string;
  type?: string;
  after?: string;
  shareId?: number;
  offset?: number;
  sort?: string;
  minSize?: number;
  before?: string;
}): Promise<SearchResponse> {
  const query = new URLSearchParams();
  if (params.q) query.set("q", params.q);
  if (params.type && params.type !== "all") query.set("type", params.type);
  if (params.after) query.set("after", params.after);
  if (params.shareId != null) query.set("share_id", String(params.shareId));
  if (params.offset) query.set("offset", String(params.offset));
  if (params.sort && params.sort !== "modified") query.set("sort", params.sort);
  if (params.minSize) query.set("min_size", String(params.minSize));
  if (params.before) query.set("before", params.before);
  const suffix = query.toString();
  return request<SearchResponse>(`/search${suffix ? `?${suffix}` : ""}`).then((r) => r.data);
}

export function getIndexStatus(): Promise<IndexStatus> {
  return request<IndexStatus>("/index/status").then((r) => r.data);
}

export function rescanIndex(): Promise<IndexStatus> {
  return request<IndexStatus>("/index/rescan", { method: "POST" }).then((r) => r.data);
}

export function getStorageSummary(): Promise<StorageSummary> {
  return request<StorageSummary>("/housekeeping/summary").then((r) => r.data);
}

export function getJunk(): Promise<{ groups: JunkGroup[] }> {
  return request<{ groups: JunkGroup[] }>("/housekeeping/junk").then((r) => r.data);
}

export function getDuplicates(): Promise<DuplicateReport> {
  return request<DuplicateReport>("/housekeeping/duplicates").then((r) => r.data);
}

export function startDuplicateScan(): Promise<void> {
  return request("/housekeeping/duplicates/scan", { method: "POST" }).then(() => undefined);
}

export function cleanItems(items: { share_id: number; path: string; allow_non_empty?: boolean }[]): Promise<CleanResult> {
  return request<CleanResult>("/housekeeping/clean", { method: "POST", body: JSON.stringify({ items }) }).then((r) => r.data);
}
