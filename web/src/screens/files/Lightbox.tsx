import { useEffect, useRef, useState } from "react";
import { Icon } from "../../art/Icon";

type Props = { name: string; src: string; kind: "image" | "video" | "audio" | "text"; textContent?: string; downloadHref?: string; onClose: () => void };

const FOCUSABLE = 'button, [href], input, select, textarea, video[controls], audio[controls], [tabindex]:not([tabindex="-1"])';

export function Lightbox({ name, src, kind, textContent, downloadHref, onClose }: Props) {
  const [videoFailed, setVideoFailed] = useState(false);
  const dialogRef = useRef<HTMLDivElement>(null);
  const closeRef = useRef<HTMLButtonElement>(null);
  // Callers pass inline arrows; keep the latest in a ref so the effect below runs once.
  const onCloseRef = useRef(onClose);
  onCloseRef.current = onClose;

  useEffect(() => {
    const opener = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    closeRef.current?.focus();

    function onKey(ev: KeyboardEvent) {
      if (ev.key === "Escape") {
        onCloseRef.current();
        return;
      }
      if (ev.key !== "Tab") return;
      const nodes = dialogRef.current?.querySelectorAll<HTMLElement>(FOCUSABLE);
      if (!nodes || nodes.length === 0) return;
      const first = nodes[0];
      const last = nodes[nodes.length - 1];
      const active = document.activeElement;
      if (ev.shiftKey && active === first) {
        ev.preventDefault();
        last.focus();
      } else if (!ev.shiftKey && active === last) {
        ev.preventDefault();
        first.focus();
      } else if (!dialogRef.current?.contains(active)) {
        ev.preventDefault();
        first.focus();
      }
    }
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("keydown", onKey);
      opener?.focus();
    };
  }, []);

  return (
    <div ref={dialogRef} className="lightbox" role="dialog" aria-modal="true" aria-label={name} onClick={onClose}>
      <button ref={closeRef} type="button" className="lightbox-close" onClick={onClose} aria-label="Close">
        <Icon name="close" size={20} />
      </button>
      <div className="lightbox-stage" onClick={(ev) => ev.stopPropagation()}>
        {kind === "video" ? (
          videoFailed ? (
            <div className="lightbox-error" role="alert">
              <p>This video can't be played in your browser.</p>
              {downloadHref && (
                <a href={downloadHref} download>
                  Download instead
                </a>
              )}
            </div>
          ) : (
            <video src={src} controls autoPlay muted playsInline onError={() => setVideoFailed(true)} />
          )
        ) : kind === "audio" ? (
          <audio src={src} controls autoPlay style={{ width: "min(88vw, 480px)" }} />
        ) : kind === "text" ? (
          <pre className="lightbox-text">{textContent ?? ""}</pre>
        ) : (
          <img src={src} alt={name} />
        )}
        <p className="lightbox-name trunc" title={name}>
          {name}
        </p>
      </div>
    </div>
  );
}
