// Drag and drop for the kanban board.
//
// The server renders the board and owns its DOM, so this element never moves
// the columns or cards. While dragging, it draws a ghost and a drop indicator
// in its shadow root. On drop it dispatches a "kanbanmove" event whose detail
// the page handles in Ruby, and the server renders the result for everyone.
//
// Until the server has handled a drop, the move shows optimistically: the
// item is hidden and an inert copy of it stands at its new place. The server
// does not know about the copy, so the patch that reorders the list removes
// it. Once the page's handler has returned and its updates are applied, even
// when the move changed nothing or was a conflict, `settled` resolves and the
// item shows again wherever the server put it.
//
// Moves are animated with the Web Animations API, which changes no attribute
// the server renders. The ghost lifts and tilts while dragging, the dropped
// item flies from the ghost into its place, the items around it slide aside,
// and a cancelled drag flies back. Nothing animates when the user prefers
// reduced motion.
//
// The markup it expects:
//
//   [data-kanban-column=<id>][data-lock-version=<n>]    a column
//     [data-kanban-handle="column"]                     where to grab it
//     [data-kanban-cards]                               its card list, which
//                                                       may scroll
//       [data-kanban-card=<id>][data-lock-version=<n>]  its cards, in order
//
// Cards can also be moved with Alt+Arrow keys while focused.

import { settled } from "/lib/settled.ts";

type Kind = "card" | "column";

type MoveDetail = {
  kind: Kind;
  id: number;
  lockVersion: number;
  toIndex: number;
  toColumnId?: number;
};

type Drag = {
  kind: Kind;
  source: HTMLElement;
  pointerId: number;
  startX: number;
  startY: number;
  offsetX: number;
  offsetY: number;
  // Where the ghost is: its top left corner, and the pointer's last x.
  ghostX: number;
  ghostY: number;
  lastX: number;
  started: boolean;
  target: { toIndex: number; toColumnId?: number } | null;
};

// A move the server has not handled yet. `copy` shows the item where it was
// dropped while `source` is hidden.
type PendingMove = {
  source: HTMLElement;
  copy: HTMLElement;
  focused: boolean;
};

// Pixels the pointer has to move before a press becomes a drag, so clicks
// and double-clicks on cards still work.
const DRAG_THRESHOLD = 4;
// How close to the edge of the board or a card list, in pixels, dragging
// scrolls it.
const SCROLL_EDGE = 48;
const SCROLL_STEP = 12;

// Animation timings, in milliseconds.
const LIFT = 150;
const LAND = 220;
const SLIDE = 220;
const RETURN = 200;
// The ghost tilts this many degrees at rest, leans up to MAX_LEAN more in
// the direction it is dragged, and straightens again once the pointer stops.
const TILT = 2;
const MAX_LEAN = 8;
const LEAN_PER_PIXEL = 0.5;
const STRAIGHTEN_AFTER = 80;
// Ease out, quickly: things land softly instead of stopping hard.
const EASE = "cubic-bezier(0.2, 0, 0, 1)";

const INTERACTIVE = "button, input, textarea, select, a, form";

const STYLES = `
  :host {
    display: block;
  }

  .ghost {
    position: fixed;
    top: 0;
    left: 0;
    z-index: 1000;
    box-sizing: border-box;
    padding: 0.625rem 0.75rem;
    overflow: hidden;
    color: var(--text);
    font-weight: 600;
    white-space: nowrap;
    text-overflow: ellipsis;
    background: var(--surface-raised);
    border: 1px solid var(--accent);
    border-radius: var(--radius-sm, 6px);
    box-shadow: 0 12px 24px color-mix(in oklab, var(--text) 25%, transparent);
    pointer-events: none;
    rotate: ${TILT}deg;
    scale: 1.03;
    transition: rotate 200ms ease-out;
  }

  .indicator {
    position: fixed;
    top: 0;
    left: 0;
    z-index: 999;
    background: var(--accent);
    border-radius: 2px;
    pointer-events: none;
    transition:
      translate 100ms ease-out,
      width 100ms ease-out,
      height 100ms ease-out;
  }

  @media (prefers-reduced-motion: reduce) {
    .ghost,
    .indicator {
      transition: none;
    }
  }
`;

export default class KanbanBoard extends HTMLElement {
  #drag: Drag | null = null;
  #ghost: HTMLElement;
  #indicator: HTMLElement;
  #pending: PendingMove[] = [];
  #straighten = 0;
  // A cancelled drag's ghost flying back, and the item it returns to.
  #returning: { animation: Animation; source: HTMLElement } | null = null;

