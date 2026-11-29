import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import type MayuAlert from "./mayu-alert";
import { showAlert, showConfirm, showPrompt } from "./mayu-alert";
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

  it("has no Cancel button", async () => {
    void showAlert("Hello");
    await vi.advanceTimersByTimeAsync(0);

    const [element] = alerts();
    expect(element.shadowRoot!.getElementById("cancel")!.hidden).toBe(true);
    await dismiss(element);
  });
});

describe("a confirm in mayu-alert", () => {
  beforeEach(() => {
    document.body.innerHTML = "<mayu-ui></mayu-ui>";
    vi.useFakeTimers();
  });

  afterEach(() => {
    document.body.innerHTML = "";
    vi.useRealTimers();
  });

  async function answerOf(act: (element: MayuAlert) => void) {
    let answer: boolean | undefined;
    void showConfirm("Delete?").then((value) => (answer = value));
    await vi.advanceTimersByTimeAsync(0);

    const [element] = alerts();
    expect(element.shadowRoot!.getElementById("cancel")!.hidden).toBe(false);
    expect(answer).toBeUndefined();

    act(element);
    await vi.advanceTimersByTimeAsync(200);
    return answer;
  }

  it("is true for OK", async () => {
    expect(
      await answerOf((element) =>
        element.shadowRoot!.getElementById("ok")!.click(),
      ),
    ).toBe(true);
  });

  it("is false for Cancel", async () => {
    expect(
      await answerOf((element) =>
        element.shadowRoot!.getElementById("cancel")!.click(),
      ),
    ).toBe(false);
  });

  it("is false for Escape", async () => {
    expect(
      await answerOf((element) =>
        dialog(element).dispatchEvent(
          new Event("cancel", { cancelable: true }),
        ),
      ),
    ).toBe(false);
  });
});

describe("a prompt in mayu-alert", () => {
  beforeEach(() => {
    document.body.innerHTML = "<mayu-ui></mayu-ui>";
    vi.useFakeTimers();
  });

  afterEach(() => {
    document.body.innerHTML = "";
    vi.useRealTimers();
  });

  function input(element: MayuAlert) {
    return element.shadowRoot!.getElementById("input") as HTMLInputElement;
  }

  async function answerOf(act: (element: MayuAlert) => void) {
    let answer: string | null | undefined;
    void showPrompt("Name?", "you").then((value) => (answer = value));
    await vi.advanceTimersByTimeAsync(0);

    const [element] = alerts();
    expect(input(element).hidden).toBe(false);
    expect(input(element).value).toBe("you");
    expect(element.shadowRoot!.activeElement).toBe(input(element));

    input(element).value = "Mayu";
    act(element);
    await vi.advanceTimersByTimeAsync(200);
    return answer;
  }

  it("is what the user typed, for OK", async () => {
    expect(
      await answerOf((element) =>
        element.shadowRoot!.getElementById("ok")!.click(),
      ),
    ).toBe("Mayu");
  });

  it("is what the user typed, for Enter in the field", async () => {
    expect(
      await answerOf((element) =>
        input(element).dispatchEvent(
          new KeyboardEvent("keydown", { key: "Enter" }),
        ),
      ),
    ).toBe("Mayu");
  });

  it("is null for Cancel", async () => {
    expect(
      await answerOf((element) =>
        element.shadowRoot!.getElementById("cancel")!.click(),
      ),
    ).toBeNull();
  });

  it("has no field in an alert or a confirm", async () => {
    void showConfirm("Sure?");
    await vi.advanceTimersByTimeAsync(0);

    expect(input(alerts()[0]).hidden).toBe(true);
  });
});
