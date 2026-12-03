# React DOM `prerender` and `resume` in React 19.3.1

- **Ticket:** 01 (research). Written 2026-12-03.
- **React version studied:** `react` and `react-dom` 19.3.1, as resolved from `packages/react-on-rails-pro` (printed by
  `require('react-dom/package.json').version`, see E01). Git tag `v19.3.1` = commit
  `61aa00df822d0eb76d0362eb8b6fdd3527693efe` of `github.com/react/react` (the repository formerly at
  `github.com/facebook/react`; the GitHub API now redirects there). It is the latest React release as of today (tags
  list: `v19.3.1`, published 2026-10-14).
- **Docs studied:** the react.dev reference pages, read as Markdown from `github.com/reactjs/react.dev` at commit
  `db4c455c987537e4f28a0ac10aa79f81e7756f05` (2026-12-01), files `src/content/reference/react-dom/{static,server}/*.md`
  and `src/content/reference/react-dom/browser.md`.
- **Evidence labels:** every claim carries one of **[ran]** (a script below was run against the installed 19.3.1
  packages and its real output is pasted), **[source]** (read in React source at tag `v19.3.1`, path and line given),
  **[docs]** (read on react.dev), **[git]** (React commit or pull-request text on GitHub).
- **Source paths are abbreviated:** `FizzServer` = `packages/react-server/src/ReactFizzServer.js`, `FizzConfigDOM` =
  `packages/react-dom-bindings/src/server/ReactFizzConfigDOM.js`, `StaticNode` =
  `packages/react-dom/src/server/ReactDOMFizzStaticNode.js`, `ServerNode` =
  `packages/react-dom/src/server/ReactDOMFizzServerNode.js`. A line `FizzServer:3245` links to
  `https://github.com/react/react/blob/v19.3.1/packages/react-server/src/ReactFizzServer.js#L3245`.
- **How scripts were run:** Node 24.22.3 (`ASDF_NODEJS_VERSION=24.22.3`), files in the session scratchpad directory
  below (temporary; every script is pasted in full here, so nothing depends on that directory). Outputs below are
  from `NODE_ENV=production` unless stated (development output is identical apart from longer error text). Long
  inline runtime code in pasted output is replaced by `…`; nothing else is edited. Browser checks use jsdom
  22.1.0 from the repo root `node_modules`, not a real browser.

```text
/tmp/scratchpad/research-01/
```

## Question

How do React DOM's `prerender` and `resume` API families behave in React 19.3.1?

## Short answer

1. **All six functions are stable exports in 19.3.1** with no `unstable_` prefix: `prerender`,
   `prerenderToNodeStream`, `resumeAndPrerender`, `resumeAndPrerenderToNodeStream` (`react-dom/static`) and `resume`,
   `resumeToPipeableStream` (`react-dom/server`). The resume family became stable in 19.2.0. Node-stream and web-stream
   variants produce byte-identical static shells and postponed states and can be mixed. [ran] [source]
2. **There is no API to mark a component as request-time.** The experimental `React.unstable_postpone` was deleted
   from React in November 2025. In stable 19.3.1 a part becomes a postponed hole only one way: it is still pending when
   the `signal` passed to `prerender` aborts. `react-dom`'s new `browser()` marks a part as client-only instead; such a
   part is not resumed on the server. [source] [git] [ran]
3. **The static shell is a complete HTML document** that ends in `</body></html>`. A Suspense boundary still pending
   at abort appears as its fallback plus a `<template id="B:n">` marker. Content of that boundary that did finish is
   already in the static shell inside `<div hidden id="S:n">`. If something pending is not inside any Suspense
   boundary, the static shell is empty (`""`) and the resume renders the whole page. [ran]
4. **The postponed state is plain JSON** (survives `JSON.stringify`/`JSON.parse`). It holds component and element
   names, keys and child indexes on the path to each postponed boundary, segment ids, and bookkeeping about scripts and
   resource hints already sent. It holds no props. It is `null` when nothing is left to resume. Size grows linearly with
   the number of postponed boundaries (about 100 bytes each in the test, 106 KB for 1000). [ran] [source]
5. **The postponed state is final only after the static shell has been fully read.** Serializing it earlier can give a
   stale `nextSegmentId`; the resume then reuses ids that the static shell already used and a boundary stays on its
   fallback in the browser. [ran] [source]
6. **A resume mutates the postponed state object it is given.** Resuming the same object twice produces only
   `</body></html>` the second time. A fresh `JSON.parse` copy per resume works, including three concurrent resumes of
   one stored state with different request data. [ran] [source]
7. **The resume output contains only what completes the holes** (hidden segments, inline `$RS`/`$RC` scripts, then
   `</body></html>`) and must follow the static shell. Static shell (minus its trailing `</body></html>`) + resume
   output was byte-equal to `renderToPipeableStream` output for the same page, and `hydrateRoot` behaved the same on
   both in jsdom. [ran]
8. **On resume, React walks the tree again from the root.** Every ancestor of a postponed boundary re-runs with the
   props passed to `resume`; finished parts are skipped. Request-time data reached the resumed parts through root props,
   through context provided by an ancestor, and through `AsyncLocalStorage`. The tree is matched by component name and
   key or index only; a mismatch makes that boundary client-render (`$RX`). [ran] [source] [docs]
9. **Bootstrap scripts, `identifierPrefix`, `importMap` and `onHeaders` belong to `prerender` only; `nonce` belongs to
   resume only** (prerender ignores it). Bootstrap scripts are emitted in the static shell, or in the resume output when
   the root was postponed (an `importMap` is then lost). `useId` values equal those of a normal render. [ran] [docs]
10. **Errors during a resume never fail the response** (the static shell is already out): they, and aborting the resume,
    turn the affected boundaries into client renders (`$RX`) that `hydrateRoot` renders in the browser. Only when the
    whole root was postponed does the resume call `onShellError`. `prerender` rejects on an error outside every
    Suspense boundary or inside a fallback. [ran]
11. **Two 19.3.1 defects affect this flow:** `resumeAndPrerender` throws an uncaught "This is a bug in React" error when
    a boundary postponed by the previous pass is still pending at its abort (fixed on `main` by PR #37876, after
    19.3.1); and aborting a prerender synchronously from inside a retried render drops markup on resume (issue #37709,
    not fixed in 19.3.1). [ran] [git]

## Helper used by all scripts

```js
// h.js — shared helpers for the research-01 scripts. Loads React from the Pro package's node_modules.
const PKG = '/path/to/react_on_rails/packages/react-on-rails-pro/package.json';
const req = require('module').createRequire(PKG);
const React = req('react'),
  ReactDOM = req('react-dom');
const Static = req('react-dom/static'),
  Server = req('react-dom/server');
const { Writable } = require('stream');
const h = React.createElement,
  S = React.Suspense;
const never = new Promise(() => {});
async function text(stream) {
  // works for a Node Readable and a web ReadableStream
  let s = '';
  const dec = new TextDecoder();
  for await (const c of stream) s += typeof c === 'string' ? c : dec.decode(c, { stream: true });
  return s;
}
// prerenderToNodeStream, aborted after `ms` (null = never abort). Reads the prelude BEFORE returning postponed.
async function pre(el, { ms = 20, reason, ...opts } = {}) {
  const ac = new AbortController(),
    errors = [];
  const p = Static.prerenderToNodeStream(el, {
    signal: ac.signal,
    onError: (e) => {
      errors.push(String(e?.message ?? e));
    },
    ...opts,
  });
  if (ms !== null) setTimeout(() => ac.abort(reason ?? new Error('prerender aborted')), ms);
  const r = await p;
  return { prelude: await text(r.prelude), postponed: r.postponed, errors };
}
// resumeToPipeableStream, collected into a string. Resolves when React ends the destination.
function resume(el, postponed, opts = {}) {
  return new Promise((resolve, reject) => {
    let out = '';
    const errors = [];
    const w = new Writable({
      write(c, _e, cb) {
        out += c;
        cb();
      },
    });
    w.on('finish', () => resolve({ out, errors }));
    const s = Server.resumeToPipeableStream(el, postponed, {
      onError: (e) => {
        errors.push(String(e?.message ?? e));
      },
      ...opts,
      onShellReady() {
        s.pipe(w);
      },
      onShellError: reject,
    });
    if (opts.abortAfter != null) setTimeout(() => s.abort(opts.abortReason), opts.abortAfter);
  });
}
const clone = (x) => JSON.parse(JSON.stringify(x));
module.exports = { req, React, ReactDOM, Static, Server, h, S, never, text, pre, resume, clone };
```

Terms React uses that appear below:

- **Segment:** a piece of HTML output that React can emit separately. A finished segment that is sent before it can be
  shown is wrapped in `<div hidden id="S:n">`; a place still waiting for a segment is `<template id="P:n">`.
- **Boundary marker:** a Suspense boundary is written as `<!--$-->…<!--/$-->` (complete),
  `<!--$?--><template id="B:n"></template>fallback<!--/$-->` (pending), or
  `<!--$!--><template data-dgst="…"></template>fallback<!--/$-->` (client-render).
- **Inline runtime functions:** small scripts React writes into the HTML. `$RC(boundaryId, segmentId)` is
  `completeBoundary` (swap a fallback for its content), `$RS(segmentId, placeholderId)` is `completeSegment` (move a
  segment into a placeholder), `$RX(boundaryId, digest…)` is `clientRenderBoundary` (mark a boundary for client render)
  (`packages/react-dom-bindings/src/server/fizz-instruction-set/ReactDOMFizzInstructionSetInlineCodeStrings.js`).
- **Postponed hole (hole):** React's source name (`PostponedHoles`, `trackPostpone`) for a part of the tree that the
  static shell leaves as a fallback for the resume.
- **Replay:** React's source name for what a resume does to the already-rendered part of the tree: it walks the element
  tree along the recorded paths (`replayNodes`) without emitting HTML, until it reaches a hole, which it renders.

## 1. API surface in 19.3.1

### Which entry point exports what [ran]

```js
// e01-api.js
const { req, React, h, S, never, Static, Server } = require('./h');
console.log(
  'react',
  req('react/package.json').version,
  'react-dom',
  req('react-dom/package.json').version,
  'NODE_ENV',
  process.env.NODE_ENV,
);
for (const e of [
  'react-dom/static',
  'react-dom/static.node',
  'react-dom/static.edge',
  'react-dom/static.browser',
  'react-dom/server',
  'react-dom/server.node',
  'react-dom/server.edge',
  'react-dom/server.browser',
]) {
  console.log(
    e.padEnd(26),
    Object.keys(req(e))
      .filter((k) => /prerender|resume/i.test(k))
      .join(', '),
  );
}
(async () => {
  const el = h(
    'div',
    null,
    h(
      S,
      { fallback: 'F' },
      h(function Wait() {
        return React.use(never);
      }),
    ),
  );
  const ac1 = new AbortController(),
    ac2 = new AbortController();
  const p1 = Static.prerenderToNodeStream(el, { signal: ac1.signal, onError() {} });
  const p2 = Static.prerender(el, { signal: ac2.signal, onError() {} });
  setTimeout(() => {
    ac1.abort();
    ac2.abort();
  }, 10);
  const [r1, r2] = await Promise.all([p1, p2]);
  console.log('prerenderToNodeStream ->', Object.keys(r1), r1.prelude.constructor.name);
  console.log('prerender             ->', Object.keys(r2), r2.prelude.constructor.name);
  const s1 = Server.resumeToPipeableStream(el, JSON.parse(JSON.stringify(r1.postponed)), { onError() {} });
  console.log('resumeToPipeableStream ->', typeof s1, Object.keys(s1));
  const s2 = await Server.resume(el, JSON.parse(JSON.stringify(r2.postponed)), { onError() {} });
  console.log('resume                 ->', s2.constructor.name, 'allReady' in s2);
  s1.abort();
  s2.cancel().then(() => console.log('resume stream cancelled'));
  setTimeout(() => process.exit(0), 200); // an open MessagePort handle keeps Node alive otherwise
})();
```

