import { useEffect, useRef, useState } from "react";
import { Icon } from "../../art/Icon";
import { conversionLabel, useVideoConversion } from "./useVideoConversion";

type Props = {
  name: string;
  src: string;
  fallbackSrc?: string;
  startsConverting?: boolean;
  /**
   * Which video this is on the server. With it, converting shows real progress and can be
   * cancelled; without it a converted stream is simply loaded and waited for.
   */
  convert?: { shareId: number; path: string };
  kind: "image" | "video" | "audio" | "text";
  textContent?: string;
  downloadHref?: string;
  onClose: () => void;
};

const FOCUSABLE = 'button, [href], input, select, textarea, video[controls], audio[controls], [tabindex]:not([tabindex="-1"])';

export function Lightbox({ name, src, fallbackSrc, startsConverting, convert, kind, textContent, downloadHref, onClose }: Props) {
  const [videoFailed, setVideoFailed] = useState(false);
  const [activeSrc, setActiveSrc] = useState(src);
  const [converting, setConverting] = useState(kind === "video" && startsConverting === true && !convert);
  const [serverConverting, setServerConverting] = useState(kind === "video" && startsConverting === true && !!convert);
  const dialogRef = useRef<HTMLDivElement>(null);
  const closeRef = useRef<HTMLButtonElement>(null);
  const conversion = useVideoConversion(convert?.shareId ?? 0, convert?.path ?? "", serverConverting && !!convert);
  // Callers pass inline arrows; keep the latest in a ref so the effect below runs once.
  const onCloseRef = useRef(onClose);
  onCloseRef.current = onClose;

  useEffect(() => {
    setVideoFailed(false);
    setActiveSrc(src);
    setConverting(kind === "video" && startsConverting === true && !convert);
    setServerConverting(kind === "video" && startsConverting === true && !!convert);
    // eslint-disable-next-line react-hooks/exhaustive-deps -- only a different video resets this
  }, [src, fallbackSrc, kind, startsConverting, convert?.shareId, convert?.path]);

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
      if (convert) setServerConverting(true);
      else setConverting(true);
      return;
    }
    setConverting(false);
    setServerConverting(false);
    setVideoFailed(true);
  }

  const downloadOriginal = downloadHref && (
    <a href={downloadHref} download>
      Download original instead
    </a>
  );

  function conversionView() {
    const { phase, status } = conversion;
    if (phase === "ready") {
      return (
        <video
          src={activeSrc}
          controls
          autoPlay
          muted
          playsInline
          onError={() => {
            setServerConverting(false);
            setVideoFailed(true);
          }}
        />
      );
    }
    if (phase === "failed" || phase === "cancelled") {
      const message =
        phase === "cancelled" ? "Conversion cancelled." : conversion.error ?? "The video could not be converted.";
      return (
        <div className="lightbox-error" role="alert">
          <p>{phase === "failed" ? `Could not convert this video. ${message}` : message}</p>
          <div className="lightbox-actions">
            {!conversion.unsupported && (
              <button type="button" className="ghost" onClick={conversion.retry}>
                Try again
              </button>
            )}
            {downloadOriginal}
          </div>
        </div>
      );
    }
    const percent = status?.percent ?? null;
    return (
      <div className="lightbox-convert">
        <p className="lightbox-convert-label">{phase === "starting" ? "Preparing to convert…" : conversionLabel(status)}</p>
        <div
          className="lightbox-convert-bar"
          role="progressbar"
          aria-label="Conversion progress"
          aria-valuemin={0}
          aria-valuemax={100}
          aria-valuenow={percent ?? undefined}
          data-indeterminate={percent == null}
        >
          <span style={percent == null ? undefined : { width: `${percent}%` }} />
        </div>
        <span className="lightbox-sr" role="status">
          {status?.state === "queued" ? "Waiting for another conversion to finish." : "Converting the video for playback."}
        </span>
        <button type="button" className="ghost lightbox-convert-cancel" onClick={conversion.cancel}>
          Cancel
        </button>
      </div>
    );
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
          ) : serverConverting && convert ? (
            conversionView()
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
