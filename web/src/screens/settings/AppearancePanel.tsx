import { Icon } from "../../art/Icon";
import { useShell } from "../../components/ShellContext";
import type { ThemeName } from "../../theme";

const CHOICES: { id: ThemeName; label: string; icon: "sun" | "moon" }[] = [
  { id: "light", label: "Light", icon: "sun" },
  { id: "dark", label: "Dark", icon: "moon" },
];

export function AppearancePanel() {
  const { theme, onToggleTheme } = useShell();
  return (
    <section className="st-section">
      <header className="st-section-head">
        <div>
          <h2>Appearance</h2>
          <p className="muted">Choose how Pocket NAS looks in this browser.</p>
        </div>
      </header>
      <div className="st-group card st-form">
        <div className="st-choices" role="radiogroup" aria-label="Theme">
          {CHOICES.map((choice) => (
            <button
              key={choice.id}
              type="button"
              role="radio"
              aria-checked={theme === choice.id}
              className={theme === choice.id ? "on" : ""}
              onClick={() => {
                if (theme !== choice.id) onToggleTheme();
              }}
            >
              <Icon name={choice.icon} size={16} />
              {choice.label}
            </button>
          ))}
        </div>
      </div>
    </section>
  );
}
