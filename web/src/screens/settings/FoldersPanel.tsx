import { FormEvent, useEffect, useState } from "react";
import { ApiException, deleteShare, patchShare, postShare } from "../../api";
import { Icon } from "../../art/Icon";
import { Switch } from "../../ui/Switch";
import type { Share } from "../../types";
import { navigate } from "../../utils";

type Props = {
  shares: Share[];
  onChanged: () => Promise<void>;
  onNotice: (message: string) => void;
  onError: (message: string) => void;
};

export function FoldersPanel({ shares, onChanged, onNotice, onError }: Props) {
  const [busy, setBusy] = useState(false);
  const [name, setName] = useState("");
  const [path, setPath] = useState("");
  const [writable, setWritable] = useState(true);
  const [renameId, setRenameId] = useState<number | null>(null);
  const [renameValue, setRenameValue] = useState("");
  const [menuId, setMenuId] = useState<number | null>(null);
  const [menuConfirm, setMenuConfirm] = useState(false);
  const [adding, setAdding] = useState(false);

  useEffect(() => {
    if (menuId == null) return;
    function close(event: MouseEvent) {
      const target = event.target;
      if (target instanceof Element && target.closest(".more")) return;
      setMenuId(null);
      setMenuConfirm(false);
    }
    function onKey(event: KeyboardEvent) {
      if (event.key === "Escape") {
        setMenuId(null);
        setMenuConfirm(false);
      }
    }
    document.addEventListener("mousedown", close);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", close);
      document.removeEventListener("keydown", onKey);
    };
  }, [menuId]);

  function onSelectShare(id: number) {
    navigate(`/files?share=${id}`);
  }

  function openMenu(id: number) {
    setMenuConfirm(false);
    setMenuId((current) => (current === id ? null : id));
  }

  async function addShare(event: FormEvent) {
    event.preventDefault();
    onError("");
    onNotice("");
    setBusy(true);
    try {
      await postShare({ name: name.trim(), path: path.trim(), writable });
      setName("");
      setPath("");
      setWritable(true);
      setAdding(false);
      await onChanged();
      onNotice("Share added.");
    } catch (err) {
      onError(err instanceof ApiException ? err.message : "Could not add share.");
    } finally {
      setBusy(false);
    }
  }

  async function saveRename(share: Share) {
    onError("");
    setBusy(true);
    try {
      await patchShare(share.id, { name: renameValue.trim() });
      setRenameId(null);
      await onChanged();
    } catch (err) {
      onError(err instanceof ApiException ? err.message : "Could not rename share.");
    } finally {
      setBusy(false);
    }
  }

  async function toggleWritable(share: Share) {
    onError("");
    setMenuId(null);
    setBusy(true);
    try {
      await patchShare(share.id, { writable: !share.writable });
      await onChanged();
    } catch (err) {
      onError(err instanceof ApiException ? err.message : "Could not update share.");
    } finally {
      setBusy(false);
    }
  }

  async function removeShare(share: Share) {
    onError("");
    setBusy(true);
    try {
      await deleteShare(share.id);
      setMenuId(null);
      setMenuConfirm(false);
      await onChanged();
      onNotice("Share removed. Files on the disk were left in place.");
    } catch (err) {
      onError(err instanceof ApiException ? err.message : "Could not remove share.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      <div className="st-shares">
        {shares.map((share, i) => (
          <article key={share.id} className="st-share card reveal" style={{ "--i": i } as React.CSSProperties}>
            <div className="st-share-top">
              {renameId === share.id ? (
                <div className="rename-inline">
                  <input value={renameValue} onChange={(event) => setRenameValue(event.target.value)} aria-label="Share name" autoFocus />
                  <button type="button" className="primary" disabled={busy} onClick={() => void saveRename(share)}>
                    Save
                  </button>
                  <button type="button" className="ghost" onClick={() => setRenameId(null)}>
                    Cancel
                  </button>
                </div>
              ) : (
                <button type="button" className="st-open" onClick={() => onSelectShare(share.id)}>
                  <span className="st-face">
                    <Icon name="folder" size={24} />
                  </span>
                  <span className="st-copy">
                    <strong className="trunc" title={share.name}>
                      {share.name}
                    </strong>
                    <span className="small muted trunc" title={share.path}>
                      {share.path}
                    </span>
                  </span>
                </button>
              )}
              <div className="more">
                <button
                  type="button"
                  className="more-btn"
                  aria-label={`Actions for ${share.name}`}
                  aria-haspopup="menu"
                  aria-expanded={menuId === share.id}
                  onClick={() => openMenu(share.id)}
                >
                  <Icon name="more" size={18} />
                </button>
                {menuId === share.id && (
                  <div className="more-menu" role="menu">
                    {menuConfirm ? (
                      <>
                        <p className="more-note">Remove {share.name}? Files stay on the disk.</p>
                        <button type="button" className="danger" disabled={busy} onClick={() => void removeShare(share)}>
                          <Icon name="trash" size={16} />
                          Remove
                        </button>
                        <button type="button" onClick={() => setMenuConfirm(false)}>
                          Cancel
                        </button>
                      </>
                    ) : (
                      <>
                        <button
                          type="button"
                          role="menuitem"
                          onClick={() => {
                            setMenuId(null);
                            setRenameId(share.id);
                            setRenameValue(share.name);
                          }}
                        >
                          <Icon name="rename" size={16} />
                          Rename
                        </button>
                        <button type="button" className="danger" role="menuitem" onClick={() => setMenuConfirm(true)}>
                          <Icon name="trash" size={16} />
                          Remove
                        </button>
                      </>
                    )}
                  </div>
                )}
              </div>
            </div>
            <div className="st-share-foot">
              <span className={`chip ${share.online ? "ok" : "bad"}`}>{share.online ? "Online" : "Offline"}</span>
              <span className="st-switch-row">
                <span className="small muted">Allow writes</span>
                <Switch
                  checked={share.writable}
                  disabled={busy}
                  label={`Allow writes for ${share.name}`}
                  onChange={() => void toggleWritable(share)}
                />
              </span>
            </div>
          </article>
        ))}
        <button type="button" className="st-add pressable" onClick={() => setAdding(true)}>
          <span className="st-face add">
            <Icon name="plus" size={24} />
          </span>
          <strong>Add a folder</strong>
        </button>
      </div>
      {adding && (
        <form className="st-sheet card" onSubmit={(event) => void addShare(event)}>
          <h2>Add a folder</h2>
          <p className="muted">Pick a folder that already exists on this computer.</p>
          <div className="st-split">
            <div className="field">
              <label htmlFor="share-name">Name</label>
              <input id="share-name" value={name} onChange={(event) => setName(event.target.value)} required />
            </div>
            <div className="field">
              <label htmlFor="share-path">Folder</label>
              <input id="share-path" value={path} onChange={(event) => setPath(event.target.value)} placeholder="C:\\Photos" required />
            </div>
          </div>
          <div className="st-foot">
            <span className="st-switch-row">
              <span>Read only</span>
              <Switch checked={!writable} label="Read only" onChange={(next) => setWritable(!next)} />
            </span>
            <div className="row">
              <button type="button" className="ghost" onClick={() => setAdding(false)}>
                Cancel
              </button>
              <button type="submit" className="primary" disabled={busy}>
                Add share
              </button>
            </div>
          </div>
        </form>
      )}
    </>
  );
}
