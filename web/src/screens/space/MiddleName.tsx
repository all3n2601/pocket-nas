/**
 * A file name that is cut in the middle when it does not fit, so the ending (".zip") stays.
 * The whole name is there for a screen reader and for a tooltip.
 */
export function MiddleName({ name, className, title }: { name: string; className?: string; title?: string }) {
  const ext = name.match(/\.[A-Za-z0-9]{1,6}$/);
  let tail = ext ? Math.min(name.length - 1, ext[0].length + 4) : 0;
  // Start the ending at the last word break near it ("copy.zip", not "opy.zip") when that stays short.
  const brk = Math.max(name.lastIndexOf(" "), name.lastIndexOf("-"), name.lastIndexOf("_"), name.lastIndexOf("("));
  if (ext && brk > 0 && name.length - brk - 1 <= 9 && name.length - brk - 1 >= tail) tail = name.length - brk - 1;
  if (tail < 1 || name.length < 14) {
    return (
      <span className={className} title={title}>
        {name}
      </span>
    );
  }
  return (
    <span className={`${className ?? ""} sp-mid`} title={title ?? name}>
      <span className="sr-only">{name}</span>
      <span className="sp-mid-head" aria-hidden="true">
        {name.slice(0, name.length - tail)}
      </span>
      <span className="sp-mid-tail" aria-hidden="true">
        {name.slice(name.length - tail)}
      </span>
    </span>
  );
}
