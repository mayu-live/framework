import html from "./mayu-alert.html";
import { part, shadowTemplate } from "./shadow";

const stamp = shadowTemplate(html);

// How long the dialog takes to fade out, which mayu-alert.html also says.
const CLOSE_DURATION = 150;

// What the user can do with a dialog besides read it: nothing, choose
// between OK and Cancel, or type a line of text.
type Kind = "alert" | "confirm" | "prompt";

// A message over the page with a button to dismiss it, a question with OK
// and Cancel, or one with a field to answer in: what `browser.alert`,
// `browser.confirm` and `browser.prompt` show. The browser's own would
// stop the page, and with it the connection to the server, until the user
// answers. This is an ordinary modal dialog, so the page goes on receiving
// updates behind it.
export default class MayuAlert extends HTMLElement {
  #root = stamp(this);
  #dialog = part<HTMLDialogElement>(this.#root, "dialog");

  // Shows the message. Resolves once the user has answered: with true for
  // OK or Enter and false for Cancel or Escape, or, for a prompt, with the
  // text for OK and null for Cancel. `value` is what a prompt's field holds
  // to begin with. The element must be in the document.
  show(
    message: string,
    kind: Kind = "alert",
    value = "",
  ): Promise<boolean | string | null> {
    const dialog = this.#dialog;
    const input = part<HTMLInputElement>(this.#root, "input");
    const prompt = kind === "prompt";

    part(this.#root, "message").textContent = message;
    part<HTMLButtonElement>(this.#root, "cancel").hidden = kind === "alert";
    input.hidden = !prompt;
    input.value = value;

    return new Promise((resolve) => {
      let ok = false;

      // Fades the dialog out and then closes it.
      const dismiss = (accepted: boolean) => {
        ok = accepted;
        dialog.classList.remove("is-visible");
        setTimeout(() => dialog.close(), CLOSE_DURATION);
      };

      part(this.#root, "ok").addEventListener("click", () => dismiss(true));
      part(this.#root, "cancel").addEventListener("click", () =>
        dismiss(false),
      );
      input.addEventListener("keydown", (event) => {
        if (event.key === "Enter") dismiss(true);
      });
      // Escape would close it at once.
      dialog.addEventListener("cancel", (event) => {
        event.preventDefault();
        dismiss(false);
      });
      // However it came to be closed, the user has answered.
      dialog.addEventListener(
        "close",
        () => resolve(prompt ? (ok ? input.value : null) : ok),
        { once: true },
      );

      dialog.showModal();
      if (prompt) {
        input.focus();
        input.select();
      }
      // Force the starting state to be painted before the transition.
      void dialog.offsetWidth;
      dialog.classList.add("is-visible");
    });
  }
}

customElements.define("mayu-alert", MayuAlert);

let last: Promise<unknown> = Promise.resolve();

// Shows one dialog at a time, in the order they were asked for.
function showDialog(message: string, kind: Kind, value?: string) {
  const shown = last.then(async () => {
    const element = document.createElement("mayu-alert") as MayuAlert;
    // Outside the body, whose children the server decides. Pages set their
    // font on the body, so it is not inherited here.
    element.style.fontFamily = getComputedStyle(document.body).fontFamily;
    document.documentElement.append(element);
    const answer = await element.show(message, kind, value);
    element.remove();
    return answer;
  });
  last = shown;

  return shown;
}

// Resolves once the user has dismissed the message.
export async function showAlert(message: string): Promise<void> {
  await showDialog(message, "alert");
}

// Resolves to whether the user chose OK.
export function showConfirm(message: string) {
  return showDialog(message, "confirm") as Promise<boolean>;
}

// Resolves to what the user typed, or to null when they cancelled.
export function showPrompt(message: string, value: string) {
  return showDialog(message, "prompt", value) as Promise<string | null>;
}
