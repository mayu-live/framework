import styles from "./SolarSystem.css";

const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
const canHover = window.matchMedia("(hover: hover)");

// Day 0 has everything lined up on one side of the star.
const START_DAY = 500;

// Keeps time for the CelestialBody elements inside it. The "speed" attribute
// is how many days pass per second.
//
// The only thing it shares with them is the custom property --day. Custom
// properties inherit through slots and shadow roots, so every body sees it,
// however deeply it is nested.
export default class SolarSystem extends HTMLElement {
  static observedAttributes = ["speed"];

  #space: HTMLElement;
  #day = START_DAY;
  #speed = 0;
  #frame = 0;
  #lastTime: number | null = null;

  constructor() {
    super();

    const shadowRoot = this.attachShadow({ mode: "open" });
    shadowRoot.adoptedStyleSheets = [styles];
    shadowRoot.replaceChildren(
      <div class="space">
        <slot />
      </div>,
    );

    this.#space = shadowRoot.querySelector(".space") as HTMLElement;
    this.#space.style.setProperty("--day", String(this.#day));
  }

  connectedCallback() {
    this.#start();
  }

  disconnectedCallback() {
    this.#stop();
  }

  attributeChangedCallback(
    _name: string,
    oldValue: string | null,
    newValue: string | null,
  ) {
    // With reduced motion, nothing moves until the speed has been changed.
    if (oldValue === null && reducedMotion.matches) return;

    this.#speed = Number(newValue) || 0;
    if (this.isConnected) this.#start();
  }

  #start() {
    if (this.#speed > 0 && !this.#frame) {
      this.#frame = requestAnimationFrame(this.#tick);
    }
  }

  #stop() {
    cancelAnimationFrame(this.#frame);
    this.#frame = 0;
    this.#lastTime = null;
  }

  #tick = (time: number) => {
    if (this.#speed === 0) {
      this.#stop();
      return;
    }

    // Frames stop in background tabs. Continue from where they stopped.
    const elapsed = Math.min(time - (this.#lastTime ?? time), 100);
    this.#lastTime = time;

    // Hold still under the pointer, since a moving moon is hard to click.
    if (!canHover.matches || !this.querySelector(":hover")) {
      this.#day += (elapsed / 1000) * this.#speed;
      this.#space.style.setProperty("--day", String(this.#day));
    }

    this.#frame = requestAnimationFrame(this.#tick);
  };
}
