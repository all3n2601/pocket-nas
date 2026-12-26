import { useEffect, useState } from "react";
import { ApiException, getSampleStatus, postSample } from "../api";
import { Icon } from "../art/Icon";
import { EmptyFolder } from "../art/Illustrations";
import { navigate } from "../utils";

/** Adds the sample share, then opens it. Nothing is created until the person clicks. */
export function useAddSample(onAdded?: (shareId: number) => void) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function add() {
    setBusy(true);
    setError("");
    try {
      const result = await postSample();
      if (onAdded) {
        setBusy(false);
        onAdded(result.share.id);
      } else {
        navigate(`/files?share=${result.share.id}`);
      }
    } catch (err) {
      setError(err instanceof ApiException ? err.message : "Could not add the sample files.");
      setBusy(false);
    }
  }
  return { busy, error, add };
}

/** Whether the signed-in person may add sample files. Quietly false when the server cannot say. */
function useCanManageSample(): boolean {
  const [can, setCan] = useState(false);
  useEffect(() => {
    let live = true;
    try {
      getSampleStatus()
        .then((status) => live && setCan(status.can_manage && !status.installed))
        .catch(() => {});
    } catch {
      /* not available */
    }
    return () => {
      live = false;
    };
  }, []);
  return can;
}

type Props = {
  /** Called with the new share's id instead of opening it, for screens that handle it themselves. */
  onAdded?: (shareId: number) => void;
};

/** The first-run empty state: no folders are shared yet. */
export function NoSharesState({ onAdded }: Props) {
  const canAddSample = useCanManageSample();
  const { busy, error, add } = useAddSample(onAdded);

  return (
    <div className="empty-state card no-shares">
      <EmptyFolder />
      <h3>No folders shared yet</h3>
      <p>
        Share a folder from this computer and its files show up here. Want to look around first? Try it with a small
        set of made-up sample files. They live in Pocket NAS&rsquo;s own data folder and you can remove them any time.
      </p>
      <div className="row no-shares-actions">
        <button type="button" className="primary" onClick={() => navigate("/settings?section=folders")}>
          <Icon name="folder" size={16} />
          Add a folder
        </button>
        {canAddSample && (
          <button type="button" disabled={busy} onClick={() => void add()}>
            <Icon name="sparkles" size={16} />
            {busy ? "Adding sample files…" : "Try it with sample files"}
          </button>
        )}
      </div>
      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}
    </div>
  );
}