  constructor() {
    super();

    const root = this.attachShadow({ mode: "open" });
    const style = document.createElement("style");
    style.textContent = STYLES;
    this.#ghost = document.createElement("div");
    this.#ghost.className = "ghost";
    this.#ghost.hidden = true;
    this.#indicator = document.createElement("div");
    this.#indicator.className = "indicator";
    this.#indicator.hidden = true;
    root.append(
      style,
      document.createElement("slot"),
      this.#ghost,
      this.#indicator,
    );
  }

  connectedCallback() {
    this.addEventListener("pointerdown", this.#onPointerDown);
    this.addEventListener("pointermove", this.#onPointerMove);
    this.addEventListener("pointerup", this.#onPointerUp);
    this.addEventListener("pointercancel", this.#cancel);
    this.addEventListener("keydown", this.#onKeyDown);
  }

  disconnectedCallback() {
    this.removeEventListener("pointerdown", this.#onPointerDown);
    this.removeEventListener("pointermove", this.#onPointerMove);
    this.removeEventListener("pointerup", this.#onPointerUp);
    this.removeEventListener("pointercancel", this.#cancel);
    this.removeEventListener("keydown", this.#onKeyDown);
    this.#abort(false);
    this.#endReturn();
    for (const move of [...this.#pending]) this.#settle(move);
  }

  #onPointerDown = (event: PointerEvent) => {
    if (event.button !== 0 || this.#drag) return;

    const target = event.target as Element;
    if (target.closest(INTERACTIVE)) return;

    const handle = target.closest<HTMLElement>(
      "[data-kanban-card], [data-kanban-handle='column']",
    );
    if (!handle || !this.contains(handle)) return;

    const kind: Kind = handle.matches("[data-kanban-card]") ? "card" : "column";
    const source =
      kind === "card"
        ? handle
        : handle.closest<HTMLElement>("[data-kanban-column]");
    if (!source) return;

    const rect = source.getBoundingClientRect();
    this.#drag = {
      kind,
      source,
      pointerId: event.pointerId,
      startX: event.clientX,
      startY: event.clientY,
      offsetX: event.clientX - rect.left,
      offsetY: event.clientY - rect.top,
      ghostX: rect.left,
      ghostY: rect.top,
      lastX: event.clientX,
      started: false,
      target: null,
    };
  };

  #onPointerMove = (event: PointerEvent) => {
    const drag = this.#drag;
    if (!drag || event.pointerId !== drag.pointerId) return;

    if (!drag.started) {
      const distance = Math.hypot(
        event.clientX - drag.startX,
        event.clientY - drag.startY,
      );
      if (distance < DRAG_THRESHOLD) return;
      this.#start(drag);
    }

    event.preventDefault();
    this.#moveGhost(drag, event.clientX, event.clientY);
    this.#autoScroll(drag, event.clientX, event.clientY);
    drag.target =
      drag.kind === "card"
        ? this.#cardTarget(drag, event.clientX, event.clientY)
        : this.#columnTarget(drag, event.clientX);
  };

  #onPointerUp = (event: PointerEvent) => {
    const drag = this.#drag;
    if (!drag || event.pointerId !== drag.pointerId) return;

    if (!drag.started || !drag.target) {
      this.#abort(true);
      return;
    }

    this.#drag = null;
    this.#hideOverlay();
    this.#dispatchMove(drag.kind, drag.source, drag.target, {
      x: drag.ghostX,
      y: drag.ghostY,
    });
  };

  #cancel = () => this.#abort(true);

  // Ends the drag without a move. A ghost that was showing flies back to the
  // item, which stays dimmed until it arrives.
  #abort(animate: boolean) {
    const drag = this.#drag;
    if (!drag) return;

    this.#drag = null;
    window.clearTimeout(this.#straighten);
    this.#indicator.hidden = true;

    if (!drag.started || !animate || reducedMotion()) {
      this.#ghost.hidden = true;
      drag.source.removeAttribute("data-dragging");
      return;
    }

    const rect = drag.source.getBoundingClientRect();
    const animation = this.#ghost.animate(
      [{ translate: `${rect.left}px ${rect.top}px`, rotate: "0deg", scale: 1 }],
      { duration: RETURN, easing: EASE, fill: "forwards" },
    );
    this.#returning = { animation, source: drag.source };
    animation.onfinish = () => this.#endReturn();
  }

  #endReturn() {
    const returning = this.#returning;
    if (!returning) return;

    this.#returning = null;
    returning.animation.cancel();
    this.#ghost.hidden = true;
    returning.source.removeAttribute("data-dragging");
  }

  #onKeyDown = (event: KeyboardEvent) => {
    if (event.key === "Escape") {
      this.#cancel();
      return;
    }

    if (!event.altKey) return;

    const card = (event.target as Element).closest<HTMLElement>(
      "[data-kanban-card]",
    );
    if (!card) return;

    const columns = this.#columns();
    const column = card.closest<HTMLElement>("[data-kanban-column]");
    const columnIndex = column ? columns.indexOf(column) : -1;
    if (columnIndex === -1) return;

    const cards = this.#cards(column!);
    const index = cards.indexOf(card);
    let target: { toIndex: number; toColumnId?: number } | null = null;

    switch (event.key) {
      case "ArrowUp":
        if (index > 0) target = { toColumnId: id(column!), toIndex: index - 1 };
        break;
      case "ArrowDown":
        if (index < cards.length - 1)
          target = { toColumnId: id(column!), toIndex: index + 1 };
        break;
      case "ArrowLeft":
      case "ArrowRight": {
        const next =
          columns[columnIndex + (event.key === "ArrowLeft" ? -1 : 1)];
        if (next) {
          const toIndex = Math.min(index, this.#cards(next).length);
          target = { toColumnId: id(next), toIndex };
        }
        break;
      }
    }

    if (!target) return;
    event.preventDefault();
    this.#dispatchMove("card", card, target);
  };

  #start(drag: Drag) {
    this.#endReturn();
    drag.started = true;
    this.setPointerCapture(drag.pointerId);
    drag.source.setAttribute("data-dragging", "");

    const rect = drag.source.getBoundingClientRect();
    const label = drag.source.querySelector(
      "[data-kanban-title], input[type='text']",
    );
    this.#ghost.textContent =
      (label instanceof HTMLInputElement ? label.value : label?.textContent) ??
      "";
    this.#ghost.style.width = `${rect.width}px`;
    this.#ghost.style.height =
      drag.kind === "column" ? `${rect.height}px` : "auto";
    this.#ghost.style.rotate = "";
    this.#ghost.hidden = false;

    // Lifts off the board: from flat and level to raised and tilted.
    if (!reducedMotion()) {
      this.#ghost.animate(
        [{ offset: 0, scale: 1, rotate: "0deg", boxShadow: "none" }],
        { duration: LIFT, easing: EASE },
      );
    }
  }

  #moveGhost(drag: Drag, x: number, y: number) {
    drag.ghostX = x - drag.offsetX;
    drag.ghostY = y - drag.offsetY;
    this.#ghost.style.translate = `${drag.ghostX}px ${drag.ghostY}px`;

    // Leans into a sideways drag, like something carried.
    const lean = clamp((x - drag.lastX) * LEAN_PER_PIXEL, -MAX_LEAN, MAX_LEAN);
    drag.lastX = x;
    if (reducedMotion()) return;

    this.#ghost.style.rotate = `${TILT + lean}deg`;
    window.clearTimeout(this.#straighten);
    this.#straighten = window.setTimeout(() => {
      this.#ghost.style.rotate = "";
    }, STRAIGHTEN_AFTER);
  }

  // Where a dragged card would land: the column under the pointer, and how
  // many of that column's other cards are above the pointer.
  #cardTarget(drag: Drag, x: number, y: number) {
    const column = closestByX(this.#columns(), x);
    if (!column) return null;

    const cards = this.#cards(column).filter((card) => card !== drag.source);
    const toIndex = cards.filter((card) => midY(card) < y).length;
    // An empty column has no card list to measure, so the line goes below
    // its header, which spans the same width as the cards.
    const header =
      column.querySelector<HTMLElement>("[data-kanban-handle='column']") ??
      column;
    const headerRect = header.getBoundingClientRect();

    let lineY: number;
    if (cards.length === 0) {
      lineY = headerRect.bottom + 4;
    } else if (toIndex < cards.length) {
      lineY = cards[toIndex].getBoundingClientRect().top - 4;
    } else {
      lineY = cards[cards.length - 1].getBoundingClientRect().bottom + 4;
    }

    // The card it lands next to can be scrolled out of view, so keep the line
    // inside the visible part of the list.
    const list = this.#cardList(column);
    if (list) {
      const listRect = list.getBoundingClientRect();
      lineY = Math.min(Math.max(lineY, listRect.top + 2), listRect.bottom - 2);
    }

    this.#showIndicator(headerRect.left, lineY - 2, headerRect.width, 4);
    return { toColumnId: id(column), toIndex };
  }

  // Where a dragged column would land: how many other columns are left of the
  // pointer.
  #columnTarget(drag: Drag, x: number) {
    const columns = this.#columns().filter((column) => column !== drag.source);
    const toIndex = columns.filter((column) => midX(column) < x).length;
    const sourceRect = drag.source.getBoundingClientRect();

    let lineX: number;
    if (columns.length === 0) {
      lineX = sourceRect.left - 6;
    } else if (toIndex < columns.length) {
      lineX = columns[toIndex].getBoundingClientRect().left - 6;
    } else {
      lineX = columns[columns.length - 1].getBoundingClientRect().right + 6;
    }

    this.#showIndicator(lineX - 2, sourceRect.top, 4, sourceRect.height);
    return { toIndex };
  }

