import type Outbox from "../connection/outbox";
import type { CommandHandler } from "../protocol/commands";
import type { OutboundEvent, ReplyValue } from "../protocol/events";

type Navigator = {
  navigate(href: string, pushState?: boolean, document?: boolean): void;
};

type Dialogs = typeof import("../ui/custom-elements/mayu-alert");

// Loaded with the first dialog. Every dialog waits on the same import, so
// they are shown in the order they arrived.
let dialogs: Promise<Dialogs> | undefined;

function loadDialogs(): Promise<Dialogs> {
  dialogs ??= import("../ui/custom-elements/mayu-alert");
  dialogs.catch(() => {
    // Try the import again the next time.
    dialogs = undefined;
  });
  return dialogs;
}

// Actions a component can run in the browser with `browser.<name>(...)`.
//
// The dialogs are not the browser's own alert(), confirm() and prompt(),
// which would stop the page and its connection until the user answers.
// They are not awaited either: the batches that follow must not wait for
// the user.
export function createBrowserActionHandler(
  navigator: Navigator,
  outbox: Pick<Outbox, "send" | "onConnect" | "connected">,
): CommandHandler<"BrowserAction"> {
  // Answers on their way to the server. The component that asked is
  // waiting, so an answer given while the connection is down is kept and
  // sent when it is back.
  const answers: OutboundEvent[] = [];
  let sending = false;

  async function sendAnswers() {
    if (sending) return;
    sending = true;
    while (answers.length && outbox.connected) {
      if (await outbox.send(answers[0])) answers.shift();
    }
    sending = false;
  }

  outbox.onConnect(() => void sendAnswers());

  // A question is sent again with the whole page, when the server can't
  // tell whether its first copy arrived.
  const asked = new Set<string>();

  // Shows a question and sends the server the answer. `declined` is the
  // answer when the question can't be shown: the user did not say yes.
  function ask<Answer extends ReplyValue>(
    id: string,
    declined: Answer,
    show: (dialogs: Dialogs) => Promise<Answer>,
  ) {
    if (asked.has(id)) return;
    asked.add(id);

    const answer = (value: ReplyValue) => {
      answers.push(["Reply", id, value]);
      void sendAnswers();
    };

    loadDialogs()
      .then(show)
      .then(answer, (error) => {
        console.error(error);
        answer(declined);
      });
  }

  const actions: Record<string, (...args: any[]) => void> = {
    navigate(href: string, replace: boolean, document: boolean = false) {
      if (document) navigator.navigate(href, !replace, true);
      else navigator.navigate(href, !replace);
    },
    alert(message: string) {
      loadDialogs()
        .then(({ showAlert }) => showAlert(message))
        .catch(console.error);
    },
    confirm(id: string, message: string) {
      ask(id, false, ({ showConfirm }) => showConfirm(message));
    },
    prompt(id: string, message: string, value: string) {
      ask(id, null, ({ showPrompt }) => showPrompt(message, value));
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
