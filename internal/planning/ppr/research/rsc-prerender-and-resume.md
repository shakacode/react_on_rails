# RSC (Flight) payloads ahead of the request, and what resume needs from the RSC side

- **Ticket:** 02
- **Date:** 2026-12-03
- **Versions run:** `react@19.3.1`, `react-dom@19.3.1`, `react-server-dom-webpack@19.3.1`, `react-on-rails-rsc@19.3.2`,
  `jsdom@22.1.0`, Node `v24.22.3` (paths and versions printed by E1 below).
- **React source:** tag `v19.3.1` of github.com/react/react (the repository formerly at facebook/react), commit
  `61aa00df822d0eb76d0362eb8b6fdd3527693efe`. A reference such as `react-server/src/ReactFlightServer.js:6890-6940`
  means `https://github.com/react/react/blob/61aa00df822d0eb76d0362eb8b6fdd3527693efe/packages/react-server/src/ReactFlightServer.js#L6890-L6940`.
- **Evidence tags:** **[ran]** = verified by running the script shown; **[source]** = read from the React source at the
  tag above (or from the installed package where stated); **[docs]** = read on react.dev.

## Question

What does React 19.3.1 provide for producing a React Server Components (Flight) payload ahead of the request, and what
does the RSC side need when an HTML render is resumed at request time?

