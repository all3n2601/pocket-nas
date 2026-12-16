import { render } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { Skeleton } from "./Skeleton";

describe("Skeleton", () => {
  it("is hidden from assistive tech and sized by props", () => {
    const { container } = render(<Skeleton width="120px" height="14px" radius="6px" />);
    const el = container.firstElementChild as HTMLElement;
    expect(el).toHaveAttribute("aria-hidden", "true");
    expect(el.style.width).toBe("120px");
    expect(el.style.height).toBe("14px");
    expect(el.style.borderRadius).toBe("6px");
    expect(el).toHaveClass("skeleton");
  });
});
