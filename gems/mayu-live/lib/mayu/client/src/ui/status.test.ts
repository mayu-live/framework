import { afterEach, describe, expect, it } from "vitest";

import { mayuRoot } from "./custom-elements/registry";
import { updateConnectionStatus, updatePing } from "./status";

// Updates wait for <mayu-ping> to load, so they land a little later.
async function settled() {
  await import("./custom-elements/mayu-ping");
  await Promise.resolve();
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("status", () => {
  it("adds one <mayu-ping> to the shadow root of <mayu-ui>", async () => {
    document.body.innerHTML = "<mayu-ui></mayu-ui>";

    updateConnectionStatus("connected");
    updatePing(4.6);
    await settled();

    const pings = mayuRoot()!.querySelectorAll("mayu-ping");
    expect(pings).toHaveLength(1);
    expect(pings[0].getAttribute("status")).toBe("connected");
    expect(pings[0].getAttribute("ping")).toBe("5ms");
    expect(document.body.innerHTML).toBe("<mayu-ui></mayu-ui>");
  });

  it("does nothing on a page without <mayu-ui>", async () => {
    updateConnectionStatus("connected");
    await settled();

    expect(document.body.innerHTML).toBe("");
  });
});
