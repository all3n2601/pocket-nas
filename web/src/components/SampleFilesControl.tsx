import { useEffect, useState } from "react";
import { ApiException, deleteSample, getSampleStatus } from "../api";
import { Icon } from "../art/Icon";
import { useAddSample } from "./NoSharesState";

type Props = {
  /** Offer to add the sample files too (Settings, when there are no folders yet). */
  offerAdd?: boolean;
  onChanged: () => Promise<void> | void;
  onNotice: (message: string) => void;
  onError: (message: string) => void;
};

/** Settings: remove the sample files again (or add them), for an admin. Hidden for everyone else. */
export function SampleFilesControl({ offerAdd = false, onChanged, onNotice, onError }: Props) {
  const [installed, setInstalled] = useState<boolean | null>(null);
  const [canManage, setCanManage] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const [busy, setBusy] = useState(false);
  const adding = useAddSample(() => {
    setInstalled(true);
    onNotice("Sample files added.");
    void onChanged();
  });

  useEffect(() => {
    let live = true;
    try {
      getSampleStatus()
        .then((status) => {
          if (!live) return;
          setInstalled(status.installed);
          setCanManage(status.can_manage);
        })
        .catch(() => {});
    } catch {
      /* the server cannot say, so offer nothing */
    }
    return () => {
      live = false;
    };
  }, []);

  async function remove() {
    setBusy(true);
    onError("");
    try {
      const result = await deleteSample();
      setInstalled(false);
      setConfirming(false);
      const kept = result.kept_files.length;
      onNotice(
        result.folder_removed
          ? "Sample files removed."
          : kept > 0
            ? `Sample files removed from your shares. ${kept} you changed ${kept === 1 ? "was" : "were"} left in the folder.`
            : "Sample files removed from your shares. Files you added yourself were left in the folder.",
      );
      await onChanged();
    } catch (err) {
      onError(err instanceof ApiException ? err.message : "Could not remove the sample files.");
    } finally {
      setBusy(false);
    }
  }

  if (!canManage || installed === null) return null;

  if (!installed) {
    if (!offerAdd) return null;
    return (
      <div className="st-sample card">
        <div>
          <strong>Try it with sample files</strong>
          <p className="small muted">
            Adds a folder of made-up photos, notes and spreadsheets so you can try Search and Tidy up. It lives in
            Pocket NAS&rsquo;s own data folder and you can remove it any time.
          </p>
          {adding.error && (
            <p className="error" role="alert">
              {adding.error}
            </p>
          )}
        </div>
        <button type="button" disabled={adding.busy} onClick={() => void adding.add()}>
          <Icon name="sparkles" size={16} />
          {adding.busy ? "Adding…" : "Add sample files"}
        </button>
      </div>
    );
  }

  return (
    <div className="st-sample card">
      <div>
        <strong>Sample files are on</strong>
        <p className="small muted">
          Removing them takes the &ldquo;Sample files&rdquo; folder off your shares and deletes only the files Pocket NAS
          made. Anything you added or changed stays.
        </p>
      </div>
      {confirming ? (
        <div className="row" role="group" aria-label="Confirm removing the sample files">
          <button type="button" className="danger" disabled={busy} onClick={() => void remove()}>
            Yes, remove them
          </button>
          <button type="button" className="ghost" disabled={busy} onClick={() => setConfirming(false)}>
            Keep them
          </button>
        </div>
      ) : (
        <button type="button" onClick={() => setConfirming(true)}>
          Remove sample files
        </button>
      )}
    </div>
  );
}
