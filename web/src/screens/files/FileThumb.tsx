import { useState } from "react";
import { thumbUrl } from "../../api";
import { FileIcon } from "../../art/FileIcon";
import { fileKind } from "../../fileKind";
import type { FileEntry } from "../../types";
import { isImageFilename } from "../../utils";
import { thumbSizeFor } from "./helpers";

type Props = {
  shareId: number;
  entry: FileEntry;
  /** Icon size, and the width and height the browser reserves before the picture arrives. */
  size: number;
  /** Largest CSS size in pixels the picture is shown at. Picks the thumbnail resolution. Defaults to `size`. */
  box?: number;
};

export function FileThumb({ shareId, entry, size, box = size }: Props) {
  const [failed, setFailed] = useState(false);
  if (!entry.is_dir && isImageFilename(entry.name) && !failed) {
    const dpr = typeof window === "undefined" ? 1 : window.devicePixelRatio || 1;
    return (
      <img
        className="thumb"
        alt=""
        loading="lazy"
        decoding="async"
        width={size}
        height={size}
        src={thumbUrl(shareId, entry.path, thumbSizeFor(box, dpr), entry.modified_at)}
        // Formats the server cannot decode (and any other failure) show the type icon instead.
        onError={() => setFailed(true)}
      />
    );
  }
  return <FileIcon kind={fileKind(entry.name, entry.is_dir)} size={size} />;
}
