import { useEffect, useRef, useState } from "react";
import { Icon } from "../../art/Icon";

type Props = {
  name: string;
  src: string;
  fallbackSrc?: string;
  startsConverting?: boolean;
  kind: "image" | "video" | "audio" | "text";
  textContent?: string;
  downloadHref?: string;
  onClose: () => void;
};

const FOCUSABLE = 'button, [href], input, select, textarea, video[controls], audio[controls], [tabindex]:not([tabindex="-1"])';

export function Lightbox({ name, src, fallbackSrc, startsConverting, kind, textContent, downloadHref, onClose }: Props) {
  const [videoFailed, setVideoFailed] = useState(false);
  const [activeSrc, setActiveSrc] = useState(src);
  const [converting, setConverting] = useState(kind === "video" && startsConverting === true);
  const dialogRef = useRef<HTMLDivElement>(null);
  const closeRef = useRef<HTMLButtonElement>(null);
  // Callers pass inline arrows; keep the latest in a ref so the effect below runs once.
  const onCloseRef = useRef(onClose);
  onCloseRef.current = onClose;

  useEffect(() => {
    setVideoFailed(false);
    setActiveSrc(src);
    setConverting(kind === "video" && startsConverting === true);
  }, [src, fallbackSrc, kind, startsConverting]);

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

  function onVideoError() {
    if (fallbackSrc && activeSrc !== fallbackSrc) {
      setActiveSrc(fallbackSrc);
      setConverting(true);
      return;
    }
    setConverting(false);
    setVideoFailed(true);
  }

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
            <>
              {converting && (
                <p className="lightbox-status" role="status">
                  Converting video…
                </p>
              )}
              <video
                src={activeSrc}
                controls
                autoPlay
                muted
                playsInline
                onCanPlay={() => setConverting(false)}
                onError={onVideoError}
              />
            </>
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
