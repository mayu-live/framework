# Mayu Architecture (for Coding Agents)

## What This Project Is

Mayu is a server-rendered UI framework with server-side component state and a browser runtime that applies streamed DOM patches.

The server renders HTML for the initial request, then keeps a per-browser session alive. Client events are sent back to the server, the server re-renders/diffs server-side vnode trees, and the browser applies command batches.

## Mental Model

- Server owns application state and component instances.
- Components render descriptor trees (not direct DOM).
- Runtime converts descriptors to server-side vnodes and diffs them into commands.
- Browser runtime executes those commands against the real DOM.
- Klenod compiles application files (`.haml`, `.css`, `.js`, and assets), resolves routes, tracks dependencies, and provides development updates for HMR.

## Top-Level Responsibility Map (`gems/mayu-live/lib/mayu`)

- `environment.rb`: Bootstraps the Klenod-backed app environment, metrics, runtime JS entry path, and marshaller.
- `server.rb` + `server/*`: HTTP server, routing of framework endpoints, session stream/event handling, static runtime files.
- `session.rb` + `session/*`: Per-client session lifecycle, event queueing, runtime engine orchestration, transfer/resume.
- `runtime.rb` + `runtime/*`: Server-side rendering/diff engine, vnode tree, command generation, serialization.
- `component.rb` + `component/*`: Base component API, fetch helper, and CSS unit refinements. Klenod supplies generated component class names.
- `klenod.rb` + `klenod/*`: the runtime half of Mayu's Klenod boundary: module provider, router, and asset adapter. Needs only klenod-runtime and klenod-rack.
- `build.rb` + `build/*` (in `gems/mayu-build`): the build half: Klenod configuration and plugins, the development provider, hot reloading, and every CLI command except `start`. This is what the `mayu-build` gem ships.
- `configuration.rb`: `mayu.toml` loading and environment config resolution.
- `cli.rb`: the `mayu` executable. Hands every invocation to `Mayu::Build::CLI` when mayu-build is installed; otherwise it knows only `start`, parsed with the standard library, and tells you to install mayu-build for anything else.
- `metrics.rb` + `metrics/*`: Prometheus metrics, multi-process collection/export.
- `client/`: Browser runtime TypeScript workspace (batch consumer + session connection).

## End-to-End Flow (Request -> Session -> Commands)

1. `Mayu::Build::Commands::Dev` / `Mayu::CLI.start` creates `Mayu::Server` with a loader for the worker's `Mayu::Environment`.
2. `Mayu::Server::Controller` starts worker process(es) and loads `Mayu::Environment`.
3. `Mayu::Server::App` handles HTTP requests.
4. First HTML GET (non-`/.mayu`, `Accept: text/html`) creates `Mayu::Session`.
5. `Session` resolves route and builds a root descriptor (root layout + nested page layouts + page).
6. `Session` creates `Mayu::Runtime::Engine`, which builds a `VDocument` vnode tree.
7. `App#handle_session_start` returns SSR HTML plus `x-mayu-session-id` and session token cookie.
8. Browser loads `/.mayu/runtime/...` JS, connects to `/.mayu/session/:id`.
9. Server streams one bootstrap batch containing `Initialize` and the current
   `SetListener` registrations, followed by command batches
   (`application/vnd.mayu.event-stream`).
10. Browser sends callback/navigate/ping events to `PATCH /.mayu/session/:id`.
11. Session queues events -> engine updates -> command batches streamed back.

## Core Runtime Architecture (`gems/mayu-live/lib/mayu/runtime`)

### Key layers

- `Runtime::H`: helper to build descriptor objects.
- `Runtime::Descriptors`: immutable render descriptors (`Element`, `Children`, `Context`, `Callback`, etc.).
- `Runtime::VNodes::*`: stateful vnode tree used for diffing, lifecycle, listeners, serialization.
- `Runtime::Engine`: orchestrates vnode root, updater queue, dirty element flushing, and the batch output queue.
- `Runtime::Commands`: compact server-to-client command types; `Runtime::Batch` is one ordered transport message.

### Rendering and updates

- `Engine` owns a `VDocument` root and an async batch output queue.
- `VDocument` wraps app output with internal `Html`/`Head` components and tracks:
  - listeners
  - aggregated head nodes
  - stylesheet dependencies
  - custom elements
