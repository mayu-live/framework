import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("./ui/status", () => ({ updatePing: vi.fn() }));

import Runtime from "./test-runtime";
import { mayuRoot } from "./ui/custom-elements/registry";
import { updatePing } from "./ui/status";

function tree() {
  return {
    id: "document",
    name: "#document",
    children: [
      {
        id: "html",
        name: "HTML",
        children: [
          { id: "head", name: "HEAD", children: [] },
          {
            id: "body",
            name: "BODY",
            children: [{ id: "button", name: "BUTTON", children: [] }],
          },
        ],
      },
    ],
  };
}

describe("runtime listeners", () => {
  afterEach(() => {
    document.documentElement.innerHTML = "<head></head><body></body>";
    vi.restoreAllMocks();
  });

  it("installs, replaces, and removes listeners by listener id", async () => {
    document.body.innerHTML = "<button>Go</button>";
    const onEvent = vi.fn();
    const runtime = new Runtime(onEvent);
    const button = document.querySelector("button")!;

    await runtime.applyBatch([
      ["Initialize", tree()],
      ["SetListener", "button", "click", "first"],
    ]);
    button.dispatchEvent(new MouseEvent("click"));
    expect(onEvent).toHaveBeenLastCalledWith(expect.any(MouseEvent), "first");

    await runtime.applyBatch([
      ["SetListener", "button", "click", "second"],
      ["RemoveListener", "button", "click", "first"],
    ]);
    button.dispatchEvent(new MouseEvent("click"));
    expect(onEvent).toHaveBeenLastCalledWith(expect.any(MouseEvent), "second");

    await runtime.applyBatch([["RemoveListener", "button", "click", "second"]]);
    button.dispatchEvent(new MouseEvent("click"));
    expect(onEvent).toHaveBeenCalledTimes(2);
  });

  it("reports each applied batch with its duration", async () => {
    const onBatchApplied = vi.fn();
    const runtime = new Runtime(vi.fn(), { onBatchApplied });
    const batch = [["Initialize", tree()]] as const;

    await runtime.applyBatch(batch as any);

    expect(onBatchApplied).toHaveBeenCalledWith(batch, expect.any(Number));
  });

  it("applies a batch whose listener fails", async () => {
    vi.spyOn(console, "error").mockImplementation(() => undefined);
    const runtime = new Runtime(vi.fn(), {
      onBatchApplied: () => {
        throw new Error("listener failed");
      },
    });

    await expect(
      runtime.applyBatch([["Initialize", tree()]] as any),
    ).resolves.toBeUndefined();
  });

  it("shows a checkbox as indeterminate when the page's HTML says so", async () => {
    document.body.innerHTML = `<input type="checkbox" indeterminate="true">`;
    const runtime = new Runtime(vi.fn());
    const page = tree();
    page.children[0].children[1].children[0].name = "INPUT";

    await runtime.applyBatch([
      ["Initialize", page],
      [
        "CreateTree",
        `<input type="checkbox" indeterminate="true"><input type="checkbox">`,
        [
          { id: "new", name: "INPUT", children: [] },
          { id: "plain", name: "INPUT", children: [] },
        ],
      ],
      ["ReplaceChildren", "body", ["button", "new", "plain"]],
    ]);

    const [first, created, plain] = document.querySelectorAll("input");
    expect(first.indeterminate).toBe(true);
    expect(created.indeterminate).toBe(true);
    expect(plain.indeterminate).toBe(false);
  });

  it("maps ids to nodes and back for devtools", async () => {
    document.body.innerHTML = "<button>Go</button>";
    const runtime = new Runtime(vi.fn());
    const button = document.querySelector("button")!;

    await runtime.applyBatch([["Initialize", tree()]]);

    expect(runtime.node("button")).toBe(button);
    expect(runtime.nodeId(button)).toBe("button");
    expect(runtime.node("missing")).toBeUndefined();
    expect(runtime.nodeId(document.createElement("div"))).toBeUndefined();
  });

  it("passes inspect results on", async () => {
    const onInspectResult = vi.fn();
    const runtime = new Runtime(vi.fn(), { onInspectResult });

    await runtime.applyBatch([["InspectResult", "1", { type: "tree" }]]);

    expect(onInspectResult).toHaveBeenCalledWith("1", { type: "tree" });
  });

  it("passes callback answers on", async () => {
    const onCallbackComplete = vi.fn();
    const onCallbackFailed = vi.fn();
    const runtime = new Runtime(vi.fn(), {
      onCallbackComplete,
      onCallbackFailed,
    });

    await runtime.applyBatch([
      ["CallbackComplete", "1"],
      ["CallbackFailed", "2"],
    ]);

    expect(onCallbackComplete).toHaveBeenCalledWith("1");
    expect(onCallbackFailed).toHaveBeenCalledWith("2");
  });

  it("calls element methods by node id", async () => {
    document.body.innerHTML = "<button>Go</button>";
    const runtime = new Runtime(vi.fn(), { commandErrorPolicy: "throw" });
    const button = document.querySelector("button")!;
    const focus = vi.spyOn(button, "focus");

    await runtime.applyBatch([
      ["Initialize", tree()],
      ["ElementCall", "button", "focus", []],
    ]);

    expect(focus).toHaveBeenCalledOnce();
  });

  it("reports an element call on a missing node without failing the batch", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => undefined);
    document.body.innerHTML = "<button>Go</button>";
    const runtime = new Runtime(vi.fn(), { commandErrorPolicy: "throw" });

    await expect(
      runtime.applyBatch([
        ["Initialize", tree()],
        ["ElementCall", "gone", "focus", []],
      ]),
    ).resolves.toBeUndefined();
    expect(warn).toHaveBeenCalledOnce();
  });

  it("clears listeners before applying a reconnect bootstrap", async () => {
    document.body.innerHTML = "<button>Go</button>";
    const onEvent = vi.fn();
    const runtime = new Runtime(onEvent);
    const button = document.querySelector("button")!;

    await runtime.applyBatch([
      ["Initialize", tree()],
      ["SetListener", "button", "click", "listener"],
      ["Initialize", tree()],
      ["SetListener", "button", "click", "listener"],
    ]);
    button.dispatchEvent(new MouseEvent("click"));

    expect(onEvent).toHaveBeenCalledTimes(1);
  });
});

