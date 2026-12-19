import { FormEvent, useEffect, useState } from "react";
import { ApiException, getBackupSettings, putBackupSettings } from "../../api";
import { Icon } from "../../art/Icon";
import type { Share } from "../../types";

type Props = {
  shares: Share[];
  onNotice: (message: string) => void;
  onError: (message: string) => void;
};

export function BackupPanel({ shares, onNotice, onError }: Props) {
  const [busy, setBusy] = useState(false);
  const [backupShareId, setBackupShareId] = useState<number | "">("");
  const [backupFolder, setBackupFolder] = useState("Camera");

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
    <form className="st-sheet card" onSubmit={(event) => void saveBackup(event)}>
      <h2>Phone backup</h2>
      <p className="muted">
        {backupShare
          ? `New photos land in ${backupShare.name} / ${backupFolder || "Camera"}.`
          : "Choose where new photos should go."}
      </p>
      <div className="st-choices" role="group" aria-label="Backup share">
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
      <div className="field">
        <label htmlFor="backup-folder">Folder inside that share</label>
        <input id="backup-folder" value={backupFolder} onChange={(event) => setBackupFolder(event.target.value)} required />
      </div>
      <button type="submit" className="primary" disabled={busy}>
        Save
      </button>
    </form>
  );
}