- `VComponent` is the main stateful vnode:
  - instantiates component class
  - maintains component context
  - runs `mount`/`unmount`
  - exposes `rerender!` into engine updater queue
  - supports error boundaries (`handle_error`)
- `VChildren` performs child diffing and emits structural commands:
  - `CreateTree` for inserts
  - `RemoveNode`
  - `ReplaceChildren` when child ID lists change
  - chunked updates using `Engine#update_budget`
- A `ReplaceChildren` command carries the ordered IDs of the direct DOM nodes
  contributed by an element's vnode children. Components, contexts, slots, and
  other wrapper vnodes contribute the top-level DOM nodes they render, so a
  component that renders several siblings contributes several IDs. The client
  uses that list to retain existing nodes, remove absent ones, and insert or
  move nodes into the server's order.
- `VAttributes` handles attribute/class/style diffs and retains callback
  listener descriptors. `VDocument` derives the dispatch index from committed
  VDOM state; callback wiring is not rendered into SSR HTML and is sent as
  `SetListener`/`RemoveListener` commands.

### Important invariants

- Server-side vnodes, engine, and sessions are marshalable for transfer/resume.
- Async tasks are excluded from marshal state and rebuilt on rehydrate.
- `VComponent` is the vnode that owns long-lived async work (component task/queue).
- Command ordering matters within each batch:
  - navigation/history commands
  - head commands
  - body commands
  - listener commands for new subtrees follow their `CreateTree` command
- Each updater flush produces one batch. Standalone commands use singleton
  batches, and the server never merges adjacent batches.
- Each queued VDOM update starts with a command checkpoint. If a parent error
  boundary handles a render failure, commands from that failed attempt are
  discarded and the boundary subtree is rebuilt from its fallback render.

### Error boundaries

- A component becomes an error boundary by defining `handle_error(error)` and
  returning a truthy value when it has updated itself to render a fallback.
- Boundaries catch render failures from descendants, not their own render or
  callback failures.
- A falsey handler continues the search at the next parent. If a handler or
  fallback raises, the new error also continues at the next parent.
- Handled failures synchronously replace the boundary subtree. Unrelated VDOM
  updates already collected for the same batch are preserved.
- Unhandled errors are always logged. `server.render_exceptions` controls
  whether the server also sends a `RenderError` command for the browser overlay.
- `Mayu::NotFound` (available as `NotFound` in components) is not an error:
  a component raising it while rendering replaces the document with the
  closest `+not-found` view for the current path. Boundaries are skipped and
  nothing is logged. A `NotFound` raised by the not-found view itself, or when
  the app has no such view, is handled like any other render error.

## Components (`gems/mayu-live/lib/mayu/component`)

### Base API

`Mayu::Component::Base` is the base class for app components and Haml-generated components.

Key responsibilities:

- `render` returns descriptors (usually via `H[...]`).
- `mount` / `unmount` lifecycle hooks.
- `should_update?` exists but is not consulted. A vnode handed the descriptor object it
  already holds is skipped instead (`VComponent#unchanged?`); a context provider whose
  values changed forces its subtree through `Engine#force_render`.
- `sleep` inside a component is runtime-aware: while the page is hidden, short sleeps are
  stretched to the engine's `update_interval`.
- `rerender!` is injected by `VComponent` when mounted.
- `@__props`, `@__children`, `@__context` are runtime-managed internal state.

### Helpers

- `Component::Fetch`: server-side HTTP fetch helper.
- `CSSUnits::Refinements`: ergonomic CSS unit values used in component code/styles.

## Routing, Modules, and Assets (Klenod)

Mayu delegates source loading, transforms, routing, assets, source maps, and
file watching to Klenod. `Mayu::Build::Configuration` supplies the framework
defaults: `app` as the source directory, `app/pages` as the route directory,
Klenod Haml configured with Mayu's component base and VDOM factory, and
Klenod's Ruby, CSS, JavaScript, image, SVG, JSON, and static-file plugins.

### Router model

`Klenod::Router` resolves routes from `app/pages`. Route files use
`+page.haml`, `+layout.haml`, `+not-found.haml`, `+error.haml`, and optional
`+route.rb` HTTP handlers. Klenod supports static, dynamic (`[id]`), catch-all
(`[...]`), optional catch-all, grouped, parallel, and intercepted segments.