describe("runtime CreateTree", () => {
  beforeEach(() => {
    vi.stubGlobal("requestIdleCallback", (callback: () => void) => callback());
  });

  afterEach(() => {
    document.documentElement.innerHTML = "<head></head><body></body>";
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it("registers every root of a multi-root subtree", async () => {
    document.body.innerHTML = "<div></div>";
    const runtime = new Runtime(vi.fn());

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
                { id: "head", name: "HEAD", children: [] },
                {
                  id: "body",
                  name: "BODY",
                  children: [{ id: "host", name: "DIV", children: [] }],
                },
              ],
            },
          ],
        },
      ],
      [
        "CreateTree",
        "<p>One</p><p>Two</p>",
        [
          { id: "first", name: "P", children: [] },
          { id: "second", name: "P", children: [] },
        ],
      ],
      ["ReplaceChildren", "host", ["first", "second"]],
    ]);

    expect(document.body.innerHTML).toBe("<div><p>One</p><p>Two</p></div>");
  });

  it("creates SVG animation elements in the SVG namespace", async () => {
    document.body.innerHTML =
      '<svg xmlns="http://www.w3.org/2000/svg"><path></path></svg>';
    const runtime = new Runtime(vi.fn());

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
                { id: "head", name: "HEAD", children: [] },
                {
                  id: "body",
                  name: "BODY",
                  children: [
                    {
                      id: "svg",
                      name: "svg",
                      children: [{ id: "path", name: "path", children: [] }],
                    },
                  ],
                },
              ],
            },
          ],
        },
      ],
      [
        "CreateTree",
        '<animate attributeName="d" values="M 0 0;M 1 1" dur="1s"></animate><animateTransform attributeName="transform" type="rotate" from="0" to="360" dur="1s"></animateTransform>',
        [
          { id: "animate", name: "animate", children: [] },
          { id: "transform", name: "animateTransform", children: [] },
        ],
      ],
      ["ReplaceChildren", "path", ["animate", "transform"]],
    ]);

    const [animate, transform] = Array.from(
      document.querySelector("path")!.children,
    );
    expect(animate.namespaceURI).toBe("http://www.w3.org/2000/svg");
    expect(transform.namespaceURI).toBe("http://www.w3.org/2000/svg");
    expect(transform.localName).toBe("animateTransform");
    expect(transform.getAttribute("attributeName")).toBe("transform");
  });
});

