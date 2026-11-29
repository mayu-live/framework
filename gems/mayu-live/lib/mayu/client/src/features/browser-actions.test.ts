import { afterEach, describe, expect, it, vi } from "vitest";

import { mayuRoot } from "../ui/custom-elements/registry";
import { createBrowserActionHandler } from "./browser-actions";

describe("browser actions", () => {
  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it("navigates with a new history entry by default", () => {
    const navigator = { navigate: vi.fn() };
    const handle = createBrowserActionHandler(navigator);

    handle("navigate", ["?page=2", false]);

    expect(navigator.navigate).toHaveBeenCalledWith("?page=2", true);
  });

  it("replaces the history entry when asked to", () => {
    const navigator = { navigate: vi.fn() };
    const handle = createBrowserActionHandler(navigator);

    handle("navigate", ["?per_page=40", true]);

    expect(navigator.navigate).toHaveBeenCalledWith("?per_page=40", false);
  });

  it("forwards document navigation", () => {
    const navigator = { navigate: vi.fn() };
    createBrowserActionHandler(navigator)("navigate", ["/handler", true, true]);
    expect(navigator.navigate).toHaveBeenCalledWith("/handler", false, true);
  });

  it("shows an alert in the page, without waiting for the user", async () => {
    document.body.innerHTML = "<mayu-ui></mayu-ui>";
    const blocking = vi.spyOn(window, "alert").mockImplementation(() => {});
    const handle = createBrowserActionHandler({ navigate: vi.fn() });

    expect(handle("alert", ["Hello"])).toBeUndefined();

    await vi.waitFor(() =>
      expect(mayuRoot()!.querySelector("mayu-alert")).not.toBeNull(),
    );
    expect(blocking).not.toHaveBeenCalled();
    document.body.innerHTML = "";
  });

  it("warns about unknown actions", () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const handle = createBrowserActionHandler({ navigate: vi.fn() });

    handle("teleport", []);

    expect(warn).toHaveBeenCalledWith("Unknown browser action: teleport");
  });
});
