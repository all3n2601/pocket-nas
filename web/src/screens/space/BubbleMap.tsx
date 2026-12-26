import { useRef, type CSSProperties, type PointerEvent } from "react";
import type { SpaceItem } from "../../types";
import { formatBytes } from "../../utils";
import { plural } from "../housekeeping/format";
import type { Bubble, GroupBubble, ItemBubble } from "./bubbles";
import { categoryOf } from "./categories";
import { planLabel, textWidth } from "./labels";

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
const RING_MIN_R = 50;

/** The map of bubbles. Pointer only: the list beside it is the keyboard and screen reader version. */
export function BubbleMap(props: MapProps) {
  const { bubbles, width, height, label, hot, leaving, arrive } = props;
  // The one worth looking at first: the biggest thing that is not a pile of small ones.
  const items = bubbles.filter((b): b is ItemBubble => b.kind === "item");
  const biggest = items.length > 1 ? items.reduce((m, b) => (b.item.size > m.item.size ? b : m)).id : null;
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
        <BubbleView key={bubble.id} bubble={bubble} n={n} chosen={leaving === bubble.id} biggest={bubble.id === biggest} {...props} />
      ))}
    </svg>
  );
}

function BubbleView({ bubble, n, chosen, biggest, ...props }: { bubble: Bubble; n: number; chosen: boolean; biggest: boolean } & MapProps) {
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

  const name = isGroup ? `${(bubble as GroupBubble).count} smaller` : (item as SpaceItem).name;
  const meta = isGroup ? "items" : isDir ? plural((item as SpaceItem).files, "file") : "";
  const sizeText = formatBytes(bubble.kind === "group" ? bubble.bytes : bubble.item.size);
  // The inner ring only earns its place on a bubble big enough to leave the words room.
  const ring = (isDir || isGroup) && r >= RING_MIN_R;
  const plan = planLabel({ name, sizeText, meta, r, ring, glyph: ring && r >= 52 });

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
          {isDir && ring && <circle className="sp-ring" r={Math.max(1, r * 0.86)} />}
          {isGroup && ring && <circle className="sp-ring is-dashed" r={Math.max(1, r * 0.86)} />}
          {plan && plan.glyphY !== null && (
            <path
              className="sp-glyph"
              transform={`translate(-9 ${plan.glyphY - 1}) scale(0.75)`}
              d={isGroup ? "M6 12h.01M12 12h.01M18 12h.01" : "M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7Z"}
            />
          )}
          {plan &&
            plan.lines.map((line, k) => (
              <text key={k} className="sp-name" textAnchor="middle" y={plan.nameY[k]} style={{ fontSize: plan.font }}>
                {line}
              </text>
            ))}
          {plan && plan.sizeY !== null && (
            <text className="sp-size" textAnchor="middle" y={plan.sizeY} style={{ fontSize: plan.sizeFont }}>
              {sizeText}
            </text>
          )}
          {plan && plan.metaY !== null && (
            <text className="sp-meta" textAnchor="middle" y={plan.metaY} style={{ fontSize: plan.metaFont }}>
              {meta}
            </text>
          )}
          {isGroup && !plan && r >= 16 && (
            <text className="sp-name" textAnchor="middle" y={4} style={{ fontSize: Math.max(11, Math.min(16, r * 0.5)) }}>
              +{(bubble as GroupBubble).count}
            </text>
          )}
          {biggest && r >= 40 && <Crown r={r} />}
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

const CROWN_FONT = 10.5;

/** A small tag on the biggest bubble, up on its left, so the eye goes to the best thing to clear first. */
function Crown({ r }: { r: number }) {
  const w = Math.round(textWidth("Biggest", CROWN_FONT) + 30);
  const at = r * 0.707;
  return (
    <g className="sp-crown" transform={`translate(${-at} ${-at})`} aria-hidden="true">
      <rect x={-w / 2} y={-10} width={w} height={20} rx={10} />
      <path className="sp-crown-mark" transform={`translate(${-w / 2 + 8} -5) scale(0.82)`} d="M1 9 2 3.5 4.8 6.2 7 2 9.2 6.2 12 3.5 13 9Z" />
      <text x={-w / 2 + 25} y={3.7} style={{ fontSize: CROWN_FONT }}>
        Biggest
      </text>
    </g>
  );
}
