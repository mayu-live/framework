import type NodeRegistry from "./node-registry";
import type { NodeInfo } from "./node-registry";
import { STYLESHEET_TIMEOUT } from "../protocol/constants";

// Puts the new nodes in <head>, and removes the old ones once the new
// stylesheets have loaded. The caller waits for the returned promise before
// it changes <body>, so the old page stays as it was until then.
function updateHead(
  registry: NodeRegistry,
  element: Element,
  nodeInfo: NodeInfo,
  newChildIds: string[],
) {
  const oldChildIds = nodeInfo.childIds;

  const existingNodes = new Map();

  oldChildIds.forEach((id, i) => {
    existingNodes.set(id, element.childNodes[i]);
  });

  newChildIds.forEach((id) => {
    existingNodes.set(id, registry.getNode(id));
  });

  // Nodes that are no longer needed
  const removedNodes = new Map<string, Node>();
  oldChildIds.forEach((id) => {
    const node = existingNodes.get(id);
    if (!node || newChildIds.includes(id)) return;
    removedNodes.set(id, node);
    existingNodes.delete(id);
  });
  const staleNodes = new Set(removedNodes.values());

  // The sibling that stays. Moving a node just because a stale one is in
  // between would make a stylesheet load again.
  const nextSibling = (node: Node) => {
    let next = node.nextSibling;
    while (next && staleNodes.has(next)) next = next.nextSibling;
    return next;
  };

  const stylesheets: Promise<void>[] = [];

  // Insert or move nodes to match the newChildIds order
  let lastInsertedNode: Element | null = null;
  newChildIds.forEach((id, index) => {
    let node = existingNodes.get(id) as Element;

    if (node) {
      // If the node exists but is not in the correct order, move it
      if (lastInsertedNode && nextSibling(lastInsertedNode) !== node) {
        if (node.parentNode === element && canMoveBefore(element)) {
          // A stylesheet that is moved with insertBefore loads again.
          element.moveBefore(node, lastInsertedNode.nextSibling);
        } else {
          if (isStylesheet(node)) stylesheets.push(stylesheetLoaded(node));
          element.insertBefore(node, lastInsertedNode.nextSibling);
        }
      }
    } else {
      // If the node doesn't exist, insert it
      node = registry.getNode(id) as Element; // Assuming registry.getNode(id) returns an Element or Node

      if (node) {
        // If lastInsertedNode is null, insert as the first child or before the first existing node in newChildIds found in the head
        if (!lastInsertedNode) {
          const nextExistingNode =
            newChildIds
              .slice(index + 1)
              .find((nextId) => existingNodes.get(nextId)) ?? null;
          const nextNode =
            (nextExistingNode
              ? existingNodes.get(nextExistingNode)
              : element.firstChild) || null;
          element.insertBefore(node, nextNode);
        } else {
          element.insertBefore(node, lastInsertedNode.nextSibling);
        }
        existingNodes.set(id, node); // Add to the map for future look-ups
      }
    }
    lastInsertedNode = node;
  });

  const removeStaleNodes = () => {
    removedNodes.forEach((node, id) => {
      element.removeChild(node);
      registry.deleteNode(id);
    });
    nodeInfo.childIds = newChildIds;
  };

  if (stylesheets.length === 0) return removeStaleNodes();

  return Promise.all(stylesheets).then(removeStaleNodes);
}

function isStylesheet(node: Node): node is HTMLLinkElement {
  return node instanceof HTMLLinkElement && node.rel === "stylesheet";
}

// A stylesheet that fails or takes too long must not keep the page from
// showing.
function stylesheetLoaded(link: HTMLLinkElement) {
  return new Promise<void>((resolve) => {
    const done = () => {
      clearTimeout(timeout);
      link.removeEventListener("load", done);
      link.removeEventListener("error", done);
      resolve();
    };
    const timeout = setTimeout(done, STYLESHEET_TIMEOUT);
    link.addEventListener("load", done);
    link.addEventListener("error", done);
  });
}

type MoveBeforeElement = Element & {
  moveBefore: (node: Element | CharacterData, child: Node | null) => void;
};

function canMoveBefore(element: Element): element is MoveBeforeElement {
  return typeof (element as MoveBeforeElement).moveBefore === "function";
}

function replaceChildrenWithMoves(
  element: MoveBeforeElement,
  children: Node[],
) {
  let cursor = element.firstChild;

  for (const child of children) {
    if (child === cursor) {
      cursor = cursor.nextSibling;
      continue;
    }

    if (child.parentNode === element) {
      // moveBefore preserves state that insertBefore loses when moving an
      // already-connected node, such as focus, transitions, and iframe loads.
      element.moveBefore!(child as Element | CharacterData, cursor);
    } else {
      // New children are disconnected, which moveBefore intentionally rejects.
      element.insertBefore(child, cursor);
    }

    cursor = child.nextSibling;
  }

  // Keep ReplaceChildren's contract: discard any untracked DOM children too.
  while (cursor) {
    const next = cursor.nextSibling;
    element.removeChild(cursor);
    cursor = next;
  }
}

// Makes the element hold exactly the given children, in order. Nodes that
// are no longer children are forgotten.
export function replaceChildren(
  registry: NodeRegistry,
  id: string,
  childIds: string[],
): void | Promise<void> {
  const element = registry.getElement(id);
  const nodeInfo = registry.getNodeInfo(element);

  if (nodeInfo) {
    if (element.nodeName === "HEAD") {
      return updateHead(registry, element, nodeInfo, childIds);
    }

    nodeInfo.childIds.forEach((id) => {
      if (!childIds.includes(id)) {
        registry.deleteNode(id);
      }
    });
  }

  const children = registry.getNodes(childIds);

  if (canMoveBefore(element)) {
    replaceChildrenWithMoves(element, children);
  } else {
    // Safari does not yet support moveBefore. Keep the previous, fully
    // compatible behavior there.
    element.replaceChildren(...children);
  }

  if (nodeInfo) nodeInfo.childIds = childIds;

  whenIdle(() => {
    handleAutofocus(element);
  });
}

// Safari has no requestIdleCallback.
function whenIdle(callback: () => void) {
  if (typeof requestIdleCallback === "function") {
    requestIdleCallback(callback);
  } else {
    setTimeout(callback, 0);
  }
}

// Any focusable element can carry autofocus: inputs, textareas, selects,
// buttons and contenteditable elements alike.
function handleAutofocus(node: Node) {
  if (node instanceof HTMLElement && node.autofocus) {
    node.focus();
    return;
  }

  for (const child of node.childNodes) {
    handleAutofocus(child);
  }
}
