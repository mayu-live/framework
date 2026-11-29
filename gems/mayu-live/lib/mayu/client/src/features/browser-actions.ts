import type { CommandHandler } from "../protocol/commands";

type Navigator = {
  navigate(href: string, pushState?: boolean, document?: boolean): void;
};

// Loaded with the first alert.
let alerts:
  Promise<typeof import("../ui/custom-elements/mayu-alert")> | undefined;

// Actions a component can run in the browser with `browser.<name>(...)`.
export function createBrowserActionHandler(
  navigator: Navigator,
): CommandHandler<"BrowserAction"> {
  const actions: Record<string, (...args: any[]) => void> = {
    navigate(href: string, replace: boolean, document: boolean = false) {
      if (document) navigator.navigate(href, !replace, true);
      else navigator.navigate(href, !replace);
    },
    alert(message: string) {
      // Not window.alert(), which would stop the page and its connection
      // until the user answers. Not awaited either: the batches that
      // follow must not wait for the user. Every alert waits on the same
      // import, so they are shown in the order they arrived.
      alerts ??= import("../ui/custom-elements/mayu-alert");
      alerts.then(
        ({ showAlert }) => showAlert(message),
        (error) => {
          // Try the import again the next time.
          alerts = undefined;
          console.error(error);
        },
      );
    },
  };

  return (name, args) => {
    const action = actions[name];

    if (!action) {
      console.warn(`Unknown browser action: ${name}`);
      return;
    }

    action(...args);
  };
}