### Session route resolution

`Session#resolve_route` asks `Klenod::Router` for a resolved page descriptor.
The result contains the VDOM tree, HTTP status, canonical module IDs, and the
ordered CSS and JavaScript assets for the route. Mayu passes the descriptor and
asset URLs to its existing VDOM/runtime engine. Route-resolution failures use
the nearest Klenod `+error` view; initial and live VDOM failures retain Mayu's
error-boundary/render-error-command behavior.
A component that raises `Mayu::NotFound` renders the nearest `+not-found`
view instead: on the first request the session swaps the page before the
response is written and answers with 404, and in a live session the VDOM asks
the session for the not-found descriptor through `Engine#not_found_handler`
and swaps it in within the same update batch.

### Development and production

In development, one Klenod watcher invalidates the shared graph and Mayu fans
each update out to live sessions. In production, `mayu build` materializes
Klenod assets and serializes a Klenod runtime bundle; `mayu start` loads that
bundle through the production provider. `Klenod::Rack::AssetApp` serves assets
at `/.mayu/assets/`.

## Server and Session Transport (`gems/mayu-live/lib/mayu/server`, `gems/mayu-live/lib/mayu/session`)

### `Server::App` endpoint split

- App HTML route (new session): `GET /...` with `Accept: text/html`
- Runtime JS: `GET /.mayu/runtime/...`
- Init JS shim: `GET /.mayu/runtime/init-<hash>.js#<session id>`
- Assets: `GET /.mayu/assets/...`
- Session stream resume: `GET /.mayu/session/:id`
- Session transfer resume: `POST /.mayu/session/:id`
- Incoming events: `PATCH /.mayu/session/:id`
- CORS preflight for framework path: `OPTIONS /.mayu`

### Session state and security

- Session IDs are opaque random IDs.
- Session token is separate cookie-scoped secret (`mayu-token`) used to authorize session endpoints. It is a session cookie: a page must still have it when it reconnects, however long it has been open.
- `Session::Token.equal?` uses constant-time compare (`RbNaCl::Util.verify64`).
- Session transfer payloads are encrypted + time-limited via `EncryptedMarshal`.

### Transfer/resume behavior

On shutdown or an explicit transfer command:

- session serializes (`Marshal.dump`)
- wrapped in `Session::TransferState`
- encrypted (`EncryptedMarshal`)
- sent as a `Runtime::Commands::Transfer` blob in a singleton batch
- browser stores transfer blob
- next stream connect uses `POST` with transfer blob to resume session

## Browser Runtime (`gems/mayu-live/lib/mayu/client/src`)

### Main pieces

- `init.ts`: bundled initializer that requests the command stream and loads the runtime on DOM readiness.
- `main.ts`: the one place where the modules are wired together.
- `protocol/`: the typed commands and events, MIME types, and the codecs for
  both directions.
- `connection/`: the command stream, the event stream, one connection
  attempt, the retry loop with its backoff, session reset, and the outbox
  every event leaves through.
- `dispatch.ts`: applies a batch by calling the handler that owns each command.
- `dom/`: the node ID registry, hydration, and the handlers that patch the DOM.
- `features/`: callbacks, navigation, heartbeat, devtools inspect, and event
  serialization.
- `ui/`: the status indicator, the error overlay, and view transitions.

See `gems/mayu-live/lib/mayu/client/src/README.md` for the full module map.

### Command protocol boundary

`docs/protocol.md` describes the wire protocol as a whole, with diagrams.

`gems/mayu-live/lib/mayu/client/protocol.json` lists the commands, events, error
codes and other names both sides share. `gems/mayu-live/lib/mayu/protocol.test.rb`
checks the Ruby side against it (`runtime/commands.rb`, `session.rb`), and
`client/src/protocol-manifest.test.ts` checks the browser side
(`client/src/protocol/commands.ts` and the handlers `main.ts` registers).

The command stream is a sequence of frames: four bytes of payload length,
big-endian, then `[seq, batch]` as MessagePack. `seq` counts the batches of
a session. A batch is `Command[]`, and every command is a compact
`[name, ...arguments]` tuple. There is no `Batch` command.
`ViewTransition` is the only command that intentionally contains a nested
batch.

