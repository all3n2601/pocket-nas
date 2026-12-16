import { useState } from "react";
import { FileIcon } from "../../art/FileIcon";
import { fileKind } from "../../fileKind";
import type { FileEntry } from "../../types";
import { isImageFilename } from "../../utils";
import { mediaUrl } from "./helpers";

type Props = { shareId: number; entry: FileEntry; size: number };

export function FileThumb({ shareId, entry, size }: Props) {
  const [failed, setFailed] = useState(false);
  if (!entry.is_dir && isImageFilename(entry.name) && !failed) {
    return (
      <img
        className="thumb"
        alt=""
        loading="lazy"
        width={size}
        height={size}
        src={mediaUrl(shareId, entry.path)}
        onError={() => setFailed(true)}
      />
    );
  }
  return <FileIcon kind={fileKind(entry.name, entry.is_dir)} size={size} />;
}
