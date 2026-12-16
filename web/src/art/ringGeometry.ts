export type RingGeometry = { percent: number; circumference: number; dashOffset: number };

export function ringGeometry(used: number, total: number, radius: number): RingGeometry {
  const valid = Number.isFinite(used) && Number.isFinite(total) && total > 0;
  const percent = valid ? Math.min(100, Math.max(0, (used / total) * 100)) : 0;
  const circumference = 2 * Math.PI * radius;
  return { percent, circumference, dashOffset: circumference * (1 - percent / 100) };
}
