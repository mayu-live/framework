import html from "./mayu-alert.html";
import { createElement, mayuRoot, registry } from "./registry";
import { part, shadowTemplate } from "./shadow";

const stamp = shadowTemplate(html);

// How long the dialog takes to fade out, which mayu-alert.html also says.
const CLOSE_DURATION = 150;

// A message over the page with a button to dismiss it: what `browser.alert`
// shows. window.alert() would stop the page, and with it the connection to
// the server, until the user answers. This is an ordinary modal dialog, so
// the page goes on receiving updates behind it.
export default class MayuAlert extends HTMLElement {
  #root = stamp(this);
  #dialog = part<HTMLDialogElement>(this.#root, "dialog");

  // Shows the message. Resolves once the user has dismissed it, with the
  // button, Enter or Escape. The element must be in the document.
  show(message: string): Promise<void> {
    const dialog = this.#dialog;
    part(this.#root, "message").textContent = message;

    return new Promise((resolve) => {
      // Fades the dialog out and then closes it.
      const dismiss = () => {
        dialog.classList.remove("is-visible");
        setTimeout(() => dialog.close(), CLOSE_DURATION);
      };

      part(this.#root, "ok").addEventListener("click", dismiss);
      // Escape would close it at once.
      dialog.addEventListener("cancel", (event) => {
        event.preventDefault();
        dismiss();
      });
      // However it came to be closed, the user has answered.
      dialog.addEventListener("close", () => resolve(), { once: true });

      dialog.showModal();
      // Force the starting state to be painted before the transition.
      void dialog.offsetWidth;
      dialog.classList.add("is-visible");
    });
  }
}

registry.define("mayu-alert", MayuAlert);

let last: Promise<void> = Promise.resolve();

// Shows one alert at a time, in the order they were asked for.
export async function showAlert(message: string): Promise<void> {
  const root = mayuRoot();
  if (!root) throw new Error("There is no <mayu-ui> to show the alert in");

  last = last.then(async () => {
    const element = createElement<MayuAlert>("mayu-alert");
    root.append(element);
    await element.show(message);
    element.remove();
  });

  return last;
}
