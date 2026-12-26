import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  ApiException,
  setUnauthorizedHandler,
  deleteTrashItem,
  emptyTrash,
  getBackupDevices,
  cancelConvert,
  getCapabilities,
  getConvertStatus,
  startConvert,
  getSessions,
  getTrash,
  getTunnel,
  startTunnel,
  stopTunnel,
  postLogin,
  restoreTrash,
  revokeOtherSessions,
  revokeSession,
} from "./api";

function reply(status: number, body: unknown): Response {
  return new Response(status === 204 ? null : JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

describe("api", () => {
  const fetchMock = vi.fn();
  beforeEach(() => vi.stubGlobal("fetch", fetchMock));
  afterEach(() => {
    fetchMock.mockReset();
    vi.unstubAllGlobals();
  });

  it("carries the retry delay from a 429", async () => {
    fetchMock.mockResolvedValue(reply(429, { error: "too many attempts", retry_after_seconds: 90 }));
    const err = await postLogin("ada", "x").catch((e: unknown) => e);
    expect(err).toBeInstanceOf(ApiException);
    expect((err as ApiException).status).toBe(429);
    expect((err as ApiException).retryAfter).toBe(90);
  });

  it("leaves retryAfter empty on other errors", async () => {
    fetchMock.mockResolvedValue(reply(401, { error: "invalid credentials" }));
    const err = (await postLogin("ada", "x").catch((e: unknown) => e)) as ApiException;
    expect(err.retryAfter).toBeUndefined();
  });

  it("lists sessions", async () => {
    fetchMock.mockResolvedValue(reply(200, { sessions: [{ id: "abc", current: true }] }));
    expect(await getSessions()).toEqual([{ id: "abc", current: true }]);
    expect(fetchMock.mock.calls[0][0]).toBe("/api/v1/sessions");
  });

  it("revokes a session with DELETE", async () => {
    fetchMock.mockResolvedValue(reply(204, null));
    await revokeSession("abc");
    expect(fetchMock.mock.calls[0][0]).toBe("/api/v1/sessions/abc");
    expect(fetchMock.mock.calls[0][1].method).toBe("DELETE");
  });

  it("revokes other sessions and returns the count", async () => {
    fetchMock.mockResolvedValue(reply(200, { revoked: 3 }));
    expect(await revokeOtherSessions()).toBe(3);
    expect(fetchMock.mock.calls[0][0]).toBe("/api/v1/sessions/revoke-others");
    expect(fetchMock.mock.calls[0][1].method).toBe("POST");
  });

  it("lists backup devices", async () => {
    fetchMock.mockResolvedValue(reply(200, { devices: [{ device_id: "p1" }] }));
    expect(await getBackupDevices()).toEqual([{ device_id: "p1" }]);
    expect(fetchMock.mock.calls[0][0]).toBe("/api/v1/backup/devices");
  });

  it("reads video conversion capabilities", async () => {
    fetchMock.mockResolvedValue(reply(200, { video_transcoding: true }));
    expect(await getCapabilities()).toEqual({ video_transcoding: true });
    expect(fetchMock.mock.calls[0][0]).toBe("/api/v1/system/capabilities");
  });

  it("reads the trash", async () => {
    fetchMock.mockResolvedValue(reply(200, { retention_days: 30, items: [] }));
    expect(await getTrash()).toEqual({ retention_days: 30, items: [] });
  });

  it("restores a trash item", async () => {
    fetchMock.mockResolvedValue(reply(200, { path: "a.txt" }));
    expect(await restoreTrash("x1")).toEqual({ path: "a.txt" });
    expect(fetchMock.mock.calls[0][0]).toBe("/api/v1/trash/x1/restore");
    expect(fetchMock.mock.calls[0][1].method).toBe("POST");
  });

  it("deletes one trash item and empties the trash", async () => {
    fetchMock.mockResolvedValueOnce(reply(204, null));
    await deleteTrashItem("x1");
    expect(fetchMock.mock.calls[0][0]).toBe("/api/v1/trash/x1");
    expect(fetchMock.mock.calls[0][1].method).toBe("DELETE");
    fetchMock.mockResolvedValueOnce(reply(200, { deleted: 4 }));
    expect(await emptyTrash()).toBe(4);
    expect(fetchMock.mock.calls[1][0]).toBe("/api/v1/trash");
  });

  it("encodes ids in paths", async () => {
    fetchMock.mockResolvedValue(reply(204, null));
    await revokeSession("a/b");
    expect(fetchMock.mock.calls[0][0]).toBe("/api/v1/sessions/a%2Fb");
  });

  describe("when the session has ended", () => {
    afterEach(() => setUnauthorizedHandler(null));

    it("tells the app when a call is refused with 401", async () => {
      const handler = vi.fn();
      setUnauthorizedHandler(handler);
      fetchMock.mockResolvedValue(reply(401, { error: "unauthorized" }));
      await getSessions().catch(() => undefined);
      expect(handler).toHaveBeenCalledTimes(1);
    });

    it("does not treat a wrong password as an ended session", async () => {
      const handler = vi.fn();
      setUnauthorizedHandler(handler);
      fetchMock.mockResolvedValue(reply(401, { error: "invalid credentials" }));
      await postLogin("ada", "x").catch(() => undefined);
      expect(handler).not.toHaveBeenCalled();
    });

    it("ignores other errors", async () => {
      const handler = vi.fn();
      setUnauthorizedHandler(handler);
      fetchMock.mockResolvedValue(reply(500, { error: "boom" }));
      await getSessions().catch(() => undefined);
      expect(handler).not.toHaveBeenCalled();
    });

    it("still throws so the caller can stop", async () => {
      setUnauthorizedHandler(() => {});
      fetchMock.mockResolvedValue(reply(401, { error: "unauthorized" }));
      await expect(getSessions()).rejects.toBeInstanceOf(ApiException);
    });
  });

  it("reads, starts and stops the public tunnel", async () => {
    const off = { state: "off", url: null, error: null, cloudflared_installed: true };
    fetchMock.mockResolvedValueOnce(reply(200, off));
    expect(await getTunnel()).toEqual(off);
    expect(fetchMock.mock.calls[0][0]).toBe("/api/v1/system/tunnel");

    const starting = { ...off, state: "starting" };
    fetchMock.mockResolvedValueOnce(reply(200, starting));
    expect(await startTunnel()).toEqual(starting);
    expect(fetchMock.mock.calls[1][0]).toBe("/api/v1/system/tunnel/start");
    expect(fetchMock.mock.calls[1][1]).toMatchObject({ method: "POST" });

    fetchMock.mockResolvedValueOnce(reply(200, off));
    await stopTunnel();
    expect(fetchMock.mock.calls[2][0]).toBe("/api/v1/system/tunnel/stop");
    expect(fetchMock.mock.calls[2][1]).toMatchObject({ method: "POST" });
  });

  it("surfaces a 403 from the tunnel as an ApiException", async () => {
    fetchMock.mockResolvedValue(reply(403, { error: "admin only" }));
    const err = await startTunnel().catch((e: unknown) => e);
    expect(err).toBeInstanceOf(ApiException);
    expect((err as ApiException).status).toBe(403);
  });

  it("talks to the convert routes with the path in the query", async () => {
    const converting = { state: "converting", percent: 12, eta_seconds: 40, error: null };
    fetchMock.mockResolvedValue(reply(200, converting));
    expect(await getConvertStatus(2, "Movies/a b.mkv")).toEqual(converting);
    expect(fetchMock.mock.calls[0][0]).toBe("/api/v1/shares/2/convert-status?path=Movies%2Fa+b.mkv");

    fetchMock.mockResolvedValue(reply(202, converting));
    await startConvert(2, "Movies/a b.mkv");
    expect(fetchMock.mock.calls[1][0]).toBe("/api/v1/shares/2/convert?path=Movies%2Fa+b.mkv");
    expect(fetchMock.mock.calls[1][1]).toMatchObject({ method: "POST", credentials: "include" });

    fetchMock.mockResolvedValue(reply(200, { state: "idle", percent: null, eta_seconds: null, error: null }));
    await cancelConvert(2, "Movies/a b.mkv", { keepalive: true });
    expect(fetchMock.mock.calls[2][1]).toMatchObject({ method: "DELETE", keepalive: true });
  });
});
