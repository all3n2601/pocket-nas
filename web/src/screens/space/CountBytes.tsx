import { formatBytes } from "../../utils";
import { useCountUp } from "../housekeeping/hooks";

/**
 * A size that counts up or down to its new value. Screen readers get the final figure once;
 * the figures in between are for the eyes only. With reduced motion it simply changes.
 */
export function CountBytes({ value }: { value: number }) {
  const shown = useCountUp(value, 480);
  return (
    <>
      <span aria-hidden="true">{formatBytes(Math.max(0, Math.round(shown)))}</span>
      <span className="sr-only">{formatBytes(value)}</span>
    </>
  );
}