describe("runtime view transitions", () => {
  afterEach(() => {
    delete (document as unknown as { startViewTransition?: unknown })
      .startViewTransition;
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it("passes transition types to the View Transitions API", async () => {
    const startViewTransition = vi.fn(
      (options: { update: () => void; types: string[] }) => {
        options.update();
        return { updateCallbackDone: Promise.resolve() };
      },
    );
    (
      document as unknown as { startViewTransition?: unknown }
    ).startViewTransition = startViewTransition;
    vi.stubGlobal("CSS", { supports: () => true });

    const runtime = new Runtime(vi.fn());
    await runtime.applyBatch([["ViewTransition", [], ["reorder"]]]);

    expect(startViewTransition).toHaveBeenCalledWith(
      expect.objectContaining({ types: ["reorder"] }),
    );
  });

  it("uses an element scope when one is provided", async () => {
    const startViewTransition = vi.fn((update: () => void) => {
      update();
      return { updateCallbackDone: Promise.resolve() };
    });
    document.body.innerHTML = '<div id="reordering-grid"></div>';
    const scope = document.getElementById("reordering-grid") as HTMLElement & {
      startViewTransition?: unknown;
    };
    scope.startViewTransition = startViewTransition;

    const runtime = new Runtime(vi.fn());
    await runtime.applyBatch([["ViewTransition", [], [], "reordering-grid"]]);

    expect(startViewTransition).toHaveBeenCalledOnce();
  });

  it("waits for a transition animation to finish before completing the batch", async () => {
    let finish!: () => void;
    const finished = new Promise<void>((resolve) => {
      finish = resolve;
    });
    const startViewTransition = vi.fn((update: () => void) => {
      update();
      return {
        updateCallbackDone: Promise.resolve(),
        finished,
      };
    });
    (
      document as unknown as { startViewTransition?: unknown }
    ).startViewTransition = startViewTransition;

    const runtime = new Runtime(vi.fn());
    const applying = runtime.applyBatch([["ViewTransition", []]]);
    let completed = false;
    void applying.then(() => {
      completed = true;
    });

    await Promise.resolve();
    expect(completed).toBe(false);

    finish();
    await applying;
    expect(completed).toBe(true);
  });

  it("handles a transition that the browser skips", async () => {
    // Like in a hidden tab: the update runs, but nothing is animated.
    const ready = Promise.reject(new Error("Document hidden"));
    const handled = vi.spyOn(ready, "catch");
    const startViewTransition = vi.fn((update: () => void) => {
      update();
      return {
        ready,
        updateCallbackDone: Promise.resolve(),
        finished: Promise.resolve(),
      };
    });
    (
      document as unknown as { startViewTransition?: unknown }
    ).startViewTransition = startViewTransition;

    const runtime = new Runtime(vi.fn());
    await runtime.applyBatch([["ViewTransition", []]]);

    expect(handled).toHaveBeenCalledOnce();
  });

  it("notifies navigation completion after a view transition finishes", async () => {
    let finish!: () => void;
    const finished = new Promise<void>((resolve) => {
      finish = resolve;
    });
    (
      document as unknown as { startViewTransition?: unknown }
    ).startViewTransition = (update: () => void) => {
      update();
      return { updateCallbackDone: Promise.resolve(), finished };
    };
    const onNavigationComplete = vi.fn();
    const runtime = new Runtime(vi.fn(), { onNavigationComplete });

    const applying = runtime.applyBatch([
      ["ViewTransition", []],
      ["NavigationComplete", "nav-1"],
    ]);
    await Promise.resolve();
    expect(onNavigationComplete).not.toHaveBeenCalled();

    finish();
    await applying;
    expect(onNavigationComplete).toHaveBeenCalledWith("nav-1");
  });
});

describe("runtime browser actions", () => {
  it("passes browser actions to the handler", async () => {
    const onBrowserAction = vi.fn();
    const runtime = new Runtime(vi.fn(), { onBrowserAction });

    await runtime.applyBatch([
      ["BrowserAction", "navigate", ["?page=2", true]],
    ]);

    expect(onBrowserAction).toHaveBeenCalledWith("navigate", ["?page=2", true]);
  });
});

describe("runtime autofocus", () => {
  beforeEach(() => {
    // jsdom has no requestIdleCallback; run the callback right away.
    vi.stubGlobal("requestIdleCallback", (callback: () => void) => callback());
  });

  afterEach(() => {
    document.documentElement.innerHTML = "<head></head><body></body>";
    vi.unstubAllGlobals();
  });

  async function rerenderFormWithAutofocus() {
    document.body.innerHTML =
      "<form><input name=other><textarea autofocus name=message></textarea></form>";
    const runtime = new Runtime(vi.fn());
    const textarea = document.querySelector("textarea")!;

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
                { id: "head", name: "HEAD", children: [] },
                {
                  id: "body",
                  name: "BODY",
                  children: [
                    {
                      id: "form",
                      name: "FORM",
                      children: [
                        { id: "other", name: "INPUT", children: [] },
                        { id: "textarea", name: "TEXTAREA", children: [] },
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
      ],
      ["ReplaceChildren", "form", ["other", "textarea"]],
    ]);

    return textarea;
  }

  it("focuses a textarea with autofocus after its parent is re-rendered", async () => {
    const textarea = await rerenderFormWithAutofocus();

    expect(document.activeElement).toBe(textarea);
  });

  it("focuses autofocus elements without requestIdleCallback", async () => {
    vi.stubGlobal("requestIdleCallback", undefined);

    const textarea = await rerenderFormWithAutofocus();
    await new Promise((resolve) => setTimeout(resolve, 0));

    expect(document.activeElement).toBe(textarea);
  });
});

describe("runtime attributes", () => {
  afterEach(() => {
    document.documentElement.innerHTML = "<head></head><body></body>";
  });

  it("sets and removes attributes by the name the server sends", async () => {
    document.body.innerHTML = "<button>Go</button>";
    const runtime = new Runtime(vi.fn());
    const button = document.querySelector("button")!;

    await runtime.applyBatch([
      ["Initialize", tree()],
      ["SetAttribute", "button", "data-role", "user"],
      ["SetAttribute", "button", "aria-label", "Send message"],
    ]);

    expect(button.getAttribute("data-role")).toBe("user");
    expect(button.getAttribute("aria-label")).toBe("Send message");
    expect(button.hasAttribute("datarole")).toBe(false);

    await runtime.applyBatch([["RemoveAttribute", "button", "data-role"]]);

    expect(button.hasAttribute("data-role")).toBe(false);
  });
});

describe("runtime ReplaceChildren", () => {
  const moveBeforeDescriptor = Object.getOwnPropertyDescriptor(
    Element.prototype,
    "moveBefore",
  );

  function listTree() {
    return {
      id: "document",
      name: "#document",
      children: [
        {
          id: "html",
          name: "HTML",
          children: [
            { id: "head", name: "HEAD", children: [] },
            {
              id: "body",
              name: "BODY",
              children: [
                {
                  id: "list",
                  name: "DIV",
                  children: [
                    { id: "first", name: "SPAN", children: [] },
                    { id: "second", name: "SPAN", children: [] },
                  ],
                },
              ],
            },
          ],
        },
      ],
    };
  }

  beforeEach(() => {
    vi.stubGlobal("requestIdleCallback", (callback: () => void) => callback());
    document.body.innerHTML =
      "<div><span>first</span><span>second</span></div>";
  });

  afterEach(() => {
    if (moveBeforeDescriptor) {
      Object.defineProperty(
        Element.prototype,
        "moveBefore",
        moveBeforeDescriptor,
      );
    } else {
      delete (Element.prototype as { moveBefore?: unknown }).moveBefore;
    }
    document.documentElement.innerHTML = "<head></head><body></body>";
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it("reorders retained children with moveBefore", async () => {
    const moveBefore = vi.fn(function (
      this: Element,
      node: Node,
      before: Node | null,
    ) {
      this.insertBefore(node, before);
    });
    Object.defineProperty(Element.prototype, "moveBefore", {
      configurable: true,
      value: moveBefore,
    });

    const runtime = new Runtime(vi.fn());
    const list = document.body.firstElementChild!;
    const replaceChildren = vi.spyOn(list, "replaceChildren");

    await runtime.applyBatch([
      ["Initialize", listTree()],
      ["ReplaceChildren", "list", ["second", "first"]],
    ]);

    expect([...list.children].map((child) => child.textContent)).toEqual([
      "second",
      "first",
    ]);
    expect(moveBefore).toHaveBeenCalledWith(list.children[0], list.children[1]);
    expect(replaceChildren).not.toHaveBeenCalled();
  });

  it("falls back to replaceChildren without moveBefore", async () => {
    delete (Element.prototype as { moveBefore?: unknown }).moveBefore;

    const runtime = new Runtime(vi.fn());
    const list = document.body.firstElementChild!;
    const replaceChildren = vi.spyOn(list, "replaceChildren");

    await runtime.applyBatch([
      ["Initialize", listTree()],
      ["ReplaceChildren", "list", ["second", "first"]],
    ]);

    expect([...list.children].map((child) => child.textContent)).toEqual([
      "second",
      "first",
    ]);
    expect(replaceChildren).toHaveBeenCalledOnce();
  });
});

describe("runtime command errors", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it("logs and continues by default", async () => {
    const error = vi
      .spyOn(console, "error")
      .mockImplementation(() => undefined);
    const runtime = new Runtime(vi.fn());

    await runtime.applyBatch([["UnknownCommand"] as any, ["Pong", 10]]);

    expect(error).toHaveBeenCalledWith(
      "Command 0 (UnknownCommand) failed",
      expect.any(Error),
    );
    expect(updatePing).toHaveBeenCalledOnce();
  });

  it("throws and stops a strict batch", async () => {
    vi.spyOn(console, "error").mockImplementation(() => undefined);
    const runtime = new Runtime(vi.fn(), { commandErrorPolicy: "throw" });

    await expect(
      runtime.applyBatch([["UnknownCommand"] as any, ["Pong", 10]]),
    ).rejects.toThrow("Unknown command: UnknownCommand");
    expect(updatePing).not.toHaveBeenCalled();
  });
});

describe("textarea values", () => {
  afterEach(() => {
    document.body.innerHTML = "";
    vi.restoreAllMocks();
  });

  async function textarea(content: string = "") {
    document.body.innerHTML = `<form><textarea name="message">${content}</textarea></form>`;
    const runtime = new Runtime(vi.fn(), { commandErrorPolicy: "throw" });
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
                { id: "head", name: "HEAD", children: [] },
                {
                  id: "body",
                  name: "BODY",
                  children: [
                    {
                      id: "form",
                      name: "FORM",
                      children: [
                        {
                          id: "textarea",
                          name: "TEXTAREA",
                          children: [
                            { id: "text", name: "#text", children: [] },
                          ],
                        },
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
      ],
    ]);
    return {
      runtime,
      field: document.querySelector("textarea")!,
      form: document.querySelector("form")!,
    };
  }

  it("adopts an empty text node and submits an empty string", async () => {
    const { runtime, field, form } = await textarea();
    expect(runtime.node("text")).toBe(field.firstChild);
    expect(field.firstChild?.textContent).toBe("");
    expect(new FormData(form).get("message")).toBe("");
    await runtime.applyBatch([
      ["SetAttribute", "textarea", "value", "hello"],
      ["SetTextContent", "text", "hello"],
    ]);
    expect(field.value).toBe("hello");
    await runtime.applyBatch([
      ["SetAttribute", "textarea", "value", ""],
      ["SetTextContent", "text", ""],
    ]);
    expect(new FormData(form).get("message")).toBe("");
  });

  it("updates controlled values after edits and resets to the latest default", async () => {
    const { runtime, field, form } = await textarea("original");
    const text = field.firstChild;
    field.value = "edited";
    await runtime.applyBatch([
      ["SetAttribute", "textarea", "value", "server"],
      ["SetTextContent", "text", "server"],
    ]);
    expect(field.value).toBe("server");
    field.value = "another edit";
    form.reset();
    expect(field.value).toBe("server");
    expect(field.firstChild).toBe(text);
  });

  it("preserves uncontrolled edits while updating the reset default", async () => {
    const { runtime, field, form } = await textarea("original");
    field.value = "edited";
    await runtime.applyBatch([
      ["SetAttribute", "textarea", "initial_value", "default"],
      ["SetTextContent", "text", "default"],
    ]);
    expect(field.value).toBe("edited");
    expect(new FormData(form).get("message")).toBe("edited");
    form.reset();
    expect(field.value).toBe("default");
  });

  it("retains the current value when control is removed", async () => {
    const { runtime, field, form } = await textarea("original");
    await runtime.applyBatch([
      ["RemoveAttribute", "textarea", "value"],
      ["SetTextContent", "text", ""],
    ]);
    expect(field.value).toBe("original");
    form.reset();
    expect(field.value).toBe("");
  });

  it("preserves intentional zero-width characters", async () => {
    const { field, form } = await textarea("\u200b");
    expect(field.value).toBe("\u200b");
    expect(new FormData(form).get("message")).toBe("\u200b");
  });

  it("adopts empty textareas in newly created subtrees", async () => {
    const runtime = new Runtime(vi.fn(), { commandErrorPolicy: "throw" });
    await runtime.applyBatch([
      [
        "CreateTree",
        "<textarea></textarea>",
        [
          {
            id: "new",
            name: "TEXTAREA",
            children: [{ id: "new-text", name: "#text", children: [] }],
          },
        ],
      ],
      ["SetTextContent", "new-text", "inserted"],
    ]);
    expect((runtime.node("new") as HTMLTextAreaElement).value).toBe("inserted");
  });
});

describe("document navigation results", () => {
  it("forwards the navigation id and destination", async () => {
    const onDocumentNavigation = vi.fn();
    const runtime = new Runtime(vi.fn(), { onDocumentNavigation });
    await runtime.applyBatch([["DocumentNavigation", "nav-1", "/handler?q=1"]]);
    expect(onDocumentNavigation).toHaveBeenCalledWith("nav-1", "/handler?q=1");
  });
});

describe("runtime resync", () => {
  beforeEach(() => {
    vi.spyOn(console, "error").mockImplementation(() => undefined);
  });

  afterEach(() => {
    document.documentElement.innerHTML = "<head></head><body></body>";
    vi.restoreAllMocks();
  });

  const page = (body: string) =>
    `<!DOCTYPE html>\n<html><head></head><body>${body}</body></html>\n`;

  it("reports a command for a node the page does not have, and applies the rest", async () => {
    document.body.innerHTML = "<button>Go</button>";
    const onCommandFailed = vi.fn();
    const runtime = new Runtime(vi.fn(), { onCommandFailed });

    await runtime.applyBatch([
      ["Initialize", tree()],
      ["SetTextContent", "gone", "text"],
      ["AddClass", "button", ["applied"]],
    ]);

    expect(onCommandFailed).toHaveBeenCalledOnce();
    expect(onCommandFailed).toHaveBeenCalledWith(
      "SetTextContent",
      expect.objectContaining({ message: "Node not found: gone" }),
    );
    expect(document.querySelector("button")!.className).toBe("applied");
  });

  it("reports a page that differs from the server's tree, and binds what it can", async () => {
    document.body.innerHTML = "<a>Go</a>";
    const onCommandFailed = vi.fn();
    const runtime = new Runtime(vi.fn(), { onCommandFailed });

    await runtime.applyBatch([["Initialize", tree()]]);

    expect(onCommandFailed).toHaveBeenCalledWith(
      "Initialize",
      expect.objectContaining({
        message:
          "1 nodes differ from the server's tree. Node button should be BUTTON, but found A",
      }),
    );
    expect(runtime.node("button")).toBe(document.querySelector("a"));
    expect(runtime.node("body")).toBe(document.body);
  });

  it("reports a node the page is missing", async () => {
    const onCommandFailed = vi.fn();
    const runtime = new Runtime(vi.fn(), { onCommandFailed });

    await runtime.applyBatch([["Initialize", tree()]]);

    expect(onCommandFailed).toHaveBeenCalledWith(
      "Initialize",
      expect.objectContaining({
        message:
          "1 nodes differ from the server's tree. Node button (BUTTON) is missing",
      }),
    );
  });

  it("replaces the document with the server's page and binds its ids", async () => {
    document.body.innerHTML = "<p>stale</p><a>Go</a>";
    const onCommandFailed = vi.fn();
    const onResynced = vi.fn();
    const runtime = new Runtime(vi.fn(), { onCommandFailed, onResynced });

    await runtime.applyBatch([
      ["Resync", page('<button class="fresh">Go</button>'), tree()],
      ["SetAttribute", "button", "title", "after"],
    ]);

    // The newline that ends the page lands in the body, as it does when a
    // browser parses the first response.
    expect(document.body.innerHTML).toBe(
      '<button class="fresh" title="after">Go</button>\n',
    );
    expect(runtime.node("button")).toBe(document.querySelector("button"));
    expect(onResynced).toHaveBeenCalledOnce();
    expect(onCommandFailed).not.toHaveBeenCalled();
  });

  it("forgets the listeners of the page it replaces", async () => {
    document.body.innerHTML = "<button>Go</button>";
    const onEvent = vi.fn();
    const runtime = new Runtime(onEvent);

    await runtime.applyBatch([
      ["Initialize", tree()],
      ["SetListener", "button", "click", "old"],
      ["Resync", page("<button>Go</button>"), tree()],
    ]);
    document.querySelector("button")!.click();
    expect(onEvent).not.toHaveBeenCalled();

    await runtime.applyBatch([["SetListener", "button", "click", "new"]]);
    document.querySelector("button")!.click();
    expect(onEvent).toHaveBeenCalledOnce();
    expect(onEvent.mock.calls[0][1]).toBe("new");
  });

  it("keeps a node the two pages share, with what the user typed elsewhere", async () => {
    document.body.innerHTML = "<button>Go</button>";
    const button = document.querySelector("button")!;
    const runtime = new Runtime(vi.fn());

    await runtime.applyBatch([
      ["Resync", page("<button>Went</button>"), tree()],
    ]);

    expect(document.querySelector("button")).toBe(button);
    expect(button.textContent).toBe("Went");
  });

  it("leaves the status indicator and the error overlay alone", async () => {
    document.body.innerHTML = "<button>Go</button><mayu-ui></mayu-ui>";
    const root = mayuRoot()!;
    root.innerHTML =
      '<mayu-ping status="connected" ping="5ms"></mayu-ping><mayu-exception></mayu-exception>';
    const withHost = tree();
    withHost.children[0].children[1].children.push({
      id: "mayu-ui",
      name: "MAYU-UI",
      children: [],
    });
    const onCommandFailed = vi.fn();
    const runtime = new Runtime(vi.fn(), { onCommandFailed });

    await runtime.applyBatch([
      ["Resync", page("<button>Go</button><mayu-ui></mayu-ui>"), withHost],
    ]);

    expect(mayuRoot()).toBe(root);
    const ping = root.querySelector("mayu-ping")!;
    expect(ping.getAttribute("status")).toBe("connected");
    expect(ping.getAttribute("ping")).toBe("5ms");
    expect(root.querySelector("mayu-exception")).not.toBeNull();
    expect(onCommandFailed).not.toHaveBeenCalled();
  });

  it("reports a page that still differs after the resync", async () => {
    const onCommandFailed = vi.fn();
    const onResynced = vi.fn();
    const runtime = new Runtime(vi.fn(), { onCommandFailed, onResynced });

    await runtime.applyBatch([["Resync", page("<a>Go</a>"), tree()]]);

    expect(onResynced).toHaveBeenCalledOnce();
    expect(onCommandFailed).toHaveBeenCalledWith("Resync", expect.any(Error));
  });
});
