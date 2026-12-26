# ![Mayu Live](https://raw.githubusercontent.com/mayu-live/logo/main/logo-with-text.svg)

[![Tests](https://img.shields.io/github/actions/workflow/status/mayu-live/framework/.github/workflows/test.yml?branch=main&label=Tests&style=flat-square)](https://github.com/mayu-live/framework/actions/workflows/test.yml)
[![Release](https://img.shields.io/github/v/release/mayu-live/framework?sort=semver&style=flat-square)](https://github.com/mayu-live/framework/releases)
[![GitHub commit activity](https://img.shields.io/github/commit-activity/w/mayu-live/framework/main?style=flat-square)](https://github.com/mayu-live/framework/commits)
[![License MPL-2.0](https://img.shields.io/github/license/mayu-live/framework?style=flat-square)](https://github.com/mayu-live/framework/blob/main/COPYING) ![Status: Experimental](https://img.shields.io/badge/status-experimental-critical?style=flat-square)

[Documentation](https://mayu.live/docs)

# Description

Mayu is a live updating server side component-based
VirtualDOM rendering framework written in Ruby.

Everything runs on the server, except for a tiny little runtime that
deals with the connection to the server and updates the DOM.

It is very early in development and nothing is guaranteed to work.
Still trying to figure out how to make a framework that is both
easy to use and fun to work with.

Some parts are quite messy and some files are very long.
This is fine. I like to paint with a broad brush until
things are put in place and things feel right.

A starter kit is available at
[github.com/mayu-live/starter](https://github.com/mayu-live/starter)!
If you have all dependencies installed, you will be able to deploy
an app to [Fly.io](https://fly.io/) within a few minutes without
having to configure anything!

### Core features:

- 100% Ruby
- 100% Server Side
- 100% Async
- Interactive web apps without JavaScript
- Hot-reloading in dev
- Automatic asset handling
- Built-in metrics
- File-system based routing inspired by [Next.js](https://nextjs.org/docs/routing/introduction)
- Designed for edge deployments
- Powerful and compact templating using [Haml](https://haml.info/)
- One component per file
- One file per component
- Lazy loading, prefetch hints, HTTP/2, caching

## Table of contents

- [Description](#description)
- [Getting started](#getting-started)
  - [Install dependencies](#install-dependencies)
  - [Start the example app](#start-the-example-app)
  - [Run the tests](#run-the-tests)
- [Features](#features)
  - [100% server side](#100-server-side)
  - [100% async](#100-async)
  - [Components](#components)
  - [Scoped CSS](#scoped-css)
  - [State management](#state-management)
  - [Path based routing](#path-based-routing)
  - [Internationalization](#internationalization)
  - [Hot reloading](#hot-reloading)
  - [Optimized data transfer](#optimized-data-transfer)
  - [Realtime metrics](#realtime-metrics)
  - [Haml](#haml)
- [Implementation notes](#implementation-notes)
  - [Tests](#tests)
  - [Virtual DOM](#virtual-dom)
  - [Server](#server)
    - [Development server](#development-server)
    - [Production server](#production-server)
- [Contributing](#contributing)

# Getting started

## Install dependencies

Make sure that you have installed [Ruby](https://www.ruby-lang.org/en/downloads/)
and [NodeJS](https://nodejs.org/en/download/).
The required versions are specified in the file `.tool-versions`
in the project root.

[ImageMagick](https://github.com/ImageMagick/ImageMagick) and
[libwebp](https://chromium.googlesource.com/webm/libwebp) are
also required for resizing images.

Mayu ships as two gems. `mayu-live` runs a built app and is all production
needs. `mayu-build` adds the development server, hot reloading, `mayu build`,
`mayu test`, and the language server, so it goes in your Gemfile's development
group:

```ruby
gem "mayu-live"

group :development, :test do
  gem "mayu-build"
end
```

Both gems live in this repository under `gems/`. Install Ruby dependencies:

    bundle install

Install node dependencies:

    npm install

Build browser runtime:

    npm run build

Start the example app

    cd example
    bundle install
    bin/mayu dev

Now, open https://localhost:9292/ in your browser.

HTTP/2 requires HTTPS to work, therefore in development mode,
Mayu will use the [localhost](https://github.com/socketry/localhost) gem
to generate a self-signed certificate for localhost. That gem comes with
`mayu-build`. A production server that runs on `mayu-live` alone must either
turn off `self_signed_cert` and let a proxy terminate TLS, or add the
`localhost` gem to its Gemfile.

Depending on your system/browser you might need to do one of the following:

<details>
  <summary><strong>MacOS:</strong> Add the certificate to the keychain</summary>
  <blockquote>
      <ol>
        <li>Open <code>~/.localhost/localhost.crt</code> with Keychain Access.</li>
        <li>Choose <i>Get Info</i> and open <i>Trust</i> then choose `Always trust`.</li>
        <li>Restart your browsers.</li>
      </ol>
  </blockquote>
</details>

<details>
  <summary><strong>Chrome:</strong> Enable self-signed certs for localhost</summary>
  <blockquote>
      Go to <code>chrome://flags/#allow-insecure-localhost</code> and enable the setting.
      This will allow requests to localhost over HTTPS even when an invalid
      certificate is presented.
  </blockquote>
</details>

<details>
  <summary><strong>Firefox:</strong> Add an exception for the certificate</summary>
  <blockquote>
      Firefox will show <strong>Warning: Potential Security Risk Ahead</strong>.
      Click <i>Advanced</i>, then <i>Accept the Risk and Continue</i> to add an exception
      for this certificate.
  </blockquote>
</details>

## Run the tests

Run the framework test suite from the repository root:

    rake test

`rake test:live` and `rake test:build` run one gem's suite. Both run with both
gems on the load path; the runtime boundary test in `mayu-live` proves that
rendering a built app never loads `mayu-build` or klenod-build.

Run application tests from the application directory:

    bin/mayu test --run

Without `--run`, `mayu test` watches the application and reruns affected tests.
Application tests are colocated with their components as `*.test.rb` files.

Measure how much of the application the tests cover:

    bin/mayu coverage
    bin/mayu coverage --report html

The default report is a table of the files with uncovered lines. `--report html`
writes `coverage/index.html`, where each file opens to show its source. Files
that no test loads are listed separately and are not part of the total.

Use `--minimum 90` to fail when the total is below 90%, and `--report quiet` to
print no report.

# Features

Most of these features are implemented, however, there are lots of sneaky bugs.
Contributions in such as bug reports or pull requests are appreciated!
:green_heart:

The [example app](https://github.com/mayu-live/framework/blob/main/example/)
is deployed to [`https://mayu.live/`](https://mayu.live/) as a proof of concept.

## 100% server side

Mayu keeps all state on the server and all HTML is being rendered on the server.

There is no need to implement an API, you access databases
and private APIs directly in your callback handlers.

Mayu detects changes in components and sends instructions
on how to patch the DOM to the browser using the
[Streams API](https://developer.mozilla.org/en-US/docs/Web/API/Streams_API).
[Client stream implementation](https://github.com/mayu-live/framework/blob/main/gems/mayu-live/lib/mayu/client/src/connection/command-stream.ts).

Callbacks and navigation events are sent as framed MessagePack tuples over an
authenticated `PATCH` stream. Larger events are independently compressed with
`deflate-raw`; browsers without request-stream support send the same frames in
individual requests. The server dispatches callbacks to the owning component
and streams the resulting command batches back to the browser. Events are
at-most-once and are not replayed after a disconnect.

Server responses are MessagePack batches. A batch is an ordered array of
compact command tuples such as `["SetTextContent", id, text]`; one updater
flush produces one batch, even when it contains only one command.

## 100% async

[socketry/async](https://github.com/socketry/async) makes it possible
to do all this without blocking.

### `app/components/Clock.haml`

```haml
:ruby
  mount do
    loop do
      update(time: Time.now.to_s)
      sleep 0.5
    end
  end
%p= state[:time]
```

This will print the current server time.

The component will render once every second even though it updates
twice per second, since the time string only changes once per second.

[Analog SVG clock component](https://github.com/mayu-live/framework/blob/main/example/app/components/Clock.haml)

### Async loading

It's also easy to defer rendering until some action has happened,
for example, the [form demo](https://mayu.live/demos/form) loads
tab content asynchronously when the mouse enters the tab header,
so when the user clicks the tab, the content is already loaded.

[Tabs implementation](https://github.com/mayu-live/framework/blob/main/example/app/components/Layout/Tabs.haml)

### Textarea values

Use `initial_value:` for an editable textarea default:

```haml
%textarea{name: "description", initial_value: $description}
```

Text children also supply a default for compatibility. An empty value stays
empty, including when submitted without editing. Changes to the default preserve
user edits; resetting the form restores the latest default.

Use `value:` when server changes should replace the current value:

```haml
%textarea{name: "preview", value: @preview}
```

A changed `value:` updates both the current value and reset default. An unchanged
value preserves edits during unrelated renders. Removing `value:` retains the
current value and releases server control. Choose one value source: `value:`,
`initial_value:`, or nonempty text children. Textarea children must be text.

### Select values

Set `value:` on the select to choose an option, instead of `selected:` on the
option:

```haml
%select{value: @size, onchange: handle_change}
  %option{value: "s"} Small
  %option{value: "m"} Medium
```

A changed `value:` updates both the current choice and the one that resetting the
form restores. An unchanged value keeps the user's choice during other renders.

### Document navigation

Same-origin links normally navigate within the live session. To make a real HTTP
request, use `data-mayu-navigation="document"`:

```haml
%a{href: "/export?format=csv", data: {mayu_navigation: "document"}} Export
%form{method: "get", action: "/export", data: {mayu_navigation: "document"}}
  %button{type: "submit"} Export
```

The same attribute on a submit button overrides its form; `"live"` opts that
button back into live navigation. Components can also call
`browser.navigate("/export", document: true)` and add `replace: true` to replace
the current history entry.

A live GET navigation to a handler-only route automatically becomes a document
request, preserving its query and fragment. Routes with both a page and a handler
continue rendering the page live. POST submissions and downloads retain native
browser navigation; Mayu never replays mutations to perform this fallback.

Use an HTTP handler or document navigation when an operation must set cookies or
return an HTTP redirect. Live updates cannot change headers or status on the
original document response.

Mayu protects session transports and unsafe HTTP requests against cross-origin
requests by default and binds each session to its starting origin. Behind a
reverse proxy, configure `server.trusted_proxies` and forwarded scheme/host
headers. See [session hooks and request protection](docs/session-hooks.md)
for session context, validity checks, and explicit webhook exemptions.

## Components

Components are the building blocks of a Mayu application.
They contain logic and return other components or HTML elements.

You might be familiar with ReactJS and other component based
rendering libraries. This is the same thing, but in Ruby.

## Scoped CSS

All class names and element names are given an unique name,
inspired by [CSS Modules](https://github.com/css-modules/css-modules).

Class names are applied automatically.

### `app/components/Example.haml`

```haml
:css
  .box {
    padding: 1px;
    border: 1px solid #000;
  }

  .hello {
    font-weight: bold;
  }

  button {
    background: #0f0;
    color: #fff;
  }
.box
  %p.hello Hello world
  %button Click me!
```

This would generate the following HTML:

```html
<div class="/app/components/Example.box?MjQSEK">
  <p class="/app/components/Example.hello?MjQSEK">Hello world</p>
  <button class="/app/components/Example_button?MjQSEK">Click me!</button>
</div>
```

Those are valid class names, as long as the characters are escaped in the
CSS-file. [Specification](https://www.w3.org/TR/css-syntax-3/#consume-name).

This will be inserted into `<head>`:

```html
<link
  rel="stylesheet"
  href="/__mayu/static/NtXGjOdgHqDJUnAhmk3NwuzFnkk8Z1NlBCE_XykVE-8=.css"
/>
```

### Separate CSS-files

If you have very complex CSS, or maybe generate CSS-files,
you can create a `.css`-file right next to your component.

This does the same thing as the previous example:

#### `app/components/Example.css`

```css
.box {
  padding: 1px;
  border: 1px solid #000;
}

.hello {
  font-weight: bold;
}

.button {
  background: #0f0;
  color: #fff;
}
```

#### `app/components/Example.haml`

```haml
.box
  %p.hello Hello world
  %button.button Click me!
```

You can also mix the two styles.

### Source maps

You can debug the sources of your CSS using source maps.

![Source maps screenshot](https://user-images.githubusercontent.com/41148/199131855-d6159b68-649c-4c7a-baf1-e1ad2c9bd281.png)

## State management

Mayu comes with some basic state management inspired by
[Redux Toolkit](https://redux-toolkit.js.org/).

This is implemented but not yet integrated into the VDOM logic.

[Example store](https://github.com/mayu-live/prototype/blob/main/example/store/auth.rb)

Ideally I would want something like [XState](https://xstate.js.org/),
but I'm not experienced with it so I can't make anything like it.

## Path based routing

Routing is inspired by the
[Next.js Layouts RFC](https://nextjs.org/blog/layouts-rfc).

It's a simple and straight forward approach, and it's super
easy to locate files using a fuzzy finder plugin.

Here's the structure of a blog app:

```
app
├── root.haml
├── root.css
└── pages
    ├── +page.haml
    ├── +layout.haml
    ├── layout.css
    ├── about
    │   ├── +page.haml
    │   └── page.css
    └── posts
        ├── +page.haml
        ├── +layout.haml
        └── [id]
            └── +page.haml
```

This would create the following routes:

| **path**      | **component**                     | **layouts**                                             |
| ------------- | --------------------------------- | ------------------------------------------------------- |
| `/`           | `app/pages/+page.haml`            | `app/pages/+layout.haml`                                |
| `/about/`     | `app/pages/about/+page.haml`      | `app/pages/+layout.haml`                                |
| `/posts/`     | `app/pages/posts/+page.haml`      | `app/pages/+layout.haml` `app/pages/posts/+layout.haml` |
| `/posts/:id/` | `app/pages/posts/[id]/+page.haml` | `app/pages/+layout.haml` `app/pages/posts/+layout.haml` |
| `/*`          | `app/pages/+not-found.haml`       | `app/pages/+layout.haml`                                |

A page can also `raise NotFound` while rendering, for example when the record
for `:id` does not exist. The closest `+not-found.haml` is rendered with status
404, as if the route had not matched.

For a real-world example, check out
[`example/app/pages/`](https://github.com/mayu-live/framework/tree/main/example/app/pages).

### Klenod configuration

For applications upgrading from Mayu's former module system, see
[the Klenod migration guide](MIGRATION.md).

Mayu configures Klenod itself: `app` is the source directory and `app/pages`
holds the routes. A route such as `/about` is defined by
`app/pages/about/+page.haml`. There is no separate Klenod configuration file.

### Route handlers

Use `+route.rb` beside (or instead of) a page to handle HTTP requests. Its
public methods are named after HTTP verbs and receive a `Mayu::Route::Request`.
They return `[status, headers, body]`:

```ruby
# app/pages/api/health/+route.rb
def GET(_request)
  [200, { "content-type" => "application/json" }, '{"status":"ok"}']
end
```

For a route that has both `+page.haml` and `+route.rb`, browser-style HTML
requests render the page while non-HTML requests use the handler.

Header values may be strings or arrays of strings. Each array entry becomes a
separate header field, so `"set-cookie" => [cookie_a, cookie_b]` preserves both
cookies.

### Sitemap

Mayu doesn't add a sitemap on its own. Create one with a route handler, and
`Mayu::Sitemap` writes the XML:

```ruby
# app/pages/sitemap.xml/+route.rb
def GET(request)
  sitemap = Mayu::Sitemap.new(request.origin, exclude: "/admin/:path*")

  request.page_paths.each { sitemap.add(it) }

  Post.each do |post|
    sitemap.add("/posts/#{post.id}", lastmod: post.updated_at)
  end

  sitemap.to_response
end
```

`request.page_paths` has the paths of all pages that don't take params. Add
the other ones yourself.

`exclude` takes a pattern, or an array of them, for paths to leave out:

| Pattern           | Matches                                    |
| ----------------- | ------------------------------------------ |
| `/blog/:slug`     | `/blog/a`, but not `/blog` or `/blog/a/b`  |
| `/blog/:slug?`    | `/blog` and `/blog/a`                      |
| `/blog/:slug*`    | `/blog`, `/blog/a` and `/blog/a/b`         |
| `/blog/:slug+`    | `/blog/a` and `/blog/a/b`, but not `/blog` |
| `/blog/:id(\\d+)` | `/blog/42`, but not `/blog/a`              |

Write a backslash before any of `(){}:*+?` to match the character itself.

You can also use a `Regexp`. It can match anywhere in the path, so add `\A`
and `\z` if it should match the whole path:

```ruby
exclude: ["/admin/:path*", /draft/]
```

`request.origin` is the `public_origin` from `mayu.toml`, or the origin of
the request if you haven't set one.

Search engines find the sitemap if you add it to `app/robots.txt`:

```
Sitemap: https://example.com/sitemap.xml
```

## Internationalization

Put a component's translations in TOML files next to it, one for each language
or region:

```
app/components/BikeCard.haml
app/components/BikeCard.intl.en.toml
app/components/BikeCard.intl.en-GB.toml
app/components/BikeCard.intl.es.toml
```

```toml
# BikeCard.intl.en.toml
greeting = "Hello, %{name}!"

[color]
label = "Color"

[items]
one = "%{count} bicycle"
other = "%{count} bicycles"
```

Look up text with `_`. Dots reach into tables, named values replace `%{name}`,
and `count:` picks `one` or `other`:

```haml
%h2= _("greeting", name: @name)
%dt= _("color.label")
%p= _("items", count: @count)
```

Provide the locale to the components below with `H.context`:

```haml
= H.context(locale: "en-GB") do
  %BikeCard
```

Each text is looked up in `en-GB`, then `en`, so a regional file only needs what
differs from its language. Text missing from both comes from the default locale,
which is `en` unless you also provide `default_locale:`. A key without any text
renders as the key.

### Detecting the language

Pick the visitor's locale from the `Accept-Language` header in the
[`prepare_session` hook](docs/session-hooks.md#preparing-a-session):

```ruby
# app/hooks.rb
def self.prepare_session(request)
  header = request.headers["accept-language"]

  {locale: Mayu::Component::I18n.preferred_locale(header, %w[en-US en-GB es-ES])}
end
```

Components read it from `session_context[:locale]`. Without a match, it is the
first locale in the list that the visitor did not rule out with `q=0`. If the
visitor rules out every locale, the helper returns `nil`.

See [the internationalization demo](https://github.com/mayu-live/framework/tree/main/example/app/pages/demos/i18n)
for a page with a language picker.

## Hot reloading

There is a resource system inspired by JavaScript bundlers that loads all
types of files.

### Development mode

Components and styles update immediately in the browser as you edit files.
No browser refresh needed.

### Editor support

`bin/mayu lsp` starts a [Language Server Protocol](https://microsoft.github.io/language-server-protocol/)
server over stdin/stdout. It locates the app by searching upwards for
`mayu.toml` from the current directory, or from a directory given as an
argument (`bin/mayu lsp path/to/app`) for editors that start it elsewhere. It
analyzes `.haml` files under the app directory with the same Klenod plugins as
the dev server, so editor diagnostics match build errors. It reports Haml and Ruby syntax errors and unresolved imports, and
provides go to definition, hover, and completion for `import("...")` and
`%Component` tags. It never evaluates application code.

Point your editor's LSP client at the command for the `haml` file type.

`bin/mayu check` reports the same diagnostics for every Ruby, Haml, and CSS
file in the app, like a linter. Pass files or directories to check only those.
It exits with status 1 when it finds anything:

```
app/pages/+page.haml:4:3: warning: Card is imported but never used
app/pages/+page.haml:9:12: error: Could not resolve "./Missing"
1 error, 1 warning, 42 files checked.
```

Neovim:

```lua
vim.api.nvim_create_autocmd("FileType", {
  pattern = "haml",
  callback = function()
    vim.lsp.start({
      name = "mayu",
      cmd = { "bin/mayu", "lsp" },
      root_dir = vim.fs.root(0, { "mayu.toml" }),
    })
  end,
})
```

Helix (`languages.toml`):

```toml
[language-server.mayu]
command = "bin/mayu"
args = ["lsp"]

[[language]]
name = "haml"
language-servers = ["mayu"]
```

Zed only starts language servers registered by extensions, so use the small
extension in [`editors/zed`](editors/zed/README.md).

The server logs to stderr, which editors show in their language server log.

## Production mode

Before a server shuts down (when receiving the `SIGINT` signal),
it will pause all sessions, serialize and encrypt them, and send
them to the client and close the connection.

The client will then reconnect and post the encrypted session
which will be decrypted, verified, deserialized and resumed.

I don't know how stable this is at the moment.
Sometimes it seems like it can't restore components properly,
maybe when their implementation has changed.

Whenever [Issue #20](https://github.com/mayu-live/framework/issues/20)
has been fixed, it would be quite easy to serialize the browser DOM and
send it along with the encrypted state when resuming, and then use a
DOM-diffing algorithm (like [morphdom](https://github.com/patrick-steele-idem/morphdom))
on the browser DOM vs the DOM generated by the VDOM.

## Optimized data transfer

Everything is minified and optimized and deliviered over HTTP/2.
Images are scaled into different versions, non-binary assets are
compressed with Brotli.

Asset filenames are based on their content hash so that they can
be cached easily without having to worry about expiring them when
they change.

The message stream uses [DecompressionStream](https://wicg.github.io/compression/#decompression-stream)
with the [`deflate-raw`](https://wicg.github.io/compression/#supported-formats)
format. Browsers that don't support DecompressionStream will download a
replacement based on [fflate](https://github.com/101arrowz/fflate).

Messages are packed with [MessagePack](https://msgpack.org/index.html),
which is supposed to be very efficient, although it's also the largest
dependency at the moment. A good thing with MessagePack is that it
can send binary data, which is useful when transferring state.

First page load with Slow 3G throttling (no cache):

![Request waterfall](https://user-images.githubusercontent.com/41148/198865376-5382a538-44a3-4058-8ba6-6d178cc78b37.png)

Second page load with Slow 3G throttling (cache):

![Request waterfall](https://user-images.githubusercontent.com/41148/198865399-d4d428ec-89c6-4469-bec1-964040c41c2c.png)

## Realtime metrics

Mayu exposes a [Prometheus](https://prometheus.io/)-endpoint for metrics so you can see how your app performs.
See [Reading Mayu metrics](docs/metrics/README.md) for the metric glossary and
an importable Grafana overview dashboard.

Screenshots from [Grafana on Fly.io](https://fly.io/docs/reference/metrics/#managed-grafana-preview).

![Active sessions](https://user-images.githubusercontent.com/41148/193404404-9018c9d9-e575-48db-8845-3f56ced0c16f.png)
![Patch times and counts](https://user-images.githubusercontent.com/41148/193398411-cc5bf2d6-d353-42eb-bcf5-ccc1feb7099a.png)

## Haml

Mayu uses [Haml](https://haml.info/), it's pretty convenient.

Check out the [Haml Reference](https://haml.info/docs/yardoc/file.reference.html).
Mayu has some differences with regular Haml to make it work better with a virtual DOM,
[you can read more about that in the documentation](https://mayu.live/docs/components).

Look at this example:

[`./example/app/pages/Counter.haml`](https://github.com/mayu-live/framework/blob/main/example/app/pages/Counter.haml)

Klenod transforms it into a Mayu component class. Imports, scoped companion
CSS, `ClassNames`, source maps, and emitted assets are all Klenod concerns;
Mayu receives the resulting component descriptor and renders it through its
existing VDOM runtime. The exact generated Ruby is intentionally an
implementation detail. To inspect it for an application, run:

```bash
bin/mayu transform app/pages/Counter.haml
```

[The Klenod-backed Haml integration tests](https://github.com/mayu-live/framework/blob/main/gems/mayu-build/lib/mayu/build/configuration.test.rb)
cover the Mayu-specific component behavior.

# Implementation notes

## Tests

Tests live next to their implementation under each gem's `lib/` directory.
So for `gems/mayu-live/lib/mayu/session.rb` the test is
`gems/mayu-live/lib/mayu/session.test.rb`.

This pattern is quite common in JavaScript
([Jest does this](https://jestjs.io/docs/configuration#testmatch-arraystring)),
and it's quite convenient to have things that are related close to each other,
rather than to have a separate tree for tests.

It's also preferred to test things on a higher level, and only write unit
tests for specific edge cases and trickier situations.

The example app could also be considered to be a test.
It should always work and be updated to use the latest features.
`example/Dockerfile` builds it the way a deployed app would be built: it
packages both gems, installs the app from them, runs `mayu build` with
`mayu-build`, and starts the result on `mayu-live` alone. Build it from the
repository root:

    podman build -f example/Dockerfile -t mayu-example .
    podman run --rm -p 3333:3333 -e MAYU_SECRET_KEY=secret -e MAYU_PUBLIC_ORIGIN=http://localhost:3333 mayu-example

Mayu applications can also colocate `*.test.rb` files with components. The
test module is evaluated by Klenod and receives Mayu's test helpers:

```ruby
Button = import("./Button.haml")

def test_clicking_the_button_updates_it
  screen = render(Button)

  screen.get_by_role(:button, name: "Click me!").click

  assert_equal("Clicked!", screen.get_by_role(:button).text)
end
```

`render` creates a live, server-side component tree. Queries such as
`get_by_role`, `get_by_text`, and `get_by_css` return nodes that can be clicked
or given input without starting a browser. Updates settle before an interaction
returns. Full-page tests that resolve routes and create sessions are not yet
part of this API.

## Virtual DOM

Components return a `VDOM::Descriptor` which has a `type`, `props` and a `key`,
similar to React, and `props` can also contain children.
`VDOM::VTree` is responsible for keeping track of the `VDOM::VNode`s that make
up the application. A `VNode` has a `Descriptor` and children which is an array
of `VNode` objects. It can also have a component, in that case it would call
the appropriate lifecycle methods of that component and pass its descriptors'
props to the component before rendering.

The child diffing algorithm is quite inefficient. I have tried to implement
the algorithm in snabbdom/preact/million several times, but they rely
on DOM-operations for ordering (`node.insertBefore`) and the algorithm has
to take care of that and make sure that the order is exactly the same in the
VDOM as in the DOM after all command operations have been applied.

The child diffing algorithm makes a few unnecessary moves, and there's lots of
room for improvement, but at least the order is correct.

## Server

The server is configured in [`mayu.toml`](https://github.com/mayu-live/framework/blob/main/example/mayu.toml)
in the project root.

### Development

For development you probably want these settings:

```toml
[development.server]
hmr = true
self_signed_cert = true
generate_assets = true
```

### Production

The production server loads the Klenod bundle and assets produced by
`bin/mayu build`. Start it with `bin/mayu start` after setting
`MAYU_SECRET_KEY`. Only `mayu-live` is needed for this: install with
`BUNDLE_WITHOUT=development:test` and `mayu-build` and klenod-build stay out
of the image. `mayu start --assets-dir` and `--source-root` point it at the
assets and sources when they are not in their default places. With
`self_signed_cert = true` the server also needs the `localhost` gem, which
`mayu init` adds to the Gemfile.

```toml
[production.server]
hmr = false
self_signed_cert = true
generate_assets = false
shutdown_timeout_seconds = 10
```

Production runs one forked HTTP worker per processor by default, using
`Async::Container.processor_count`. Set `ASYNC_CONTAINER_PROCESSOR_COUNT` to
override the worker count; development always runs one worker. Worker counts
are not configured in `mayu.toml`, and `WEB_CONCURRENCY` is not used.

Set `ENABLE_YJIT=true` to run the workers with YJIT. Each worker starts it once
the app is loaded. Prefer this over `ruby --yjit` and `RUBY_YJIT_ENABLE=1`,
which also compile everything that only runs while booting.

The first SIGINT or SIGTERM to the server controller stops admission and drains
connected sessions by transferring their state to clients. All transfers and
HTTP output flushing share `shutdown_timeout_seconds` (default 10 seconds).
Workers that exceed this deadline abort unfinished transfers and receive five
additional seconds for cleanup before the controller kills them. A second
SIGINT or SIGTERM to the controller immediately kills remaining children.
One Ctrl+C delivered to the entire process group still requests graceful shutdown.

Configure the deployment's termination timeout above the drain timeout plus
five seconds; the generated Fly configuration allows 20 seconds for the default
10-second drain. `transfer_timeout_seconds` separately controls how long an
encrypted transfer payload remains valid. Transfers are best effort: the server
waits for HTTP output, not browser acknowledgments. A replacement server needs
the same secret and a compatible application bundle to resume the state.

### Command stream compression

Mayu uses raw deflate for the server-to-browser MessagePack command stream by
default. To send raw MessagePack, add `command_stream_compression = false` to
the existing `[development.server]` or `[production.server]` section in
`mayu.toml` and restart Mayu. Use the same workload in both modes and compare
server CPU usage and the rate of `mayu_command_batch_compressed_bytes_total`,
which counts the command payload bytes sent in either mode.

### Process hooks

Mayu separates application behavior from process resource management:

| File                           | Purpose                                                      | Loading                                                                                                       |
| ------------------------------ | ------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------- |
| `app/hooks.rb`                 | `prepare_session`, `authorize_session`, and `around_request` | Application module with project imports, included in the bundle and hot reloaded in development               |
| `mayu.rb`, next to `mayu.toml` | Database setup, fork cleanup, and worker services            | Plain Ruby using `require` / `require_relative`, loaded once in the parent process; changes require a restart |

Both files are optional. The process hooks have a concrete use in a Sequel
application: configure the database before model definitions read table schemas,
disconnect any connections opened during bundle loading before workers fork,
and start a PostgreSQL LISTEN/NOTIFY listener separately in each worker.

With an application-owned `Database` helper, setup can look like this:

```ruby
# mayu.rb
require_relative "db/database"

Database.connect

Mayu.setup do |setup|
  # After the bundle is loaded, before workers fork, on start and on restart.
  setup.before_fork { Database.disconnect }

  # Configure each worker; start the listener once its App exists.
  setup.on_worker do |environment|
    environment.on_start { Database.start_listener }
  end
end
```

The listener returned by `Database.start_listener` should respond to `stop`.
Mayu calls it when the worker drains, so it can close its listener connection
and clean up the worker's database connections. The same worker lifecycle is
used internally to start and stop the development hot reloader.

Request and session policies belong in `app/hooks.rb`. They may use the database
configured by process setup, but their module evaluation can repeat during HMR,
so persistent services should be started through the process lifecycle above.
See [session context and application hooks](docs/session-hooks.md) for the API
and worker-local invalidation.

The example app uses `mayu.rb` to connect Sequel and Postgres `LISTEN`/`NOTIFY`;
see `example/mayu.rb` and `example/db/`.

# Contributing

Bug reports and pull requests are welcome on GitHub at
https://github.com/mayu-live/framework.
This project is intended to be a safe, welcoming space for collaboration,
and contributors are expected to adhere to the
[code of conduct](https://github.com/mayu-live/framework/blob/main/CODE_OF_CONDUCT.md).