  // The line glides from one place to the next, but appears where it is
  // first shown instead of gliding in from where it was last hidden.
  #showIndicator(left: number, top: number, width: number, height: number) {
    const indicator = this.#indicator;
    const appearing = indicator.hidden;
    if (appearing) indicator.style.transition = "none";

    indicator.style.translate = `${left}px ${top}px`;
    indicator.style.width = `${width}px`;
    indicator.style.height = `${height}px`;
    indicator.hidden = false;

    if (!appearing) return;
    indicator.getBoundingClientRect();
    indicator.style.removeProperty("transition");
    if (!reducedMotion()) {
      indicator.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 100 });
    }
  }

  #hideOverlay() {
    window.clearTimeout(this.#straighten);
    this.#ghost.hidden = true;
    this.#indicator.hidden = true;
  }

  // Scrolls the board sideways, and while dragging a card, the card list of
  // the column under the pointer, so cards scrolled out of view can be
  // reached.
  #autoScroll(drag: Drag, x: number, y: number) {
    const rect = this.getBoundingClientRect();
    if (x < rect.left + SCROLL_EDGE) this.scrollLeft -= SCROLL_STEP;
    else if (x > rect.right - SCROLL_EDGE) this.scrollLeft += SCROLL_STEP;

    if (drag.kind !== "card") return;

    const column = closestByX(this.#columns(), x);
    const list = column && this.#cardList(column);
    if (!list) return;

    const listRect = list.getBoundingClientRect();
    if (y < listRect.top + SCROLL_EDGE) list.scrollTop -= SCROLL_STEP;
    else if (y > listRect.bottom - SCROLL_EDGE) list.scrollTop += SCROLL_STEP;
  }

  #dispatchMove(
    kind: Kind,
    source: HTMLElement,
    target: { toIndex: number; toColumnId?: number },
    ghost?: { x: number; y: number },
  ) {
    const detail: MoveDetail = {
      kind,
      id: Number(
        kind === "card"
          ? source.dataset.kanbanCard
          : source.dataset.kanbanColumn,
      ),
      lockVersion: Number(source.dataset.lockVersion),
      ...target,
    };

    const move = this.#showMove(kind, source, target, ghost);
    const event = new CustomEvent("kanbanmove", { bubbles: true, detail });
    this.dispatchEvent(event);
    if (!move) return;

    const settle = () => this.#settle(move);
    settled(event).then(settle, settle);
  }

  // Hides the item and puts an inert copy of it where it was dropped. The
  // copy flies there from the ghost, or from the item when there was none,
  // and the items around it slide aside.
  #showMove(
    kind: Kind,
    source: HTMLElement,
    target: { toIndex: number; toColumnId?: number },
    ghost?: { x: number; y: number },
  ): PendingMove | null {
    const positions = this.#positions();
    source.removeAttribute("data-dragging");

    let siblings: HTMLElement[];
    let parent: HTMLElement | null;
    if (kind === "card") {
      const column = this.#columns().find(
        (column) => id(column) === target.toColumnId,
      );
      if (!column) return null;
      siblings = this.#cards(column);
      parent = this.#cardList(column);
    } else {
      siblings = this.#columns();
      parent = this;
    }
    if (!parent) return null;

    const copy = source.cloneNode(true) as HTMLElement;
    copy.removeAttribute("data-kanban-card");
    copy.removeAttribute("data-kanban-column");
    copy.inert = true;

    const others = siblings.filter((sibling) => sibling !== source);
    const before = others[target.toIndex];
    if (before) before.before(copy);
    else if (others.length > 0) others[others.length - 1].after(copy);
    else parent.append(copy);

    const focused = source.contains(document.activeElement);
    const from = positions.get(source);
    source.style.display = "none";
    this.#slide(positions);

    if (!reducedMotion() && (ghost || from)) {
      const to = copy.getBoundingClientRect();
      const x = (ghost?.x ?? from!.left) - to.left;
      const y = (ghost?.y ?? from!.top) - to.top;
      const lifted = ghost
        ? { rotate: `${TILT}deg`, scale: 1.03 }
        : { rotate: "0deg", scale: 1 };
      copy.animate([{ offset: 0, translate: `${x}px ${y}px`, ...lifted }], {
        duration: LAND,
        easing: EASE,
      });
    }

    const move = { source, copy, focused };
    this.#pending.push(move);
    return move;
  }

  // Removes the move's copy and shows its item again, where the server has
  // put it by now. If that is somewhere else, it slides there from the copy.
  #settle(move: PendingMove) {
    const index = this.#pending.indexOf(move);
    if (index === -1) return;

    const before = this.#positions();
    if (move.copy.isConnected) {
      before.set(move.source, move.copy.getBoundingClientRect());
    }

    this.#pending.splice(index, 1);
    move.copy.remove();
    move.source.style.removeProperty("display");
    this.#slide(before);
    if (move.focused && move.source.isConnected) move.source.focus();
  }

  // Where every column, card and copy is on screen. Hidden ones are left
  // out.
  #positions() {
    const positions = new Map<Element, DOMRect>();
    const elements = [
      ...this.querySelectorAll("[data-kanban-column], [data-kanban-card]"),
      ...this.#pending.map((move) => move.copy),
    ];
    for (const element of elements) {
      if (element.getClientRects().length === 0) continue;
      positions.set(element, element.getBoundingClientRect());
    }
    return positions;
  }

  // Animates everything from where `before` had it to where it is now. A
  // card moves with its column, so it only animates how far it moved
  // within it.
  #slide(before: Map<Element, DOMRect>) {
    if (reducedMotion()) return;

    const deltas = new Map<Element, { x: number; y: number }>();
    for (const [element, rect] of before) {
      if (!element.isConnected || element.getClientRects().length === 0) {
        continue;
      }
      const now = element.getBoundingClientRect();
      deltas.set(element, { x: rect.left - now.left, y: rect.top - now.top });
    }

    for (const [element, delta] of deltas) {
      const column = element.parentElement?.closest("[data-kanban-column]");
      const outer = column ? deltas.get(column) : undefined;
      const x = delta.x - (outer?.x ?? 0);
      const y = delta.y - (outer?.y ?? 0);
      if (Math.abs(x) < 1 && Math.abs(y) < 1) continue;

      element.animate([{ offset: 0, translate: `${x}px ${y}px` }], {
        duration: SLIDE,
        easing: EASE,
      });
    }
  }

  #isMoving(element: HTMLElement) {
    return this.#pending.some((move) => move.source === element);
  }

  #columns() {
    return Array.from(
      this.querySelectorAll<HTMLElement>("[data-kanban-column]"),
    ).filter((column) => !this.#isMoving(column));
  }

  #cardList(column: HTMLElement) {
    return column.querySelector<HTMLElement>("[data-kanban-cards]");
  }

  #cards(column: HTMLElement) {
    return Array.from(
      column.querySelectorAll<HTMLElement>("[data-kanban-card]"),
    ).filter((card) => !this.#isMoving(card));
  }
}

function id(column: HTMLElement) {
  return Number(column.dataset.kanbanColumn);
}

function reducedMotion() {
  return window.matchMedia("(prefers-reduced-motion: reduce)").matches;
}

function clamp(value: number, min: number, max: number) {
  return Math.min(Math.max(value, min), max);
}

function midX(element: Element) {
  const rect = element.getBoundingClientRect();
  return rect.left + rect.width / 2;
}

function midY(element: Element) {
  const rect = element.getBoundingClientRect();
  return rect.top + rect.height / 2;
}

function closestByX(elements: HTMLElement[], x: number) {
  let closest: HTMLElement | null = null;
  let distance = Infinity;

  for (const element of elements) {
    const rect = element.getBoundingClientRect();
    const d =
      x < rect.left ? rect.left - x : x > rect.right ? x - rect.right : 0;
    if (d < distance) {
      closest = element;
      distance = d;
    }
  }

  return closest;
}
