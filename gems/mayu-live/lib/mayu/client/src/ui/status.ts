import type MayuPing from "./custom-elements/mayu-ping";

// <mayu-ping> and Mayu's registry load after the runtime has started, so
// the page shows sooner. Updates made before then wait for them, in order.
const module = import("./custom-elements/mayu-ping");

function withPing(update: (element: MayuPing) => void) {
  void module.then(({ pingElement }) => {
    const element = pingElement();
    if (element) update(element);
  });
}

export type ConnectionStatus =
  "disconnected" | "connected" | "transferring" | "expired";
export type NavigationProgressState = "pending" | "complete";
export type ReconnectStatus = {
  attempt: number;
  // Epoch milliseconds of the next attempt, or null while an attempt is running.
  retryAt: number | null;
};

export function updatePing(value: number) {
  withPing((element) => element.setAttribute("ping", `${Math.round(value)}ms`));
}

export function updateConnectionStatus(status: ConnectionStatus) {
  withPing((element) => element.setAttribute("status", status));
}

export function updateReconnectStatus(status: ReconnectStatus | null) {
  withPing((element) => {
    if (status?.retryAt) {
      element.setAttribute("reconnect-at", String(status.retryAt));
    } else {
      element.removeAttribute("reconnect-at");
    }

    if (status) {
      element.setAttribute("reconnect-attempt", String(status.attempt));
    } else {
      element.removeAttribute("reconnect-attempt");
    }
  });
}

export function updateNavigationProgress(
  state: NavigationProgressState | null,
) {
  withPing((element) => {
    if (state) {
      element.setAttribute("navigation", state);
    } else {
      element.removeAttribute("navigation");
    }
  });
}
