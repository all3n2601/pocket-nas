import { useRef, type CSSProperties, type PointerEvent } from "react";
import type { SpaceItem } from "../../types";
import { formatBytes } from "../../utils";
import { plural } from "../housekeeping/format";
import type { Bubble, GroupBubble } from "./bubbles";
import { categoryOf } from "./categories";

export type MapProps = {
  bubbles: Bubble[];
  width: number;
  height: number;
  /** Total bytes of the folder, for each bubble's share. */
  total: number;
  label: string;
  isSelected: (item: SpaceItem) => boolean;
  /** Ticked because a folder above it is ticked. */
  isCovered: (item: SpaceItem) => boolean;
  hot: string | null;
  onHot: (id: string | null) => void;
  onOpen: (item: SpaceItem) => void;
  onToggle: (item: SpaceItem) => void;
  onOpenGroup: () => void;
  /** Id of the bubble being zoomed into, or "back" while going up a level. */
  leaving: string | null;
  /** Which way the bubbles arrive: zooming in to a folder, or out of one. */
  arrive: "in" | "out" | "none";
  readOnly: boolean;
  /** A touch device: taps tick, a long press opens. */
  onTap: (item: SpaceItem | null) => void;
};

const LONG_PRESS_MS = 520;

function fits(name: string, r: number, size: number): string {
  const room = Math.floor((r * 2 * 0.8) / (size * 0.56));
  if (name.length <= room) return name;
  if (room < 4) return "";
  return `${name.slice(0, room - 1).trimEnd()}…`;
}

/** The map of bubbles. Pointer only: the list beside it is the keyboard and screen reader version. */
export function BubbleMap(props: MapProps) {
  const { bubbles, width, height, label, hot, leaving, arrive } = props;
  return (
    <svg
      className="sp-svg"
      width={width}
      height={height}
      viewBox={`0 0 ${width} ${height}`}
      role="img"
      aria-label={label}
      data-arrive={arrive}
      data-leaving={leaving ? "yes" : undefined}
      data-hot={hot ? "yes" : undefined}
    >
      {bubbles.map((bubble, n) => (
        <BubbleView key={bubble.id} bubble={bubble} n={n} chosen={leaving === bubble.id} {...props} />
      ))}
    </svg>
  );
}

