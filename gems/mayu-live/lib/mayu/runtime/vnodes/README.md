# VNodes (current implementation)

This directory contains the active virtual DOM implementation. It replaces the
legacy vnodes system and is now wired into `Mayu::Runtime::Engine` and sessions.

## What we implemented

### Core architecture

- Engine-driven updates (single updater queue).
- VComponent is the only vnode with a long-lived async task.
- Every vnode exposes `task` via parent fallback.
- `write_html(out)` renders the full tree without starting tasks.
- VNodes hold an Engine reference for updates/metrics/listeners.
- Base vnode lifecycle flags: new/inserted/removed.

### Commands and diffing

- `CommandCollector`/`NullCommandCollector` collect commands produced by a VDOM diff.
- Insert/remove: `CreateTree` + `RemoveNode`.
- Text updates: `SetTextContent`.
- Attribute updates: `SetAttribute`, `RemoveAttribute`, `AddClass`, `RemoveClass`,
  `SetCSSProperty`, `RemoveCSSProperty`.
- ReplaceChildren batching:
  - VChildren marks nearest VElement dirty when direct child ids change.
  - Engine flushes dirty elements once per batch.
- Batch ordering:
  - Head commands come before body commands.
  - Navigation completion follows route commands; after a view transition it is
    sent in a subsequent batch so the browser has finished the animation.
- `CreateTree` enforces a single `DOM::IdNode` root.
- Chunked updates with a configurable `update_budget` and metrics. The
  chunks of an update with a view transition are sent together, so that it is
  animated as a whole.

### Lifecycle + updates

- Start/stop propagate through tree.
- VComponent handles mount/unmount and rerender! → engine queue.
- Insert/remove propagate independently of mount/unmount.
- Components added while running start immediately; removed components stop.
- Removed nodes are marked and skipped during updates.

### Head + assets

- VHead registers with VDocument; insert/remove manage head set.
- Route-scoped Klenod stylesheets and module scripts are passed explicitly into
  the document head; VNodes do not discover component assets.
- Custom elements:
  - `RegisterCustomElement` commands emitted for updates.
  - Inline registration scripts injected via head rendering.
  - Raw text vnode for script bodies.

### Events + callbacks

- callback-backed `on*` attributes retain listener descriptors without emitting
  inline JavaScript into SSR HTML. `VDocument` rebuilds its dispatch index from
  the committed VDOM after each update, so abandoned renders cannot retain
  callbacks.
- Initial connection and resume send the complete listener registry after
  `Initialize`. Updates emit `SetListener` after `CreateTree` for every listener
  in a new subtree, while existing elements use `SetListener`/`RemoveListener`
  as callbacks change.
- `Engine#callback` dispatches into component tasks.
- Callbacks are serialized within each component.
- Listener ids are serialized and rehydrated with component_map.
- Listener dispatch is indexed from the committed VDOM, rather than registered
  while VAttributes are being built.

### Serialization

- Engine and vnode trees are marshalable (async tasks excluded).
- Component state marshals via `Component::Base#marshal_dump`.
- Rehydrate restores parent/engine links, component_map, and listeners.
- Engine helpers: `dump`, `dump!`, `restore`, `restore!`.

### Error handling + UX

- Components define `handle_error(error)` and return truthy to handle a
  descendant render failure.
- Handled updates roll back commands from the failed attempt and replace the
  boundary subtree with a freshly rendered fallback.
- A boundary does not catch its own render errors. Falsey handlers and failures
  in handlers or fallbacks continue to the next parent boundary.
- Unhandled render errors are logged and, when `render_exceptions` is enabled,
  emit a `RenderError` command with the component tree path.
- Callback exceptions are reported but are not handled by render boundaries.
- `ViewTransition` carries a nested command batch for queued component updates.

### Testing

- Tests are split under `lib/mayu/runtime/vnodes/__test__/`.
- Coverage includes:
  - HTML rendering + dom_id_tree
  - CreateTree/RemoveNode + ReplaceChildren
  - Attribute/class/style commands
  - Lifecycle (start/stop/mount/unmount)
  - Head aggregation and updates
  - Navigation command ordering
  - Callback wiring + listener removal
  - Serialization round-trip + listener restore
  - Error boundaries + RenderError command tree_path
  - Update budget chunking and removed-node skipping

## What changed recently

- Listener ids now serialize correctly and rehydrate to callbacks.
- Listener indexes are rebuilt after initial construction, committed updates,
  and rehydration.
- Serialization tests expect listeners to survive restore.
- Debug logging for listener restore removed.

## TODO / Follow-ups

- Keyed reordering improvements beyond insert/remove.
- Head aggregation rules refinement (dedupe/ordering for title/meta/link).
- Context invalidation + rerender scheduling on context updates.
- Custom element registration on initial render without relying on updates.
- Evaluate update_budget defaults in production.
