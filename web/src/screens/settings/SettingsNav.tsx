import type { KeyboardEvent } from "react";
import { Icon } from "../../art/Icon";
import { SECTIONS, type SectionId } from "./sections";

type Props = { active: SectionId; onChange: (id: SectionId) => void; sections?: typeof SECTIONS };

export function SettingsNav({ active, onChange, sections = SECTIONS }: Props) {
  function onKeyDown(event: KeyboardEvent<HTMLDivElement>) {
    const index = sections.findIndex((section) => section.id === active);
    let next = index;
    if (event.key === "ArrowDown" || event.key === "ArrowRight") next = (index + 1) % sections.length;
    else if (event.key === "ArrowUp" || event.key === "ArrowLeft") next = (index - 1 + sections.length) % sections.length;
    else if (event.key === "Home") next = 0;
    else if (event.key === "End") next = sections.length - 1;
    else return;
    event.preventDefault();
    const target = sections[next];
    if (!target) return;
    onChange(target.id);
    document.getElementById(`st-tab-${target.id}`)?.focus();
  }

  return (
    <div className="st-nav" role="tablist" aria-orientation="vertical" aria-label="Settings sections" onKeyDown={onKeyDown}>
      {sections.map((section) => (
        <button
          key={section.id}
          type="button"
          role="tab"
          id={`st-tab-${section.id}`}
          aria-selected={active === section.id}
          aria-controls={`st-panel-${section.id}`}
          tabIndex={active === section.id ? 0 : -1}
          className={`st-nav-item${active === section.id ? " on" : ""}`}
          onClick={() => onChange(section.id)}
        >
          <Icon name={section.icon} size={18} />
          <span>{section.label}</span>
        </button>
      ))}
    </div>
  );
}