```text
react 19.3.1 react-dom 19.3.1 NODE_ENV production
react-dom/static           prerenderToNodeStream, prerender, resumeAndPrerenderToNodeStream, resumeAndPrerender
react-dom/static.node      prerenderToNodeStream, prerender, resumeAndPrerenderToNodeStream, resumeAndPrerender
react-dom/static.edge      prerender, resumeAndPrerender
react-dom/static.browser   prerender, resumeAndPrerender
react-dom/server           resumeToPipeableStream, resume
react-dom/server.node      resumeToPipeableStream, resume
react-dom/server.edge      resume
react-dom/server.browser   resume
prerenderToNodeStream -> [ 'postponed', 'prelude' ] Readable
prerender             -> [ 'postponed', 'prelude' ] ReadableStream
resumeToPipeableStream -> object [ 'pipe', 'abort' ]
resume                 -> ReadableStream true
resume stream cancelled
```

In Node, `react-dom/static` resolves to `static.node.js` and `react-dom/server` to `server.node.js`, so both the
Node-stream and the web-stream functions are available there (`node_modules/react-dom/package.json` `exports`).

### Stable or experimental [source]

- The stable build's Node entry `packages/react-dom/src/server/react-dom-server.node.stable.js` exports
  `renderToPipeableStream, renderToReadableStream, resume, resumeToPipeableStream, version` and `prerenderToNodeStream,
prerender, resumeAndPrerender, resumeAndPrerenderToNodeStream`. At tags `v19.0.0` and `v19.1.0` the same file exported
  only `renderToPipeableStream` and `prerenderToNodeStream`; from `v19.2.0` on it exports the full list. So the resume
  family has been stable since 19.2.0. The react.dev pages carry no canary or experimental marker. [docs]
- Option `unstable_externalRuntimeSrc` is accepted by the types but has no effect in the stable build:
  `enableFizzExternalRuntime = __EXPERIMENTAL__` (`packages/shared/ReactFeatureFlags.js:133`), and the installed
  production build hard-codes `streamingFormat: 0` in `createResumableState`.
- `react-dom` also exports a new stable `browser()` (flag `enableBrowserAPI = true`, `ReactFeatureFlags.js:25-26`), and
  every function here accepts an `onBrowserBailout` callback for it (section 7).

### Signatures and options [source]

`prerender(reactNode, options?)` / `prerenderToNodeStream(reactNode, options?)` (`StaticNode:52-66`, `:118-253`):

- `identifierPrefix`: prefix for `useId` values; stored in the postponed state (section 4).
- `namespaceURI`: root namespace (HTML by default; SVG or MathML).
- `bootstrapScriptContent`, `bootstrapScripts`, `bootstrapModules`: scripts emitted after the shell (section 4).
- `progressiveChunkSize`: byte-size heuristic; also decides when finished boundaries are "outlined" (sent as hidden
  segments). Default 12800; stored in the postponed state.
- `signal`: an `AbortSignal`; aborting it is what creates postponed holes (sections 2 and 7).
- `onError(error, errorInfo)`: called for every error, and once per pending task with the abort reason; its return
  value is the digest.
- `onBrowserBailout(error, errorInfo)`: called when `browser()` makes a boundary client-render.
- `importMap`: emitted as `<script type="importmap">` in the shell.
- `onHeaders`, `maxHeadersLength`: resource-hint `Link` header callback (a `Headers` object for `prerender`, a plain
  object for `prerenderToNodeStream`).
- `unstable_externalRuntimeSrc`: no effect in the stable build.

Not accepted by prerender: `nonce` (React passes `undefined` with the comment "nonce is not compatible with prerendered
bootstrap scripts", `StaticNode:151`, `:233`), `onShellReady`, `onShellError`, `onAllReady`, `formState`.

Return value: a Promise of `{ prelude, postponed }`. `prelude` is a Node `Readable` (`prerenderToNodeStream`) or a byte
`ReadableStream` with `highWaterMark: 0` (`prerender`); in both, bytes are produced only when the consumer reads
(`read()`/`pull()` call `startFlowing`). The Promise resolves only from React's `onAllReady` (all work finished or
halted by the abort) and rejects only from its fatal-error callback (`StaticNode:122-138`). Without a `signal`, a
promise that never settles keeps the Promise pending forever. [source]

`resumeAndPrerender(reactNode, postponedState, options?)` / `resumeAndPrerenderToNodeStream(...)`
(`StaticNode:255-358`): options are only `signal`, `onError`, `onBrowserBailout` (`ResumeOptions` minus `nonce`).
Same return shape as `prerender`.

`resumeToPipeableStream(reactNode, postponedState, options?)` (`ServerNode:88-95`, `:320-355`): options `nonce`
(string or `{script, style}`), `onShellReady`, `onShellError`, `onAllReady`, `onError`, `onBrowserBailout`. No
`signal`. Returns synchronously `{ pipe(writable), abort(reason) }`; `pipe` may be called once ("React currently only
supports piping to one writable stream."); a destination `error` or `close` event aborts the render with "The
destination stream errored while writing data." / "The destination stream closed early." (`ServerNode:53-59`,
`:337-348`). The react.dev page writes `await resumeToPipeableStream(...)`, but the function returns the object
directly.

`resume(reactNode, postponedState, options?)` (`ServerNode:357-426`): reads `nonce`, `signal`, `onError`,
`onBrowserBailout` (its Flow type is wider, but only these four are used). Returns a Promise of a byte `ReadableStream`
with an extra `allReady` Promise; it resolves at the resume's shell-ready point and rejects on a shell error.

### Doc and source disagreements [docs] [source]

- `resumeAndPrerender.md` shows `resumeAndPrerender(<App />, postponedState, { bootstrapScripts: ['/main.js'] })`; the
  source has no such option (`StaticNode:255-260`, `:302-306`).
- `resumeAndPrerenderToNodeStream.md` says its `prelude` is "a Web Stream"; the source returns a Node `Readable`
  (`StaticNode:270-283`).
- The Node-vs-web performance note: react.dev says the web-stream functions exist in Node "for compatibility, but they
  are not recommended due to worse performance" (`static/index.md`, `server/index.md`). Not measured here.

### Web-stream, Node-stream and edge builds are interchangeable [ran]

```js
// e23-stream-variants.js
const { React, h, S, never, Static, text, resume, clone, req } = require('./h');
const StaticEdge = req('react-dom/static.edge'),
  ServerEdge = req('react-dom/server.edge');
function Hole({ d }) {
  return h('b', null, React.use(d));
}
const App = ({ d }) =>
  h('html', null, h('body', null, h('h1', null, 'static'), h(S, { fallback: 'loading' }, h(Hole, { d }))));
async function run(fn) {
  const ac = new AbortController();
  setTimeout(() => ac.abort(), 20);
  const r = await fn(h(App, { d: never }), { signal: ac.signal, onError() {} });
  return { prelude: await text(r.prelude), json: JSON.stringify(r.postponed) };
}
(async () => {
  const node = await run(Static.prerenderToNodeStream),
    web = await run(Static.prerender),
    edge = await run(StaticEdge.prerender);
  console.log('prelude equal  node/web/edge:', node.prelude === web.prelude, node.prelude === edge.prelude);
  console.log('postponed equal node/web/edge:', node.json === web.json, node.json === edge.json);
  const d = Promise.resolve('request-time');
  const viaNode = (await resume(h(App, { d }), JSON.parse(edge.json))).out; // edge prerender -> Node resume
  const viaEdge = await text(await ServerEdge.resume(h(App, { d }), JSON.parse(node.json))); // Node prerender -> edge resume
  console.log(
    'edge->resumeToPipeableStream equals node->edge resume:',
    viaNode === viaEdge,
    '| contains data:',
    viaEdge.includes('request-time'),
  );
  setTimeout(() => process.exit(0), 50);
})();
```

```text
prelude equal  node/web/edge: true true
postponed equal node/web/edge: true true
edge->resumeToPipeableStream equals node->edge resume: true | contains data: true
```

A postponed state written by a development-build process also resumed in a production-build process (E25 below in
section 11).

## 2. What ends up in the static shell

### Finishing by itself versus being aborted [ran]

```js
// e02-shell.js
const { React, h, S, never, pre } = require('./h');
const later = (v, ms) => new Promise((r) => setTimeout(() => r(v), ms));
const fast = later('fast data', 5);
function Fast() {
  return h('p', null, React.use(fast));
}
function Slow({ p }) {
  return h('p', null, React.use(p));
}
const Doc = ({ p }) =>
  h(
    'html',
    null,
    h('head', null, h('title', null, 'T')),
    h(
      'body',
      null,
      h('h1', null, 'Static header'),
      h(S, { fallback: h('i', null, 'loading fast') }, h(Fast)),
      h(S, { fallback: h('i', null, 'loading slow') }, h(Slow, { p })),
    ),
  );
(async () => {
  const a = await pre(h(Doc, { p: later('slow data', 10) }), { ms: null }); // no abort: everything resolves
  console.log('A postponed:', a.postponed, '\nA prelude:', a.prelude, '\n');
  const b = await pre(h(Doc, { p: never }), { ms: 20 }); // abort after 20ms, Slow never resolves
  console.log('B postponed is null?', b.postponed === null, 'onError calls:', b.errors);
  console.log('B prelude:', b.prelude);
  console.log('B ends with </html>?', b.prelude.endsWith('</html>'));
  setTimeout(() => process.exit(0), 50);
})();
```

```text
A postponed: null
A prelude: <!DOCTYPE html><html><head><title>T</title></head><body><h1>Static header</h1><!--$--><p>fast data</p><!--/$--><!--$--><p>slow data</p><!--/$--></body></html>

B postponed is null? false onError calls: [ 'prerender aborted' ]
B prelude: <!DOCTYPE html><html><head><title>T</title></head><body><h1>Static header</h1><!--$--><p>fast data</p><!--/$--><!--$?--><template id="B:0"></template><i>loading slow</i><!--/$--><script id="_R_">requestAnimationFrame(function(){$RT=performance.now()});</script></body></html>
B ends with </html>? true
```

- **Finished by itself (A):** `postponed` is `null` and the static shell is the whole page, with every boundary
  inlined as complete. `prerender` waits for every promise; the react.dev page says it "waits for all data to load
  before resolving" and "does not support streaming more content as it loads". [ran] [docs]
- **Aborted (B):** what finished before the abort is in the static shell (the 5 ms boundary is complete), the pending
  boundary is `<!--$?--><template id="B:0"></template>` + fallback, and a small inline script records the shell's paint
  time (`$RT`). The static shell still ends in `</body></html>`. `onError` receives the abort reason. [ran]
- **Why `</body></html>` is there:** the postamble is written when the request has no pending tasks
  (`FizzServer:6336-6346`); in a prerender, halted tasks count as finished. The comment on those lines says "We write
  the trailing tags but only if don't have any data to resume. If we need to resume we'll write the postamble in the
  resume instead.", but the condition does not check for postponed work, and the static shell does end in
  `</body></html>` (E02 B). The resume output writes `</body></html>` again at its end (section 4). [source] [ran]
- **`onError` and the abort reason:** it is called once per halted task, with the abort reason as the error
  (`FizzServer:4934-4946`); three pending tasks in two boundaries gave
  `[ 'prerender aborted', 'prerender aborted', 'prerender aborted' ]` in a one-line check. [source] [ran]
- **Fallbacks are always rendered during a prerender**, before the content, even for boundaries whose content then
  completes: "This is a prerender or deferred boundary. In this mode we want to render the fallback synchronously and
  schedule the content to render later" (`FizzServer:1560-1564`; test "will prerender Suspense fallbacks before
  children", `packages/react-dom/src/__tests__/ReactDOMFizzStatic-test.js:301`). [source]
