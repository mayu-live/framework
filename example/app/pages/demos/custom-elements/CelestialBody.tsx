import styles from "./CelestialBody.css";

const NUMBERS = ["size", "distance", "period"];

// Something that orbits whatever it is nested in. Its children go in a slot
// that moves along with it, so they orbit this one in turn.
//
// Attributes:
//
// - name: shown next to the body, and sent with the event
// - kind: "star", "planet" or "moon"
// - color: any CSS color
// - size, distance: in percent of the width of the SolarSystem
// - period: how many days one orbit takes
// - selected: draws a ring around the body
//
// Dispatches "bodyselect" with the name when it is clicked.
export default class CelestialBody extends HTMLElement {
  static observedAttributes = ["name", "color", "selected", ...NUMBERS];

  #orbit: HTMLElement;
  #button: HTMLButtonElement;
  #label: HTMLElement;

  constructor() {
    super();

    const shadowRoot = this.attachShadow({ mode: "open" });
    shadowRoot.adoptedStyleSheets = [styles];
    shadowRoot.replaceChildren(
      <div class="orbit">
        <div class="path" />
        <div class="position">
          <button type="button" />
          <slot />
          <span class="label" aria-hidden="true" />
        </div>
      </div>,
    );

    this.#orbit = shadowRoot.querySelector(".orbit") as HTMLElement;
    this.#button = shadowRoot.querySelector("button") as HTMLButtonElement;
    this.#label = shadowRoot.querySelector(".label") as HTMLElement;

    this.#button.addEventListener("click", () => {
      this.dispatchEvent(
        new CustomEvent("bodyselect", {
          bubbles: true,
          detail: { name: this.getAttribute("name") },
        }),
      );
    });
  }

  attributeChangedCallback(
    name: string,
    _oldValue: string | null,
    newValue: string | null,
  ) {
    switch (name) {
      case "name":
        this.#button.ariaLabel = newValue;
        this.#label.textContent = newValue;
        break;
      case "selected":
        this.#button.ariaPressed = String(newValue !== null);
        break;
      default:
        // color, size, distance and period are used by the stylesheet.
        this.#orbit.style.setProperty(`--${name}`, newValue);
    }
  }
}
