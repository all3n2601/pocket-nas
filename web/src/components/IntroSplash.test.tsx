import { act, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { writeIntroPref } from "../intro";
import { IntroSplash } from "./IntroSplash";

function mockReducedMotion(reduced: boolean) {
  vi.stubGlobal(
    "matchMedia",
    vi.fn().mockImplementation((q: string) => ({ matches: reduced && q.includes("reduce"), media: q })),
  );
}

function at(path: string) {
  window.history.replaceState(null, "", path);
}

const intro = () => document.querySelector(".intro");

async function tick(ms: number) {
  await act(async () => {
    await vi.advanceTimersByTimeAsync(ms);
  });
}

beforeEach(() => {
  vi.useFakeTimers({ shouldAdvanceTime: true });
  mockReducedMotion(false);
  at("/home");
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  localStorage.clear();
  sessionStorage.clear();
  at("/");
});

describe("IntroSplash", () => {
  it("plays with an accessible status and decorative art", () => {
    render(<IntroSplash />);
    expect(screen.getByRole("status")).toHaveTextContent("Loading Pocket NAS");
    const stage = intro()?.querySelector(".intro-stage");
    expect(stage).toHaveAttribute("aria-hidden", "true");
    expect(stage?.textContent).toContain("Your files, at home.");
  });

  it("is removed from the DOM once the animation is over", async () => {
    render(<IntroSplash />);
    await tick(1000);
    expect(intro()).toBeInTheDocument();
    await tick(1000);
    expect(intro()).toBeNull();
  });

  it("never outlasts 1.8 seconds, even when time passes in small steps", async () => {
    render(<IntroSplash />);
    for (let t = 0; t < 1800; t += 50) await tick(50);
    expect(intro()).toBeNull();
  });

  it("fades out before it is removed", async () => {
    render(<IntroSplash />);
    await tick(1550);
    expect(intro()).toHaveClass("is-leaving");
  });

  it("plays only once per browser session", async () => {
    const first = render(<IntroSplash />);
    await tick(2000);
    first.unmount();
    render(<IntroSplash />);
    expect(intro()).toBeNull();
  });

  it("is skipped by a click", async () => {
    render(<IntroSplash />);
    await userEvent.setup({ advanceTimers: vi.advanceTimersByTime }).click(intro() as Element);
    await tick(250);
    expect(intro()).toBeNull();
  });

  it("is skipped by any key", async () => {
    render(<IntroSplash />);
    await userEvent.setup({ advanceTimers: vi.advanceTimersByTime }).keyboard("x");
    await tick(250);
    expect(intro()).toBeNull();
  });

  it("does not steal focus", async () => {
    render(
      <>
        <input aria-label="username" autoFocus />
        <IntroSplash />
      </>,
    );
    expect(screen.getByLabelText("username")).toHaveFocus();
    await tick(2000);
    expect(screen.getByLabelText("username")).toHaveFocus();
  });

  it("does not render when the preference is off", () => {
    writeIntroPref(false);
    render(<IntroSplash />);
    expect(intro()).toBeNull();
  });

  it("does not render under reduced motion", () => {
    mockReducedMotion(true);
    render(<IntroSplash />);
    expect(intro()).toBeNull();
  });

  it("does not render on public link pages", () => {
    at("/s/abc123");
    render(<IntroSplash />);
    expect(intro()).toBeNull();
  });
});