Terms are used as defined in `internal/planning/ppr/GLOSSARY.md`: **static shell** (the HTML React returns in the
`prelude` field of `react-dom/static`'s `prerender`), **postponed state**, **resume**. Note that the Flight prerender
functions also return a field called `prelude`, but it holds Flight bytes, not HTML; this note calls it "the Flight
prerender's `prelude`" or "the stored Flight payload", never "static shell".

**Scope of the experiments.** Every experiment uses server components and host elements only, with an empty client
manifest (`{}`). Client components, server functions, CSS/resource hints and the React on Rails bundles were not
exercised. Flight runs in its own process with `--conditions react-server`; the Flight client and `react-dom` run in
another process without it. Production builds (`NODE_ENV=production`) unless a run says development. Hydration was run
in jsdom, not in a browser. Scripts live in
`/tmp/scratchpad/research-02/`
(a scratch directory that may be cleared; every script is pasted below). `run-all.sh` there re-runs all of them.

## Short answer

1. `react-server-dom-webpack@19.3.1` exports `prerender` (Node, edge and browser builds, Web Streams) and
   `prerenderToNodeStream` (Node build only) from `./static`, without an `unstable_` prefix. Both resolve to
   `{ prelude }` and nothing else: there is no postponed state and no flag saying whether the payload is complete.
   **[ran, source]**
2. Aborting a Flight prerender **halts** it: every unfinished slot is written as a reference (`"$L3"` for an element,
   `"$@1"` for a promise) and no row with that id is ever emitted. `onError` is not called. A normal Flight render that
   is aborted writes an error row instead. **[ran, source]**
3. When a Flight client reads a halted payload: if the stream ends (the default), the missing references reject with
   `Connection closed.`; with the client option `unstable_allowPartialStream: true` (new in 19.3.0) they become
   `halted` and never settle; if the stream is never ended they stay `pending`. **[ran, source]**
4. An HTML `prerender` (`react-dom/static`) that reads a halted payload through `unstable_allowPartialStream` (or a
   never-ended stream) and is then aborted puts each Suspense boundary waiting on a halted reference into the postponed
   state, with the fallback in the static shell. If the stream simply ends, the `Connection closed.` error makes the
   boundary client-rendered (`<!--$!-->`) and `postponed` is `null`. If the HTML prerender is not aborted it never
   resolves. **[ran]**
5. There is no Flight resume: no export, and the server keeps no record of halted work (a code comment says so). At
   request time the RSC tree has to be rendered again by a new, independent Flight render. **[source, ran]**
6. `resume` succeeded with a new Flight render whose element tree had the same element types and child positions from
   the root down to the postponed boundary, even though its Flight row ids differed. A different element on that path
   (`<section>` instead of `<div>`) made React report an error and client-render the boundary. Changed content outside
   the postponed boundary was not detected by `resume`. **[ran, source]**
7. `resume` re-renders from the root, so the request-time Flight payload must resolve the root. Resuming with the
   stored halted payload never finished. **[ran, docs]**
8. For hydration the browser needs a Flight payload whose root resolves to the whole tree, and whose parts outside the
   postponed boundaries render the same as the static shell. The full request-time payload hydrated with every server
   DOM node reused; a payload with different static text caused a hydration error and the tree was rebuilt on the
   client; the stored halted payload with `unstable_allowPartialStream` hydrated the static part and left the resumed
   boundary unhydrated; the stored payload without that option threw `Connection closed.` and React removed the root's
   content. **[ran]**
9. Rows from two separate Flight renders cannot be mixed. Each render numbers rows from 0; a repeated row id crashed the
   client (`chunk.reason.enqueueModel is not a function`); which ids exist depends on what resolved synchronously
   (cached data was inlined, leaving no row for the id the stored payload waits on). **[ran, source]**
10. Flight `useId` is a per-render counter in render order. The same tree produced `_S_1_` for a static component in an
    aborted prerender and `_S_2_` in a full render where the request-time data was already available. **[ran, source]**
11. `cacheSignal()` (in `react` since 19.2.0) returns the Flight render's `AbortSignal`. It is aborted with the abort
    reason when the render is aborted, or with "This render completed successfully…" once every row has been written
    to the destination; for a completed prerender that happens when the prelude is read, not when the promise
    resolves. It returns `null` outside rendering and during an HTML (Fizz) render. **[ran, source, docs]**
12. `react-on-rails-rsc@19.3.2` re-exports neither `prerender` nor `prerenderToNodeStream`, and its `client.node`
    wrapper `createFromNodeStream(stream)` takes no options, so `unstable_allowPartialStream` cannot be passed through
    it. **[ran, source of the installed package]**

## 1. API surface of `react-server-dom-webpack/static` in 19.3.1

### Entry points and functions

| Entry (needs `react-server` condition)    | Functions                            | Build file required                                                                                          |
| ----------------------------------------- | ------------------------------------ | ------------------------------------------------------------------------------------------------------------ |
| `react-server-dom-webpack/static`         | resolves by condition to one below   | `node` → `static.node.js`, `edge-light`/`workerd` → `static.edge.js`, `browser`/`deno` → `static.browser.js` |
| `react-server-dom-webpack/static.node`    | `prerender`, `prerenderToNodeStream` | `cjs/react-server-dom-webpack-server.node.*.js`                                                              |
| `react-server-dom-webpack/static.edge`    | `prerender`                          | `cjs/react-server-dom-webpack-server.edge.*.js`                                                              |
| `react-server-dom-webpack/static.browser` | `prerender`                          | `cjs/react-server-dom-webpack-server.browser.*.js`                                                           |

Sources: installed `node_modules/react-server-dom-webpack/package.json` (`exports["./static"]`) and `static.*.js`
**[source]**; `react-server-dom-webpack/src/server/react-flight-dom-server.node.js:10-24` and
`react-flight-dom-server.edge.js:10-21` **[source]**.

Neither function has an `unstable_` prefix in 19.3.1. History, read from the npm entry file
`packages/react-server-dom-webpack/npm/static.node.js` at each tag **[source]**: at `v19.1.0` it exported only
`unstable_prerenderToNodeStream`; from `v19.2.0` it exports `prerender` and `prerenderToNodeStream`. The
package's README (installed copy) says in full: "Experimental React Flight bindings for DOM using Webpack. **Use it at
your own risk.**" react.dev says of these lower layers: "the underlying APIs used to implement a React Server
Components bundler or framework do not follow semver and may break between minors in React 19.x"
(react.dev/reference/rsc/server-components) **[docs]**. react.dev has no page for the Flight `prerender` functions.

### Signatures and options

From `react-server-dom-webpack/src/server/ReactFlightDOMServerNode.js:424-527` **[source]** (a summary, not runnable
code):

```text
// Node build
prerenderToNodeStream(model, webpackMap, options?: {
  environmentName?: string | (() => string), // DEV only
  filterStackFrame?: (url, functionName) => boolean, // DEV only
  onError?: (error) => void,          // internally (error) => ?string; the return value becomes the error digest
  identifierPrefix?: string,          // prefix for useId inside server components
  temporaryReferences?: TemporaryReferenceSet,
  signal?: AbortSignal,               // aborting it halts the prerender (section 2)
  startTime?: number,                 // profiling only
}): Promise<{ prelude: stream.Readable }>

prerender(model, webpackMap, options?): Promise<{ prelude: ReadableStream }> // Web Streams, same options
```

The edge build's `prerender` (`ReactFlightDOMServerEdge.js:66-75, 187-230`) takes the same options. The option types
of the Web Streams `prerender` also list `debugChannel`, but neither `prerender` implementation reads it
(`ReactFlightDOMServerNode.js:475-527`, `ReactFlightDOMServerEdge.js:187-230`) **[source]**.

Both call `createPrerenderRequest(...)` (`react-server/src/ReactFlightServer.js:861-893`), which creates the same
request object as a normal render but with type `PRERENDER` (`ReactFlightServer.js:582-583`). The promise:

- resolves when no task is left (`callOnAllReadyIfReady`, `ReactFlightServer.js:6776-6781`) or after an abort has
  halted the remaining tasks (`finishHalt`, `ReactFlightServer.js:6834-6843`);
- rejects on a fatal error (`onFatalError` is the promise's `reject`, `ReactFlightDOMServerNode.js:444, 485`);
- produces no bytes until it resolves: the `prelude` stream is created inside `onAllReady`.

### Verified by running

`e1-exports.js` lists what loads, run once without and once with `--conditions react-server`:

```js
// E1: which entry points load, and what they export, with and without `--conditions react-server`.
// Run twice: `node e1-exports.js` and `node --conditions react-server e1-exports.js`.
const fs = require('fs');
const cond = process.execArgv.join(' ').includes('react-server') ? 'react-server' : 'default';
console.log(`# conditions: ${cond}`);
for (const pkg of ['react', 'react-dom', 'react-server-dom-webpack', 'react-on-rails-rsc']) {
  const p = require.resolve(`${pkg}/package.json`);
  console.log(`${pkg}@${require(p).version} -> ${fs.realpathSync(require('path').dirname(p))}`);
}
const entries = [
  'react',
  'react-dom/static',
  'react-dom/server',
  'react-server-dom-webpack/static',
  'react-server-dom-webpack/static.node',
  'react-server-dom-webpack/static.edge',
  'react-server-dom-webpack/server',
  'react-server-dom-webpack/client.node',
  'react-on-rails-rsc/server.node',
  'react-on-rails-rsc/client.node',
  'react-on-rails-rsc/static',
];
for (const e of entries) {
  try {
    const m = require(e);
    const names = Object.keys(m).filter((k) =>
      /prerender|resume|render|createFrom|cacheSignal|Renderer/.test(k),
    );
    console.log(
      `${e} -> ${names.map((k) => `${k}(${typeof m[k] === 'function' ? m[k].length : typeof m[k]})`).join(', ')}`,
    );
  } catch (err) {
    console.log(`${e} -> THROWS ${err.code || ''} ${err.message.split('\n')[0]}`);
  }
}
```

Output (`<repo>` = this worktree, `<scratch>` = the scratch directory; the scratch `node_modules` holds symlinks to the
copies listed, so that the Flight client and `react-dom` share one React instance):

```text
# conditions: default
react@19.3.1 -> <repo>/node_modules/react-server-dom-webpack/node_modules/react
react-dom@19.3.1 -> <repo>/node_modules/react-server-dom-webpack/node_modules/react-dom
react-server-dom-webpack@19.3.1 -> <repo>/node_modules/react-server-dom-webpack
react-on-rails-rsc@19.3.2 -> <repo>/packages/react-on-rails-pro/node_modules/react-on-rails-rsc
react -> cacheSignal(0)
react-dom/static -> prerenderToNodeStream(2), prerender(2), resumeAndPrerenderToNodeStream(3), resumeAndPrerender(3)
react-dom/server -> renderToString(2), renderToStaticMarkup(2), renderToPipeableStream(2), renderToReadableStream(2), resumeToPipeableStream(3), resume(3)
react-server-dom-webpack/static -> THROWS  The React Server Writer cannot be used outside a react-server environment. You must configure Node.js using the `--conditions react-server` flag.
react-server-dom-webpack/static.node -> THROWS  The "react" package in this environment is not configured correctly. The "react-server" condition must be enabled in any environment that runs React Server Components.
react-server-dom-webpack/static.edge -> THROWS  The "react" package in this environment is not configured correctly. The "react-server" condition must be enabled in any environment that runs React Server Components.
react-server-dom-webpack/server -> THROWS  The React Server Writer cannot be used outside a react-server environment. You must configure Node.js using the `--conditions react-server` flag.
react-server-dom-webpack/client.node -> createFromFetch(2), createFromNodeStream(3), createFromReadableStream(2)
react-on-rails-rsc/server.node -> THROWS  The "react" package in this environment is not configured correctly. The "react-server" condition must be enabled in any environment that runs React Server Components.
react-on-rails-rsc/client.node -> buildClientRenderer(2)
react-on-rails-rsc/static -> THROWS ERR_PACKAGE_PATH_NOT_EXPORTED Package subpath './static' is not defined by "exports" in <scratch>/node_modules/react-on-rails-rsc/package.json
# conditions: react-server
react@19.3.1 -> <repo>/node_modules/react-server-dom-webpack/node_modules/react
react-dom@19.3.1 -> <repo>/node_modules/react-server-dom-webpack/node_modules/react-dom
react-server-dom-webpack@19.3.1 -> <repo>/node_modules/react-server-dom-webpack
react-on-rails-rsc@19.3.2 -> <repo>/packages/react-on-rails-pro/node_modules/react-on-rails-rsc
react -> cacheSignal(0)
react-dom/static -> THROWS  react-dom/static is not supported in React Server Components.
react-dom/server -> THROWS  react-dom/server is not supported in React Server Components.
react-server-dom-webpack/static -> prerender(3), prerenderToNodeStream(3)
react-server-dom-webpack/static.node -> prerender(3), prerenderToNodeStream(3)
react-server-dom-webpack/static.edge -> prerender(3)
react-server-dom-webpack/server -> renderToReadableStream(3), renderToPipeableStream(3)
react-server-dom-webpack/client.node -> createFromFetch(2), createFromNodeStream(3), createFromReadableStream(2)
react-on-rails-rsc/server.node -> buildServerRenderer(1), renderToPipeableStream(3)
react-on-rails-rsc/client.node -> buildClientRenderer(2)
react-on-rails-rsc/static -> THROWS ERR_PACKAGE_PATH_NOT_EXPORTED Package subpath './static' is not defined by "exports" in <scratch>/node_modules/react-on-rails-rsc/package.json
```

(The root `node_modules/react` of this repo is 19.0.7; the 19.3.1 copies are the nested ones shown above and those
under `packages/react-on-rails-pro/node_modules`.)

`e1b-result-shape.js` shows the resolved value and that a prerender with data that never arrives never resolves
unless it is aborted:

```js
// E1b: what the Flight prerender functions resolve to, complete and aborted. Run with --conditions react-server.
const React = require('react');
const { prerender, prerenderToNodeStream } = require('react-server-dom-webpack/static');
const tree = (data) =>
  React.createElement(
    React.Suspense,
    null,
    React.createElement(() => React.use(data)),
  );
const show = (label, r) =>
  console.log(`${label}: keys=${JSON.stringify(Object.keys(r))} prelude=${r.prelude.constructor.name}`);
(async () => {
  show('prerenderToNodeStream, complete', await prerenderToNodeStream(tree(Promise.resolve('x')), {}));
  show('prerender (web streams), complete', await prerender(tree(Promise.resolve('x')), {}));
  const c = new AbortController();
  setTimeout(() => c.abort(), 10);
  show(
    'prerenderToNodeStream, aborted',
    await prerenderToNodeStream(tree(new Promise(() => {})), {}, { signal: c.signal }),
  );
  const pending = prerenderToNodeStream(tree(new Promise(() => {})), {});
  console.log(
    `prerenderToNodeStream, never aborted, pending data: ${await Promise.race([pending.then(() => 'resolved'), new Promise((r) => setTimeout(() => r('still pending after 500ms'), 500))])}`,
  );
  process.exit(0);
})();
```

```text
prerenderToNodeStream, complete: keys=["prelude"] prelude=Readable
prerender (web streams), complete: keys=["prelude"] prelude=ReadableStream
prerenderToNodeStream, aborted: keys=["prelude"] prelude=Readable
prerenderToNodeStream, never aborted, pending data: still pending after 500ms
```

`e1c-edge.js` runs the edge build's `prerender` with an abort:

```js
// E1c: the edge build's prerender, aborted with pending data. Run with --conditions react-server.
const React = require('react');
const { prerender } = require('react-server-dom-webpack/static.edge');
const tree = React.createElement(
  'div',
  null,
  React.createElement(
    React.Suspense,
    { fallback: 'loading' },
    React.createElement(() => React.use(new Promise(() => {}))),
  ),
);
(async () => {
  const c = new AbortController();
  setTimeout(() => c.abort('reason'), 10);
  const errors = [];
  const { prelude } = await prerender(tree, {}, { signal: c.signal, onError: (e) => errors.push(e) });
  console.log(`edge prerender aborted: prelude=${prelude.constructor.name}, onError calls=${errors.length}`);
  console.log(await new Response(prelude).text());
})();
```

```text
edge prerender aborted: prelude=ReadableStream, onError calls=0
1:"$Sreact.suspense"
0:["$","div",null,{"children":["$","$1",null,{"fallback":"loading","children":"$L2"}]}]
```

## 2. A Flight payload produced by an aborted prerender

### Terms

- **Row**: one line of the Flight payload, `<hex id>:<data>`. Row `0` is the root.
- **Reference**: a string inside a row that points at another row: `"$L3"` is a **lazy reference** (an element slot;
  the client creates a `React.lazy`-like element whose payload is chunk 3), `"$@1"` is a **promise reference**, `"$3"`
  a plain value reference (`react-server/src/ReactFlightServer.js:3070-3080`; parsed in
  `react-client/src/ReactFlightClient.js:2686` for `L` and `2702` for `@`) **[source]**.
- **Halt** (React's own term in the source): finish a task "without emitting anything into its slot: the reference is
  intentionally left unfulfilled and never resolves on the client. This is how an aborted prerender leaves its pending
  work." (comment at `ReactFlightServer.js:6483-6488`) **[source]**.

### What the server does on abort

`abort(request, reason)` (`ReactFlightServer.js:6890-6940`) **[source]**:

- sets the request to `ABORTING` and calls `request.cacheController.abort(reason)` (this is the `cacheSignal`, see
  section 6);
- for a `PRERENDER` request, calls `haltTask` on every pending task and then `finishHalt`, which emits nothing for those
  ids (`finishHaltedTask`, `ReactFlightServer.js:6498-6505`), then calls `onAllReady` and flushes;
- for a normal render, creates one error row (`emitErrorChunk`) and points every pending task at it
  (`finishAbortedTask`, `ReactFlightServer.js:6458-6481`).

The same split appears in every place that can meet an abort while serializing: a thenable met after the abort
(`ReactFlightServer.js:1218-1230`), a component that suspends while aborting (`ReactFlightServer.js:3686-3698`, which
calls `outlineHaltedTask` at `2319-2334` to reserve a new id and write `$L<id>` or `$<id>`), and a task retried after
the abort (`ReactFlightServer.js:6354-6368`). A `ReadableStream`, async iterable or `Blob` that is being serialized
when a prerender is aborted has its task halted too, so the client never sees it end; in a normal render it is errored
instead (`ReactFlightServer.js:1380-1396`, `1514-1534`, `3589-3605`; test "will leave async iterables in an incomplete
state when halting", `ReactFlightDOM-test.js:3184`).

`onError` is not called for a halted prerender (test "does not propagate abort reasons errors when aborting a
prerender", `react-server-dom-webpack/src/__tests__/ReactFlightDOMNode-test.js:656-727`) **[source, ran]**.

In development builds the payload also carries debug rows (`D`, `J`, `:N`), and a debug promise that will never settle
is written as an empty row `<id>:` (`emitDebugHaltChunk`, `ReactFlightServer.js:4814-4827`). Halted model rows are not
written in either build **[source]**.

### Shared setup used in sections 2 to 5

`tree.js` (loaded only under `react-server`):

```js
// Shared server-component tree. Loaded only under `--conditions react-server`.
// Server components and host elements only; no client components.
const React = require('react');
const h = React.createElement;

// `data` is the request-time value. `variant` lets an experiment change the tree shape.
function App({ data, variant = 'same' }) {
  const Wrapper = variant === 'different-wrapper' ? 'section' : 'div';
  const title = variant === 'different-static-text' ? 'Title (changed)' : 'Title';
  return h(
    Wrapper,
    { id: 'app' },
    h('h1', null, title),
    h(StaticPart),
    variant === 'no-suspense'
      ? h(Greeting, { data })
      : h(React.Suspense, { fallback: h('span', null, 'Loading greeting...') }, h(Greeting, { data })),
  );
}

// Async, but finishes long before the prerender is aborted.
async function StaticPart() {
  await new Promise((r) => setTimeout(r, 5));
  return h('p', null, 'Static content');
}

// Waits on request-time data. `use` suspends on a pending promise and returns at once for a
// thenable that is already fulfilled.
function Greeting({ data }) {
  const name = React.use(data);
  return h('p', { id: 'greeting' }, `Hello ${name}`);
}

module.exports = { App };
```

`flight-render.js` (run as `node --conditions react-server flight-render.js <mode> [variant]`, bytes to stdout):

```js
// Flight side. Run with: node --conditions react-server flight-render.js <mode> [variant]
// Writes the Flight bytes to stdout; logs go to stderr.
const React = require('react');
const { prerenderToNodeStream } = require('react-server-dom-webpack/static');
const { renderToPipeableStream } = require('react-server-dom-webpack/server');
const { App } = require('./tree');

const [mode, variant = 'same'] = process.argv.slice(2);
const log = (...a) => console.error(`[flight ${mode}]`, ...a);
const t0 = Date.now();
const onError = (err) =>
  log(`onError called after ${Date.now() - t0}ms:`, String((err && err.message) || err));
const never = new Promise(() => {});
const soon = (v) => new Promise((r) => setTimeout(() => r(v), 20));
// A thenable that is already fulfilled, as a cache hit would return.
const ready = (v) => ({
  status: 'fulfilled',
  value: v,
  then(resolve) {
    resolve(v);
  },
});
const webpackMap = {}; // empty client manifest: no client components in these experiments

async function main() {
  if (mode === 'prerender-abort' || mode === 'promise-prerender-abort') {
    const model =
      mode === 'prerender-abort' ? React.createElement(App, { data: never, variant }) : { promise: never };
    const controller = new AbortController();
    setTimeout(() => {
      log('aborting');
      controller.abort(new Error('prerender deadline'));
    }, 50);
    const { prelude } = await prerenderToNodeStream(model, webpackMap, {
      signal: controller.signal,
      onError,
    });
    log(`prerenderToNodeStream resolved after ${Date.now() - t0}ms`);
    prelude.pipe(process.stdout);
  } else if (mode === 'prerender-full') {
    const { prelude } = await prerenderToNodeStream(
      React.createElement(App, { data: soon('Alice'), variant }),
      webpackMap,
      { onError },
    );
    log(`prerenderToNodeStream resolved after ${Date.now() - t0}ms`);
    prelude.pipe(process.stdout);
  } else if (mode === 'render-full') {
    renderToPipeableStream(React.createElement(App, { data: soon('Alice'), variant }), webpackMap, {
      onError,
    }).pipe(process.stdout);
  } else if (mode === 'render-full-cached') {
    renderToPipeableStream(React.createElement(App, { data: ready('Alice'), variant }), webpackMap, {
      onError,
    }).pipe(process.stdout);
  } else if (mode === 'render-abort' || mode === 'promise-render-abort') {
    const model =
      mode === 'render-abort' ? React.createElement(App, { data: never, variant }) : { promise: never };
    const stream = renderToPipeableStream(model, webpackMap, { onError });
    stream.pipe(process.stdout);
    setTimeout(() => {
      log('aborting');
      stream.abort(new Error('render deadline'));
    }, 50);
  } else {
    throw new Error(`unknown mode ${mode}`);
  }
}
main();
```

### The bytes (production build) **[ran]**

```text
--- flight-render.js prerender-abort
[flight prerender-abort] aborting
[flight prerender-abort] prerenderToNodeStream resolved after 53ms
2:"$Sreact.suspense"
0:["$","div",null,{"id":"app","children":[["$","h1",null,{"children":"Title"}],"$L1",["$","$2",null,{"fallback":["$","span",null,{"children":"Loading greeting..."}],"children":"$L3"}]]}]
1:["$","p",null,{"children":"Static content"}]
--- flight-render.js render-abort
[flight render-abort] aborting
[flight render-abort] onError called after 52ms: render deadline
2:"$Sreact.suspense"
0:["$","div",null,{"id":"app","children":[["$","h1",null,{"children":"Title"}],"$L1",["$","$2",null,{"fallback":["$","span",null,{"children":"Loading greeting..."}],"children":"$L3"}]]}]
1:["$","p",null,{"children":"Static content"}]
4:E{"digest":""}
3:"$4"
--- flight-render.js promise-prerender-abort
[flight promise-prerender-abort] aborting
[flight promise-prerender-abort] prerenderToNodeStream resolved after 53ms
0:{"promise":"$@1"}
--- flight-render.js promise-render-abort
[flight promise-render-abort] aborting
[flight promise-render-abort] onError called after 52ms: render deadline
0:{"promise":"$@1"}
2:E{"digest":""}
1:"$2"
```

In the halted prerender, `"$L3"` (the Suspense child) and `"$@1"` (the promise) have no row. In the aborted render,
row `4` is the error and the pending ids point at it (`3:"$4"`, `1:"$2"`).

### What a Flight client does with it

Source **[source]**:

- `close(response)` (`react-client/src/ReactFlightClient.js:5690-5727`), called when the input stream ends: without
  `_allowPartialStream` it calls `reportGlobalError(..., new Error('Connection closed.'))`, which rejects every chunk
  still `pending` (`ReactFlightClient.js:1292-1316`). With `_allowPartialStream` it moves every pending chunk to the
  `halted` status instead (`haltChunk`, `ReactFlightClient.js:542-548`); a halted chunk "never resolves, even when the
  connection closes" (comment at `ReactFlightClient.js:163-168`) and its `.then` callbacks are dropped. A chunk first
  asked for after close is also created halted (`getChunk`, `ReactFlightClient.js:1661-1680`).
- `_allowPartialStream` comes from the client option `unstable_allowPartialStream?: boolean`, present on the Node
  (`createFromNodeStream`), edge and browser clients
  (`react-server-dom-webpack/src/client/ReactFlightDOMClientNode.js:57-68, 110-112`,
  `ReactFlightDOMClientEdge.js:74-87`, `ReactFlightDOMClientBrowser.js:47-57`). It was added by commit
  `272441a9ad` "[Flight] Add `unstable_allowPartialStream` option to Flight Client (#35731)" (2026-02-09) and is
  present at `v19.3.0` and absent at `v19.2.0` and `v19.2.7` (checked with the GitHub contents API) **[source]**.
- React's own tests show both behaviours: "should abort parsing an incomplete prerender payload" expects
  `Connection closed.` (`ReactFlightDOMEdge-test.js:1883-1928`); "renders Suspense fallback for unresolved promises
  with unstable_allowPartialStream" (`ReactFlightDOMBrowser-test.js:2510-2572`); and the Flight + HTML prerender tests
  in `ReactFlightDOMNode-test.js:728-860` feed the Flight prelude through `createBufferedUnclosingStream`
  (`ReactFlightDOMNode-test.js:172-194`), a stream that never ends.
- Stable 19.3.1 also contains a "weak thenable" path (`pending_weak` status) that is gated by
  `enableFlightWeakThenables = __EXPERIMENTAL__` (`shared/ReactFeatureFlags.js:86`); the stable server build contains
  no `pending_weak` code (`grep -c pending_weak` on the installed server builds gives 0) **[source]**.

`e2-client.js` reads a stored payload three ways:

```js
// E2 client side (no react-server condition). Reads a stored Flight payload three ways:
//   ended    : a file stream that ends (the normal case)
//   partial  : a file stream that ends, with { unstable_allowPartialStream: true }
//   unclosed : the same bytes pushed into a stream that never ends
// Usage: node e2-client.js <payload file>
const fs = require('fs');
const { Readable } = require('stream');
const { createFromNodeStream } = require('react-server-dom-webpack/client.node');

const manifest = { moduleMap: {}, serverModuleMap: null, moduleLoading: null };
const file = process.argv[2];
const bytes = fs.readFileSync(file);

function open(how) {
  if (how === 'unclosed') {
    const s = new Readable({ read() {} });
    s.push(bytes); // never push(null)
    return createFromNodeStream(s, manifest);
  }
  const s = fs.createReadStream(file);
  return createFromNodeStream(
    s,
    manifest,
    how === 'partial' ? { unstable_allowPartialStream: true } : undefined,
  );
}

// Find the thenable for the unfinished reference: a lazy element ($L) or a promise ($@).
function unfinished(root) {
  if (root && root.promise) return root.promise;
  const suspense = root.props.children[2];
  return suspense.props.children._payload; // lazy element -> its chunk
}

async function check(how) {
  const root = await open(how);
  await new Promise((r) => setTimeout(r, 100)); // let the stream end
  const t = unfinished(root);
  let outcome = 'still pending after 500ms';
  await Promise.race([
    new Promise((resolve) =>
      t.then(
        (v) => {
          outcome = `fulfilled: ${JSON.stringify(v)}`;
          resolve();
        },
        (e) => {
          outcome = `rejected: ${e.message}`;
          resolve();
        },
      ),
    ),
    new Promise((r) => setTimeout(r, 500)),
  ]);
  console.log(`${how.padEnd(8)} root resolved; unfinished reference status=${t.status}; ${outcome}`);
}

(async () => {
  for (const how of ['ended', 'partial', 'unclosed']) await check(how);
  process.exit(0);
})();
```

```text
--- e2-client.js out/prerender-abort.prod.rsc
ended    root resolved; unfinished reference status=rejected; rejected: Connection closed.
partial  root resolved; unfinished reference status=halted; still pending after 500ms
unclosed root resolved; unfinished reference status=pending; still pending after 500ms
--- e2-client.js out/promise-prerender-abort.prod.rsc
ended    root resolved; unfinished reference status=rejected; rejected: Connection closed.
partial  root resolved; unfinished reference status=halted; still pending after 500ms
unclosed root resolved; unfinished reference status=pending; still pending after 500ms
--- e2-client.js out/render-abort.prod.rsc
ended    root resolved; unfinished reference status=rejected; rejected: An error occurred in the Server Components render. The specific message is omitted in production builds to avoid leaking sensitive details. A digest property is included on this error instance which may provide additional details about the nature of the error.
partial  root resolved; unfinished reference status=rejected; rejected: An error occurred in the Server Components render. The specific message is omitted in production builds to avoid leaking sensitive details. A digest property is included on this error instance which may provide additional details about the nature of the error.
unclosed root resolved; unfinished reference status=rejected; rejected: An error occurred in the Server Components render. The specific message is omitted in production builds to avoid leaking sensitive details. A digest property is included on this error instance which may provide additional details about the nature of the error.
```

The same three results were obtained in an earlier run with a development-build payload and the development client
(`node e2-client.js out/prerender-abort.dev.rsc` without `NODE_ENV`; not part of `run-all.sh`).
`createFromReadableStream` from `client.browser` behaves the same way (section 5, runs D and E); `client.edge` was not
run.

## 3. Combined with an HTML prerender

`e3-html-prerender.js` runs `prerenderToNodeStream` from `react-dom/static` on a component that calls
`use(flightResponse)`, and aborts the HTML prerender after 100 ms:

```js
// E3: HTML prerender (react-dom/static) of a tree that reads a stored, aborted Flight payload.
// Usage: node e3-html-prerender.js <flight payload> <ended|partial|unclosed> <abortAfterMs|never> <outPrefix>
const fs = require('fs');
const { Readable } = require('stream');
const React = require('react');
const { prerenderToNodeStream } = require('react-dom/static');
const { createFromNodeStream } = require('react-server-dom-webpack/client.node');

const [file, how, abortAfter, outPrefix] = process.argv.slice(2);
const manifest = { moduleMap: {}, serverModuleMap: null, moduleLoading: null };

function flightResponse() {
  if (how === 'unclosed') {
    const s = new Readable({ read() {} });
    s.push(fs.readFileSync(file)); // never ends
    return createFromNodeStream(s, manifest);
  }
  const opts = how === 'partial' ? { unstable_allowPartialStream: true } : undefined;
  return createFromNodeStream(fs.createReadStream(file), manifest, opts);
}

function ClientRoot({ response }) {
  return React.use(response);
}

const streamToString = async (s) => {
  let out = '';
  for await (const c of s) out += c;
  return out;
};

(async () => {
  const controller = new AbortController();
  if (abortAfter !== 'never')
    setTimeout(() => controller.abort(new Error('html prerender deadline')), Number(abortAfter));
  const t0 = Date.now();
  const pending = prerenderToNodeStream(React.createElement(ClientRoot, { response: flightResponse() }), {
    signal: controller.signal,
    onError(err) {
      console.log(`onError: ${err.message}`);
    },
  });
  const winner = await Promise.race([pending, new Promise((r) => setTimeout(() => r('timeout'), 1000))]);
  if (winner === 'timeout') {
    console.log('prerender did not resolve within 1000ms');
    process.exit(0);
  }
  const { prelude, postponed } = winner;
  const html = await streamToString(prelude);
  console.log(`resolved after ${Date.now() - t0}ms`);
  console.log(`prelude: ${html}`);
  console.log(`postponed: ${JSON.stringify(postponed)}`);
  if (outPrefix) {
    fs.writeFileSync(`${outPrefix}.prelude.html`, html);
    fs.writeFileSync(`${outPrefix}.postponed.json`, JSON.stringify(postponed));
  }
  process.exit(0);
})();
```

Output **[ran]** (input: `out/prerender-abort.prod.rsc` from section 2; the `unclosed` run wrote a static shell and
postponed state byte-identical to the `partial` run, checked with `cmp`, so it is not repeated):

```text
--- e3 partial 100
onError: html prerender deadline
resolved after 111ms
prelude: <div id="app"><h1>Title</h1><p>Static content</p><!--$?--><template id="B:0"></template><span>Loading greeting...</span><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script>
postponed: {"nextSegmentId":1,"rootFormatContext":{"insertionMode":0,"selectedValue":null,"tagScope":0,"viewTransition":null},"progressiveChunkSize":12800,"resumableState":{"idPrefix":"","nextFormID":0,"streamingFormat":0,"instructions":96,"hasBody":false,"hasHtml":false,"unknownResources":{},"dnsResources":{},"connectResources":{"default":{},"anonymous":{},"credentials":{}},"imageResources":{},"styleResources":{},"scriptResources":{},"moduleUnknownResources":{},"moduleScriptResources":{}},"replayNodes":[["ClientRoot",0,[["div",0,[["Suspense",2,[],0,["Suspense Fallback",2,[],null],0]],null]],null]],"replaySlots":null}
--- e3 ended 100
onError: Connection closed.
resolved after 18ms
prelude: <div id="app"><h1>Title</h1><p>Static content</p><!--$!--><template></template><span>Loading greeting...</span><!--/$--></div>
postponed: null
--- e3 partial never
prerender did not resolve within 1000ms
--- e3 no-suspense partial 100
onError: html prerender deadline
resolved after 115ms
prelude:
postponed: {"nextSegmentId":0,"rootFormatContext":{"insertionMode":0,"selectedValue":null,"tagScope":0,"viewTransition":null},"progressiveChunkSize":12800,"resumableState":{"idPrefix":"","nextFormID":0,"streamingFormat":0,"instructions":0,"hasBody":false,"hasHtml":false,"unknownResources":{"font":{}},"dnsResources":{},"connectResources":{"default":{},"anonymous":{},"credentials":{}},"imageResources":{},"styleResources":{},"scriptResources":{},"moduleUnknownResources":{},"moduleScriptResources":{}},"replayNodes":[],"replaySlots":-1}
```

What this shows:

- **Halted Flight references become postponed holes, if the Flight client is told not to error on close.** With
  `partial` (or `unclosed`), the boundary waiting on `$L3` is in the static shell as a pending boundary
  (`<!--$?--><template id="B:0">` followed by the fallback) and the postponed state lists a path to it in
  `replayNodes`: `ClientRoot` → `div` at child index 0 → `Suspense` at child index 2. The server components (`App`,
  `StaticPart`, `Greeting`) do not appear in the path: the Flight client hands React DOM only host elements, Suspense
  and lazy wrappers. The HTML prerender's `onError` was called with the abort reason.
- **With the default client (`ended`), the boundary is not postponed.** The `Connection closed.` rejection reaches
  the boundary as an error, the HTML prerender finishes on its own before the abort (18 ms), the boundary is written as
  client-rendered (`<!--$!-->`) and `postponed` is `null`. In source, only tasks still pending when the HTML prerender
  is aborted are tracked as postponed (`finishAbortedTask`, `react-server/src/ReactFizzServer.js:4842-4960`, prerender
  branch at `4938`) **[source]**.
- **The HTML prerender has to be aborted.** A halted chunk never settles, so without an abort the HTML prerender
  never resolves.
- **A halted reference outside any Suspense boundary empties the static shell.** In the `no-suspense` variant the
  static shell is empty and the postponed state has `replayNodes: []`, `replaySlots: -1` (the whole root is left for
  the resume; section 4 shows that resume then renders the whole tree). The source comment for this case is "We are
  aborting a prerender and must treat the shell as halted" (`ReactFizzServer.js:4872`) **[source]**.

The `partial` run was repeated with development builds (`run-dev-chain.sh`, output in `dev/`): the static shell and
postponed state were byte-identical to the production run (`cmp`).

## 4. At resume time

### There is no Flight-level resume

- `react-server-dom-webpack@19.3.1` exports no resume function from any entry (section 1 listing; the server entry
  files `src/server/react-flight-dom-server.{node,edge,browser}.js` contain no `resume`) **[source, ran]**.
- `ReactFlightServer.js` contains no `postpone` and no resume entry point; a halted slot only reserves an id: "In the
  future if we track task state for resuming we'll maybe need to construnct an actual task here but since we're never
  going to retry it we just claim the id and serialize it according to the proper convention" (`outlineHaltedTask`,
  `ReactFlightServer.js:2319-2334`) **[source]**.
- Every Flight request starts its row ids at 0 (`this.nextChunkId = 0`, `ReactFlightServer.js:732`) and its `useId`
  counter at 1 (`ReactFlightServer.js:751`) **[source]**.

So at request time the RSC tree is rendered again by a new Flight render, and its output is what `resume` reads.

### `resume` on the HTML side (react.dev) **[docs]**

From react.dev/reference/react-dom/server/resumeToPipeableStream: `reactNode` is "The React node you called
`prerender` with"; `resumeToPipeableStream` "does not accept `identifierPrefix` since the prefix needs to be the same
in both `prerender` and `resumeToPipeableStream`"; bootstrap script options must be given to the prerender; and
"`resumeToPipeableStream` re-renders from the root until it finds a component that was not fully pre-rendered. Only
fully prerendered Components (the Component and its children finished prerendering) are skipped entirely." The page
does not say what happens when the tree differs. In 19.3.1 `resumeToPipeableStream` returns `{ pipe, abort }`
synchronously and takes `nonce`, `onShellReady`, `onShellError`, `onAllReady`, `onError`, `onBrowserBailout`
(`react-dom/src/server/ReactDOMFizzServerNode.js:88-95, 320-360`) **[source]**.

### How the resume matches the tree **[source]**

`replayElement` (`react-server/src/ReactFizzServer.js:3245-3360`) walks the `replayNodes` of the postponed state. For
each element it looks for a replay node with the same key or child index; when it finds one it compares the element's
name (tag name for host elements, component name for components) and throws "Expected the resume to render <X> in this
slot but instead it rendered <Y>. The tree doesn't match so React will fallback to client rendering." The error is
caught as a replay error (`erroredReplay`, `ReactFizzServer.js:4550-4570`), reported to `onError`, and the postponed
boundaries under that point are client-rendered. An element with no matching replay node is skipped: "We didn't find
any matching nodes. We assume that this element was already rendered in the prelude and skip it."
(`ReactFizzServer.js:3363-3364`). So completed parts of the tree are neither rendered again nor compared.

### Verified: two Flight renders of the same tree, one aborted and one complete

`e4-resume.js` takes the postponed state from section 3 (`out/e3-partial.postponed.json`), starts a new Flight render
in a child process with `--conditions react-server`, pipes its stdout into `createFromNodeStream` (default options, so
the stream ends normally), and calls `resumeToPipeableStream`:

```js
// E4: resume the HTML render at request time with a NEW Flight render of the RSC tree.
// Usage: node e4-resume.js <postponed.json> <flight mode> <variant>
//   flight mode: render-full | render-full-cached | stored (reuse the stored aborted payload, partial)
const fs = require('fs');
const { spawn } = require('child_process');
const React = require('react');
const { resumeToPipeableStream } = require('react-dom/server');
const { createFromNodeStream } = require('react-server-dom-webpack/client.node');

const [postponedFile, flightMode, variant = 'same', outFile] = process.argv.slice(2);
const postponed = JSON.parse(fs.readFileSync(postponedFile, 'utf8'));
const manifest = { moduleMap: {}, serverModuleMap: null, moduleLoading: null };

function flightResponse() {
  if (flightMode === 'stored') {
    return createFromNodeStream(fs.createReadStream('out/prerender-abort.prod.rsc'), manifest, {
      unstable_allowPartialStream: true,
    });
  }
  // Request-time Flight render in its own process with the react-server condition, streamed live.
  const child = spawn(
    process.execPath,
    ['--conditions', 'react-server', 'flight-render.js', flightMode, variant],
    {
      stdio: ['ignore', 'pipe', 'inherit'],
    },
  );
  return createFromNodeStream(child.stdout, manifest);
}

function ClientRoot({ response }) {
  return React.use(response);
}

let html = '';
const { Writable } = require('stream');
const sink = new Writable({
  write(chunk, _enc, cb) {
    html += chunk;
    cb();
  },
  final(cb) {
    console.log(`resume output: ${html}`);
    if (outFile) fs.writeFileSync(outFile, html);
    cb();
    process.exit(0);
  },
});
const { pipe } = resumeToPipeableStream(
  React.createElement(ClientRoot, { response: flightResponse() }),
  postponed,
  {
    onError(err) {
      console.log(`onError: ${err.message}`);
    },
  },
);
pipe(sink);
setTimeout(() => {
  console.log(`resume did not finish within 1500ms; output so far: ${html}`);
  process.exit(0);
}, 1500);
```

The request-time Flight payloads used (production build; `render-full` is the same tree as the stored payload with
the data arriving after 20 ms, `render-full-cached` passes an already-fulfilled thenable as a cache hit would):

```text
--- flight-render.js render-full
2:"$Sreact.suspense"
0:["$","div",null,{"id":"app","children":[["$","h1",null,{"children":"Title"}],"$L1",["$","$2",null,{"fallback":["$","span",null,{"children":"Loading greeting..."}],"children":"$L3"}]]}]
3:["$","p",null,{"id":"greeting","children":"Hello Alice"}]
1:["$","p",null,{"children":"Static content"}]
--- flight-render.js render-full-cached
2:"$Sreact.suspense"
0:["$","div",null,{"id":"app","children":[["$","h1",null,{"children":"Title"}],"$L1",["$","$2",null,{"fallback":["$","span",null,{"children":"Loading greeting..."}],"children":["$","p",null,{"id":"greeting","children":"Hello Alice"}]}]]}]
1:["$","p",null,{"children":"Static content"}]
```

Resume output **[ran]** (each line cut at 200 columns by `cut -c1-200` in `run-all.sh`; the cut part is React's
`$RB`/`$RV`/`$RC` reveal script, ending in `$RC("B:0","S:0")` in the successful runs):

```text
--- e4 render-full same
resume output: <div hidden id="S:0"><p id="greeting">Hello Alice</p></div><script>$RB=[];$RV=function(a){$RT=performance.now();for(var b=0;b<a.length;b+=2){var c=a[b],e=a[b+1];null!==e.parentNode&&e.p
$RC=function(a,b){if(b=document.getElementById(b))(a=document.getElementById(a))?(a.previousSibling.data="$~",$RB.push(a,b),2===$RB.length&&("number"!==typeof $RT?requestAnimationFrame($RV.bind(null,$
--- e4 render-full-cached same
resume output: <div hidden id="S:0"><p id="greeting">Hello Alice</p></div><script>$RB=[];$RV=function(a){$RT=performance.now();for(var b=0;b<a.length;b+=2){var c=a[b],e=a[b+1];null!==e.parentNode&&e.p
$RC=function(a,b){if(b=document.getElementById(b))(a=document.getElementById(a))?(a.previousSibling.data="$~",$RB.push(a,b),2===$RB.length&&("number"!==typeof $RT?requestAnimationFrame($RV.bind(null,$
--- e4 render-full different-static-text
resume output: <div hidden id="S:0"><p id="greeting">Hello Alice</p></div><script>$RB=[];$RV=function(a){$RT=performance.now();for(var b=0;b<a.length;b+=2){var c=a[b],e=a[b+1];null!==e.parentNode&&e.p
$RC=function(a,b){if(b=document.getElementById(b))(a=document.getElementById(a))?(a.previousSibling.data="$~",$RB.push(a,b),2===$RB.length&&("number"!==typeof $RT?requestAnimationFrame($RV.bind(null,$
--- e4 render-full different-wrapper
onError: Expected the resume to render <div> in this slot but instead it rendered <section>. The tree doesn't match so React will fallback to client rendering.
resume output: <script>$RX=function(b,c,d,e,f){var a=document.getElementById(b);a&&(b=a.previousSibling,b.data="$!",a=a.dataset,null!=c&&(a.dgst=c),d&&(a.msg=d),e&&(a.stck=e),f&&(a.cstck=f),b._reactRe
--- e4 stored same
resume did not finish within 1500ms; output so far:
--- e4 no-suspense
resume output: <div id="app"><h1>Title</h1><p>Static content</p><p id="greeting">Hello Alice</p></div>
resume output identical for same / different-static-text
```

(`$RC("B:0","S:0")` moves the hidden `S:0` content into boundary `B:0`; `$RX("B:0")` marks boundary `B:0` as
client-rendered so the browser renders it.) The first four variants were repeated with development builds
(`run-dev-chain.sh`) with the same results.

What had to match, and what did not:

| Request-time Flight payload, compared with the stored one                                       | Resume result                                                                      |
| ----------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| Same tree, same row ids (`render-full`)                                                         | Content for `B:0` written; no error                                                |
| Same element tree, different rows: `Greeting` inlined in row 0, no row 3 (`render-full-cached`) | Same output as above: row ids do not matter                                        |
| Different text outside the postponed boundary (`different-static-text`)                         | Same output, no error: not detected (byte-identical output, `cmp`)                 |
| Different element on the path to the boundary (`section` instead of `div`)                      | `onError` "Expected the resume to render <div>…"; boundary client-rendered (`$RX`) |
| The stored halted payload (`stored`, `unstable_allowPartialStream`)                             | Never finishes: the boundary content stays halted                                  |
| Unfinished reference in the shell, empty static shell (`no-suspense`)                           | Resume renders the whole tree                                                      |

## 5. What the browser needs for hydration

### From source **[source]**

- `hydrateRoot` hydrates the element tree returned by the root component, here `use(response)`, so the Flight
  response's root (row 0) and every reference reachable from it must be readable for the corresponding DOM to hydrate.
  A reference that is still pending or halted suspends; one that rejects throws.
- The Flight client takes one row stream per response. The only second input is `debugChannel`, which carries DEV
  debug rows (`ReactFlightDOMClientNode.js:57-68, 92-139`).
- A row for an id that is already resolved is treated as the next item of a stream value: "If we get more data to an
  already resolved ID, we assume that it's a stream chunk since any other row shouldn't have more than one entry."
  (`resolveModelChunk`, `ReactFlightClient.js:952-964`).
- Row ids are allocated per request from 0, in serialization order (`ReactFlightServer.js:732`, `request.nextChunkId++`
  at `957`, `1145`, `2327`). A component that calls `use()` on a thenable whose `status` is already `'fulfilled'`
  gets the value at once (`trackUsedThenable`, `react-server/src/ReactFlightThenable.js:78-85`), so it does not
  suspend and its output is written inside the parent's row instead of in a row of its own (seen in
  `render-full-cached`, section 4).

### Verified: extending a stored payload with rows from a second render

`e5a-concat.js`:

```js
// E5a: can rows from a second, separate Flight render extend a stored, aborted Flight payload?
// Usage: node e5a-concat.js <stored payload> <second payload> <all|new-ids-only>
//   all          : stored bytes followed by every row of the second payload
//   new-ids-only : stored bytes followed by only the rows whose id does not appear in the stored payload
const fs = require('fs');
const { Readable } = require('stream');
const { createFromNodeStream } = require('react-server-dom-webpack/client.node');

const [storedFile, secondFile, how] = process.argv.slice(2);
const stored = fs.readFileSync(storedFile, 'utf8');
const second = fs.readFileSync(secondFile, 'utf8');
const idOf = (row) => row.slice(0, row.indexOf(':'));
const storedIds = new Set(stored.split('\n').filter(Boolean).map(idOf));
const appended =
  how === 'all'
    ? second
    : second
        .split('\n')
        .filter((r) => r && !storedIds.has(idOf(r)))
        .map((r) => `${r}\n`)
        .join('');
console.log(`appended rows:\n${appended.trim()}`);

const manifest = { moduleMap: {}, serverModuleMap: null, moduleLoading: null };
process.on('uncaughtException', (e) => {
  console.log(`uncaughtException: ${e.message}`);
  process.exit(0);
});
(async () => {
  const root = await createFromNodeStream(Readable.from([stored + appended]), manifest);
  await new Promise((r) => setTimeout(r, 100));
  const lazy = root.props.children[2].props.children; // the reference that was unfinished in the stored payload
  console.log(`Suspense child status=${lazy._payload ? lazy._payload.status : '(not lazy)'}`);
  try {
    const v = lazy._payload ? lazy._init(lazy._payload) : lazy;
    console.log(`Suspense child value: <${v.type} id=${v.props.id}>${v.props.children}`);
  } catch (e) {
    console.log(`reading Suspense child threw: ${e && e.message ? e.message : '(a thenable)'}`);
  }
  process.exit(0);
})();
```

```text
--- e5a render-full all
appended rows:
2:"$Sreact.suspense"
0:["$","div",null,{"id":"app","children":[["$","h1",null,{"children":"Title"}],"$L1",["$","$2",null,{"fallback":["$","span",null,{"children":"Loading greeting..."}],"children":"$L3"}]]}]
3:["$","p",null,{"id":"greeting","children":"Hello Alice"}]
1:["$","p",null,{"children":"Static content"}]
uncaughtException: chunk.reason.enqueueModel is not a function
--- e5a render-full new-ids-only
appended rows:
3:["$","p",null,{"id":"greeting","children":"Hello Alice"}]
Suspense child status=resolved_model
Suspense child value: <p id=greeting>Hello Alice
--- e5a render-full-cached new-ids-only
appended rows:

Suspense child status=rejected
reading Suspense child threw: Connection closed.
```

- Appending the whole second payload repeats ids `0`, `1`, `2` and crashes the client.
- Appending only new ids worked for `render-full` only because both renders happened to allocate the same ids in the
  same order for this tree.
- With `render-full-cached` the second render inlined `Greeting` in row 0, so it has no row 3 and the stored
  payload's `$L3` was never filled.
- In development builds ids also cover debug rows, and they shifted between the two renders of the same tree: in the
  stored payload `c:J{"name":"StaticPart",…}` is the I/O entry of `StaticPart`, in the full render
  `c:J{"name":"setTimeout",…}` is the I/O entry awaited by `Greeting` and `StaticPart`'s entry is row `10`; the full
  render's row `a` (the `Greeting` element) carries `a:D{"awaited":"$c",…}`, which in the stored payload would point at
  `StaticPart`'s entry (`dev/prerender-abort.rsc`, `dev/render-full.rsc`) **[ran]**.

### Verified: Flight `useId` depends on render order

`useId` in a server component returns `'_' + identifierPrefix + 'S_' + counter + '_'` with a per-request counter
(`react-server/src/ReactFlightHooks.js:120-127`) **[source]**. `e7-useid.js`:

```js
// E7: Flight useId values depend on the order components render in, which depends on data timing.
// Run with --conditions react-server. Prints the Flight rows of an aborted prerender (data never arrives)
// and of a full render where the request-time data is already available.
const React = require('react');
const { prerenderToNodeStream } = require('react-server-dom-webpack/static');
const { renderToPipeableStream } = require('react-server-dom-webpack/server');
const h = React.createElement;

function IdUser({ label }) {
  return h('p', null, `${label} id=${React.useId()}`);
}
async function StaticPart() {
  await new Promise((r) => setTimeout(r, 5));
  return h(IdUser, { label: 'static' });
}
function Greeting({ data }) {
  return h(IdUser, { label: `greeting ${React.use(data)}` });
}
const App = ({ data }) =>
  h('div', null, h(StaticPart), h(React.Suspense, { fallback: 'loading' }, h(Greeting, { data })));
const read = async (s) => {
  let o = '';
  for await (const c of s) o += c;
  return o;
};

(async () => {
  const controller = new AbortController();
  setTimeout(() => controller.abort(), 50);
  const { prelude } = await prerenderToNodeStream(
    h(App, { data: new Promise(() => {}) }),
    {},
    { signal: controller.signal },
  );
  console.log(`aborted prerender:\n${await read(prelude)}`);
  const ready = {
    status: 'fulfilled',
    value: 'Alice',
    then(r) {
      r('Alice');
    },
  };
  const { PassThrough } = require('stream');
  const out = new PassThrough();
  renderToPipeableStream(h(App, { data: ready }), {}).pipe(out);
  console.log(`full render, data already available:\n${await read(out)}`);
})();
```

```text
aborted prerender:
2:"$Sreact.suspense"
0:["$","div",null,{"children":["$L1",["$","$2",null,{"fallback":"loading","children":"$L3"}]]}]
1:["$","p",null,{"children":"static id=_S_1_"}]

full render, data already available:
2:"$Sreact.suspense"
0:["$","div",null,{"children":["$L1",["$","$2",null,{"fallback":"loading","children":["$","p",null,{"children":"greeting Alice id=_S_1_"}]}]]}]
1:["$","p",null,{"children":"static id=_S_2_"}]
```

The static part reads `_S_1_` in the stored payload and `_S_2_` in the request-time payload.

### Verified: hydrating static shell + resume output in jsdom

`e5b-hydrate.js` builds a page from the static shell (section 3, development build) and a resume output (section 4,
development build), lets the `$RC` script reveal the content, then calls `hydrateRoot` with a given Flight payload read
by `createFromReadableStream` from `react-server-dom-webpack/client.browser`. It reports whether the `<h1>` and
`<p id="greeting">` DOM nodes are the ones from the server HTML and whether React attached a fiber to them (a property
whose name starts with `__reactFiber$`, set by React DOM on hydrated nodes):

```js
// E5b: hydrate (in jsdom) the HTML made of the static shell + the resume output, using a given Flight payload.
// Usage: node e5b-hydrate.js <static shell html> <resume html> <flight payload> <ended|partial>
const fs = require('fs');
const { JSDOM } = require('jsdom');

const [shellFile, resumeFile, payloadFile, how] = process.argv.slice(2);
const shell = fs.readFileSync(shellFile, 'utf8');
const [shellContent, shellScripts] = [
  shell.slice(0, shell.indexOf('<script>')),
  shell.slice(shell.indexOf('<script>')),
];
const page =
  `<!DOCTYPE html><html><head></head><body><div id="root">${shellContent}</div>${shellScripts}` +
  `${fs.readFileSync(resumeFile, 'utf8')}</body></html>`;
const dom = new JSDOM(page, { runScripts: 'dangerously', pretendToBeVisual: true });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const isHydrated = (node) => Object.keys(node).some((k) => k.startsWith('__reactFiber$'));

(async () => {
  await sleep(700); // let the $RC script from the resume output move the content into place
  const doc = dom.window.document;
  const container = doc.getElementById('root');
  console.log(`DOM before hydration: ${container.innerHTML}`);
  const before = { h1: doc.querySelector('h1'), greeting: doc.getElementById('greeting') };

  // Expose the jsdom window as globals before loading react-dom/client.
  for (const k of Object.getOwnPropertyNames(dom.window))
    if (!(k in globalThis)) globalThis[k] = dom.window[k];
  for (const k of ['window', 'document', 'navigator'])
    Object.defineProperty(globalThis, k, { value: dom.window[k], configurable: true });
  // The browser Flight client reads the webpack runtime at load time; no client modules are loaded here.
  globalThis.__webpack_require__ = Object.assign(
    () => {
      throw new Error('no client modules');
    },
    { u: () => '' },
  );
  globalThis.__webpack_chunk_load__ = () => Promise.resolve();
  const React = require('react');
  const { hydrateRoot } = require('react-dom/client');
  const { createFromReadableStream } = require('react-server-dom-webpack/client.browser');

  const bytes = fs.readFileSync(payloadFile);
  const stream = new ReadableStream({
    start(c) {
      c.enqueue(new Uint8Array(bytes));
      c.close();
    },
  });
  // replayConsoleLogs: false turns off DEV console replay and performance tracks (see the note on
  // ERR_PERFORMANCE_INVALID_TIMESTAMP); it does not change how rows are parsed.
  const response = createFromReadableStream(stream, {
    replayConsoleLogs: false,
    unstable_allowPartialStream: how === 'partial',
  });
  function ClientRoot({ response: r }) {
    return React.use(r);
  }
  const log = (kind) => (err) => console.log(`${kind}: ${String(err.message).split('\n')[0]}`);
  hydrateRoot(container, React.createElement(ClientRoot, { response }), {
    onRecoverableError: log('onRecoverableError'),
    onUncaughtError: log('onUncaughtError'),
    onCaughtError: log('onCaughtError'),
  });
  await sleep(500);
  const after = { h1: doc.querySelector('h1'), greeting: doc.getElementById('greeting') };
  console.log(`DOM after hydration: ${container.innerHTML}`);
  for (const k of ['h1', 'greeting']) {
    const a = after[k];
    console.log(
      `${k}: ${a ? `same node as server HTML=${a === before[k]}, attached to React=${isHydrated(a)}` : 'missing'}`,
    );
  }
  process.exit(0);
})();
```

Output (development builds throughout) **[ran]**:

```text
--- A request-time full payload
DOM before hydration: <div id="app"><h1>Title</h1><p>Static content</p><!--$--><p id="greeting">Hello Alice</p><!--/$--></div>
DOM after hydration: <div id="app"><h1>Title</h1><p>Static content</p><!--$--><p id="greeting">Hello Alice</p><!--/$--></div>
h1: same node as server HTML=true, attached to React=true
greeting: same node as server HTML=true, attached to React=true
--- B request-time full payload, data already available
DOM before hydration: <div id="app"><h1>Title</h1><p>Static content</p><!--$--><p id="greeting">Hello Alice</p><!--/$--></div>
DOM after hydration: <div id="app"><h1>Title</h1><p>Static content</p><!--$--><p id="greeting">Hello Alice</p><!--/$--></div>
h1: same node as server HTML=true, attached to React=true
greeting: same node as server HTML=true, attached to React=true
--- C request-time payload with changed static text
DOM before hydration: <div id="app"><h1>Title</h1><p>Static content</p><!--$--><p id="greeting">Hello Alice</p><!--/$--></div>
onRecoverableError: Hydration failed because the server rendered text didn't match the client. As a result this tree will be regenerated on the client. This can happen if a SSR-ed Client Component used:
DOM after hydration: <div id="app"><h1>Title (changed)</h1><p>Static content</p><p id="greeting">Hello Alice</p></div>
h1: same node as server HTML=false, attached to React=true
greeting: same node as server HTML=false, attached to React=true
--- D stored aborted payload, unstable_allowPartialStream
DOM before hydration: <div id="app"><h1>Title</h1><p>Static content</p><!--$--><p id="greeting">Hello Alice</p><!--/$--></div>
DOM after hydration: <div id="app"><h1>Title</h1><p>Static content</p><!--$--><p id="greeting">Hello Alice</p><!--/$--></div>
h1: same node as server HTML=true, attached to React=true
greeting: same node as server HTML=true, attached to React=false
--- E stored aborted payload, stream ends
DOM before hydration: <div id="app"><h1>Title</h1><p>Static content</p><!--$--><p id="greeting">Hello Alice</p><!--/$--></div>
onUncaughtError: Connection closed.
DOM after hydration:
h1: missing
greeting: missing
```

Facts established:

- A: the payload of the request-time Flight render (the one the resume read) hydrated the whole page, static shell
  included, reusing every server DOM node.
- B: different row ids between the two Flight renders do not matter for hydration either.
- C: when the request-time payload renders the static part differently from the static shell, hydration fails for
  the root and React rebuilds the tree on the client (new DOM nodes). The `useId` result above is one way the static
  part can differ with an unchanged tree.
- D: the stored halted payload with `unstable_allowPartialStream` hydrates the static part, raises no error, and
  leaves the resumed boundary's DOM unhydrated (no fiber attached) for as long as the reference stays halted.
- E: the stored payload read with default options rejects with `Connection closed.`; the error is uncaught (no error
  boundary in this tree) and React removed the root's content.

Side observation (development builds only): the first attempt at runs D and E, with console replay left on, ended in
`TypeError [ERR_PERFORMANCE_INVALID_TIMESTAMP]: -12217.57… is not a valid timestamp` thrown from
`flushComponentPerformance` in `react-server-dom-webpack-client.browser.development.js:4285` while recording the
"Aborted" performance entry for the halted component; the stored payload's time origin row (`:N`) was about 12 s
older than the hydrating process. `replayConsoleLogs: false` was then set for all E5b runs. Whether a browser throws the
same was not checked.

## 6. Related APIs and their status in 19.3.1

| API                                                         | Where                                                                 | Status in 19.3.1                                                                                                                                            |
| ----------------------------------------------------------- | --------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `prerender`, `prerenderToNodeStream` (Flight)               | `react-server-dom-webpack/static`                                     | Unprefixed since 19.2.0; `unstable_prerenderToNodeStream` in 19.1.0. Package marked experimental; framework-level RSC APIs do not follow semver (react.dev) |
| `renderToPipeableStream`, `renderToReadableStream` (Flight) | `react-server-dom-webpack/server`                                     | Same package status                                                                                                                                         |
| `unstable_allowPartialStream` (Flight client option)        | `createFromNodeStream`, `createFromReadableStream`, `createFromFetch` | `unstable_` prefix; added in 19.3.0 (#35731); absent in 19.2.x                                                                                              |
| `prerender`, `prerenderToNodeStream` (HTML)                 | `react-dom/static`                                                    | Documented on react.dev; return `postponed` since 19.2.0 (CHANGELOG 19.2.0)                                                                                 |
| `resumeAndPrerender`, `resumeAndPrerenderToNodeStream`      | `react-dom/static`                                                    | Documented; added in 19.2.0 (CHANGELOG)                                                                                                                     |
| `resume`, `resumeToPipeableStream`                          | `react-dom/server`                                                    | Documented; added in 19.2.0 (CHANGELOG)                                                                                                                     |
| `cacheSignal`                                               | `react`                                                               | Documented; added in 19.2.0 (CHANGELOG, #33557); "for use in React Server Components only"                                                                  |
| `browser`, `onBrowserBailout`                               | `react-dom`, HTML render options                                      | Documented on react.dev; `enableBrowserAPI = true` (`shared/ReactFeatureFlags.js:26`); not exported by `react-dom` under `react-server`                     |
| Weak thenables (`pending_weak`)                             | Flight internals                                                      | Experimental channel only (`enableFlightWeakThenables = __EXPERIMENTAL__`)                                                                                  |

Sources: E1 output above **[ran]**; `CHANGELOG.md` at the tag, section "19.2.0" **[source]**; react.dev pages
`reference/react-dom/static/prerenderToNodeStream`, `reference/react-dom/server/resumeToPipeableStream`,
`reference/react/cacheSignal`, `reference/react-dom/browser`, `reference/rsc/server-components` **[docs]**.

### `react-server` export condition **[ran]**

From the E1 output: without the condition, `react-server-dom-webpack/static` and `/server` throw "The React Server
Writer cannot be used outside a react-server environment…", and the direct `static.node`/`static.edge` files throw
because `react` resolves to its client build. With the condition, `react-dom/static` and `react-dom/server` throw
"… is not supported in React Server Components." The Flight client (`client.node`) loads either way. The condition
applies to the whole Node process, so the Flight server and the HTML render cannot share one module graph; the
experiments here used two processes. Under the condition `react` exports `cacheSignal`, `cache`, `use`, `useId` and no
state hooks, and `react-dom` exports only the resource-hint functions (`preconnect`, `prefetchDNS`, `preinit`,
`preinitModule`, `preload`, `preloadModule`) and `version` (checked with `Object.keys`).

### Abort reasons

| Render being aborted                                                                | Where the reason goes                                                                                                                                                                                                                                                                                                                                                     |
| ----------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Flight `prerender*` (`signal`)                                                      | `cacheSignal().reason` only; `onError` not called; unfinished slots halted; no error row **[ran, source]**                                                                                                                                                                                                                                                                |
| Flight `renderToPipeableStream().abort(reason)` / `renderToReadableStream` `signal` | `onError(reason)`; one error row that every unfinished slot references. `undefined` becomes "The render was aborted by the server without a reason."; a thenable becomes "The render was aborted by the server with a promise." (`ReactFlightServer.js:6912-6925`). The production client shows a generic message plus the digest returned by `onError` **[ran, source]** |
| HTML `prerender*` (`signal`), any reason except `browser()`                         | `onError(reason)` (observed once, for the one boundary); pending boundaries go into the postponed state **[ran, source]**                                                                                                                                                                                                                                                 |
| HTML `prerender*` aborted with `browser(reason)`                                    | `onBrowserBailout` instead of `onError`; boundaries client-rendered; `postponed` is `null` **[ran, docs]**                                                                                                                                                                                                                                                                |

`e3b-browser-reason.js` is `e3-html-prerender.js` with these changes (`diff e3-html-prerender.js e3b-browser-reason.js`):

```diff
1,2c1,2
< // E3: HTML prerender (react-dom/static) of a tree that reads a stored, aborted Flight payload.
< // Usage: node e3-html-prerender.js <flight payload> <ended|partial|unclosed> <abortAfterMs|never> <outPrefix>
---
> // E3b: like e3-html-prerender.js, but the HTML prerender is aborted with browser(reason) when BROWSER_REASON=1.
> // Usage: BROWSER_REASON=1 node e3b-browser-reason.js <flight payload> partial <abortAfterMs>
35c35,43
<     setTimeout(() => controller.abort(new Error('html prerender deadline')), Number(abortAfter));
---
>     setTimeout(
>       () =>
>         controller.abort(
>           process.env.BROWSER_REASON
>             ? require('react-dom').browser('deadline')
>             : new Error('html prerender deadline'),
>         ),
>       Number(abortAfter),
>     );
40a49,51
>     },
>     onBrowserBailout(err) {
>       console.log(`onBrowserBailout: ${err.message} cause=${err.cause}`);
```

```text
--- e3b browser() reason
onBrowserBailout: Browser-only rendering was requested by `browser()`. cause=deadline
resolved after 120ms
prelude: <div id="app"><h1>Title</h1><p>Static content</p><!--$!--><template data-dgst=""></template><span>Loading greeting...</span><!--/$--></div>
postponed: null
```

### Knowing when work has finished

- **Flight prerender:** the returned promise resolves when no task is left or after an abort (section 1). The result
  has no field that says whether anything was halted (E1b).
- **HTML prerender:** `postponed` is `null` when the static shell is complete (react.dev, prerenderToNodeStream
  "Returns") **[docs]**.
- **`cacheSignal()`** **[source, docs, ran]**:
  - Implementation: `react/src/ReactCacheImpl.js:131-141` asks the current dispatcher; the Flight dispatcher returns
    `request.cacheController.signal` (`react-server/src/flight/ReactFlightAsyncDispatcher.js:34-40`). The client
    `react` build returns `null` because `disableClientCache = true` (`react/src/ReactCacheClient.js:39-45`,
    `shared/ReactFeatureFlags.js:197`); the HTML (Fizz) dispatcher's `cacheSignal` throws "Not implemented." but is
    not reached through the client `react` build (`react-server/src/ReactFizzAsyncDispatcher.js:19-21`).
  - The controller is aborted in three places: `abort()` with the caller's reason (`ReactFlightServer.js:6903`);
    `fatalError()` with "The render was aborted due to a fatal error." (`4447-4468`); and in `flushCompletedChunks`
    when `pendingChunks === 0`, with "This render completed successfully. All cacheSignals are now aborted to allow
    clean up of any unused resources." (`6677-6696`).
  - react.dev: "`cacheSignal` allows you to know when the `cache()` lifetime is over"; it returns an `AbortSignal`
    during rendering and `null` otherwise; "currently for use in React Server Components only"; aborted when React
    "has successfully completed rendering", "the render was aborted", or "the render has failed".

`e6-cache-signal.js`:

```js
// E6: when does cacheSignal() abort, and with what reason? Run with --conditions react-server.
const React = require('react');
const { prerenderToNodeStream } = require('react-server-dom-webpack/static');
const { renderToPipeableStream } = require('react-server-dom-webpack/server');
const { Writable } = require('stream');

let t0;
const log = (msg) => console.log(`  +${String(Date.now() - t0).padStart(3)}ms ${msg}`);
function Watch({ data }) {
  const signal = React.cacheSignal();
  if (!signal.aborted)
    signal.addEventListener('abort', () =>
      log(`cacheSignal aborted, reason: ${(signal.reason && signal.reason.message) || signal.reason}`),
    );
  return React.createElement('p', null, React.use(data));
}
const tree = (data) =>
  React.createElement(React.Suspense, { fallback: 'loading' }, React.createElement(Watch, { data }));
const soon = new Promise((r) => setTimeout(() => r('done'), 20));
const sink = (label) =>
  new Writable({
    write(_c, _e, cb) {
      cb();
    },
    final(cb) {
      log(`${label} fully read`);
      cb();
    },
  });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

(async () => {
  console.log(`cacheSignal() outside a render: ${React.cacheSignal()}`);

  console.log('renderToPipeableStream, completes:');
  t0 = Date.now();
  renderToPipeableStream(tree(soon), {}).pipe(sink('stream'));
  await sleep(100);

  console.log('prerenderToNodeStream, completes, prelude read 50ms after it resolves:');
  t0 = Date.now();
  const { prelude } = await prerenderToNodeStream(
    tree(new Promise((r) => setTimeout(() => r('done'), 20))),
    {},
  );
  log('prerender promise resolved');
  await sleep(50);
  prelude.pipe(sink('prelude'));
  await sleep(100);

  console.log('prerenderToNodeStream, aborted at 30ms:');
  t0 = Date.now();
  const controller = new AbortController();
  setTimeout(() => controller.abort(new Error('my abort reason')), 30);
  const r = await prerenderToNodeStream(
    tree(new Promise(() => {})),
    {},
    { signal: controller.signal, onError: (e) => log(`onError: ${e}`) },
  );
  log('prerender promise resolved');
  r.prelude.pipe(sink('prelude'));
  await sleep(100);
})();
```

```text
cacheSignal() outside a render: null
renderToPipeableStream, completes:
  + 32ms cacheSignal aborted, reason: This render completed successfully. All cacheSignals are now aborted to allow clean up of any unused resources.
  + 32ms cacheSignal aborted, reason: This render completed successfully. All cacheSignals are now aborted to allow clean up of any unused resources.
  + 33ms stream fully read
prerenderToNodeStream, completes, prelude read 50ms after it resolves:
  + 22ms prerender promise resolved
  + 73ms cacheSignal aborted, reason: This render completed successfully. All cacheSignals are now aborted to allow clean up of any unused resources.
  + 73ms cacheSignal aborted, reason: This render completed successfully. All cacheSignals are now aborted to allow clean up of any unused resources.
  + 74ms prelude fully read
prerenderToNodeStream, aborted at 30ms:
  + 32ms cacheSignal aborted, reason: my abort reason
  + 33ms prerender promise resolved
  + 34ms prelude fully read
```

(Each line appears twice because `Watch` renders twice, once before and once after `use(data)` suspends, and adds a
listener each time.) For a completed prerender the signal aborted at 73 ms, after the prelude started being read, not
at 22 ms when the promise resolved. `e6b-fizz-cache-signal.js` shows the HTML render side:

```js
// E6b: cacheSignal() during an HTML prerender (react-dom/static, no react-server condition).
const React = require('react');
const { prerenderToNodeStream } = require('react-dom/static');
function C() {
  return React.createElement('p', null, `cacheSignal() in Fizz: ${React.cacheSignal()}`);
}
prerenderToNodeStream(React.createElement(C)).then(async ({ prelude }) => {
  for await (const c of prelude) console.log(String(c));
});
```

```text
<p>cacheSignal() in Fizz: null</p>
```

`React.cache` entries live in `request.cache`, a `Map` created per Flight request (`ReactFlightServer.js:730`), so a
prerender's cache is not visible to a later request's Flight render **[source]**.

## 7. The gap in `react-on-rails-rsc` 19.3.2

Read from the installed package (`packages/react-on-rails-pro/node_modules/react-on-rails-rsc`: `package.json`,
`dist/*.d.ts`, `dist/*.js`) and checked with `e8-rorsc-exports.js` **[ran, source of the installed package]**. Its
`react-server-dom-webpack` dependency (`~19.3.1`) resolves to the repo root copy, 19.3.1.

```js
// E8: export names of react-on-rails-rsc@19.3.2 subpaths next to the upstream react-server-dom-webpack@19.3.1 ones.
const cond = process.execArgv.join(' ').includes('react-server') ? 'react-server' : 'default';
const list = (spec) => {
  try {
    return Object.keys(require(spec)).sort().join(', ');
  } catch (e) {
    return `THROWS ${e.code || e.message.split('\n')[0]}`;
  }
};
const pairs =
  cond === 'react-server'
    ? [
        ['react-on-rails-rsc/server', 'react-server-dom-webpack/server'],
        ['react-on-rails-rsc/server.node', 'react-server-dom-webpack/server.node'],
        [null, 'react-server-dom-webpack/static'],
      ]
    : [
        ['react-on-rails-rsc/client', 'react-server-dom-webpack/client'],
        ['react-on-rails-rsc/client.node', 'react-server-dom-webpack/client.node'],
        ['react-on-rails-rsc/client.browser', 'react-server-dom-webpack/client.browser'],
      ];
console.log(`# conditions: ${cond}`);
for (const [ours, up] of pairs) {
  if (ours) console.log(`${ours}: ${list(ours)}`);
  console.log(`${up}: ${list(up)}`);
}
```

```text
# conditions: default
react-on-rails-rsc/client: buildClientRenderer
react-server-dom-webpack/client: createFromFetch, createFromNodeStream, createFromReadableStream, createServerReference, createTemporaryReferenceSet, encodeReply, registerServerReference
react-on-rails-rsc/client.node: buildClientRenderer
react-server-dom-webpack/client.node: createFromFetch, createFromNodeStream, createFromReadableStream, createServerReference, createTemporaryReferenceSet, encodeReply, registerServerReference
react-on-rails-rsc/client.browser: createFromFetch, createFromReadableStream
react-server-dom-webpack/client.browser: createFromFetch, createFromReadableStream, createServerReference, createTemporaryReferenceSet, encodeReply, registerServerReference
# conditions: react-server
react-on-rails-rsc/server: createClientModuleProxy, createTemporaryReferenceSet, decodeAction, decodeFormState, decodeReply, decodeReplyFromAsyncIterable, decodeReplyFromBusboy, preconnect, prefetchDNS, preinitScript, preinitStyle, preloadAsset, preloadFont, preloadImage, preloadScript, preloadStyle, registerClientReference, registerServerReference, renderToPipeableStream, renderToReadableStream
react-server-dom-webpack/server: createClientModuleProxy, createTemporaryReferenceSet, decodeAction, decodeFormState, decodeReply, decodeReplyFromAsyncIterable, decodeReplyFromBusboy, registerClientReference, registerServerReference, renderToPipeableStream, renderToReadableStream
react-on-rails-rsc/server.node: buildServerRenderer, renderToPipeableStream
react-server-dom-webpack/server.node: createClientModuleProxy, createTemporaryReferenceSet, decodeAction, decodeFormState, decodeReply, decodeReplyFromAsyncIterable, decodeReplyFromBusboy, registerClientReference, registerServerReference, renderToPipeableStream, renderToReadableStream
react-server-dom-webpack/static: prerender, prerenderToNodeStream
```

Upstream `exports` subpaths with no counterpart in `react-on-rails-rsc` 19.3.2:

| Upstream subpath                    | Upstream functions                                                                                                                              | In `react-on-rails-rsc` 19.3.2                                                                                                             |
| ----------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| `./static`, `./static.node`         | `prerender`, `prerenderToNodeStream`                                                                                                            | none (`./static` → `ERR_PACKAGE_PATH_NOT_EXPORTED`)                                                                                        |
| `./static.edge`, `./static.browser` | `prerender`                                                                                                                                     | none                                                                                                                                       |
| `./client.edge`                     | `createFromFetch`, `createFromReadableStream`, `createServerReference`, `createTemporaryReferenceSet`, `encodeReply`, `registerServerReference` | none                                                                                                                                       |
| `./server.edge`, `./server.browser` | Flight server, edge and browser builds                                                                                                          | only through `./server` with the `workerd`/`edge-light`/`deno`/`browser` conditions                                                        |
| `./node-loader`, `./node-register`  | Node module loader and register hook                                                                                                            | none                                                                                                                                       |
| `./plugin`                          | upstream webpack plugin                                                                                                                         | none (the package ships its own `./WebpackPlugin`, `./WebpackLoader`, `./RSCReferenceDiscoveryPlugin`, `./RspackPlugin`, `./RspackLoader`) |

Function-level differences in the subpaths it does have:

- `./client.node` and `./client` (node condition) export only `buildClientRenderer(clientManifest, serverManifest)`,
  which returns `{ createFromNodeStream(stream), ssrManifest }`. The returned `createFromNodeStream` takes a stream
  only and calls upstream `createFromNodeStream(wrappedStream, ssrManifest)` with no third argument
  (`dist/client.node.js:51`, `81`; `dist/client.node.d.ts`), so no Flight client option, `unstable_allowPartialStream`
  included, can be passed. Upstream `createFromFetch`, `createFromReadableStream`, `createServerReference`,
  `createTemporaryReferenceSet`, `encodeReply` and `registerServerReference` are not re-exported there.
- `./client.browser` re-exports upstream `createFromFetch` and `createFromReadableStream` unchanged
  (`dist/client.browser.js:21-22`), so their options, `unstable_allowPartialStream` included, reach React; its type
  declarations give `options?: {}`. Upstream `createServerReference`, `createTemporaryReferenceSet`, `encodeReply`
  and `registerServerReference` are not re-exported.
- `./server.node` exports `buildServerRenderer(clientManifest)` (returning `renderToPipeableStream(model, options)`)
  and `renderToPipeableStream(model, clientManifest, options)`. Its `Options` type lists `environmentName`, `onError`,
  `onPostpone` and `identifierPrefix` (`dist/server.node.d.ts`); upstream 19.3.1 does not read `onPostpone` (0
  occurrences in the installed server builds). Options are passed through to upstream as given.
- `./server` (react-server condition) re-exports every upstream `server.*` function, wrapping `renderToReadableStream`
  and `renderToPipeableStream` to add stylesheet hints to the manifest, and adds resource-hint helpers. Without the
  `webpack` condition, the node branch resolves to `dist/flight-server.node.unbundled.js`, whose `decodeReply*`,
  `decodeAction` and `decodeFormState` are replaced by functions that report they are unsupported
  (`dist/flight-server.node.unbundled.js:48-52`).
- No file in `dist/` mentions `prerender`, `allowPartialStream` or `react-server-dom-webpack/static` (`grep -rn`).

## Not determined

- **Client components.** No experiment had a client component, so the following were not observed: client
  reference rows (`I` rows, module loading) in a halted payload; how a halted reference inside a client component's
  props behaves; the component names and keys that client components contribute to `replayNodes` and therefore to the
  resume match.
- **Server functions, resource hints and CSS rows** in a halted payload or a request-time payload were not exercised.
- **Real browsers.** Hydration was run in jsdom 22.1.0 only. The development-only `ERR_PERFORMANCE_INVALID_TIMESTAMP`
  seen when hydrating from an old stored development payload was not checked in a browser.
- **`client.edge`** `createFromReadableStream` was not run (its `close` path is the shared `ReactFlightClient.js` code).
- **`identifierPrefix`** differences between the two Flight renders, and between the HTML prerender and the browser,
  were not tested.
- **`resumeAndPrerender` / `resumeAndPrerenderToNodeStream`** with a new Flight payload were not tested.
- **A request-time Flight render that is itself aborted or errors** while the resume is streaming was not tested.
- **Timing and sizes** (how long after the Flight prerender the HTML prerender should be aborted, payload and postponed
  state sizes for real pages) were not measured. In these runs, aborting the HTML prerender 100 ms after it started was
  enough for the stored payload to be fully parsed.
- **Whether React plans a Flight resume.** Only the code comment quoted in section 4 was found; no plan or roadmap
  was read.
