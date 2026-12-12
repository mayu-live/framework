// A popover that opens on right click and closes on a press outside of it or
// on Escape. Opening it and the menu's items are up to the page.
//
// It needs popover="manual". An "auto" popover closes by itself, but a right
// click can open the menu when the button goes down, and some browsers then
// take letting go of the button as a click outside and close it right away.
export default class ContextMenu extends HTMLElement {
  #onPointerDown = (event: PointerEvent) => {
    if (!event.composedPath().includes(this)) this.#close();
  };

  #onKeyDown = (event: KeyboardEvent) => {
    if (event.key === "Escape") this.#close();
  };

  #close() {
    if (this.matches(":popover-open")) this.hidePopover();
  }

  connectedCallback() {
    document.addEventListener("pointerdown", this.#onPointerDown, true);
    document.addEventListener("keydown", this.#onKeyDown, true);
  }

  disconnectedCallback() {
    document.removeEventListener("pointerdown", this.#onPointerDown, true);
    document.removeEventListener("keydown", this.#onKeyDown, true);
  }
}
