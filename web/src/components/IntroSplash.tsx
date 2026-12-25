import { useEffect, useState } from "react";
import { Logo } from "../art/Logo";
import { markIntroSeen, shouldPlayIntro } from "../intro";
import "./intro.css";

// The whole intro stays within 1.8 s: LEAVE_AT starts the fade-out, which lasts FADE_MS.
const LEAVE_AT = 1500;
const FADE_MS = 300;
const SKIP_FADE_MS = 140;
const WORD = ["Pocket", "NAS"];

type Phase = "playing" | "leaving" | "skipping" | "done";

export function IntroSplash() {
  const [start] = useState(() => shouldPlayIntro(window.location.pathname));
  const [phase, setPhase] = useState<Phase>(start ? "playing" : "done");

  // One timeline for the whole life of the component: the timers must outlive phase changes.
  useEffect(() => {
    if (!start) return;
    markIntroSeen();
    const leave = window.setTimeout(() => setPhase((p) => (p === "playing" ? "leaving" : p)), LEAVE_AT);
    const end = window.setTimeout(() => setPhase("done"), LEAVE_AT + FADE_MS);
    const skip = () => setPhase((p) => (p === "playing" ? "skipping" : p));
    window.addEventListener("keydown", skip);
    return () => {
      window.clearTimeout(leave);
      window.clearTimeout(end);
      window.removeEventListener("keydown", skip);
    };
  }, [start]);

  useEffect(() => {
    if (phase !== "skipping") return;
    const end = window.setTimeout(() => setPhase("done"), SKIP_FADE_MS);
    return () => window.clearTimeout(end);
  }, [phase]);

  if (phase === "done") return null;

  let letter = 0;
  return (
    <div className={`intro${phase === "playing" ? "" : ` is-${phase}`}`} onClick={() => setPhase((p) => (p === "playing" ? "skipping" : p))}>
      <p className="sr-only" role="status">
        Loading Pocket NAS
      </p>
      <div className="intro-stage" aria-hidden="true">
        <div className="intro-glow" />
        <div className="intro-ring" />
        <div className="intro-ring intro-ring-late" />
        <div className="intro-mark">
          <Logo size={96} />
        </div>
        <div className="intro-word">
          {WORD.map((word) => (
            <span className="intro-w" key={word}>
              {[...word].map((ch) => (
                <span className="intro-l" style={{ "--i": letter++ } as React.CSSProperties} key={letter}>
                  {ch}
                </span>
              ))}
            </span>
          ))}
        </div>
        <p className="intro-tag">Your files, at home.</p>
      </div>
    </div>
  );
}
