// The runtime's custom elements live in a registry of their own, so their
// names don't take any from the app, and the app's elements can't replace
// them. A scoped registry only reaches shadow roots and elements created
// with it, so the server renders one undefined <mayu-ui> at the end of the
// body, and the runtime's elements live in its shadow root:
//
//   <body>
//     ...
//     <mayu-ui>
//       #shadow-root (Mayu's registry)
//         <mayu-ping>
//         <mayu-exception>
//
// Where the browser has no scoped registries, the registry is the global one
// and the elements are the same.

function createRegistry(): CustomElementRegistry {
  try {
    return new CustomElementRegistry();
  } catch {
    // "Illegal constructor": the browser predates scoped registries.
    return customElements;
  }
}

export const registry = createRegistry();

// An element from Mayu's registry, upgraded at once if it is defined.
export function createElement<T extends HTMLElement>(name: string): T {
  return document.createElement(name, {
    customElementRegistry: registry,
  }) as T;
}

// A shadow root whose elements come from Mayu's registry.
export function attachShadow(host: HTMLElement): ShadowRoot {
  return (
    host.shadowRoot ??
    host.attachShadow({ mode: "open", customElementRegistry: registry })
  );
}

// The shadow root that holds the runtime's elements, or null on a page
// without a <mayu-ui>.
export function mayuRoot(): ShadowRoot | null {
  const host = document.querySelector<HTMLElement>("body > mayu-ui");
  return host && attachShadow(host);
}
