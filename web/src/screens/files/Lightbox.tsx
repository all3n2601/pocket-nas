import { useEffect, useRef } from "react";
import { Icon } from "../../art/Icon";

type Props = { name: string; src: string; kind: "image" | "video"; onClose: () => void };

export function Lightbox({ name, src, kind, onClose }: Props) {
  const closeRef = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    closeRef.current?.focus();
    function onKey(ev: KeyboardEvent) {
      if (ev.key === "Escape") onClose();
    }
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [onClose]);

  return (
    <div className="lightbox" role="dialog" aria-modal="true" aria-label={name} onClick={onClose}>
      <button ref={closeRef} type="button" className="lightbox-close" onClick={onClose} aria-label="Close">
        <Icon name="close" size={20} />
      </button>
      <div className="lightbox-stage" onClick={(ev) => ev.stopPropagation()}>
        {kind === "video" ? <video src={src} controls autoPlay /> : <img src={src} alt={name} />}
        <p className="lightbox-name trunc" title={name}>
          {name}
        </p>
      </div>
    </div>
  );
}
