// Arrow keys for the columns in the App tree demo, like in Finder. Up and
// down move within a column, left goes back to the parent directory and
// right goes into the selected one.
//
// The columns are plain links, so this only finds the link to go to and
// clicks it. It can't be done with onkeydown on the server, because Mayu
// prevents the default action of the events it handles, and that would break
// the Tab and Enter keys.
//
// The markup it expects is one [data-column] per directory with a list of
// links, where the selected one has aria-current="page" and the directories
// leading to it have aria-current="true".
export default class ColumnKeys extends HTMLElement {
  #restoreFocus = false;

  #onClick = (event: Event) => {
    if ((event.target as Element).closest("[data-column] a")) {
      this.#restoreFocus = true;
    }
  };

  #onKeyDown = (event: KeyboardEvent) => {
    if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) {
      return;
    }

    const link = (event.target as Element).closest("[data-column] a");
    const target = link && this.#findTarget(link, event.key);
    if (!target) return;

    event.preventDefault();
    target.focus();
    target.click();
  };

  // The browser moves focus to <body> after a navigation. Put it back, so
  // the next key press continues from the selected link.
  #onNavigated = () => {
    if (!this.#restoreFocus) return;
    this.#restoreFocus = false;

    this.querySelector<HTMLElement>(
      '[data-column] a[aria-current="page"]',
    )?.focus({ preventScroll: true });
  };

  #findTarget(link: Element, key: string) {
    const item = link.closest("li");
    const column = link.closest("[data-column]");

    switch (key) {
      case "ArrowUp":
        return item?.previousElementSibling?.querySelector("a");
      case "ArrowDown":
        return item?.nextElementSibling?.querySelector("a");
      case "ArrowLeft":
        return column?.previousElementSibling?.querySelector<HTMLAnchorElement>(
          "a[aria-current]",
        );
      case "ArrowRight":
        return link.hasAttribute("aria-current")
          ? column?.nextElementSibling?.querySelector<HTMLAnchorElement>(
              ":scope[data-column] a",
            )
          : null;
      default:
        return null;
    }
  }

  connectedCallback() {
    this.addEventListener("click", this.#onClick);
    this.addEventListener("keydown", this.#onKeyDown);
    navigationTarget()?.addEventListener("navigatesuccess", this.#onNavigated);
  }

  disconnectedCallback() {
    this.removeEventListener("click", this.#onClick);
    this.removeEventListener("keydown", this.#onKeyDown);
    navigationTarget()?.removeEventListener(
      "navigatesuccess",
      this.#onNavigated,
    );
  }
}

function navigationTarget() {
  return (window as Window & { navigation?: EventTarget }).navigation;
}