Events from the browser are `[name, ping, ack, telemetry, ...arguments]`,
framed with one byte of encoding and four bytes of length
(`Session::Events.parse`, `Server::EventStream.each_incoming_message`). `ack`
is the `seq` of the last batch the browser applied.

### Reconnecting without losing updates

`Session#stamp_batch` numbers every batch and keeps it until the browser
acknowledges it, up to `MAX_UNACKED_BATCHES` and `MAX_UNACKED_BYTES`. A
reconnecting browser names the last batch it applied in a `mayu-last-batch`
header, and `App#run_session_stream` opens the stream in one of three ways:

- with the batches it missed (`Session#batches_after`),
- with `Initialize` when it names none, because its DOM is as the server left
  it: fresh from the page response, or carried over by a transfer,
- with `Resync` when the missed batches are gone: the whole page, rendered
  from the vnode tree as it is (`Engine#resync_commands`).

The browser also asks for a `Resync` with a `Resync` event when a DOM command
fails. `Updater` then sends the page in place of that pass's DOM commands,
so every later batch builds on it. The session and its component state stay.

A new stream for a session that still has one takes over from it.

Notable command categories:

- tree creation/removal (`CreateTree`, `RemoveNode`)
- child replacement (`ReplaceChildren`)
- attributes/classes/styles/text
- navigation (`NavigationComplete`, `NavigationFailed`, `DocumentNavigation`)
- head/error/custom elements
- transfer blob
- view-transition batches (`ViewTransition`)

### Client/server event loop

- browser sends framed MessagePack tuples to `PATCH /.mayu/session/:id`;
  messages are at-most-once and are dropped rather than replayed across
  disconnects
- each frame has an encoding byte and a 32-bit payload length; larger event
  payloads use independent `deflate-raw` compression
- request streaming and the per-request fallback use the same frame format
- server parses frames in `Server::EventStream.each_incoming_message`
- `Session#receive_message` turns each tuple into exactly one typed event
  (`CallbackEvent`, `NavigateEvent`, `PingEvent`, `VisibilityEvent`,
  `InspectEvent`, or `ResyncEvent`)
- callbacks are serialized per component while different components can run
  concurrently
- server-to-client: `VDOM -> CommandCollector -> Batch -> Engine queue -> stream -> applyBatch -> DOM`
- client-to-server: `browser event -> tuple -> MessagePack frame -> receive_message -> session event -> callback/navigation -> VDOM`
- command batches are streamed as frames: a 32-bit payload length, then
  `[seq, commands]` as MessagePack; the stream as a whole is `deflate-raw`
  compressed unless `command_stream_compression` is off

### Devtools

The browser extension in `gems/mayu-devtools/extension` defines
`window.__MAYU_DEVTOOLS_HOOK__` before the page loads, and `main.ts` registers
the runtime with it when present (`client/src/devtools.ts`). The hook can map
DOM nodes to vnode ids and back, and send `Inspect` events. The session answers
each one with an `InspectResult` command from `environment.inspector`, which
only `mayu dev` sets (`Mayu::Devtools::Inspector` in `gems/mayu-devtools`).
Without an inspector the answer is `nil`.

The inspector answers these queries:

- `{type: "tree"}`: components and elements, with Klenod module ids and
  element classes as written in the source
- `{type: "details", id:}`: a component's props, state, context, instance
  variables and handled events, or an element's attributes and handlers
- `{type: "timings", reset:}`: render, update and callback timings, recorded
  by wrapping the engine's metrics from the first such query

Component data must never reach a production page: the runtime boundary test
(`runtime_boundary.test.rb`) checks that the production path has no inspector
and answers `Inspect` with `nil`.

## Environment and Build Modes (`environment.rb`, `commands/*`)

### Development

- `Commands::Dev`
- Klenod development provider loads app source and resolves routes
- Klenod's watcher drives HMR updates
- Klenod asset plugins generate changed assets
- route changes are applied through Klenod's router update
- `Mayu::Devtools.install` answers queries from the browser devtools extension

### Production

- `Commands::Build`: builds Klenod routes and assets, then serializes the environment bundle
- `Commands::Start`: loads bundle + runs server
- bundle stores the marshaled Klenod provider plus version metadata