- **What counts as finished before the abort:** during a prerender, a resolved promise re-schedules its task as a
  microtask (`FizzServer:854-856`). `abort()` marks every pending task as aborted synchronously ("so any work that was
  already scheduled cannot begin after abort is called", `FizzServer:4784-4785`) and finishes the abort in a scheduled
  task (`FizzServer:6596`). [source]

### A boundary that partly finished [ran]

If a pending boundary has children that finished, they are already in the static shell, hidden, with a placeholder for
the part still pending (E07, full script in section 6):

```text
static shell: <!DOCTYPE html><html><head></head><body><main><h1>header v=prerender</h1><!--$?--><template id="B:0"></template>loading<!--/$--></main><script id="_R_">requestAnimationFrame(function(){$RT=performance.now()});</script><div hidden id="S:0"><div><span>sibling v=prerender</span><template id="P:1"></template></div></div></body></html>
```

### Something pending outside every Suspense boundary [ran] [source]

```js
// e04-no-boundary.js
const { React, h, S, never, pre, resume, clone } = require('./h');
const later = (v, ms) => new Promise((r) => setTimeout(() => r(v), ms));
function Slow({ p }) {
  return h('p', null, React.use(p));
}
const Doc = ({ p }) =>
  h(
    'html',
    null,
    h('head', null, h('title', null, 'T')),
    h('body', null, h('h1', null, 'Static header'), h(Slow, { p })),
  ); // no Suspense around Slow
(async () => {
  const r = await pre(h(Doc, { p: never }), { bootstrapScripts: ['/main.js'] });
  console.log('prerender resolved (did not reject). onError calls:', r.errors);
  console.log('prelude:', JSON.stringify(r.prelude));
  console.log('postponed:', JSON.stringify(r.postponed));
  const { out } = await resume(h(Doc, { p: later('request-time data', 10) }), clone(r.postponed));
  console.log('resume output:', out);
  setTimeout(() => process.exit(0), 50);
})();
```

```text
prerender resolved (did not reject). onError calls: [ 'prerender aborted' ]
prelude: ""
postponed: {"nextSegmentId":0,"rootFormatContext":{"insertionMode":0,"selectedValue":null,"tagScope":0,"viewTransition":null},"progressiveChunkSize":12800,"resumableState":{"idPrefix":"","nextFormID":0,"streamingFormat":0,"bootstrapScripts":["/main.js"],"instructions":0,"hasBody":false,"hasHtml":false,"unknownResources":{"font":{}},"dnsResources":{},"connectResources":{"default":{},"anonymous":{},"credentials":{}},"imageResources":{},"styleResources":{},"scriptResources":{},"moduleUnknownResources":{},"moduleScriptResources":{}},"replayNodes":[],"replaySlots":-1}
resume output: <!DOCTYPE html><html><head><link rel="preload" as="script" fetchPriority="low" href="/main.js"/><title>T</title></head><body><h1>Static header</h1><p>request-time data</p><script src="/main.js" id="_R_" async=""></script></body></html>
```

- The prerender does not reject. The whole root is postponed: the static shell is empty, and `replaySlots: -1` tells
  the resume to render the whole document from scratch (`FizzServer:4864-4876`, `:6667-6681`, and
  `resumeRequest`, `FizzServer:737-770`: "We have a resume slot at the very root. This is effectively just a full
  rerender."). [ran] [source]
- The same happens when the abort comes before anything rendered (an already-aborted signal) or when a component aborts
  synchronously at the root: tests "should resolve with an empty prelude if passing an already aborted signal"
  (`ReactDOMFizzStaticNode-test.js:346`) and "will halt a prerender when aborting with an error during a render"
  (`ReactDOMFizzStatic-test.js:363`). [source]
- If `<html>`/`<body>` themselves sit inside a pending Suspense boundary, the static shell is also empty (test "can omit
  a preamble with an empty shell if no preamble is ready when prerendering finishes",
  `ReactDOMFizzStaticBrowser-test.js:1221`). [source]

## 3. The postponed state

### Shape, JSON round trip, props [ran]

```js
// e05-postponed-shape.js
const { React, ReactDOM, h, S, never, pre } = require('./h');
function Hole({ secret }) {
  return h('p', null, React.use(never), secret);
}
function Static({ secret }) {
  ReactDOM.preload('/font.woff2', { as: 'font' });
  return h('b', null, secret);
}
function Card({ i }) {
  return h(
    'section',
    null,
    h(Static, { secret: 'STATIC-PROP-' + i }),
    h(S, { fallback: 'loading ' + i }, h(Hole, { secret: 'HOLE-PROP-' + i })),
  );
}
const Page = ({ n }) =>
  h(
    'html',
    null,
    h(
      'body',
      null,
      h(
        'main',
        null,
        Array.from({ length: n }, (_, i) => h(Card, { key: 'card-' + i, i })),
      ),
    ),
  );
(async () => {
  const one = await pre(h(Page, { n: 1 }), { bootstrapScripts: ['/main.js'] });
  const json = JSON.stringify(one.postponed);
  console.log(JSON.stringify(one.postponed, null, 1).replace(/\n\s*/g, ' '));
  console.log('contains any prop value?', /PROP/.test(json));
  const strip = (o) =>
    Array.isArray(o)
      ? o.map(strip)
      : o && typeof o === 'object'
        ? Object.fromEntries(
            Object.entries(o)
              .filter(([, v]) => v !== undefined)
              .map(([k, v]) => [k, strip(v)]),
          )
        : o;
  console.log(
    'keys whose value is undefined:',
    Object.keys(one.postponed.resumableState).filter((k) => one.postponed.resumableState[k] === undefined),
  );
  console.log(
    'round trip deep-equal once undefined-valued keys are dropped?',
    require('util').isDeepStrictEqual(JSON.parse(json), strip(one.postponed)),
  );
  console.log(
    'top-level value types:',
    Object.entries(one.postponed)
      .map(([k, v]) => k + ':' + typeof v)
      .join(' '),
  );
  for (const n of [1, 10, 100, 1000]) {
    const r = await pre(h(Page, { n }));
    console.log(
      `n=${n} postponed boundaries -> postponed JSON ${JSON.stringify(r.postponed).length} bytes, prelude ${r.prelude.length} bytes`,
    );
  }
  setTimeout(() => process.exit(0), 50);
})();
```

```text
{ "nextSegmentId": 1, "rootFormatContext": { "insertionMode": 0, "selectedValue": null, "tagScope": 0, "viewTransition": null }, "progressiveChunkSize": 12800, "resumableState": { "idPrefix": "", "nextFormID": 0, "streamingFormat": 0, "instructions": 96, "hasBody": true, "hasHtml": true, "unknownResources": { "font": { "/font.woff2": [] } }, "dnsResources": {}, "connectResources": { "default": {}, "anonymous": {}, "credentials": {} }, "imageResources": {}, "styleResources": {}, "scriptResources": { "/main.js": null }, "moduleUnknownResources": {}, "moduleScriptResources": { "/main.js": null } }, "replayNodes": [ [ "Page", 0, [ [ "html", 0, [ [ "body", 0, [ [ "main", 0, [ [ "Card", "card-0", [ [ "section", 0, [ [ "Suspense", 1, [], 0, [ "Suspense Fallback", 1, [], null ], 0 ] ], null ] ], null ] ], null ] ], null ] ], null ] ], null ] ], "replaySlots": null }
contains any prop value? false
keys whose value is undefined: [ 'bootstrapScriptContent', 'bootstrapScripts', 'bootstrapModules' ]
round trip deep-equal once undefined-valued keys are dropped? true
top-level value types: nextSegmentId:number rootFormatContext:object progressiveChunkSize:number resumableState:object replayNodes:object replaySlots:object
n=1 postponed boundaries -> postponed JSON 714 bytes, prelude 311 bytes
n=10 postponed boundaries -> postponed JSON 1615 bytes, prelude 1175 bytes
n=100 postponed boundaries -> postponed JSON 10886 bytes, prelude 10079 bytes
n=1000 postponed boundaries -> postponed JSON 106287 bytes, prelude 101723 bytes
```

The type is `PostponedState` (`FizzServer:6641-6648`):

- `nextSegmentId`: first segment id the resume may allocate (see "When it is final" below).
- `rootFormatContext`: insertion mode, `<select>` value, tag scope and view-transition context at the root.
- `progressiveChunkSize`: copied from the prerender options.
- `resumableState` (type `ResumableState`, `FizzConfigDOM:263-311`): `idPrefix`, `nextFormID`, `streamingFormat`,
  bootstrap script config (kept only when the root was postponed), `instructions` (bit field of inline runtime
  functions already written into the static shell, `FizzConfigDOM:128-137`; `96` = completed-shell id + shell-time
  script), `hasBody`/`hasHtml`, and maps of every resource hint, stylesheet, script and image URL already emitted.
- `replayNodes`: a tree of `[name, keyOrIndex, children, slots]` for elements on the path to each hole, and
  `[name, key, children, slots, fallbackNode, boundarySegmentId]` for each postponed Suspense boundary
  (`FizzServer:211-238`).
- `replaySlots`: `null`, a segment id, a `{childIndex: segmentId}` map, or `-1` when the whole root must be rendered
  again.

- **Positions, not data:** element names are host tag names or component names from `getComponentNameFromType`
  (`displayName` or function `name`), keyed by the element `key` or child index (`FizzServer:3529-3536`). No props are
  stored (the test's prop values do not appear). User-supplied `key` values are stored (`"card-0"`). Elements without a
  hole below them are not stored at all. [ran] [source]
- **JSON:** the only difference after a round trip is that three keys whose value is `undefined` disappear, which React
  treats the same (`createRenderState` checks `!== undefined`, `FizzConfigDOM:385-430`). React's tests also store it
  with `JSON.stringify` and resume from `JSON.parse` (`ReactDOMFizzStaticBrowser-test.js:604`). A state written to a
  file by one process resumed in another (E25, section 11). [ran] [source]
- **Size** is driven by the number of postponed boundaries and the depth of the path to each, plus one entry per
  resource URL hinted during the prerender and, when the root is postponed, the bootstrap script config. In the test it
  grew linearly, about 100 bytes per boundary at depth 6. [ran] [source]
- **When it is `null`:** when the prerender finished with no halted task (E02 A), when the only unfinished boundaries
  errored and were switched to client rendering (E12), or when the abort reason was `browser()` (E15).
  `getPostponedState` returns `null` exactly when no root node and no root slot was recorded (`FizzServer:6651-6660`).
  The react.dev page: "Otherwise `null` indicating that the `prelude` contains all the content and no resume is
  necessary." [ran] [source] [docs]
- **What React promises:** react.dev calls it "a JSON-serializeable, opaque object". The pages read say nothing about
  compatibility across React versions. React's source carries no version field in it. Its shape has changed between
  minor versions: `rootFormatContext` (`FormatContext`) gained `viewTransition` between `v19.1.0` and `v19.2.0`
  (`FizzConfigDOM` at both tags). [docs] [source]

### When it is final [ran] [source]

`getPostponedState` takes a snapshot of `nextSegmentId` when the prerender finishes, but the static shell is produced
only when it is read, and producing it can allocate more segment ids (it "outlines" large finished boundaries). React
corrects `nextSegmentId` on the same object after the static shell is written (`FizzServer:6321-6335`):

> TODO: Could be too late if the postponed state was already serialized by API consumers. Accessing postponed state
> before the prelude has flushed should be forbidden in the API.

The fix landed as commit `b1786c319e` "[Fizz] Finalize postponed nextSegmentId after the prelude flush (#36779)",
which is in 19.3.1. [git]

```js
// e06-serialize-timing.js
const { React, h, S, never, Static, text, resume } = require('./h');
const { JSDOM } = require('module').createRequire('/path/to/react_on_rails/package.json')('jsdom');
let prerendering = true;
const Big = ({ c }) => h('div', null, c.repeat(800));
function Hole() {
  if (prerendering) React.use(never);
  return h(S, { fallback: 'loading C' }, h(Big, { c: 'b' }));
}
const App = () =>
  h(
    'div',
    null,
    h(S, { fallback: 'loading A' }, h(Big, { c: 'a' })),
    h(S, { fallback: 'loading B' }, h(Hole)),
  );
async function run(serializeBeforeReading) {
  prerendering = true;
  const ac = new AbortController();
  const p = Static.prerenderToNodeStream(h(App), {
    signal: ac.signal,
    progressiveChunkSize: 100,
    onError() {},
  });
  setTimeout(() => ac.abort(), 20);
  const r = await p;
  let json = serializeBeforeReading ? JSON.stringify(r.postponed) : null;
  const shell = await text(r.prelude);
  json ??= JSON.stringify(r.postponed);
  prerendering = false;
  const { out } = await resume(h(App), JSON.parse(json));
  const ids = [...(shell + out).matchAll(/ id="([BS]:\d+)"/g)].map((m) => m[1]);
  console.log(
    serializeBeforeReading
      ? 'JSON.stringify BEFORE reading prelude:'
      : 'JSON.stringify AFTER reading prelude: ',
    'nextSegmentId',
    JSON.parse(json).nextSegmentId,
    '| ids in shell+resume',
    ids.join(' '),
    '| duplicates:',
    ids.filter((x, i) => ids.indexOf(x) !== i).join(' ') || 'none',
  );
  const dom = new JSDOM(shell + out, { runScripts: 'dangerously', pretendToBeVisual: true });
  await new Promise((r) => setTimeout(r, 1000)); // let $RC run in jsdom
  const visible = dom.window.document.body.firstChild.textContent.replace(/(.)\1{799}/g, '<800×$1>');
  console.log('   visible content of the page in jsdom after the scripts ran:', visible);
}
(async () => {
  await run(true);
  await run(false);
  setTimeout(() => process.exit(0), 50);
})();
```

```text
JSON.stringify BEFORE reading prelude: nextSegmentId 1 | ids in shell+resume B:1 B:0 S:1 S:0 B:1 S:1 | duplicates: B:1 S:1
   visible content of the page in jsdom after the scripts ran: <800×a>loading C
JSON.stringify AFTER reading prelude:  nextSegmentId 2 | ids in shell+resume B:1 B:0 S:1 S:0 B:2 S:2 | duplicates: none
   visible content of the page in jsdom after the scripts ran: <800×a><800×b>
```

Note: React's own test "can resume render of a prerender" calls `JSON.stringify(prerendered.postponed)` before reading
the prelude (`ReactDOMFizzStaticBrowser-test.js:651-653`); it passes because nothing is outlined there.

A related source comment: a prelude that is neither read nor cancelled keeps the render request reachable for as long
as the caller's `AbortSignal` lives (`FizzServer:6526-6539`). [source]

## 4. Resuming

### What must be passed [docs] [source] [ran]

- **The element:** react.dev: "`reactNode`: The React node you called `prerender` with." The resume does not compare
  elements or props; it re-walks the tree and matches each element on the recorded path by name and key/index
  (`replayElement`, `FizzServer:3245-3365`). [docs] [source]
- **Props:** may differ. Ancestors of a hole receive the new props; finished parts keep what the prerender produced
  (sections 6 and 9 show the effects). [ran]
- **The tree:** a different component name, a different key, or a missing Suspense boundary on a recorded path raises
  an error inside the resume and that boundary is switched to client rendering (`$RX`). Elements on no recorded path are
  skipped without any check, so changes there are invisible ("We didn't find any matching nodes. We assume that this
  element was already rendered in the prelude and skip it.", `FizzServer:3363-3364`). [ran] [source]

```js
// e08-tree-mismatch.js
const { React, h, S, never, pre, resume, clone } = require('./h');
let mode = 'prerender';
function Hole() {
  if (mode === 'prerender') React.use(never);
  return h('b', null, 'hole');
}
function Layout({ children }) {
  return h('main', null, children);
}
function Other({ children }) {
  return h('main', null, children);
}
function App() {
  const Wrapper = mode === 'rename-wrapper' ? Other : Layout;
  const key = mode === 'change-key' ? 'k2' : 'k1';
  return h(
    'html',
    null,
    h(
      'body',
      null,
      h('h1', null, mode === 'change-static-text' ? 'header CHANGED' : 'header'),
      h(Wrapper, { key }, mode === 'drop-boundary' ? h(Hole) : h(S, { fallback: 'loading' }, h(Hole))),
    ),
  );
}
(async () => {
  const r = await pre(h(App));
  for (mode of ['same-tree', 'change-static-text', 'rename-wrapper', 'change-key', 'drop-boundary']) {
    try {
      const { out, errors } = await resume(h(App), clone(r.postponed));
      console.log(`\n[${mode}] onError:`, errors);
      console.log(
        '  instructions:',
        [...out.matchAll(/\$R[A-Z]\("[^)]*\)/g)].map((m) => m[0].slice(0, 60)).join(' ') || 'none',
        '| has <b>hole</b>:',
        out.includes('<b>hole</b>'),
        '| has "CHANGED":',
        out.includes('CHANGED'),
      );
    } catch (e) {
      console.log(`\n[${mode}] resume rejected / onShellError:`, e.message);
    }
  }
  setTimeout(() => process.exit(0), 50);
})();
```

```text
[same-tree] onError: []
  instructions: $RC("B:0","S:0") | has <b>hole</b>: true | has "CHANGED": false

[change-static-text] onError: []
  instructions: $RC("B:0","S:0") | has <b>hole</b>: true | has "CHANGED": false

[rename-wrapper] onError: [
  "Expected the resume to render <Layout> in this slot but instead it rendered <Other>. The tree doesn't match so React will fallback to client rendering."
]
  instructions: $RX("B:0") | has <b>hole</b>: false | has "CHANGED": false

[change-key] onError: [
  "Couldn't find all resumable slots by key/index during replaying. The tree doesn't match so React will fallback to client rendering."
]
  instructions: $RX("B:0") | has <b>hole</b>: false | has "CHANGED": false

[drop-boundary] onError: [
  "Expected the resume to render <Suspense> in this slot but instead it rendered <Hole>. The tree doesn't match so React will fallback to client rendering."
]
  instructions: $RX("B:0") | has <b>hole</b>: false | has "CHANGED": false
```

The name check compares only names ("Let's double check that the component name matches as a precaution",
`FizzServer:3264-3272`), so two different components with the same name are not told apart. [source]

### What the resume output contains and how it relates to the static shell [ran]

```js
// e03-resume-output.js
const { React, h, S, never, pre, resume, clone, Server } = require('./h');
const { Writable } = require('stream');
const later = (v, ms) => new Promise((r) => setTimeout(() => r(v), ms));
function Slow({ p }) {
  return h('p', null, React.use(p));
}
const Doc = ({ p }) =>
  h(
    'html',
    null,
    h('head', null, h('title', null, 'T')),
    h(
      'body',
      null,
      h('h1', null, 'Static header'),
      h(S, { fallback: h('i', null, 'loading slow') }, h(Slow, { p })),
    ),
  );
function live(el) {
  // ordinary streaming SSR, for comparison
  return new Promise((resolve) => {
    let out = '';
    const w = new Writable({
      write(c, _e, cb) {
        out += c;
        cb();
      },
    });
    w.on('finish', () => resolve(out));
    const s = Server.renderToPipeableStream(el, {
      onShellReady() {
        s.pipe(w);
      },
    });
  });
}
(async () => {
  const { prelude, postponed } = await pre(h(Doc, { p: never }));
  const { out } = await resume(h(Doc, { p: later('request-time data', 10) }), clone(postponed));
  console.log('STATIC SHELL:\n' + prelude + '\n\nRESUME STREAM:\n' + out);
  console.log('\nresume repeats the <h1>?', out.includes('Static header'));
  const l = await live(h(Doc, { p: later('request-time data', 10) }));
  console.log('\nrenderToPipeableStream:\n' + l);
  console.log('\nshell + resume === live?', prelude + out === l);
  console.log(
    'shell without its trailing </body></html> + resume === live?',
    prelude.replace(/<\/body><\/html>$/, '') + out === l,
  );
  setTimeout(() => process.exit(0), 50);
})();
```

```text
STATIC SHELL:
<!DOCTYPE html><html><head><title>T</title></head><body><h1>Static header</h1><!--$?--><template id="B:0"></template><i>loading slow</i><!--/$--><script id="_R_">requestAnimationFrame(function(){$RT=performance.now()});</script></body></html>

RESUME STREAM:
<div hidden id="S:0"><p>request-time data</p></div><script>$RB=[];$RV=function(a){…};
$RC=function(a,b){…};$RC("B:0","S:0")</script></body></html>

resume repeats the <h1>? false

renderToPipeableStream:
<!DOCTYPE html><html><head><title>T</title></head><body><h1>Static header</h1><!--$?--><template id="B:0"></template><i>loading slow</i><!--/$--><script id="_R_">requestAnimationFrame(function(){$RT=performance.now()});</script><div hidden id="S:0"><p>request-time data</p></div><script>$RB=[];$RV=function(a){…};
$RC=function(a,b){…};$RC("B:0","S:0")</script></body></html>

shell + resume === live? false
shell without its trailing </body></html> + resume === live? true
```

- The resume output does not repeat the static shell. It contains only the hidden segments for the holes, the inline
  runtime calls that move them into place, and a final `</body></html>`. [ran]
- **Ordering:** the resume output refers to elements in the static shell (`B:0`, `P:n` templates) and relies on runtime
  functions the static shell may already have defined: the postponed state's `instructions` bit field records which
  ones, and the resume does not write those again (E09 below; E16 in section 10 shows a resume that calls `$RC` without
  defining it because the earlier static shell did). It is written after the complete static shell. [ran] [source]
- When the whole root was postponed (empty static shell), the resume output is a full document (E04). [ran]
- The resume streams each boundary as it completes, like `renderToPipeableStream`; its own "shell" is ready almost at
  once because nothing in the static shell is rendered again (E20 below). [ran]

### Options and readiness callbacks [ran]

```js
// e20-resume-timing.js
const { React, h, S, never, pre, Server, clone } = require('./h');
const { Writable } = require('stream');
const later = (v, ms) => new Promise((r) => setTimeout(() => r(v), ms));
function Hole({ p }) {
  return h('b', null, React.use(p));
}
const App = ({ p1, p2 }) =>
  h(
    'html',
    null,
    h(
      'body',
      null,
      h('h1', null, 'static'),
      h(S, { fallback: 'l1' }, h(Hole, { p: p1 })),
      h(S, { fallback: 'l2' }, h(Hole, { p: p2 })),
    ),
  );
(async () => {
  const { postponed } = await pre(h(App, { p1: never, p2: never }));
  const t0 = Date.now(),
    t = () => String(Date.now() - t0).padStart(4) + 'ms';
  const w = new Writable({
    write(c, _e, cb) {
      console.log(t(), 'chunk:', String(c).replace(/<script>[\s\S]*?<\/script>/g, '<script/>'));
      cb();
    },
  });
  w.on('finish', () => {
    console.log(t(), 'destination finished');
    process.exit(0);
  });
  const s = Server.resumeToPipeableStream(
    h(App, { p1: later('first', 300), p2: later('second', 600) }),
    clone(postponed),
    {
      onShellReady() {
        console.log(t(), 'onShellReady');
        s.pipe(w);
      },
      onAllReady() {
        console.log(t(), 'onAllReady');
      },
    },
  );
})();
```

```text
   1ms onShellReady
 304ms chunk: <div hidden id="S:0"><b>first</b></div><script/>
 601ms onAllReady
 602ms chunk: <div hidden id="S:1"><b>second</b></div><script/>
 602ms chunk: </body></html>
 604ms destination finished
```

Options are listed in section 1. `onError` and `onBrowserBailout` behave as in `renderToPipeableStream` (section 8).
`onShellError` fires only when the root itself was postponed (section 8, E14).

### Which options belong to the first render and which to the resume [ran] [docs] [source]

react.dev, resume caveats: "`resume` does not accept options for `bootstrapScripts`, `bootstrapScriptContent`, or
`bootstrapModules`. Instead, you need to pass these options to the `prerender` call that generates the
`postponedState`." "`resume` does not accept `identifierPrefix` since the prefix needs to be the same in both
`prerender` and `resume`." "Since `nonce` cannot be provided to prerender, you should only provide `nonce` to `resume`
if you're not providing scripts to prerender." [docs]

```js
// e11-bootstrap-nonce.js
const { React, h, S, never, pre, resume, clone } = require('./h');
let ready = false;
function Hole() {
  if (!ready) React.use(never);
  return h('b', null, 'hole');
}
const inBoundary = () =>
  h('html', null, h('body', null, h('h1', null, 'static'), h(S, { fallback: 'loading' }, h(Hole))));
const noBoundary = () => h('html', null, h('body', null, h('h1', null, 'static'), h(Hole)));
const scripts = (html) => [...html.matchAll(/<script[^>]*>/g)].map((m) => m[0]).join(' ') || '(none)';
const boot = { bootstrapScripts: ['/main.js'], bootstrapScriptContent: 'window.BOOT=1' };
(async () => {
  for (const [name, App] of [
    ['hole inside a Suspense boundary', inBoundary],
    ['hole outside any Suspense boundary', noBoundary],
  ]) {
    ready = false;
    const r = await pre(h(App), { ...boot, nonce: 'PRE-NONCE' }); // nonce on prerender: see the last line of output
    ready = true;
    const { out } = await resume(h(App), clone(r.postponed), {
      nonce: 'N0NCE',
      bootstrapScripts: ['/ignored.js'],
    });
    console.log(
      `\n[${name}]\n  static shell <script> tags: ${scripts(r.prelude)}\n  resume <script> tags:       ${scripts(out)}`,
    );
    console.log(
      '  BOOT content in shell:',
      r.prelude.includes('window.BOOT=1'),
      '| in resume:',
      out.includes('window.BOOT=1'),
      '| /ignored.js anywhere:',
      (r.prelude + out).includes('ignored'),
      '| PRE-NONCE anywhere:',
      (r.prelude + out).includes('PRE-NONCE'),
    );
  }
  setTimeout(() => process.exit(0), 50);
})();
```

```text
[hole inside a Suspense boundary]
  static shell <script> tags: <script> <script id="_R_"> <script src="/main.js" async="">
  resume <script> tags:       <script nonce="N0NCE">
  BOOT content in shell: true | in resume: false | /ignored.js anywhere: false | PRE-NONCE anywhere: false

[hole outside any Suspense boundary]
  static shell <script> tags: (none)
  resume <script> tags:       <script nonce="N0NCE" id="_R_"> <script src="/main.js" nonce="N0NCE" async="">
  BOOT content in shell: false | in resume: true | /ignored.js anywhere: false | PRE-NONCE anywhere: false
```

- Bootstrap scripts go into the static shell when the static shell is non-empty; React then clears them from the
  postponed state (`completeResumableState`, `FizzConfigDOM:754-759`). When the root is postponed they stay in the
  postponed state and the resume emits them, with the resume's `nonce` (`resetResumableState`, `FizzConfigDOM:732-752`).
  Bootstrap options passed to the resume are ignored. `nonce` passed to the prerender appears nowhere. [ran] [source]
- `resumeRenderState` builds the resume's render state with `undefined` for the external runtime, `importMap`,
  `onHeaders` and `maxHeadersLength` (`FizzConfigDOM:674-686`). E24 shows the consequence for `importMap`:
  [source] [ran]

```js
// e24-importmap-root-postponed.js
const { React, h, S, never, pre, resume, clone } = require('./h');
let ready = false;
function Hole() {
  if (!ready) React.use(never);
  return h('b', null, 'hole');
}
const opts = { importMap: { imports: { lib: '/lib.js' } }, bootstrapModules: ['/main.mjs'] };
const variants = {
  'hole inside a boundary': () => h('html', null, h('body', null, h(S, { fallback: 'l' }, h(Hole)))),
  'hole outside any boundary (root postponed)': () => h('html', null, h('body', null, h(Hole))),
};
(async () => {
  for (const [name, App] of Object.entries(variants)) {
    ready = false;
    const r = await pre(h(App), opts);
    ready = true;
    const { out } = await resume(h(App), clone(r.postponed));
    const all = r.prelude + out;
    console.log(
      `[${name}] importmap emitted: ${all.includes('type="importmap"')} | module script emitted: ${all.includes('/main.mjs')}`,
    );
  }
  setTimeout(() => process.exit(0), 50);
})();
```

```text
[hole inside a boundary] importmap emitted: true | module script emitted: true
[hole outside any boundary (root postponed)] importmap emitted: false | module script emitted: true
```

The same gap for `unstable_externalRuntimeSrc` was fixed on `main` after 19.3.1 by PR #38059 "[Fizz] Preserve the
external runtime configuration when resuming" (merged 2026-10-30); the option has no effect in the stable build anyway.
[git]

### `useId` and `identifierPrefix` [ran] [source]

```js
// e10-useid.js
const { React, h, S, never, pre, resume, clone, Server } = require('./h');
let ready = false;
function Field({ label }) {
  const id = React.useId();
  return h('label', { htmlFor: id }, label, h('input', { id }));
}
function Hole() {
  if (!ready) React.use(never);
  return h('div', null, h(Field, { label: 'in hole' }), h(Field, { label: 'in hole 2' }));
}
const App = () =>
  h(
    'html',
    null,
    h(
      'body',
      null,
      h(Field, { label: 'static' }),
      h(S, { fallback: 'loading' }, h(Field, { label: 'static in boundary' }), h(Hole)),
      h(Field, { label: 'static after' }),
    ),
  );
const ids = (html) =>
  [...html.matchAll(/<input id="([^"]*)"/g)]
    .map((m) => m[1])
    .sort()
    .join(' ');
(async () => {
  const r = await pre(h(App), { identifierPrefix: 'p1-' });
  console.log('postponed.resumableState.idPrefix =', JSON.stringify(r.postponed.resumableState.idPrefix));
  ready = true;
  const { out } = await resume(h(App), clone(r.postponed), { identifierPrefix: 'IGNORED-' });
  const a = ids(r.prelude + out),
    b = ids(Server.renderToString(h(App), { identifierPrefix: 'p1-' }));
  console.log('useId values (sorted), static shell + resume:', a);
  console.log('useId values (sorted), renderToString       :', b, '| equal:', a === b);
  setTimeout(() => process.exit(0), 50);
})();
```

```text
postponed.resumableState.idPrefix = "p1-"
useId values (sorted), static shell + resume: _p1-R_1_ _p1-R_1a_ _p1-R_3_ _p1-R_6_ _p1-R_q_
useId values (sorted), renderToString       : _p1-R_1_ _p1-R_1a_ _p1-R_3_ _p1-R_6_ _p1-R_q_ | equal: true
```

`identifierPrefix` is stored in the postponed state and the resume uses it (`makeId`, `FizzConfigDOM:1155-1173`); an
`identifierPrefix` passed to the resume is ignored. E18 (section 9) shows `useId` values hydrating without mismatch.

## 5. Reuse

```js
// e09-reuse.js
const { React, h, S, never, pre, resume } = require('./h');
const later = (v, ms) => new Promise((r) => setTimeout(() => r(v), ms));
function Hole({ p }) {
  return h('b', null, React.use(p));
}
const App = ({ p }) =>
  h('html', null, h('body', null, h('h1', null, 'static'), h(S, { fallback: 'loading' }, h(Hole, { p }))));
const summary = (out) =>
  (out.match(/<b>[^<]*<\/b>/g) || ['(no <b>)']).join('') +
  ' | $RC defined: ' +
  out.includes('$RC=function') +
  ' | $RC called: ' +
  /\$RC\("/.test(out);
(async () => {
  const { postponed } = await pre(h(App, { p: never }));
  const json = JSON.stringify(postponed);
  // 1) same in-memory object resumed twice, one after the other
  const a1 = await resume(h(App, { p: later('user A', 5) }), postponed);
  console.log('same object, 1st resume:', summary(a1.out));
  console.log('postponed state changed by the resume?', JSON.stringify(postponed) !== json);
  console.log(
    '  replayNodes after:',
    JSON.stringify(postponed.replayNodes),
    '| instructions',
    JSON.parse(json).resumableState.instructions,
    '->',
    postponed.resumableState.instructions,
  );
  const a2 = await resume(h(App, { p: later('user B', 5) }), postponed);
  console.log('same object, 2nd resume:', summary(a2.out), '| raw:', JSON.stringify(a2.out));
  // 2) a fresh JSON.parse copy per request, three requests at the same time
  const outs = await Promise.all(
    ['user C', 'user D', 'user E'].map((u, i) =>
      resume(h(App, { p: later(u, 30 - i * 10) }), JSON.parse(json)),
    ),
  );
  outs.forEach((o, i) => console.log('concurrent copy', i, summary(o.out)));
  setTimeout(() => process.exit(0), 50);
})();
```

```text
same object, 1st resume: <b>user A</b> | $RC defined: true | $RC called: true
postponed state changed by the resume? true
  replayNodes after: [] | instructions 96 -> 98
same object, 2nd resume: (no <b>) | $RC defined: false | $RC called: false | raw: "</body></html>"
concurrent copy 0 <b>user C</b> | $RC defined: true | $RC called: true
concurrent copy 1 <b>user D</b> | $RC defined: true | $RC called: true
concurrent copy 2 <b>user E</b> | $RC defined: true | $RC called: true
```

- **`resume` mutates the postponed state.** `resumeRequest` uses `postponedState.resumableState` itself as the new
  request's state (`FizzServer:722-723`), and React writes into it while rendering (here `instructions` 96 → 98: the
  `$RC` function is now marked as sent). `replayElement` removes each matched node from `replayNodes` with
  `replayNodes.splice(i, 1)` (`FizzServer:3360`). A second resume of the same object finds no nodes and no work and
  writes only `</body></html>`. [ran] [source]
- **One stored postponed state can be resumed many times, concurrently,** when each resume gets its own deserialized
  copy. [ran]
- React's docs and tests do not state either rule; the tests always pass `JSON.parse(...)` of a stored string. [source]

## 6. Re-execution

react.dev: "`resume` re-renders from the root until it finds a component that was not fully pre-rendered. Only fully
prerendered Components (the Component and its children finished prerendering) are skipped entirely." [docs]

```js
// e07-reexecution.js
const { React, h, S, never, pre, resume, clone } = require('./h');
let calls = [];
const log = (name, props) => calls.push(name + (props.v ? '(' + props.v + ')' : ''));
function App(p) {
  log('App', p);
  return h('html', null, h('body', null, h(Layout, p)));
}
function Layout(p) {
  log('Layout', p);
  return h('main', null, h(Header, p), h(S, { fallback: 'loading' }, h(Box, p)));
}
function Header(p) {
  log('Header', p);
  return h('h1', null, 'header v=' + p.v);
}
function Box(p) {
  log('Box', p);
  return h('div', null, h(Sibling, p), h(Hole, p));
}
function Sibling(p) {
  log('Sibling', p);
  return h('span', null, 'sibling v=' + p.v);
}
function Hole(p) {
  log('Hole', p);
  if (p.data === null) React.use(never);
  return h('b', null, 'hole v=' + p.v + ' data=' + p.data);
}
(async () => {
  const r = await pre(h(App, { v: 'prerender', data: null }));
  console.log('prerender calls:', calls.join(' '));
  console.log('static shell:', r.prelude);
  console.log('postponed.replayNodes:', JSON.stringify(r.postponed.replayNodes));
  calls = [];
  const { out } = await resume(h(App, { v: 'resume', data: 'request-time' }), clone(r.postponed));
  console.log('\nresume calls:', calls.join(' '));
  console.log('resume stream (scripts cut):', out.replace(/<script>.*?<\/script>/gs, '<script>…</script>'));
  console.log(
    'instructions called by those scripts:',
    [...out.matchAll(/\$R[A-Z]\("[^)]*\)/g)].map((m) => m[0]).join(' '),
  );
  setTimeout(() => process.exit(0), 50);
})();
```

```text
prerender calls: App(prerender) Layout(prerender) Header(prerender) Box(prerender) Sibling(prerender) Hole(prerender)
static shell: <!DOCTYPE html><html><head></head><body><main><h1>header v=prerender</h1><!--$?--><template id="B:0"></template>loading<!--/$--></main><script id="_R_">requestAnimationFrame(function(){$RT=performance.now()});</script><div hidden id="S:0"><div><span>sibling v=prerender</span><template id="P:1"></template></div></div></body></html>
postponed.replayNodes: [["App",0,[["html",0,[["body",0,[["Layout",0,[["main",0,[["Suspense",1,[["Box",0,[["div",0,[],{"1":1}]],null]],null,["Suspense Fallback",1,[],null],0]],null]],null]],null]],null]],null]]

resume calls: App(resume) Layout(resume) Box(resume) Hole(resume)
resume stream (scripts cut): <div hidden id="S:1"><b>hole v=resume data=request-time</b></div><script>…</script><script>…</script></body></html>
instructions called by those scripts: $RS("S:1","P:1") $RC("B:0","S:0")
```

- Every component on the path from the root to a hole runs again, with the props given to `resume` (`App`, `Layout`,
  `Box`). Components that finished and are not on such a path do not run (`Header`, and `Sibling` even though it is
  inside the postponed boundary). The hole renders normally (`Hole`). [ran]
- Because ancestors run again, hooks in them run again on the server (state starts fresh; `useId` matches, section 4).
  Their output is discarded except where it leads to a hole: replay renders the element without emitting HTML until a
  recorded slot is reached (`resumeNode`, `FizzServer:3203-3243`). [source]
- The result mixes render times: `header v=prerender`, `sibling v=prerender`, `hole v=resume`. [ran]

### How request-time data reached the resumed parts [ran]

```js
// e21-request-data-paths.js
const { React, h, S, never, pre, resume, clone } = require('./h');
const { AsyncLocalStorage } = require('async_hooks');
const als = new AsyncLocalStorage();
const Ctx = React.createContext('default');
function Hole({ user }) {
  if (user === null) React.use(never);
  return h('b', null, `prop=${user} context=${React.useContext(Ctx)} als=${als.getStore()?.requestId}`);
}
const App = ({ user, theme }) =>
  h(
    Ctx.Provider,
    { value: theme },
    h(
      'html',
      null,
      h(
        'body',
        null,
        h('h1', null, 'static, theme=' + theme),
        h(S, { fallback: 'loading' }, h(Hole, { user })),
      ),
    ),
  );
(async () => {
  const r = await pre(h(App, { user: null, theme: 'theme at prerender' }));
  console.log('static shell <h1>:', r.prelude.match(/<h1>.*?<\/h1>/)[0]);
  const { out } = await als.run({ requestId: 'req-42' }, () =>
    resume(h(App, { user: 'alice', theme: 'theme at request' }), clone(r.postponed)),
  );
  console.log('resumed hole:', out.match(/<b>.*?<\/b>/)[0]);
  // Same, but the hole suspends during the resume on a promise created outside the AsyncLocalStorage scope.
  function Late({ p }) {
    return h('i', null, React.use(p) + ' als=' + als.getStore()?.requestId);
  }
  const App2 = ({ p }) => h('div', null, h(S, { fallback: 'l' }, h(Late, { p })));
  const r2 = await pre(h(App2, { p: never }));
  const p = new Promise((res) => setTimeout(() => res('late data'), 30));
  const o2 = await als.run({ requestId: 'req-43' }, () => resume(h(App2, { p }), clone(r2.postponed)));
  console.log('hole that suspended during the resume:', o2.out.match(/<i>.*?<\/i>/)[0]);
  setTimeout(() => process.exit(0), 50);
})();
```

```text
static shell <h1>: <h1>static, theme=theme at prerender</h1>
resumed hole: <b>prop=alice context=theme at request als=req-42</b>
hole that suspended during the resume: <i>late data als=req-43</i>
```

## 7. Marking a part as request-time

- **No postpone API exists in 19.3.1.** `grep -rln "unstable_postpone\|enablePostpone\|REACT_POSTPONE"` over
  `packages/{react,react-dom,react-dom-bindings,react-server,shared}` at `v19.3.1` finds no file, and no installed
  entry point exports one: [source] [ran]

```js
// e26-no-postpone.js
const { req } = require('./h');
for (const e of ['react', 'react-dom', 'react-dom/static', 'react-dom/server']) {
  const keys = Object.keys(req(e));
  console.log(
    e.padEnd(17),
    'postpone-like exports:',
    JSON.stringify(keys.filter((k) => /postpone/i.test(k))),
    '| unstable_*:',
    JSON.stringify(keys.filter((k) => k.startsWith('unstable_'))),
  );
}
```

```text
react             postpone-like exports: [] | unstable_*: ["unstable_useCacheRefresh"]
react-dom         postpone-like exports: [] | unstable_*: ["unstable_batchedUpdates"]
react-dom/static  postpone-like exports: [] | unstable_*: []
react-dom/server  postpone-like exports: [] | unstable_*: []
```

- **History:** `React.unstable_postpone` was added in 2023 (`ac1a16c67e` "Add Postpone API (#27238)") behind
  `enablePostpone`, which was `__EXPERIMENTAL__` (experimental builds only) at `v19.0.0`, `v19.1.0` and `v19.2.0`
  (`packages/shared/ReactFeatureFlags.js` at those tags). Commit `c308cb5905` "Disable enablePostpone flag in
  experimental (#31042)" (2025-11-04) explains: "The conclusion after this experiment is that try/catch around these
  are too likely to block these signals and consider them error. … The 'prerender' for SSR that's supporting 'Partial
  Prerendering' is still there. This just disables the `React.postpone()` API for creating the holes." Commit
  `dd048c3b2d` "Clean up enablePostpone Experiment (#35048)" (2025-11-05) deleted it: "We're not shipping this and
  it's a lot of code to maintain". [git]
- **The only way a hole is created is the abort.** `trackPostpone` has exactly two call sites, both in
  `finishAbortedTask` (`FizzServer:4875` for a task with no boundary, which postpones the root; `FizzServer:4941` for a
  task inside a boundary), and both require `request.trackedPostpones !== null` (a prerender or `resumeAndPrerender`)
  and an abort reason that is not a `browser()` value. The `defer` Suspense prop that also renders fallbacks first is
  experimental only (`enableCPUSuspense = __EXPERIMENTAL__`, `ReactFeatureFlags.js:125`). [source]
- **So "request-time" means "still pending when `signal` aborts":** anything suspended on a promise that has not
  settled, or whose re-render has not finished, when `abort()` runs. The react.dev `resume` example aborts in a
  `setTimeout` with no delay right after starting `prerender`, with the comments "We're immediately aborting in a
  macrotask. Any data fetching that's not available synchronously, or in a microtask, will not have finished."
  [source] [docs]

### `browser()` is a different thing [ran] [docs]

`browser(reason?)` from `react-dom`, used as `use(browser())`, marks a component as browser-only: "During server
rendering, `use(browser())` stops rendering the component and leaves the closest `<Suspense>` boundary's fallback in its
place." A `browser()` value can also be the abort reason. [docs]

```js
// e15-browser-in-prerender.js
const { React, ReactDOM, h, S, never, pre } = require('./h');
function BrowserOnly() {
  React.use(ReactDOM.browser('needs window'));
  return h('i', null, 'never on server');
}
function Hole() {
  React.use(never);
}
const App = () =>
  h('div', null, h(S, { fallback: 'fb-browser' }, h(BrowserOnly)), h(S, { fallback: 'fb-hole' }, h(Hole)));
(async () => {
  for (const [name, reason] of [
    ['abort with Error', new Error('prerender aborted')],
    ['abort with browser()', ReactDOM.browser('timeout')],
  ]) {
    const bailouts = [];
    const r = await pre(h(App), { reason, onBrowserBailout: (e) => bailouts.push(String(e.cause)) });
    console.log(
      `[${name}] postponed is null: ${r.postponed === null} | onError: ${JSON.stringify(r.errors)} | onBrowserBailout causes: ${JSON.stringify(bailouts)}`,
    );
    console.log('   static shell:', r.prelude.replace(/<script.*?<\/script>/gs, ''));
  }
  setTimeout(() => process.exit(0), 50);
})();
```

```text
[abort with Error] postponed is null: false | onError: ["prerender aborted"] | onBrowserBailout causes: ["needs window"]
   static shell: <div><!--$!--><template data-dgst=""></template>fb-browser<!--/$--><!--$?--><template id="B:0"></template>fb-hole<!--/$--></div>
[abort with browser()] postponed is null: true | onError: [] | onBrowserBailout causes: ["needs window","timeout"]
   static shell: <div><!--$!--><template data-dgst=""></template>fb-browser<!--/$--><!--$!--><template data-dgst=""></template>fb-hole<!--/$--></div>
```

A `use(browser())` boundary is written as client-render (`<!--$!-->`, empty digest) in the static shell and is not part
of the postponed state. Aborting a prerender with a `browser()` reason makes every pending boundary client-render
instead of postponing it, and `postponed` is `null`. [ran]

## 8. Errors

### During `prerender` [ran]

```js
// e12-prerender-errors.js
const { React, h, S, never, pre } = require('./h');
function Boom() {
  throw new Error('boom');
}
function Hole() {
  React.use(never);
}
const cases = {
  'error inside a boundary': h(
    'div',
    null,
    h(S, { fallback: 'fb1' }, h(Boom)),
    h(S, { fallback: 'fb2' }, h(Hole)),
  ),
  'error inside a boundary, nothing else pending': h('div', null, h(S, { fallback: 'fb1' }, h(Boom))),
  'error outside any boundary': h('div', null, h(Boom), h(S, { fallback: 'fb2' }, h(Hole))),
  'error inside a fallback': h('div', null, h(S, { fallback: h(Boom) }, h(Hole))),
};
(async () => {
  for (const [name, el] of Object.entries(cases)) {
    try {
      const r = await pre(el, {
        onError: (e) => {
          console.log(`  [${name}] onError:`, e.message);
          return 'digest-123';
        },
      });
      console.log(
        `[${name}] resolved. postponed is null: ${r.postponed === null}\n  prelude: ${r.prelude.replace(/<script>.*?<\/script>/gs, '')}`,
      );
    } catch (e) {
      console.log(`[${name}] REJECTED with: ${e.message}`);
    }
  }
  setTimeout(() => process.exit(0), 50);
})();
```

```text
  [error inside a boundary] onError: boom
  [error inside a boundary] onError: prerender aborted
[error inside a boundary] resolved. postponed is null: false
  prelude: <div><!--$!--><template data-dgst="digest-123"></template>fb1<!--/$--><!--$?--><template id="B:0"></template>fb2<!--/$--></div>
  [error inside a boundary, nothing else pending] onError: boom
[error inside a boundary, nothing else pending] resolved. postponed is null: true
  prelude: <div><!--$!--><template data-dgst="digest-123"></template>fb1<!--/$--></div>
  [error outside any boundary] onError: boom
[error outside any boundary] REJECTED with: boom
  [error inside a fallback] onError: boom
[error inside a fallback] REJECTED with: boom
```

- Inside a boundary: the boundary is written into the static shell as client-render with the digest `onError`
  returned; it is not postponed. In development builds the template also carries `data-msg`, `data-stck` and
  `data-cstck` (message and stacks). [ran]
- Outside every boundary, or inside a fallback (fallbacks are rendered during every prerender, section 2): the Promise
  rejects. React's tests "should reject the promise when an error is thrown at the root" and "... inside a fallback"
  (`ReactDOMFizzStaticNode-test.js:164`, `:185`) say the same. [ran] [source]

### During a resume, and aborting a resume [ran]

```js
// e13-resume-errors.js
const { React, ReactDOM, h, S, never, pre, resume, clone } = require('./h');
let mode = 'prerender';
function Ancestor({ children }) {
  if (mode === 'throw in ancestor') throw new Error('ancestor boom');
  return children;
}
function Hole() {
  if (mode === 'prerender' || mode.startsWith('abort')) React.use(never);
  if (mode === 'throw in hole') throw new Error('hole boom');
  return h('b', null, 'hole');
}
const App = () =>
  h(
    'html',
    null,
    h('body', null, h('h1', null, 'static'), h(Ancestor, null, h(S, { fallback: 'loading' }, h(Hole)))),
  );
(async () => {
  const r = await pre(h(App));
  for (mode of ['throw in hole', 'throw in ancestor', 'abort with Error', 'abort with browser()']) {
    const bailouts = [];
    const reason =
      mode === 'abort with browser()' ? ReactDOM.browser('too slow') : new Error('resume aborted');
    try {
      const { out, errors } = await resume(h(App), clone(r.postponed), {
        abortAfter: mode.startsWith('abort') ? 20 : null,
        abortReason: reason,
        onBrowserBailout: (e) => bailouts.push(e.message + ' cause=' + e.cause),
      });
      console.log(
        `[${mode}] onError: ${JSON.stringify(errors)} onBrowserBailout: ${JSON.stringify(bailouts)}`,
      );
      console.log('   resume stream:', out.replace(/<script>\$RX=.*?;\$RX/s, '<script>…;$RX'));
    } catch (e) {
      console.log(`[${mode}] onShellError: ${e.message}`);
    }
  }
  setTimeout(() => process.exit(0), 50);
})();
```

```text
[throw in hole] onError: ["hole boom"] onBrowserBailout: []
   resume stream: <script>…;$RX("B:0")</script></body></html>
[throw in ancestor] onError: ["ancestor boom"] onBrowserBailout: []
   resume stream: <script>…;$RX("B:0")</script></body></html>
[abort with Error] onError: ["resume aborted"] onBrowserBailout: []
   resume stream: <script>…;$RX("B:0")</script></body></html>
[abort with browser()] onError: [] onBrowserBailout: ["Browser-only rendering was requested by `browser()`. cause=too slow"]
   resume stream: <script>…;$RX("B:0","")</script></body></html>
```

- An error in a hole, an error in an ancestor that runs again, and an abort all end the same way: `onError` (or
  `onBrowserBailout` for `browser()`) is called, and the resume writes `$RX` for each affected boundary. None of them
  calls `onShellError`, because the static shell was already sent; React's source: "If the shell aborts during a
  replay, that's not a fatal error. Instead we should be able to recover by client rendering all the root boundaries in
  the ReplaySet." (`FizzServer:4901-4903`). [ran] [source]
- The exception is a postponed root (empty static shell): the resume is then an ordinary full render, and an error
  outside every boundary calls `onShellError`: [ran]

```js
// e14-root-resume-error.js
const { React, h, never, pre, resume, clone } = require('./h');
let resuming = false;
function Hole() {
  if (!resuming) React.use(never);
  throw new Error('boom during resume');
}
const App = () => h('html', null, h('body', null, h('h1', null, 'static'), h(Hole)));
(async () => {
  const r = await pre(h(App));
  console.log('static shell:', JSON.stringify(r.prelude), '| replaySlots:', r.postponed.replaySlots);
  resuming = true;
  try {
    await resume(h(App), clone(r.postponed));
  } catch (e) {
    console.log('resumeToPipeableStream onShellError:', e.message);
  }
  setTimeout(() => process.exit(0), 50);
})();
```

```text
static shell: "" | replaySlots: -1
resumeToPipeableStream onShellError: boom during resume
```

### What the browser does [ran]

```js
// e22-client-render-hydrate.js   (run as: node e22-client-render-hydrate.js error | browser)
const { React, ReactDOM, h, S, never, pre, resume, clone, req } = require('./h');
const { JSDOM } = require('module').createRequire('/path/to/react_on_rails/package.json')('jsdom');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
function Hole({ data }) {
  return h('b', null, React.use(data));
}
const App = ({ data }) =>
  h(
    'html',
    null,
    h('head', null),
    h('body', null, h('h1', null, 'static'), h(S, { fallback: h('i', null, 'loading') }, h(Hole, { data }))),
  );
(async () => {
  const mode = process.argv[2];
  const r = await pre(h(App, { data: never }));
  const reason = mode === 'browser' ? ReactDOM.browser('slow') : new Error('resume took too long');
  const { out } = await resume(h(App, { data: never }), clone(r.postponed), {
    abortAfter: 20,
    abortReason: reason,
    onError: () => 'DIGEST-1',
  });
  console.log(`[${mode}] resume stream:`, out.replace(/<script>\$RX=[\s\S]*?;\$RX/, '<script>…$RX'));
  const dom = new JSDOM(r.prelude + out, { runScripts: 'dangerously', pretendToBeVisual: true });
  Object.assign(globalThis, { window: dom.window, document: dom.window.document });
  await sleep(500);
  const body = () => dom.window.document.body.innerHTML.replace(/<script[\s\S]*?<\/script>/g, '');
  console.log(`[${mode}] before hydration:`, body());
  const errors = [];
  const origError = console.error;
  console.error = (...a) => errors.push('console.error: ' + String(a[0]).slice(0, 100));
  req('react-dom/client').hydrateRoot(
    dom.window.document,
    h(App, { data: Promise.resolve('rendered in the browser') }),
    {
      onRecoverableError: (e) =>
        errors.push('onRecoverableError: ' + e.message.slice(0, 100) + ' digest=' + e.digest),
    },
  );
  await sleep(300);
  console.error = origError;
  console.log(`[${mode}] after hydration: `, body(), '\nerrors:', errors);
  process.exit(0);
})();
```

```text
[error] resume stream: <script>…$RX("B:0","DIGEST-1")</script></body></html>
[error] before hydration: <h1>static</h1><!--$!--><template id="B:0" data-dgst="DIGEST-1"></template><i>loading</i><!--/$-->
[error] after hydration:  <h1>static</h1><b>rendered in the browser</b>
errors: [
  'onRecoverableError: Minified React error #419; visit https://react.dev/errors/419 for the full message or use the non-mi digest=DIGEST-1'
]
[browser] resume stream: <script>…$RX("B:0","")</script></body></html>
[browser] before hydration: <h1>static</h1><!--$!--><template id="B:0" data-dgst=""></template><i>loading</i><!--/$-->
[browser] after hydration:  <h1>static</h1><b>rendered in the browser</b>
errors: []
```

- `$RX` turns the pending marker into the client-render marker (`<!--$!-->` with the digest), the same markup a
  prerender error inside a boundary produces (E12). `hydrateRoot` renders that boundary in the browser and reports it to
  `onRecoverableError` with the server digest (error #419), except for `browser()`, which react.dev says is not reported
  to `onRecoverableError` ("A `browser` abort reason does not trigger the server renderer's `onError` callback or
  `hydrateRoot`'s `onRecoverableError` callback."). [ran] [docs]
- A prerender that rejects produces no static shell; a resume that calls `onShellError` (postponed root) produces no
  output. What the server sends then is outside React. [ran]

## 9. Browser side

```js
// e18-hydrate.js   (run as: node e18-hydrate.js ppr | live; one mode per process)
const { React, h, S, never, pre, resume, clone, Server, req } = require('./h');
const { JSDOM } = require('module').createRequire('/path/to/react_on_rails/package.json')('jsdom');
const { Writable } = require('stream');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
function Hole({ data }) {
  const [n, setN] = React.useState(0);
  const id = React.useId();
  return h('button', { id, onClick: () => setN(n + 1) }, React.use(data) + ' clicks=' + n);
}
const App = ({ data }) =>
  h(
    'html',
    null,
    h('head', null, h('title', null, 'T')),
    h('body', null, h('h1', null, 'static'), h(S, { fallback: h('i', null, 'loading') }, h(Hole, { data }))),
  );
const live = (el) =>
  new Promise((res) => {
    let o = '';
    const w = new Writable({
      write(c, _e, cb) {
        o += c;
        cb();
      },
    });
    w.on('finish', () => res(o));
    const s = Server.renderToPipeableStream(el, {
      onShellReady() {
        s.pipe(w);
      },
    });
  });
(async () => {
  const mode = process.argv[2],
    data = Promise.resolve('hello');
  let html;
  if (mode === 'ppr') {
    const r = await pre(h(App, { data: never }));
    html = r.prelude + (await resume(h(App, { data }), clone(r.postponed))).out;
  } else html = await live(h(App, { data }));
  const dom = new JSDOM(html, { runScripts: 'dangerously', pretendToBeVisual: true });
  Object.assign(globalThis, { window: dom.window, document: dom.window.document });
  await sleep(1000); // let $RC reveal the boundary (it batches with requestAnimationFrame/setTimeout)
  const body = () => dom.window.document.body.innerHTML.replace(/<script[\s\S]*?<\/script>/g, '');
  console.log(`[${mode}] DOM before hydration:`, body());
  const { hydrateRoot } = req('react-dom/client');
  const errors = [];
  const origError = console.error;
  console.error = (...a) => errors.push('console.error: ' + String(a[0]).slice(0, 120));
  hydrateRoot(dom.window.document, h(App, { data }), {
    onRecoverableError: (e) => errors.push('recoverable: ' + e.message.slice(0, 120)),
  });
  await sleep(300);
  dom.window.document
    .querySelector('button')
    .dispatchEvent(new dom.window.MouseEvent('click', { bubbles: true }));
  await sleep(100);
  console.error = origError;
  console.log(`[${mode}] DOM after hydration + 1 click:`, body(), '\n[' + mode + '] errors:', errors);
  process.exit(0);
})();
```

```text
[ppr] DOM before hydration: <h1>static</h1><!--$--><button id="_R_a_">hello clicks=0</button><!--/$-->
[ppr] DOM after hydration + 1 click: <h1>static</h1><!--$--><button id="_R_a_">hello clicks=1</button><!--/$-->
[ppr] errors: []
[live] DOM before hydration: <h1>static</h1><!--$--><button id="_R_a_">hello clicks=0</button><!--/$-->
[live] DOM after hydration + 1 click: <h1>static</h1><!--$--><button id="_R_a_">hello clicks=1</button><!--/$-->
[live] errors: []
```

- **Bytes:** static shell + resume output differs from `renderToPipeableStream` output only by the static shell's
  trailing `</body></html>` (E03). Static shells can also differ in where finished content sits (inlined, or sent as a
  hidden segment with `$RS`, E07), which is the same set of markers and runtime functions that
  `renderToPipeableStream` uses when content streams in after the shell. [ran]
- **DOM and hydration:** in jsdom, the two documents gave the same DOM, the same `useId` values, no hydration
  errors, and a working event handler. Content after `</html>` ended up in `<body>` in jsdom. Not tested in a real
  browser. [ran]
- **When the static shell was rendered with other values than the client uses,** hydration fails for the root and React
  re-renders it on the client: [ran]

```js
// e19-stale-shell-hydrate.js
const { React, h, S, never, pre, resume, clone, req } = require('./h');
const { JSDOM } = require('module').createRequire('/path/to/react_on_rails/package.json')('jsdom');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
function Hole({ data }) {
  return h('b', null, React.use(data));
}
const App = ({ title, data }) =>
  h(
    'html',
    null,
    h('head', null),
    h('body', null, h('h1', null, title), h(S, { fallback: h('i', null, 'loading') }, h(Hole, { data }))),
  );
(async () => {
  const data = Promise.resolve('request-time');
  const r = await pre(h(App, { title: 'title at prerender', data: never }));
  const { out } = await resume(h(App, { title: 'title at request', data }), clone(r.postponed));
  const dom = new JSDOM(r.prelude + out, { runScripts: 'dangerously', pretendToBeVisual: true });
  Object.assign(globalThis, { window: dom.window, document: dom.window.document });
  await sleep(1000);
  const body = () => dom.window.document.body.innerHTML.replace(/<script[\s\S]*?<\/script>/g, '');
  console.log('before hydration:', body());
  const errors = [];
  const origError = console.error;
  console.error = (...a) => errors.push('console.error: ' + String(a[0]).slice(0, 100));
  req('react-dom/client').hydrateRoot(dom.window.document, h(App, { title: 'title at request', data }), {
    onRecoverableError: (e) => errors.push('onRecoverableError: ' + e.message.slice(0, 160)),
  });
  await sleep(300);
  console.error = origError;
  console.log('after hydration: ', body(), '\nerrors:', errors);
  process.exit(0);
})();
```

```text
before hydration: <h1>title at prerender</h1><!--$--><b>request-time</b><!--/$-->
after hydration:  <h1>title at request</h1><b>request-time</b>
errors: [
  'onRecoverableError: Minified React error #418; visit https://react.dev/errors/418?args[]=text&args[]= for the full message or use the non-minified dev environment for full errors a'
]
```

## 10. `resumeAndPrerender`

react.dev: it "continues a prerendered React tree to a static HTML string"; "`resumeAndPrerender` can be aborted and
later either continued with another `resumeAndPrerender` or resumed with `resume` to support partial pre-rendering." It
takes the element and a postponed state like `resume`, runs ahead of the request like `prerender` (resolves only when
everything is done or halted by its `signal`), and returns a new `{ prelude, postponed }`. Internally it is a resume
request with hole tracking turned on (`resumeAndPrerenderRequest`, `FizzServer:802-833`). [docs] [source]

```js
// e16-resume-and-prerender.js
const { React, h, S, never, Static, text, resume, clone } = require('./h');
let stage = 1;
function A() {
  if (stage < 2) React.use(never);
  return h('div', null, 'A (known at stage 2)', h(S, { fallback: 'loading B' }, h(B)));
}
function B() {
  if (stage < 3) React.use(never);
  return h('b', null, 'B (request time)');
}
function C() {
  if (stage < 3) React.use(never);
  return h('b', null, 'C');
}
const App = () =>
  h('html', null, h('body', null, h('h1', null, 'static'), h(S, { fallback: 'loading A' }, h(A))));
const App2 = () =>
  h(
    'html',
    null,
    h('body', null, h(S, { fallback: 'loading A' }, h(A)), h(S, { fallback: 'loading C' }, h(C))),
  );
const cut = (s) =>
  s.replace(/<script>(?:(?!<\/script>)[\s\S])*?(\$R[A-Z]\("[^)]*\))<\/script>/g, '<script>…$1</script>');
async function staticRun(fn) {
  const ac = new AbortController();
  setTimeout(() => ac.abort(), 20);
  const r = await fn({ signal: ac.signal, onError() {} });
  const prelude = await text(r.prelude);
  return { prelude, postponed: r.postponed && JSON.parse(JSON.stringify(r.postponed)) };
}
(async () => {
  const s1 = await staticRun((o) => Static.prerenderToNodeStream(h(App), o));
  console.log('STAGE 1 prerender prelude:', cut(s1.prelude));
  stage = 2;
  const s2 = await staticRun((o) => Static.resumeAndPrerenderToNodeStream(h(App), clone(s1.postponed), o));
  console.log('STAGE 2 resumeAndPrerender prelude:', cut(s2.prelude));
  stage = 3;
  const { out } = await resume(h(App), clone(s2.postponed));
  console.log('STAGE 3 resume:', cut(out));
  // Same boundary still pending at the second abort (C below): 19.3.1 throws from a scheduled task.
  process.on('uncaughtException', (e) => {
    console.log('\nuncaughtException:', e.message);
    process.exit(0);
  });
  stage = 1;
  const t1 = await staticRun((o) => Static.prerenderToNodeStream(h(App2), o));
  stage = 2;
  await staticRun((o) => Static.resumeAndPrerenderToNodeStream(h(App2), clone(t1.postponed), o));
  console.log('second case finished without an exception');
})();
```

```text
STAGE 1 prerender prelude: <!DOCTYPE html><html><head></head><body><h1>static</h1><!--$?--><template id="B:0"></template>loading A<!--/$--><script id="_R_">requestAnimationFrame(function(){$RT=performance.now()});</script></body></html>
STAGE 2 resumeAndPrerender prelude: <div hidden id="S:0"><div>A (known at stage 2)<!--$?--><template id="B:1"></template>loading B<!--/$--></div></div><script>…$RC("B:0","S:0")</script></body></html>
STAGE 3 resume: <div hidden id="S:1"><b>B (request time)</b></div><script>…$RC("B:1","S:1")</script></body></html>

uncaughtException: It should not be possible to postpone at the root. This is a bug in React.
```

- **Its `prelude` is a continuation, not a whole page:** it holds only what completes the earlier holes (hidden
  segments, runtime scripts, `</body></html>`), like a resume output. The page after stage 2 is stage-1 prelude +
  stage-2 prelude; the final resume output (stage 3) calls `$RC` without defining it, because the stage-2 prelude
  already did. When the stage-1 prelude was empty (root postponed), the next prelude starts the document (test "can omit
  a preamble …", `ReactDOMFizzStaticBrowser-test.js:1221-1330`). [ran] [source]
- **Its `postponed` covers what is still pending;** `null` when nothing is. Options: `signal`, `onError`,
  `onBrowserBailout` only; no `nonce`, no bootstrap options. [source]
- **19.3.1 defect:** when a boundary that the previous pass postponed is still pending at this pass's abort (`C` in
  `App2`), 19.3.1 throws "It should not be possible to postpone at the root. This is a bug in React." from a scheduled
  task, so it surfaces as an uncaught exception, not as a rejected Promise. PR #37876 "Allow resumeAndPrerender to
  postpone an existing boundary again" (merged to `main` 2026-10-19, after the 19.3.1 tag of 2026-10-14) describes it:
  "`resumeAndPrerender` fails when the same already emitted Suspense boundary needs to postpone again." It works in
  19.3.1 when every boundary still pending is new in that pass (`B` inside `A` above). [ran] [git]

## 11. Documented constraints

From react.dev [docs]:

- `reactNode` for `resume`/`resumeAndPrerender` is "The React node you called `prerender` with", and "It is expected to
  represent the entire document, so the `App` component should render the `<html>` tag."
- Bootstrap options and `identifierPrefix` go only to `prerender`; `nonce` only to `resume`, and only "if you're not
  providing scripts to prerender". Prerender caveat: "Nonces must be unique per request … it would be inappropriate and
  insecure to include the nonce value in the prerender itself."
- `postponed` is "a JSON-serializeable, opaque object", to be "loaded from wherever you stored it (e.g. redis, a file,
  or S3)".
- `resume` "re-renders from the root until it finds a component that was not fully pre-rendered".
- `use(browser())` "must be inside a `<Suspense>` boundary during server rendering. Without one, the server render
  fails."
- Nothing on the pages read about the React version, the build, or the bundle that may resume a postponed state.

Coupling visible in source and runs (not documented):

- **Same component names and keys on every path to a hole** (section 4). Names come from `displayName`/function `name`,
  so they are whatever the bundle that runs the prerender and the bundle that runs the resume produce. [source] [ran]
- **Same inline runtime:** the resume relies on runtime functions the static shell defined (section 4). The `$RC`
  implementation differs between versions: 19.0.7 (repo root `node_modules`) writes
  `$RC=function(b,c,e){c=document.getElementById(c);c.parentNode.removeChild(c);…`, 19.3.1 writes
  `$RC=function(a,b){if(b=document.getElementById(b))(a=document.getElementById(a))…`. [ran]
- **Format changes:** the postponed state has no version field, and its `rootFormatContext` shape changed between
  19.1.0 and 19.2.0 (section 3). [source]
- **`react` and `react-dom` must be the exact same version** in the process that loads the server renderer
  (`ensureCorrectIsomorphicReactVersion` throws "Incompatible React versions", called at module load in `StaticNode:43`
  and `ServerNode:47`). [source]
- **Synchronous abort defect (issue #37709):** aborting a prerender synchronously from inside a component render, when
  that render is a retry of a boundary that suspended once, loses markup on resume. The fix (#37710) was reverted on
  `main` (#37852) and replaced by #37853 (merged 2026-10-19), none of which is in 19.3.1. Reproduced on 19.3.1: [ran]
  [git]

```js
// e17-sync-abort-bug.js
const { React, h, S, Static, text, resume, clone } = require('./h');
let resolve;
const promise = new Promise((r) => (resolve = r));
let prerendering = true;
const controller = new AbortController();
function Abort() {
  if (prerendering) controller.abort();
  return 'World';
}
function Content() {
  React.use(promise);
  return h('section', null, h('span', null, 'Hello'), h(Abort));
}
const App = () => h('div', null, h(S, { fallback: 'Loading...' }, h(Content)));
(async () => {
  const pending = Static.prerenderToNodeStream(h(App), { signal: controller.signal, onError() {} });
  resolve();
  const r = await pending;
  console.log('static shell:', await text(r.prelude));
  prerendering = false;
  const { out } = await resume(h(App), clone(r.postponed));
  console.log('resumed segment:', out.match(/<div hidden id="S:\d+">.*?<\/div>/)?.[0]);
  console.log('expected the resumed segment to contain <section><span>Hello</span>World</section>');
  setTimeout(() => process.exit(0), 50);
})();
```

```text
static shell: <div><!--$?--><template id="B:0"></template>Loading...<!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script>
resumed segment: <div hidden id="S:0">World</div>
expected the resumed segment to contain <section><span>Hello</span>World</section>
```

A postponed state stored to a file by a development-build process resumed correctly in a production-build process:
[ran]

```js
// e25-dev-prod-cross.js   (NODE_ENV=development node e25-dev-prod-cross.js write; NODE_ENV=production node … read)
const fs = require('fs'),
  file = __dirname + '/e25-postponed.json';
const { React, h, S, never, pre, resume } = require('./h');
function Hole({ d }) {
  return h('b', null, React.use(d));
}
const App = ({ d }) =>
  h('html', null, h('body', null, h('h1', null, 'static'), h(S, { fallback: 'loading' }, h(Hole, { d }))));
(async () => {
  if (process.argv[2] === 'write') {
    const r = await pre(h(App, { d: never }));
    fs.writeFileSync(file, JSON.stringify({ shell: r.prelude, postponed: r.postponed }));
    console.log(process.env.NODE_ENV, 'wrote', fs.statSync(file).size, 'bytes');
  } else {
    const { shell, postponed } = JSON.parse(fs.readFileSync(file, 'utf8'));
    const { out, errors } = await resume(h(App, { d: Promise.resolve('request-time') }), postponed);
    console.log(
      process.env.NODE_ENV,
      'resumed: errors',
      errors,
      '| filled:',
      /\$RC\("B:0","S:0"\)/.test(out) && out.includes('request-time'),
    );
  }
  setTimeout(() => process.exit(0), 50);
})();
```

```text
development wrote 860 bytes
production resumed: errors [] | filled: true
```

## Not determined

- **Resuming across React versions** (a postponed state or static shell made by one version, resumed by another). Not
  tested: no other installed version has `resume` (the repo root has 19.0.7). React documents nothing about it.
- **Real browsers.** All browser-side checks ran in jsdom 22.1.0, including the extra `</body></html>` in the middle of
  the document and the `$RC` reveal timing.
- **Cost of the extra work on resume** (ancestors re-running, size of `replayNodes` for deep or wide trees, memory held
  by an unread static shell). Only sizes were measured (section 3).
- **Which situations other than issue #37709's exact shape lose markup** when the abort happens synchronously inside a
  render in 19.3.1. Aborting from a timer, as in every other script here, did not show it.
- **Interaction with React Server Components** (`react-server-dom-webpack` static APIs), `useActionState`/`formState`,
  `<Activity>`, `ViewTransition` and `SuspenseList` was not examined.
- **`onHeaders` on resume:** the resume has no such option; whether resource hints first discovered during the resume
  can still be sent as headers was not examined.
- **`AsyncLocalStorage` propagation** was checked for the two cases in E21 only (hole renders immediately; hole suspends
  on a promise created outside the store's scope).