function BubbleView({ bubble, n, chosen, ...props }: { bubble: Bubble; n: number; chosen: boolean } & MapProps) {
  const { x, y, r } = bubble;
  const isGroup = bubble.kind === "group";
  const item = bubble.kind === "item" ? bubble.item : null;
  const selected = item ? props.isSelected(item) : false;
  const covered = item ? props.isCovered(item) : false;
  const isDir = item?.is_dir ?? false;
  const press = useRef<{ timer: number; fired: boolean; touch: boolean } | null>(null);

  const cat = item ? categoryOf(item) : "other";
  const float: CSSProperties = {
    animationDuration: `${6.5 + (n % 5) * 0.9}s`,
    animationDelay: `${-((n * 1.37) % 6)}s`,
  };
  const slot: CSSProperties = { transform: `translate(${x}px, ${y}px)` };
  const enter: CSSProperties = { "--n": Math.min(n, 22) } as CSSProperties;

  const fontName = Math.max(11, Math.min(24, r * 0.17));
  const showName = r >= 34;
  const showSize = r >= 44;
  const showMeta = r >= 62;
  const showGlyph = r >= 52 && (isDir || isGroup);
  const lineGap = fontName * 1.32;
  const lines = 1 + (showSize ? 1 : 0) + (showMeta ? 1 : 0);
  const top = -((lines - 1) * lineGap) / 2 + (showGlyph ? 8 : 0);

  const name = isGroup ? `${(bubble as GroupBubble).count} smaller` : (item as SpaceItem).name;
  const meta = isGroup
    ? "items"
    : isDir
      ? plural((item as SpaceItem).files, "file")
      : "";

  function down(event: PointerEvent) {
    const touch = event.pointerType === "touch" || event.pointerType === "pen";
    press.current = { timer: 0, fired: false, touch };
    if (touch && item && isDir) {
      const state = press.current;
      state.timer = window.setTimeout(() => {
        state.fired = true;
        props.onOpen(item);
      }, LONG_PRESS_MS);
    }
  }
  function cancelPress() {
    if (press.current?.timer) window.clearTimeout(press.current.timer);
  }
  function click(event: React.MouseEvent) {
    event.stopPropagation();
    const state = press.current;
    press.current = null;
    cancelPress();
    if (state?.fired) return;
    if (isGroup) return props.onOpenGroup();
    if (!item) return;
    if (state?.touch) {
      props.onTap(item);
      if (!props.readOnly && !covered) props.onToggle(item);
      return;
    }
    if (isDir) props.onOpen(item);
    else if (!props.readOnly && !covered) props.onToggle(item);
  }
  function check(event: React.MouseEvent) {
    event.stopPropagation();
    if (item && !props.readOnly && !covered) props.onToggle(item);
  }

  const hotNow = props.hot === bubble.id;
  const classes = [
    "sp-bubble",
    `sp-cat-${cat}`,
    isGroup ? "is-group" : isDir ? "is-folder" : "is-file",
    selected || covered ? "is-selected" : "",
    covered ? "is-covered" : "",
    hotNow ? "is-hot" : "",
    chosen ? "is-chosen" : "",
  ]
    .filter(Boolean)
    .join(" ");
  const badge = r * 0.707;

  return (
    <g className="sp-slot" style={slot}>
      <g className="sp-float" style={float}>
        <g
          className={classes}
          style={enter}
          data-id={bubble.id}
          data-testid={isGroup ? "bubble-smaller" : `bubble-${(item as SpaceItem).name}`}
          onPointerEnter={(e) => e.pointerType === "mouse" && props.onHot(bubble.id)}
          onPointerLeave={(e) => {
            if (e.pointerType === "mouse") props.onHot(null);
            cancelPress();
          }}
          onPointerDown={down}
          onPointerUp={cancelPress}
          onPointerCancel={cancelPress}
          onClick={click}
          onContextMenu={(e) => e.preventDefault()}
        >
          <circle className="sp-halo" r={r + 7} />
          <circle className="sp-body" r={Math.max(1, r - 1)} />
          {isDir && <circle className="sp-ring" r={Math.max(1, r * 0.86)} />}
          {isGroup && <circle className="sp-ring is-dashed" r={Math.max(1, r * 0.86)} />}
          {showGlyph && (
            <path
              className="sp-glyph"
              transform={`translate(-9 ${top - lineGap - 8}) scale(0.75)`}
              d={isGroup ? "M6 12h.01M12 12h.01M18 12h.01" : "M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7Z"}
            />
          )}
          {showName && (
            <text className="sp-name" textAnchor="middle" y={top} style={{ fontSize: fontName }}>
              {fits(name, r, fontName)}
            </text>
          )}
          {showName && showSize && (
            <text className="sp-size" textAnchor="middle" y={top + lineGap} style={{ fontSize: fontName * 0.9 }}>
              {formatBytes(bubble.kind === "group" ? bubble.bytes : bubble.item.size)}
            </text>
          )}
          {showName && showMeta && meta && (
            <text className="sp-meta" textAnchor="middle" y={top + lineGap * 2} style={{ fontSize: fontName * 0.82 }}>
              {meta}
            </text>
          )}
          {item && !props.readOnly && (
            <g className="sp-check" transform={`translate(${badge} ${-badge})`} onClick={check}>
              <circle className="sp-check-hit" r={Math.min(20, Math.max(14, r * 0.34))} />
              <circle className="sp-check-dot" r={Math.min(12, Math.max(8, r * 0.2))} />
              <path className="sp-check-mark" d="M-4.2 0.2 -1.2 3.2 4.4 -3" />
            </g>
          )}
        </g>
      </g>
    </g>
  );
}