## Metrics (`gems/mayu-live/lib/mayu/metrics`)

Metrics are integrated across server/session/runtime.

Examples:

- active session count
- session init/timeout/ping/callback/navigate counters
- component mount/update timing summaries
- update chunking/child ID update counters

In multi-process mode, worker reporters push metrics to a collector server, which exports Prometheus text format.

## Where To Make Changes (Practical Guide)

- Change component API/lifecycle/state behavior:
  - `gems/mayu-live/lib/mayu/component/base.rb`
  - `gems/mayu-live/lib/mayu/runtime/vnodes/vcomponent.rb`
- Change diffing/command emission:
  - `gems/mayu-live/lib/mayu/runtime/vnodes/*`
  - `gems/mayu-live/lib/mayu/runtime/commands.rb` (wire commands)
  - `gems/mayu-live/lib/mayu/client/protocol.json` (the shared list)
  - `gems/mayu-live/lib/mayu/client/src/protocol/commands.ts`
  - `gems/mayu-live/lib/mayu/client/src/dom/handlers.ts`
- Change event serialization or callback semantics:
  - `gems/mayu-live/lib/mayu/client/src/features/serialize-event.ts`
  - `gems/mayu-live/lib/mayu/client/src/features/callbacks.ts`
  - `gems/mayu-live/lib/mayu/runtime/vnodes/vattributes.rb`
  - `gems/mayu-live/lib/mayu/session.rb` (`Events.parse`)
- Change route/file conventions:
  - `gems/mayu-build/lib/mayu/build/configuration.rb`
  - `gems/mayu-live/lib/mayu/klenod/router.rb`
  - `gems/mayu-live/lib/mayu/session.rb` (`resolve_route`)
- Change app import/compile behavior:
  - `gems/mayu-build/lib/mayu/build/configuration.rb`
  - the corresponding Klenod plugin
- Change HMR reload behavior:
  - `gems/mayu-build/lib/mayu/build/hot_reloader.rb`
  - `gems/mayu-live/lib/mayu/hot_reload.rb` (the update handed to sessions)
  - `gems/mayu-live/lib/mayu/session.rb` (`notify_hmr_update`)
- Change asset generation/serving:
  - Klenod asset plugins
  - `gems/mayu-live/lib/mayu/klenod/asset_app.rb`
  - `gems/mayu-live/lib/mayu/server/app.rb#handle_asset`
- Change session auth/transfer/recovery:
  - `gems/mayu-live/lib/mayu/server/cookies.rb`
  - `gems/mayu-live/lib/mayu/session/*`
  - `gems/mayu-live/lib/mayu/encrypted_marshal.rb`
  - `gems/mayu-live/lib/mayu/client/src/connection/session-connection.ts`
  - `gems/mayu-live/lib/mayu/client/src/connection/recovery.ts`

## Sharp Edges / Agent Notes

- Session/engine transfer relies on `Marshal`; avoid storing non-marshalable objects in component instance state.
- Keep the command schema aligned across Ruby and TypeScript.
- `VChildren` diffing uses a simple keyed/type reconciliation strategy; keyed reordering works, but it favors simplicity over advanced move-optimization (e.g. explicit move commands/LIS-style minimization).
- `VBody` injects a `<mayu-ui>` element automatically; the client runtime draws its own UI (connection status, error overlay) in its shadow root, with custom elements from a scoped registry.

## Good Starting Files for New Contributors

- `gems/mayu-live/lib/mayu/server/app.rb`
- `gems/mayu-live/lib/mayu/session.rb`
- `gems/mayu-live/lib/mayu/runtime/engine.rb`
- `gems/mayu-live/lib/mayu/runtime/vnodes/vdocument.rb`
- `gems/mayu-live/lib/mayu/runtime/vnodes/vcomponent.rb`
- `gems/mayu-live/lib/mayu/runtime/vnodes/vchildren.rb`
- `gems/mayu-live/lib/mayu/modules/system.rb`
- `gems/mayu-live/lib/mayu/modules/README.md`
- `gems/mayu-live/lib/mayu/client/src/connection/session-connection.ts`
- `gems/mayu-live/lib/mayu/client/src/dispatch.ts`
- `gems/mayu-live/lib/mayu/client/src/dom/handlers.ts`
