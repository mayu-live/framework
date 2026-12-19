import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("../ui/status", () => ({ updatePing: vi.fn() }));

import { STYLESHEET_TIMEOUT } from "../protocol/constants";
import type { Batch } from "../protocol/commands";
import Runtime from "../test-runtime";

const link = (name: string) => `<link rel="stylesheet" href="/${name}.css">`;

const leaf = (id: string, name: string) => ({ id, name, children: [] });

const hrefs = () =>
  [...document.head.querySelectorAll("link")].map((node) =>
    node.getAttribute("href"),
  );

const stylesheet = (name: string) =>
  document.head.querySelector(`link[href="/${name}.css"]`)!;

// Replaces old.css with new.css, and the page with a new one.
const NAVIGATION: Batch = [
  ["CreateTree", link("new"), [leaf("new", "LINK")]],
  ["ReplaceChildren", "head", ["meta", "new", "shared"]],
  ["CreateTree", "<p>New</p>", [leaf("p2", "P")]],
  ["ReplaceChildren", "body", ["p2"]],
];

describe("stylesheets in <head>", () => {
  let runtime: Runtime;

  beforeEach(async () => {
    vi.useFakeTimers();
    document.documentElement.innerHTML = `<head><meta charset="utf-8">${link("old")}${link("shared")}</head><body><p>Old</p></body>`;
    runtime = new Runtime(vi.fn());
    await runtime.applyBatch([
      [
        "Initialize",
        {
          id: "document",
          name: "#document",
          children: [
            {
              id: "html",
              name: "HTML",
              children: [
                {
                  id: "head",
                  name: "HEAD",
                  children: [
                    leaf("meta", "META"),
                    leaf("old", "LINK"),
                    leaf("shared", "LINK"),
                  ],
                },
                { id: "body", name: "BODY", children: [leaf("p1", "P")] },
              ],
            },
          ],
        },
      ],
    ]);
  });

  afterEach(() => {
    vi.useRealTimers();
    document.documentElement.innerHTML = "<head></head><body></body>";
  });

  it("keeps the old page and its stylesheets until the new ones load", async () => {
    const applied = runtime.applyBatch(NAVIGATION);
    await vi.advanceTimersByTimeAsync(STYLESHEET_TIMEOUT - 1);

    expect(hrefs()).toEqual(["/new.css", "/old.css", "/shared.css"]);
    expect(document.body.textContent).toBe("Old");

    stylesheet("new").dispatchEvent(new Event("load"));
    await applied;

    expect(hrefs()).toEqual(["/new.css", "/shared.css"]);
    expect(document.body.textContent).toBe("New");
  });

  it("shows the page when a stylesheet fails to load", async () => {
    const applied = runtime.applyBatch(NAVIGATION);
    stylesheet("new").dispatchEvent(new Event("error"));
    await applied;

    expect(document.body.textContent).toBe("New");
  });

  it("shows the page when a stylesheet takes too long", async () => {
    const applied = runtime.applyBatch(NAVIGATION);
    await vi.advanceTimersByTimeAsync(STYLESHEET_TIMEOUT);
    await applied;

    expect(hrefs()).toEqual(["/new.css", "/shared.css"]);
    expect(document.body.textContent).toBe("New");
  });

  it("leaves a stylesheet that both pages use where it is", async () => {
    const insertBefore = vi.spyOn(document.head, "insertBefore");
    const shared = stylesheet("shared");

    const applied = runtime.applyBatch(NAVIGATION);
    const added = stylesheet("new");
    added.dispatchEvent(new Event("load"));
    await applied;

    expect(insertBefore.mock.calls.map(([node]) => node)).toEqual([added]);
    expect(stylesheet("shared")).toBe(shared);
  });

  it("moves a loaded stylesheet without loading it again", async () => {
    // jsdom has no moveBefore.
    const moveBefore = vi.fn((node: Node, child: Node | null) => {
      Node.prototype.insertBefore.call(document.head, node, child);
    });
    Object.assign(document.head, { moveBefore });
    const insertBefore = vi.spyOn(document.head, "insertBefore");

    await runtime.applyBatch([
      ["ReplaceChildren", "head", ["meta", "shared", "old"]],
    ]);

    expect(hrefs()).toEqual(["/shared.css", "/old.css"]);
    expect(moveBefore).toHaveBeenCalledOnce();
    expect(insertBefore).not.toHaveBeenCalled();
  });

  it("doesn't wait when there are no new stylesheets", async () => {
    await runtime.applyBatch([
      ["ReplaceChildren", "head", ["meta", "shared"]],
      ["CreateTree", "<p>New</p>", [leaf("p2", "P")]],
      ["ReplaceChildren", "body", ["p2"]],
    ]);

    expect(hrefs()).toEqual(["/shared.css"]);
    expect(document.body.textContent).toBe("New");
  });
});
