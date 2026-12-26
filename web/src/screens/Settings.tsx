import { useEffect, useState } from "react";
import { ApiException, getMcpSettings, getShares, postLogout } from "../api";
import { AppShell } from "../components/AppShell";
import { Icon } from "../art/Icon";
import type { Share } from "../types";
import { navigate } from "../utils";
import { AgentsPanel } from "./settings/AgentsPanel";
import { AppearancePanel } from "./settings/AppearancePanel";
import { BackupPanel } from "./settings/BackupPanel";
import { DatabaseBackupPanel } from "./settings/DatabaseBackupPanel";
import { DevicesPanel } from "./settings/DevicesPanel";
import { FoldersPanel } from "./settings/FoldersPanel";
import { ProfileHeader } from "./settings/ProfileHeader";
import { AGENTS_SECTION, parseSection, SECTIONS, type SectionId } from "./settings/sections";
import { ServerPanel } from "./settings/ServerPanel";
import { SettingsNav } from "./settings/SettingsNav";
import "./settings.css";

type Props = {
  username: string;
  onLogout: () => void;
};

export function Settings({ username, onLogout }: Props) {
  const [shares, setShares] = useState<Share[]>([]);
  const [error, setError] = useState("");
  const [loadError, setLoadError] = useState("");
  const [sharesReady, setSharesReady] = useState(false);
  const [notice, setNotice] = useState("");
  const [section, setSection] = useState<SectionId>(() => parseSection(window.location.search));
  // Agent access is for owners and admins. The server answers 403 to anyone else, so the tab stays hidden.
  const [canManageAgents, setCanManageAgents] = useState(false);

  async function refresh() {
    setShares(await getShares());
    setSharesReady(true);
    setLoadError("");
  }

  useEffect(() => {
    refresh().catch((err) => {
      setLoadError(err instanceof ApiException ? err.message : "Could not load settings.");
    });
  }, []);

  useEffect(() => {
    let live = true;
    getMcpSettings()
      .then(() => live && setCanManageAgents(true))
      .catch(() => live && setCanManageAgents(false));
    return () => {
      live = false;
    };
  }, []);

  function chooseSection(id: SectionId) {
    setSection(id);
    setError("");
    setNotice("");
    window.history.replaceState(null, "", `/settings?section=${id}`);
  }

  async function handleLogout() {
    await postLogout();
    onLogout();
  }

  return (
    <AppShell shares={shares} onSelectShare={(id) => navigate(`/files?share=${id}`)} currentPath="/settings" onLogout={() => void handleLogout()}>
      <header className="page-header reveal">
        <h1>Settings</h1>
      </header>

      <ProfileHeader username={username} origin={window.location.origin} onSignOut={() => void handleLogout()} />

      {(error || loadError) && (
        <p className="error" role="alert">
          {error || loadError}
        </p>
      )}
      {notice && (
        <p className="notice" role="status">
          <Icon name="check" size={16} /> {notice}
        </p>
      )}

      <div className="st-layout">
        <SettingsNav active={section} onChange={chooseSection} sections={canManageAgents ? [...SECTIONS, AGENTS_SECTION] : SECTIONS} />
        <div className="st-panel" role="tabpanel" id={`st-panel-${section}`} aria-labelledby={`st-tab-${section}`} key={section}>
          {section === "folders" && <FoldersPanel shares={shares} listReady={sharesReady} onChanged={refresh} onNotice={setNotice} onError={setError} />}
          {section === "backup" && <BackupPanel shares={shares} listReady={sharesReady} onNotice={setNotice} onError={setError} />}
          {section === "devices" && <DevicesPanel />}
          {section === "appearance" && <AppearancePanel />}
          {section === "server" && (
            <>
              <ServerPanel />
              <DatabaseBackupPanel />
            </>
          )}
          {section === "agents" && <AgentsPanel shares={shares} />}
        </div>
      </div>
    </AppShell>
  );
}
