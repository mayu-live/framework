import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const { showAlert, showConfirm, showPrompt } = vi.hoisted(() => ({
  showAlert: vi.fn(async (_message: string) => undefined),
  showConfirm: vi.fn(async (_message: string) => true),
  showPrompt: vi.fn(
    async (_message: string, value: string): Promise<string | null> => value,
  ),
}));

vi.mock("../ui/custom-elements/mayu-alert", () => ({
  showAlert,
  showConfirm,
  showPrompt,
}));

import { createBrowserActionHandler } from "./browser-actions";

// An outbox that is connected or not, and remembers what it was sent.
function fakeOutbox(connected = true) {
  const listeners: Array<() => void> = [];
  const outbox = {
    connected,
    sent: [] as unknown[],
    send: vi.fn(async (event: unknown) => {
      if (!outbox.connected) return false;
      outbox.sent.push(event);
      return true;
    }),
    onConnect: (listener: () => void) => listeners.push(listener),
    connect() {
      outbox.connected = true;
      listeners.forEach((listener) => listener());
    },
  };
  return outbox;
}

describe("browser actions", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    showConfirm.mockImplementation(async () => true);
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it("navigates with a new history entry by default", () => {
    const navigator = { navigate: vi.fn() };
    const handle = createBrowserActionHandler(navigator, fakeOutbox());

    handle("navigate", ["?page=2", false]);

    expect(navigator.navigate).toHaveBeenCalledWith("?page=2", true);
  });

  it("replaces the history entry when asked to", () => {
    const navigator = { navigate: vi.fn() };
    const handle = createBrowserActionHandler(navigator, fakeOutbox());

    handle("navigate", ["?per_page=40", true]);

    expect(navigator.navigate).toHaveBeenCalledWith("?per_page=40", false);
  });

  it("forwards document navigation", () => {
    const navigator = { navigate: vi.fn() };
    createBrowserActionHandler(navigator, fakeOutbox())("navigate", [
      "/handler",
      true,
      true,
    ]);
    expect(navigator.navigate).toHaveBeenCalledWith("/handler", false, true);
  });

  it("shows an alert in the page, without waiting for the user", async () => {
    const blocking = vi.spyOn(window, "alert").mockImplementation(() => {});
    showAlert.mockReturnValue(new Promise(() => undefined));
    const handle = createBrowserActionHandler(
      { navigate: vi.fn() },
      fakeOutbox(),
    );

    expect(handle("alert", ["Hello"])).toBeUndefined();

    await vi.waitFor(() => expect(showAlert).toHaveBeenCalledWith("Hello"));
    expect(blocking).not.toHaveBeenCalled();
  });

  it("asks the user and sends the answer to the server", async () => {
    const outbox = fakeOutbox();
    const handle = createBrowserActionHandler({ navigate: vi.fn() }, outbox);
    showConfirm.mockResolvedValueOnce(true).mockResolvedValueOnce(false);

    expect(handle("confirm", ["q1", "Delete?"])).toBeUndefined();
    handle("confirm", ["q2", "Really?"]);

    await vi.waitFor(() =>
      expect(outbox.sent).toEqual([
        ["Reply", "q1", true],
        ["Reply", "q2", false],
      ]),
    );
    expect(showConfirm.mock.calls).toEqual([["Delete?"], ["Really?"]]);
  });

  it("asks for a line of text and sends what the user typed, or null", async () => {
    const outbox = fakeOutbox();
    const handle = createBrowserActionHandler({ navigate: vi.fn() }, outbox);
    showPrompt.mockResolvedValueOnce("Mayu").mockResolvedValueOnce(null);

    handle("prompt", ["q1", "Name?", "you"]);
    handle("prompt", ["q2", "Name?", ""]);

    await vi.waitFor(() =>
      expect(outbox.sent).toEqual([
        ["Reply", "q1", "Mayu"],
        ["Reply", "q2", null],
      ]),
    );
    expect(showPrompt.mock.calls[0]).toEqual(["Name?", "you"]);
  });

  it("shows a question once, however often it arrives", async () => {
    const outbox = fakeOutbox();
    const handle = createBrowserActionHandler({ navigate: vi.fn() }, outbox);

    handle("confirm", ["q1", "Delete?"]);
    handle("confirm", ["q1", "Delete?"]);

    await vi.waitFor(() =>
      expect(outbox.sent).toEqual([["Reply", "q1", true]]),
    );
    expect(showConfirm).toHaveBeenCalledTimes(1);
  });

  it("keeps an answer given without a connection until there is one", async () => {
    const outbox = fakeOutbox(false);
    const handle = createBrowserActionHandler({ navigate: vi.fn() }, outbox);

    handle("confirm", ["q1", "Delete?"]);
    await vi.waitFor(() => expect(showConfirm).toHaveBeenCalled());
    await new Promise((resolve) => setTimeout(resolve, 0));
    expect(outbox.sent).toEqual([]);

    outbox.connect();

    await vi.waitFor(() =>
      expect(outbox.sent).toEqual([["Reply", "q1", true]]),
    );
  });

  it("answers no when the question can't be shown", async () => {
    vi.spyOn(console, "error").mockImplementation(() => undefined);
    const outbox = fakeOutbox();
    const handle = createBrowserActionHandler({ navigate: vi.fn() }, outbox);
    showConfirm.mockRejectedValueOnce(new Error("no dialog"));

    handle("confirm", ["q1", "Delete?"]);

    await vi.waitFor(() =>
      expect(outbox.sent).toEqual([["Reply", "q1", false]]),
    );
  });

  it("warns about unknown actions", () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const handle = createBrowserActionHandler(
      { navigate: vi.fn() },
      fakeOutbox(),
    );

    handle("teleport", []);

    expect(warn).toHaveBeenCalledWith("Unknown browser action: teleport");
  });
});
