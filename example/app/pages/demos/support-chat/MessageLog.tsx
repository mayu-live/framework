// Scrolls to the newest message when one is added. The log is laid out from
// the bottom, so the newest message is at 0. The browser stays there by itself,
// but not when someone has scrolled up to read older messages.
export default class MessageLog extends HTMLElement {
  #hasNewMessage = false;

  #mutations = new MutationObserver((mutations) => {
    if (mutations.some((mutation) => mutation.addedNodes.length > 0)) {
      this.#hasNewMessage = true;
      this.#scrollToNewest();
    }
  });

  // A hidden log can't scroll. It gets a size when it is shown again.
  #resizes = new ResizeObserver(() => this.#scrollToNewest());

  #scrollToNewest() {
    if (!this.#hasNewMessage || this.clientHeight === 0) return;

    this.#hasNewMessage = false;
    this.scrollTop = 0;
  }

  connectedCallback() {
    this.#mutations.observe(this, { childList: true });
    this.#resizes.observe(this);
  }

  disconnectedCallback() {
    this.#mutations.disconnect();
    this.#resizes.disconnect();
  }
}
