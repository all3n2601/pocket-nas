import { useCallback, useEffect, useRef, useState } from "react";
import { ApiException, cancelConvert, getConvertStatus, startConvert } from "../../api";
import type { ConvertStatus } from "../../types";

export const POLL_MS = 1000;
/** Failed status checks in a row before giving up (the server may be restarting). */
const MAX_POLL_FAILURES = 5;

export type ConversionPhase =
  /** Asking the server to start. */
  | "starting"
  /** Queued or converting; see `status`. */
  | "working"
  /** The converted file can be played. */
  | "ready"
  /** Could not be converted; `error` says why. */
  | "failed"
  /** Stopped by the user, or by somebody else. */
  | "cancelled";

export interface VideoConversion {
  phase: ConversionPhase;
  status: ConvertStatus | null;
  error: string | null;
  /** True when the server cannot convert this file at all, so retrying is pointless. */
  unsupported: boolean;
  cancel: () => void;
  retry: () => void;
}

/**
 * Converts one video on the server and follows its progress.
 *
 * While `enabled`, it starts (or joins) the conversion, then asks for the status every
 * second until the file is ready or the conversion fails. Turning `enabled` off, or
 * unmounting (the player was closed), cancels a conversion that is still running; the
 * server also stops one that nobody asks about.
 */
export function useVideoConversion(shareId: number, path: string, enabled: boolean): VideoConversion {
  const [phase, setPhase] = useState<ConversionPhase>("starting");
  const [status, setStatus] = useState<ConvertStatus | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [unsupported, setUnsupported] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const [stoppedByUser, setStoppedByUser] = useState(false);
  // True while a conversion we started may still be running on the server.
  const running = useRef(false);

  useEffect(() => {
    if (!enabled || stoppedByUser) return;
    let stopped = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    let failures = 0;
    setPhase("starting");
    setStatus(null);
    setError(null);
    setUnsupported(false);

    function apply(next: ConvertStatus, started: boolean): boolean {
      setStatus(next);
      switch (next.state) {
        case "ready":
          running.current = false;
          setPhase("ready");
          return true;
        case "failed":
          running.current = false;
          setError(next.error ?? "The video could not be converted.");
          setPhase("failed");
          return true;
        case "unsupported":
          running.current = false;
          setUnsupported(true);
          setError(next.error ?? "This video can't be converted.");
          setPhase("failed");
          return true;
        case "idle":
          // Only seen after we started it: somebody else cancelled it.
          if (started) {
            running.current = false;
            setPhase("cancelled");
            return true;
          }
          return false;
        default:
          setPhase("working");
          return false;
      }
    }

    async function poll() {
      if (stopped) return;
      try {
        const next = await getConvertStatus(shareId, path);
        if (stopped) return;
        failures = 0;
        if (apply(next, true)) return;
      } catch (err) {
        if (stopped) return;
        failures += 1;
        const gone = err instanceof ApiException && (err.status === 401 || err.status === 404);
        if (gone || failures >= MAX_POLL_FAILURES) {
          running.current = false;
          setError(gone ? (err as ApiException).message : "Lost contact with the server.");
          setPhase("failed");
          return;
        }
      }
      timer = setTimeout(() => void poll(), POLL_MS);
    }

    void (async () => {
      try {
        running.current = true;
        const first = await startConvert(shareId, path);
        if (stopped) return;
        if (apply(first, false)) return;
        timer = setTimeout(() => void poll(), POLL_MS);
      } catch (err) {
        if (stopped) return;
        running.current = false;
        setError(err instanceof ApiException ? err.message : "Could not reach the server.");
        setPhase("failed");
      }
    })();

    return () => {
      stopped = true;
      if (timer) clearTimeout(timer);
      if (running.current) {
        running.current = false;
        void cancelConvert(shareId, path, { keepalive: true }).catch(() => {
          // The server stops a conversion nobody asks about anyway.
        });
      }
    };
  }, [shareId, path, enabled, attempt, stoppedByUser]);

  const cancel = useCallback(() => {
    if (running.current) {
      running.current = false;
      void cancelConvert(shareId, path).catch(() => undefined);
    }
    // Turning the effect off also stops the polling.
    setStoppedByUser(true);
    setPhase("cancelled");
  }, [shareId, path]);

  const retry = useCallback(() => {
    setStoppedByUser(false);
    setAttempt((n) => n + 1);
  }, []);

  return { phase, status, error, unsupported, cancel, retry };
}

/** "about 1 min left", or null when there is no estimate. */
export function formatEta(seconds: number | null): string | null {
  if (seconds == null || !Number.isFinite(seconds) || seconds < 0) return null;
  if (seconds < 5) return "a few seconds left";
  if (seconds < 60) return `about ${Math.ceil(seconds / 5) * 5} sec left`;
  const minutes = Math.ceil(seconds / 60);
  if (minutes < 60) return `about ${minutes} min left`;
  const hours = Math.floor(minutes / 60);
  const rest = minutes % 60;
  return rest === 0 ? `about ${hours} h left` : `about ${hours} h ${rest} min left`;
}

/** "Converting for playback… 42% (about 1 min left)". */
export function conversionLabel(status: ConvertStatus | null): string {
  if (status?.state === "queued") return "Waiting for another conversion to finish…";
  const parts = ["Converting for playback…"];
  if (status?.percent != null) {
    const eta = formatEta(status.eta_seconds);
    parts.push(eta ? `${status.percent}% (${eta})` : `${status.percent}%`);
  }
  return parts.join(" ");
}
