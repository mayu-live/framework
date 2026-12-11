import { afterEach, describe, expect, it } from "vitest";

import "./mayu-ping";
import { createElement, mayuRoot, registry } from "./registry";

afterEach(() => {
  document.body.innerHTML = "";
});

describe("Mayu's registry", () => {
  // jsdom has no scoped registries.
  it("is the global registry where scoped ones are missing", () => {
    expect(registry).toBe(customElements);
  });

  it("creates its elements upgraded", () => {
    const ping = createElement("mayu-ping");
    expect(ping.shadowRoot).not.toBeNull();
  });
});

describe("mayuRoot", () => {
  it("is null without a <mayu-ui>", () => {
    expect(mayuRoot()).toBeNull();
  });

  it("gives the host one shadow root", () => {
    document.body.innerHTML = "<p></p><mayu-ui></mayu-ui>";
    const root = mayuRoot()!;

    expect(root.host).toBe(document.querySelector("mayu-ui"));
    expect(mayuRoot()).toBe(root);
  });
});
