// The popover for going to any page of the Pokémon list. It holds a form with
// a number field and a list with a link to every page, which work on their
// own. This keeps the two together: the list scrolls to the page in the field,
// the popover closes once a page has been chosen, and the button that opened
// it has data-open meanwhile.
export default class PagePicker extends HTMLElement {
  #button: Element | null = null;

  // Several buttons open the same popover, so remember the one pressed.
  #onButtonClick = (event: Event) => {
    const button = (event.target as Element).closest("button[popovertarget]");
    if (button?.getAttribute("popovertarget") !== this.id) return;

    this.#button?.removeAttribute("data-open");
    this.#button = button;
  };

  #onToggle = (event: Event) => {
    const open = (event as ToggleEvent).newState === "open";
    this.#button?.toggleAttribute("data-open", open);
    if (!open) return;

    const input = this.querySelector("input[type=number]") as HTMLInputElement;
    // Start from the current page, whatever was typed the last time.
    input.value = input.defaultValue;
    input.select();
    this.#showPage(input.value);
  };

  #onInput = (event: Event) => {
    this.#showPage((event.target as HTMLInputElement).value);
  };

  #onClick = (event: Event) => {
    if ((event.target as Element).closest("a")) this.hidePopover();
  };

  // Only fires for a page that exists, the browser checks the number first.
  #onSubmit = () => this.hidePopover();

  #showPage(page: string) {
    for (const link of this.querySelectorAll<HTMLElement>("[data-page]")) {
      const matches = link.dataset.page === page;
      link.toggleAttribute("data-match", matches);
      if (!matches) continue;

      const list = link.closest("ol")!;
      list.scrollTop =
        link.offsetTop - (list.clientHeight - link.offsetHeight) / 2;
    }
  }

  connectedCallback() {
    document.addEventListener("click", this.#onButtonClick, true);
    this.addEventListener("toggle", this.#onToggle);
    this.addEventListener("input", this.#onInput);
    this.addEventListener("click", this.#onClick);
    this.addEventListener("submit", this.#onSubmit);
  }

  disconnectedCallback() {
    document.removeEventListener("click", this.#onButtonClick, true);
    this.#button?.removeAttribute("data-open");
    this.removeEventListener("toggle", this.#onToggle);
    this.removeEventListener("input", this.#onInput);
    this.removeEventListener("click", this.#onClick);
    this.removeEventListener("submit", this.#onSubmit);
  }
}
