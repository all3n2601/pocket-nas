import { CountBytes } from "./CountBytes";

type Props = {
  /** A finger rather than a mouse. */
  touch: boolean;
  readOnly: boolean;
  count: number;
  bytes: number;
};

/** One quiet line under the map that says what to do next, and changes as you go. */
export function Hint({ touch, readOnly, count, bytes }: Props) {
  let text;
  if (count > 0) {
    text = (
      <>
        Ready to free <strong><CountBytes value={bytes} /></strong>. Tick more, or move {count === 1 ? "it" : "them"} to the trash.
      </>
    );
  } else if (readOnly) {
    text = touch ? "Hold a folder to open it." : "Click a folder to open it.";
  } else {
    text = touch ? "Tap a bubble to select it. Hold a folder to open it." : "Click a folder to open it, tick the circle to select it.";
  }
  return (
    <p key={count > 0 ? "ready" : "idle"} className={`sp-hint muted small${count > 0 ? " is-ready" : ""}`}>
      <span>{text}</span>
    </p>
  );
}
