import { useEffect, useState } from "react";
import { getIndexStatus, rescanIndex } from "../../api";
import type { IndexStatus } from "../../types";
import { timeAgo } from "../../utils";

export function ServerPanel() {
  const [status, setStatus] = useState<IndexStatus | null>(null);
  const [failed, setFailed] = useState(false);
  const [rescanning, setRescanning] = useState(false);

  useEffect(() => {
    let live = true;
    getIndexStatus()
      .then((next) => live && setStatus(next))
      .catch(() => live && setFailed(true));
    return () => {
      live = false;
    };
  }, []);

  async function rescan() {
    if (rescanning) return;
    setRescanning(true);
    setFailed(false);
    try {
      setStatus(await rescanIndex());
    } catch {
      setFailed(true);
    } finally {
      setRescanning(false);
    }
  }

  const scanning = rescanning || status?.scanning === true;

  return (
    <section className="st-section">
      <header className="st-section-head">
        <div>
          <h2>Server</h2>
          <p className="muted">The Pocket NAS server this browser is talking to.</p>
        </div>
      </header>
      <dl className="st-group card st-facts">
        <div className="st-fact">
          <dt>Address</dt>
          <dd>{window.location.origin}</dd>
        </div>
        <div className="st-fact">
          <dt>Search index</dt>
          <dd>
            {failed ? (
              <span className="muted">Could not load the index status.</span>
            ) : status === null ? (
              <span className="muted">Loading…</span>
            ) : (
              <>
                <span>Indexed {status.files.toLocaleString("en-US")} files</span>
                <span className="small muted">
                  {scanning ? "Scanning…" : status.scanned_at ? `Updated ${timeAgo(status.scanned_at)}` : "Not scanned yet"}
                </span>
              </>
            )}
          </dd>
          <button type="button" onClick={() => void rescan()} disabled={scanning}>
            Rescan now
          </button>
        </div>
      </dl>
    </section>
  );
}
