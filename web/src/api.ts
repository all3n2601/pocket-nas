import type {
  ActivityEvent,
  AiChatResponse,
  AiProposedOp,
  AiSettings,
  Album,
  CleanResult,
  ConnectInfo,
  DatabaseBackupStatus,
  DuplicateReport,
  FavoriteItem,
  FileVersion,
  FolderMeta,
  HealthReport,
  JunkGroup,
  McpSettings,
  McpToken,
  McpTokenCreated,
  Playlist,
  SampleInstall,
  SampleRemoval,
  SampleStatus,
  ShareLink,
  SpaceFolder,
  StorageSummary,
  IndexStatus,
  SearchResponse,
  Tag,
  TunnelInfo,
  TagColor,
  TextPreview,
  UserAccount,
  ApiError,
  BackupLibrary,
  BackupSettings,
  BackupDevice,
  Capabilities,
  ConvertStatus,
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

export function getCapabilities(): Promise<Capabilities> {
  return request<Capabilities>("/system/capabilities").then((r) => r.data);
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

export function getSampleStatus(): Promise<SampleStatus> {
  return request<SampleStatus>("/sample").then((r) => r.data);
}

/** Adds the optional sample folder as a share. Only an admin may; nothing is made until this is called. */
export function postSample(): Promise<SampleInstall> {
  return request<SampleInstall>("/sample", { method: "POST" }).then((r) => r.data);
}

export function deleteSample(): Promise<SampleRemoval> {
  return request<SampleRemoval>("/sample", { method: "DELETE" }).then((r) => r.data);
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

/** Edge lengths the server builds thumbnails in. Any other `size` is rejected. */
export const THUMB_SIZES = [128, 256, 512] as const;
export type ThumbSize = (typeof THUMB_SIZES)[number];

/**
 * Small square thumbnail of an image. `version` (for example the file's modified time) is
 * ignored by the server and only changes the URL, so a replaced file is not served from cache.
 */
export function thumbUrl(shareId: number, path: string, size: ThumbSize, version?: string): string {
  const q = new URLSearchParams({ path, size: String(size) });
  if (version) q.set("v", version);
  return `${API}/shares/${shareId}/thumb?${q}`;
}

export function convertedStreamUrl(shareId: number, path: string): string {
  const q = new URLSearchParams({ path });
  return `${API}/shares/${shareId}/stream?${q}`;
}

function convertQuery(shareId: number, path: string): string {
  return `/shares/${shareId}/convert?${new URLSearchParams({ path })}`;
}

/** Where the conversion of a video stands. Asking also keeps a running conversion alive. */
export function getConvertStatus(shareId: number, path: string): Promise<ConvertStatus> {
  const q = new URLSearchParams({ path });
  return request<ConvertStatus>(`/shares/${shareId}/convert-status?${q}`).then((r) => r.data);
}

/** Starts converting in the background (or joins the running conversion) and answers at once. */
export function startConvert(shareId: number, path: string): Promise<ConvertStatus> {
  return request<ConvertStatus>(convertQuery(shareId, path), { method: "POST" }).then((r) => r.data);
}

/**
 * Stops the conversion and removes its partial output. `keepalive` lets the request finish
 * while the page is closing, which is when this runs for a closed player.
 */
export function cancelConvert(
  shareId: number,
  path: string,
  options: { keepalive?: boolean } = {},
): Promise<ConvertStatus> {
  return request<ConvertStatus>(convertQuery(shareId, path), {
    method: "DELETE",
    keepalive: options.keepalive,
  }).then((r) => r.data);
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

export function getDatabaseBackupStatus(): Promise<DatabaseBackupStatus> {
  return request<DatabaseBackupStatus>("/system/backup/status").then((r) => r.data);
}

/** The database as a file (administrators only). Slow to repeat: the server allows one every 30 seconds. */
export async function downloadDatabaseBackup(): Promise<{ blob: Blob; filename: string }> {
  const path = "/system/backup";
  const res = await fetch(`${API}${path}`, { credentials: "include" });
  if (!res.ok) {
    sessionEnded(path, res.status);
    throw failure(res.status, await parseError(res));
  }
  const filename = /filename="([^"]+)"/.exec(res.headers.get("Content-Disposition") ?? "")?.[1] ?? "pocket-nas-backup.db";
  return { blob: await res.blob(), filename };
}

export function getStorageSummary(): Promise<StorageSummary> {
  return request<StorageSummary>("/housekeeping/summary").then((r) => r.data);
}

export function getSpace(shareId: number, path = ""): Promise<SpaceFolder> {
  const query = new URLSearchParams({ share_id: String(shareId) });
  if (path) query.set("path", path);
  return request<SpaceFolder>(`/housekeeping/space?${query}`).then((r) => r.data);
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

export function getFavorites(): Promise<FavoriteItem[]> {
  return request<{ items: FavoriteItem[] }>("/favorites").then((r) => r.data.items);
}

export function addFavorite(shareId: number, path: string): Promise<void> {
  return request("/favorites", {
    method: "POST",
    body: JSON.stringify({ share_id: shareId, path }),
  }).then(() => undefined);
}

export function removeFavorite(shareId: number, path: string): Promise<void> {
  const q = new URLSearchParams({ share_id: String(shareId), path });
  return request(`/favorites?${q}`, { method: "DELETE" }).then(() => undefined);
}

export function getTags(): Promise<Tag[]> {
  return request<{ tags: Tag[] }>("/tags").then((r) => r.data.tags);
}

export function createTag(name: string, color: TagColor = "cobalt"): Promise<Tag> {
  return request<Tag>("/tags", {
    method: "POST",
    body: JSON.stringify({ name, color }),
  }).then((r) => r.data);
}

export function patchTag(id: number, body: { name?: string; color?: TagColor }): Promise<Tag> {
  return request<Tag>(`/tags/${id}`, {
    method: "PATCH",
    body: JSON.stringify(body),
  }).then((r) => r.data);
}

export function deleteTag(id: number): Promise<void> {
  return request(`/tags/${id}`, { method: "DELETE" }).then(() => undefined);
}

export function getTagItems(id: number): Promise<{ tag: Tag; items: FavoriteItem[] }> {
  return request<{ tag: Tag; items: FavoriteItem[] }>(`/tags/${id}/items`).then((r) => r.data);
}

export function tagItem(tagId: number, shareId: number, path: string): Promise<void> {
  return request(`/tags/${tagId}/items`, {
    method: "POST",
    body: JSON.stringify({ share_id: shareId, path }),
  }).then(() => undefined);
}

export function untagItem(tagId: number, shareId: number, path: string): Promise<void> {
  const q = new URLSearchParams({ share_id: String(shareId), path });
  return request(`/tags/${tagId}/items?${q}`, { method: "DELETE" }).then(() => undefined);
}

export function getFolderMeta(shareId: number, directory: string): Promise<FolderMeta> {
  const q = new URLSearchParams({ share_id: String(shareId), directory });
  return request<FolderMeta>(`/organize/folder?${q}`).then((r) => r.data);
}

// --- Bulk & Zip ---

export function bulkDelete(shareId: number, paths: string[]): Promise<{ trashed: number; failed: { path: string; error: string }[] }> {
  return request<{ trashed: number; failed: { path: string; error: string }[] }>(`/shares/${shareId}/bulk-delete`, {
    method: "POST",
    body: JSON.stringify({ paths }),
  }).then((r) => r.data);
}

export function bulkTransfer(
  shareId: number,
  mode: "move" | "copy",
  paths: string[],
  destShareId: number,
  destDir: string,
): Promise<{ succeeded: { from: string; to: string }[]; failed: { path: string; error: string }[] }> {
  return request<{ succeeded: { from: string; to: string }[]; failed: { path: string; error: string }[] }>(`/shares/${shareId}/${mode}`, {
    method: "POST",
    body: JSON.stringify({ paths, dest_share_id: destShareId, dest_dir: destDir }),
  }).then((r) => r.data);
}

export async function downloadZipSelection(shareId: number, paths: string[], name?: string): Promise<void> {
  const res = await fetch(`${API}/shares/${shareId}/zip`, {
    method: "POST",
    credentials: "include",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ paths, name }),
  });
  if (!res.ok) throw failure(res.status, await parseError(res));
  const blob = await res.blob();
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = `${name || "pocket-nas-files"}.zip`;
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
}

export function folderZipUrl(shareId: number, path: string): string {
  const q = new URLSearchParams();
  if (path) q.set("path", path);
  return `${API}/shares/${shareId}/zip${q.toString() ? `?${q}` : ""}`;
}

// --- Connect, Health, Versions ---

export function getConnectInfo(): Promise<ConnectInfo> {
  return request<ConnectInfo>("/system/connect").then((r) => r.data);
}

// One-click public link. Older servers answer 404 for these.
export function getTunnel(): Promise<TunnelInfo> {
  return request<TunnelInfo>("/system/tunnel").then((r) => r.data);
}

export function startTunnel(): Promise<TunnelInfo> {
  return request<TunnelInfo>("/system/tunnel/start", { method: "POST" }).then((r) => r.data);
}

export function stopTunnel(): Promise<TunnelInfo> {
  return request<TunnelInfo>("/system/tunnel/stop", { method: "POST" }).then((r) => r.data);
}

export interface HostBrowseResult {
  path: string;
  parent: string | null;
  entries: { name: string; path: string; kind?: string }[];
}

export function browseHostFolders(path = ""): Promise<HostBrowseResult> {
  const q = new URLSearchParams();
  if (path) q.set("path", path);
  return request<HostBrowseResult>(`/system/browse${q.toString() ? `?${q}` : ""}`).then((r) => r.data);
}

export function getHealthReport(): Promise<HealthReport> {
  return request<HealthReport>("/system/health").then((r) => r.data);
}

export function getFileVersions(shareId: number, path: string): Promise<FileVersion[]> {
  const q = new URLSearchParams({ share_id: String(shareId), path });
  return request<{ versions: FileVersion[] }>(`/versions?${q}`).then((r) => r.data.versions);
}

export function createFileSnapshot(shareId: number, path: string, note = ""): Promise<FileVersion> {
  return request<FileVersion>("/versions", {
    method: "POST",
    body: JSON.stringify({ share_id: shareId, path, note }),
  }).then((r) => r.data);
}

export function restoreFileVersion(id: string): Promise<void> {
  return request(`/versions/${encodeURIComponent(id)}/restore`, { method: "POST" }).then(() => undefined);
}

// --- Media ---

export function getAlbums(): Promise<Album[]> {
  return request<{ albums: Album[] }>("/albums").then((r) => r.data.albums);
}

export function createAlbum(name: string, description = ""): Promise<Album> {
  return request<Album>("/albums", { method: "POST", body: JSON.stringify({ name, description }) }).then((r) => r.data);
}

export function deleteAlbum(id: number): Promise<void> {
  return request(`/albums/${id}`, { method: "DELETE" }).then(() => undefined);
}

export function getPlaylists(): Promise<Playlist[]> {
  return request<{ playlists: Playlist[] }>("/playlists").then((r) => r.data.playlists);
}

export function getTextPreview(shareId: number, path: string): Promise<TextPreview> {
  const q = new URLSearchParams({ share_id: String(shareId), path });
  return request<TextPreview>(`/preview/text?${q}`).then((r) => r.data);
}

// --- Sharing, Activity, Users ---

export function getShareLinks(): Promise<ShareLink[]> {
  return request<{ links: ShareLink[] }>("/share-links").then((r) => r.data.links);
}

export function createShareLink(body: {
  share_id: number;
  path: string;
  mode: "download" | "upload";
  password?: string;
  expires_in_hours?: number;
}): Promise<ShareLink> {
  return request<ShareLink>("/share-links", { method: "POST", body: JSON.stringify(body) }).then((r) => r.data);
}

export function deleteShareLink(token: string): Promise<void> {
  return request(`/share-links/${encodeURIComponent(token)}`, { method: "DELETE" }).then(() => undefined);
}

export function getActivity(): Promise<ActivityEvent[]> {
  return request<{ events: ActivityEvent[] }>("/activity").then((r) => r.data.events);
}

export function getUsers(): Promise<UserAccount[]> {
  return request<{ users: UserAccount[] }>("/users").then((r) => r.data.users);
}

export function createUser(username: string, password: string, role = "member"): Promise<UserAccount> {
  return request<UserAccount>("/users", { method: "POST", body: JSON.stringify({ username, password, role }) }).then((r) => r.data);
}

export function deleteUser(id: number): Promise<void> {
  return request(`/users/${id}`, { method: "DELETE" }).then(() => undefined);
}

// --- AI Assistant ---

export function getAiSettings(): Promise<AiSettings> {
  return request<AiSettings>("/ai/settings").then((r) => r.data);
}

export function putAiSettings(body: {
  provider: string;
  model: string;
  base_url: string;
  api_key?: string;
  allowed_share_ids: number[];
  clear_key?: boolean;
}): Promise<void> {
  return request("/ai/settings", { method: "PUT", body: JSON.stringify(body) }).then(() => undefined);
}

export function sendAiChat(prompt: string): Promise<AiChatResponse> {
  return request<AiChatResponse>("/ai/chat", { method: "POST", body: JSON.stringify({ prompt }) }).then((r) => r.data);
}

export function applyAiBatch(summary: string, ops: AiProposedOp[]): Promise<{ id: string; can_undo: boolean }> {
  return request<{ id: string; can_undo: boolean }>("/ai/batches/apply", {
    method: "POST",
    body: JSON.stringify({ summary, ops }),
  }).then((r) => r.data);
}

export function undoAiBatch(id: string): Promise<void> {
  return request(`/ai/batches/${encodeURIComponent(id)}/undo`, { method: "POST" }).then(() => undefined);
}

// --- Agent access (MCP) ---

export function getMcpSettings(): Promise<McpSettings> {
  return request<McpSettings>("/mcp/settings").then((r) => r.data);
}

export function putMcpSettings(enabled: boolean): Promise<McpSettings> {
  return request<McpSettings>("/mcp/settings", { method: "PUT", body: JSON.stringify({ enabled }) }).then((r) => r.data);
}

export function getMcpTokens(): Promise<McpToken[]> {
  return request<{ tokens: McpToken[] }>("/mcp/tokens").then((r) => r.data.tokens);
}

export function createMcpToken(body: {
  name: string;
  share_ids: number[];
  access: "read" | "read-write";
  expires_in_days?: number;
}): Promise<McpTokenCreated> {
  return request<McpTokenCreated>("/mcp/tokens", { method: "POST", body: JSON.stringify(body) }).then((r) => r.data);
}

export function revokeMcpToken(id: string): Promise<void> {
  return request(`/mcp/tokens/${encodeURIComponent(id)}`, { method: "DELETE" }).then(() => undefined);
}
