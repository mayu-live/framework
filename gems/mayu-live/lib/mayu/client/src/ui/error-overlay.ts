import type { CommandHandlers } from "../protocol/commands";

// The overlay and its custom element are only fetched when an error
// actually arrives. A production server never sends one, so a production
// page never loads them.
let overlay: Promise<typeof import("./render-error")> | undefined;

export const errorOverlayHandlers: CommandHandlers<
  "RenderError" | "ReloadSucceeded"
> = {
  async RenderError(...args) {
    overlay ??= import("./render-error");
    const { default: renderError, fromCommand } = await overlay;
    renderError(fromCommand(args));
  },
  // Without an error so far, there is no overlay to remove.
  async ReloadSucceeded() {
    (await overlay)?.removeErrorOverlay();
  },
};
