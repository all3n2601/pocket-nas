import { render } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import type { FileKind } from "../fileKind";
import { FileIcon } from "./FileIcon";
import { Icon, ICON_NAMES } from "./Icon";
import { AssistantArt, ConnectArt, EmptyFavorites, EmptyFolder, EmptyPhotos, EmptyTrash, FilesHeroArt, OfflineShare, ShieldArt } from "./Illustrations";
import { Logo } from "./Logo";
import { ProgressRing } from "./ProgressRing";
import { StorageRing } from "./StorageRing";

const KINDS: FileKind[] = ["folder", "image", "video", "audio", "doc", "sheet", "archive", "code", "other"];

describe("StorageRing", () => {
  it("labels and shows the used percent", () => {
    const { getByRole, getByText } = render(<StorageRing used={50} total={100} kind="internal" label="Main" />);
    expect(getByRole("img")).toHaveAttribute("aria-label", "Main: 50% used");
    expect(getByText("50%")).toBeInTheDocument();
  });

  it("shows 0% for an empty total without NaN anywhere", () => {
    const { container, getByText } = render(<StorageRing used={5} total={0} kind="unknown" label="Odd" />);
    expect(getByText("0%")).toBeInTheDocument();
    expect(container.innerHTML).not.toContain("NaN");
  });

  it("clamps overfull disks to 100%", () => {
    const { getByText } = render(<StorageRing used={150} total={100} kind="external" label="Big" />);
    expect(getByText("100%")).toBeInTheDocument();
  });

  it("marks near-full disks critical", () => {
    const { container } = render(<StorageRing used={95} total={100} kind="internal" label="Full" />);
    expect(container.querySelector(".is-critical")).not.toBeNull();
    const ok = render(<StorageRing used={50} total={100} kind="internal" label="Fine" />);
    expect(ok.container.querySelector(".is-critical")).toBeNull();
  });
});

describe("ProgressRing", () => {
  it("exposes determinate progress as a percentage", () => {
    const { getByRole } = render(<ProgressRing value={0.4} />);
    expect(getByRole("progressbar")).toHaveAttribute("aria-valuenow", "40");
  });

  it("clamps out-of-range values", () => {
    const { getByRole } = render(<ProgressRing value={2} />);
    expect(getByRole("progressbar")).toHaveAttribute("aria-valuenow", "100");
  });

  it("is indeterminate for null", () => {
    const { getByRole } = render(<ProgressRing value={null} />);
    expect(getByRole("progressbar")).not.toHaveAttribute("aria-valuenow");
  });
});

describe("FileIcon", () => {
  it.each(KINDS)("renders an svg tagged %s", (kind) => {
    const { container } = render(<FileIcon kind={kind} />);
    const svg = container.querySelector("svg");
    expect(svg).not.toBeNull();
    expect(svg).toHaveAttribute("data-kind", kind);
  });
});

describe("Icon", () => {
  it.each([...ICON_NAMES])("renders %s", (name) => {
    const { container } = render(<Icon name={name} />);
    const svg = container.querySelector("svg");
    expect(svg).toHaveAttribute("aria-hidden", "true");
    expect(svg?.querySelectorAll("path,circle,rect,line").length).toBeGreaterThan(0);
  });
});

describe("Logo", () => {
  it("only flickers when animated", () => {
    expect(render(<Logo animated={false} />).container.querySelector(".flicker")).toBeNull();
    expect(render(<Logo animated />).container.querySelector(".flicker")).not.toBeNull();
  });

  it("shows the wordmark on request", () => {
    expect(render(<Logo wordmark />).getByText("Pocket NAS")).toBeInTheDocument();
  });
});

describe("Illustrations", () => {
  it.each([EmptyFolder, EmptyPhotos, OfflineShare, EmptyTrash, EmptyFavorites, FilesHeroArt, AssistantArt, ConnectArt, ShieldArt])("renders an aria-hidden svg", (Ill) => {
    const { container } = render(<Ill />);
    expect(container.querySelector("svg")).toHaveAttribute("aria-hidden", "true");
  });
});
