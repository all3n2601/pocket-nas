import { useMemo } from "react";
import qrcode from "qrcode-generator";

const QUIET_ZONE = 4;

/** Build one compact SVG path: a horizontal run of dark modules per row. */
export function qrPath(value: string): { size: number; d: string } {
  const qr = qrcode(0, "M");
  qr.addData(value);
  qr.make();
  const count = qr.getModuleCount();
  let d = "";
  for (let row = 0; row < count; row++) {
    let col = 0;
    while (col < count) {
      if (!qr.isDark(row, col)) {
        col++;
        continue;
      }
      const start = col;
      while (col < count && qr.isDark(row, col)) col++;
      d += `M${start + QUIET_ZONE} ${row + QUIET_ZONE}h${col - start}v1h-${col - start}z`;
    }
  }
  return { size: count + QUIET_ZONE * 2, d };
}

type Props = { value: string; label?: string; className?: string };

/** A real, scannable QR code drawn as inline SVG (no network, no canvas). */
export function QrCode({ value, label, className }: Props) {
  const { size, d } = useMemo(() => qrPath(value), [value]);
  return (
    <svg
      className={className ?? "qr-code"}
      viewBox={`0 0 ${size} ${size}`}
      role="img"
      aria-label={label ?? `QR code for ${value}`}
      shapeRendering="crispEdges"
      data-modules={size - QUIET_ZONE * 2}
    >
      <rect width={size} height={size} fill="var(--qr-bg)" />
      <path d={d} fill="var(--qr-fg)" />
    </svg>
  );
}
