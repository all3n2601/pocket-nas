import { FormEvent, useEffect, useState } from "react";
import { ApiException, getBackupSettings, putBackupSettings } from "../../api";
import { Icon } from "../../art/Icon";
import { SharePathPickerModal } from "../../components/SharePathPickerModal";
import type { Share } from "../../types";

type Props = {
  shares: Share[];
  /** False until the list has loaded successfully; "add a folder first" only shows once it has. */
  listReady?: boolean;
  onNotice: (message: string) => void;
  onError: (message: string) => void;
};

export function BackupPanel({ shares, listReady = true, onNotice, onError }: Props) {
  const [busy, setBusy] = useState(false);
  const [backupShareId, setBackupShareId] = useState<number | "">("");
  const [backupFolder, setBackupFolder] = useState("Camera");
  const [picking, setPicking] = useState(false);

  useEffect(() => {
    getBackupSettings()
      .then((backup) => {
        setBackupShareId(backup.share_id ?? "");
        setBackupFolder(backup.folder ?? "Camera");
      })
      .catch((err) => onError(err instanceof ApiException ? err.message : "Could not load settings."));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  async function saveBackup(event: FormEvent) {
    event.preventDefault();
    if (backupShareId === "") {
      onError("Choose a share for phone backup.");
      return;
    }
    onError("");
    onNotice("");
    setBusy(true);
    try {
      await putBackupSettings({ share_id: backupShareId, folder: backupFolder.trim() });
      onNotice("Backup target saved.");
    } catch (err) {
      onError(err instanceof ApiException ? err.message : "Could not save backup.");
    } finally {
      setBusy(false);
    }
  }

  const backupShare = shares.find((share) => share.id === backupShareId);

  return (
    <section className="st-section">
      <header className="st-section-head">
        <div>
          <h2>Phone backup</h2>
          <p className="muted">
            {listReady && shares.length === 0
              ? "Add a folder first, then choose where photos go."
              : backupShare
                ? `New photos land in ${backupShare.name} / ${backupFolder || "Camera"}.`
                : "Choose where new photos should go."}
          </p>
        </div>
      </header>
      <form className="st-group card st-form" onSubmit={(event) => void saveBackup(event)}>
        <div className="field">
          <span className="st-label" id="backup-share-label">
            Save photos to
          </span>
          <div className="st-choices" role="group" aria-labelledby="backup-share-label">
            {shares.map((share) => (
              <button
                key={share.id}
                type="button"
                className={backupShareId === share.id ? "on" : ""}
                aria-pressed={backupShareId === share.id}
                onClick={() => setBackupShareId(share.id)}
              >
                <Icon name="folder" size={16} />
                {share.name}
              </button>
            ))}
          </div>
        </div>
        <div className="field">
          <label htmlFor="backup-folder">Folder inside that share</label>
          <div className="path-picker-row">
            <input id="backup-folder" value={backupFolder} onChange={(event) => setBackupFolder(event.target.value)} required />
            <button type="button" className="path-picker-btn" disabled={backupShareId === ""} onClick={() => setPicking(true)}>
              <Icon name="folder" size={16} />
              Browse
            </button>
          </div>
        </div>
        <div>
          <button type="submit" className="primary" disabled={busy || (listReady && shares.length === 0)}>
            Save
          </button>
        </div>
      </form>
      {picking && backupShareId !== "" && (
        <SharePathPickerModal
          shareId={backupShareId}
          shareName={backupShare?.name ?? "Share"}
          mode="folder"
          title="Choose backup folder"
          onSelect={(chosen) => {
            setBackupFolder(chosen || "Camera");
            setPicking(false);
          }}
          onClose={() => setPicking(false)}
        />
      )}
    </section>
  );
}
