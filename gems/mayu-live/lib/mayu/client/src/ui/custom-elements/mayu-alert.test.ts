import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import type MayuAlert from "./mayu-alert";
import { showAlert } from "./mayu-alert";
import { mayuRoot } from "./registry";

function alerts() {
  return [...mayuRoot()!.querySelectorAll<MayuAlert>("mayu-alert")];
}

function dialog(element: MayuAlert) {
  return element.shadowRoot!.querySelector("dialog")!;
}

function message(element: MayuAlert) {
  return element.shadowRoot!.getElementById("message")!.textContent;
}

async function dismiss(element: MayuAlert) {
  element.shadowRoot!.getElementById("ok")!.click();
  await vi.advanceTimersByTimeAsync(200);
}

describe("mayu-alert", () => {
  beforeEach(() => {
    document.body.innerHTML = "<mayu-ui></mayu-ui>";
    vi.useFakeTimers();
  });

  afterEach(() => {
    document.body.innerHTML = "";
    vi.useRealTimers();
  });

  it("shows the message in a modal dialog until it is dismissed", async () => {
    let dismissed = false;
    void showAlert("Hello\nworld").then(() => (dismissed = true));
    await vi.advanceTimersByTimeAsync(0);

    const [element] = alerts();
    expect(element.parentNode).toBe(mayuRoot());
    expect(dialog(element).open).toBe(true);
    expect(message(element)).toBe("Hello\nworld");
    expect(dismissed).toBe(false);

    await dismiss(element);

    expect(dismissed).toBe(true);
    expect(alerts()).toEqual([]);
  });

  it("is dismissed with Escape", async () => {
    let dismissed = false;
    void showAlert("Hello").then(() => (dismissed = true));
    await vi.advanceTimersByTimeAsync(0);

    const cancel = new Event("cancel", { cancelable: true });
    dialog(alerts()[0]).dispatchEvent(cancel);
    await vi.advanceTimersByTimeAsync(200);

    expect(cancel.defaultPrevented).toBe(true);
    expect(dismissed).toBe(true);
  });

  it("shows one alert at a time, in order", async () => {
    void showAlert("first");
    void showAlert("second");
    await vi.advanceTimersByTimeAsync(0);

    expect(alerts().map(message)).toEqual(["first"]);

    await dismiss(alerts()[0]);

    expect(alerts().map(message)).toEqual(["second"]);
    await dismiss(alerts()[0]);
  });
});
