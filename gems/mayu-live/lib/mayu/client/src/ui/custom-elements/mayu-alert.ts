import html from "./mayu-alert.html";
import { part, shadowTemplate } from "./shadow";

const stamp = shadowTemplate(html);

// How long the dialog takes to fade out, which mayu-alert.html also says.
const CLOSE_DURATION = 150;

// A message over the page with a button to dismiss it, or a question with
// OK and Cancel: what `browser.alert` and `browser.confirm` show.
// window.alert() and window.confirm() would stop the page, and with it the
// connection to the server, until the user answers. This is an ordinary
// modal dialog, so the page goes on receiving updates behind it.
export default class MayuAlert extends HTMLElement {
  #root = stamp(this);
  #dialog = part<HTMLDialogElement>(this.#root, "dialog");

  // Shows the message, with a Cancel button when `cancel` is set. Resolves
  // once the user has answered: true for OK or Enter, false for Cancel or
  // Escape. The element must be in the document.
  show(message: string, cancel = false): Promise<boolean> {
    const dialog = this.#dialog;
    part(this.#root, "message").textContent = message;
    part<HTMLButtonElement>(this.#root, "cancel").hidden = !cancel;

    return new Promise((resolve) => {
      let answer = false;

      // Fades the dialog out and then closes it.
      const dismiss = (value: boolean) => {
        answer = value;
        dialog.classList.remove("is-visible");
        setTimeout(() => dialog.close(), CLOSE_DURATION);
      };

      part(this.#root, "ok").addEventListener("click", () => dismiss(true));
      part(this.#root, "cancel").addEventListener("click", () =>
        dismiss(false),
      );
      // Escape would close it at once.
      dialog.addEventListener("cancel", (event) => {
        event.preventDefault();
        dismiss(false);
      });
      // However it came to be closed, the user has answered.
      dialog.addEventListener("close", () => resolve(answer), { once: true });

      dialog.showModal();
      // Force the starting state to be painted before the transition.
      void dialog.offsetWidth;
      dialog.classList.add("is-visible");
    });
  }
}

customElements.define("mayu-alert", MayuAlert);

let last: Promise<unknown> = Promise.resolve();

// Shows one dialog at a time, in the order they were asked for.
function showDialog(message: string, cancel: boolean): Promise<boolean> {
  const shown = last.then(async () => {
    const element = document.createElement("mayu-alert") as MayuAlert;
    // Outside the body, whose children the server decides. Pages set their
    // font on the body, so it is not inherited here.
    element.style.fontFamily = getComputedStyle(document.body).fontFamily;
    document.documentElement.append(element);
    const answer = await element.show(message, cancel);
    element.remove();
    return answer;
  });
  last = shown;

  return shown;
}

// Resolves once the user has dismissed the message.
export async function showAlert(message: string): Promise<void> {
  await showDialog(message, false);
}

// Resolves to whether the user chose OK.
export function showConfirm(message: string): Promise<boolean> {
  return showDialog(message, true);
}
