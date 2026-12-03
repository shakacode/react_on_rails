# React DOM `prerender` and `resume` for a component inside a larger page (React 19.3.1)

- **Ticket:** 13 (research). Written 2026-12-03. Builds on `react-prerender-resume.md` (ticket 01), which studied the
  same APIs with a full `<html>` document as the root. This note covers only what changes when the root is not a
  document.
- **React version studied:** `react` and `react-dom` 19.3.1 as resolved from `packages/react-on-rails-pro` (printed by
  E01). Source read at tag `v19.3.1` (commit `61aa00df822d0eb76d0362eb8b6fdd3527693efe` of `github.com/react/react`).
- **Evidence labels:** **[ran]** (a script below was run against the installed 19.3.1 packages; its real output is
  pasted), **[source]** (read in React source at tag `v19.3.1`, path and line given).
- **Source paths are abbreviated** as in the ticket 01 note: `FizzServer` =
  `packages/react-server/src/ReactFizzServer.js`, `FizzConfigDOM` =
  `packages/react-dom-bindings/src/server/ReactFizzConfigDOM.js`. Also: `InstrShared` =
  `packages/react-dom-bindings/src/server/fizz-instruction-set/ReactDOMFizzInstructionSetShared.js`, `FiberConfigDOM` =
  `packages/react-dom-bindings/src/client/ReactFiberConfigDOM.js`.
- **How scripts were run:** Node 24.22.3 (`ASDF_NODEJS_VERSION=24.22.3`), `NODE_ENV=production` except E07, E10 and
  E12, which use `NODE_ENV=development` so that hydration messages are not minified. jsdom 22.1.0 from the repo root
  `node_modules` (not a real browser). Scripts lived in the session scratchpad directory below (temporary; every script
  is pasted in full here). In pasted output, `short()` (below) replaces each inline runtime script by the names it
  defines and the calls it makes; some scripts also shorten `<label>` elements or long `x` runs, as their code shows;
  nothing else is edited.

```text
/tmp/scratchpad/research-13/
```

## Question

How do React DOM's `prerender` and `resume` behave in React 19.3.1 for a component rendered into a `<div>` inside a
larger server-rendered page, including two such components on one page?

## Short answer

1. **With a `<div>` root the static shell is the component's markup followed by one inline `<script>`** (the `$RT`
   paint-time script, without an `id`). There is no doctype, `<html>`, `<body>` or postamble; the postponed state has
   `hasHtml: false`, `hasBody: false`, so the resume output ends without `</body></html>`. Static shell + resume output
   was byte-equal to `renderToPipeableStream` output in every case tried, with no trimming. A partly finished boundary
   adds a hidden `<div hidden id="S:n">` after the root's closing tag. [ran] [source]
2. **A pending Suspense boundary with no host element above it postpones the whole root** (empty static shell,
   `replaySlots: -1`). This happens when `<Suspense>` is the component's top element or sits in a top-level fragment or
   array. React treats such a boundary as one that might contain `<html>`/`<body>` and does not write the shell while
   it is pending; `renderToPipeableStream` follows the same rule (it streams no fallback for it). One host element such
   as a `<div>` above the boundary avoids it. [ran] [source]
3. **Bootstrap scripts** go into the static shell (or into the resume output when the root is postponed), as for a
   document root. In the static shell the bootstrap `<script>` tags come after the root's markup and the `$RT` script,
   but their `<link rel="preload">`/`<link rel="modulepreload">` hints come **before** the root's markup, and the first
   bootstrap script carries `id="_R_"`. [ran] [source]
4. **The resume output does not need to be adjacent to the static shell.** Every inline function finds its targets with
   `document.getElementById` and the content is moved to wherever the `<template id="B:n">` is. In jsdom, resume output
   after `</html>` and before `</body>`, with Rails markup in between, gave the same DOM. It must come after the
   static shell: placed before it, nothing is revealed and `$RS` throws. [ran] [source]
5. **Two roots with default options produce identical ids** (`B:0`, `S:0`, `P:1`, `S:1`, `useId` `_R_1_` …), and
   `getElementById` acts on the first match in the document. In jsdom the result depended on order and timing: root B
   stayed on its fallback with its content left in a hidden `<div>`; root B's request-time content appeared inside root
   A; or both worked when B's resume arrived after A's reveal had run. Hydration then client-renders the stuck boundary
   and reports "The server could not finish this Suspense boundary" to `onRecoverableError`. [ran]
6. **A distinct `identifierPrefix` per root at `prerender` removed every collision** (it prefixes `B:`/`S:`/`P:` ids,
   `useId` values and the shell id; it is stored as `resumableState.idPrefix` in the postponed state). It does not help
   when one stored static shell is used for two copies of a component on one page: both copies carry the same ids in
   their bytes, and the second copy failed like the default case. [ran] [source]
7. **Inline runtime functions are page globals** (`window.$RC` …), not prefixed. Each render writes a definition unless
   its own earlier output already did, and never looks at other renders. Redefinition by another render was harmless in
   all four orderings tested, including a resume running `$RB=[]` while another root's reveal was queued (a queued
   reveal holds the old array). [ran] [source]
8. **`hydrateRoot(div)` behaved the same** on static shell + resume output as on `renderToPipeableStream` output split
   the way React on Rails places it (first chunk inside the `<div>`, the rest after `</html>`): same DOM, same `useId`
   values, no `onRecoverableError`, no console errors, working event handler. The `<link>` and `<script>` tags inside
   the container are skipped by hydration and left in place. [ran] [source]

## Helpers used by all scripts

`h.js` is the helper from the ticket 01 note, copied unchanged (`pre()` = `prerenderToNodeStream` aborted after 20 ms;
`resume()` = `resumeToPipeableStream` collected into a string; `clone()` = JSON round trip). `d.js` adds what this note
needs:

```js
// d.js — extra helpers for research-13: ordinary streaming render to a string, jsdom page loading, script shortening.
const { Server, req } = require('./h');
const { Writable } = require('stream');
const { JSDOM, VirtualConsole } = require('module').createRequire('/path/to/react_on_rails/package.json')(
  'jsdom',
);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// renderToPipeableStream, collected into a string (same options as prerender minus signal).
const live = (el, opts = {}) =>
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
      ...opts,
      onShellReady() {
        s.pipe(w);
      },
    });
  });
// Replace each inline runtime script by the names it defines and the $Rx(...) calls it makes.
const short = (html) =>
  html.replace(/<script([^>]*)>([\s\S]*?)<\/script>/g, (_m, attrs, body) => {
    const calls = [...body.matchAll(/\$R[A-Z]\("[^)]*\)/g)].map((m) => m[0]);
    const defines = [...body.matchAll(/(?:^|[;\n])(\$R[A-Z])=/g)].map((m) => m[1]); // top-level assignments only
    if (body.startsWith('requestAnimationFrame')) return `<script${attrs}>${body}</script>`;
    return `<script${attrs}>${defines.length ? '/*defines ' + [...new Set(defines)].join(',') + '*/' : ''}${calls.join(';') || body}</script>`;
  });
// Load a full HTML string in jsdom with scripts enabled; React's client code then uses this window.
// Uncaught errors thrown by inline scripts are pushed to `scriptErrors` instead of being printed.
function load(html, scriptErrors = []) {
  const virtualConsole = new VirtualConsole();
  virtualConsole.sendTo(console, { omitJSDOMErrors: true });
  virtualConsole.on('jsdomError', (e) => scriptErrors.push(String(e.detail?.message ?? e.message)));
  const dom = new JSDOM(html, { runScripts: 'dangerously', pretendToBeVisual: true, virtualConsole });
  Object.assign(globalThis, { window: dom.window, document: dom.window.document });
  return dom;
}
const noScripts = (html) => html.replace(/<script[\s\S]*?<\/script>/g, '');
module.exports = { JSDOM, sleep, live, short, load, noScripts, req };
```

## 1. The static shell when the root is a `<div>`

### Exact bytes, one pending boundary [ran]

```js
// e01-div-root.js — static shell, postponed state and resume output when the root element is a <div>.
const { req, React, h, S, never, pre, resume, clone } = require('./h');
const { live } = require('./d');
console.log(
  'react',
  req('react/package.json').version,
  'react-dom',
  req('react-dom/package.json').version,
  'NODE_ENV',
  process.env.NODE_ENV,
);
function Hole({ data }) {
  return h('b', null, React.use(data));
}
const Card = ({ data }) =>
  h(
    'div',
    { className: 'card' },
    h('h2', null, 'static title'),
    h(S, { fallback: h('i', null, 'loading') }, h(Hole, { data })),
  );
(async () => {
  const r = await pre(h(Card, { data: never }));
  console.log('STATIC SHELL:', JSON.stringify(r.prelude));
  console.log('POSTPONED:', JSON.stringify(r.postponed));
  const data = () => Promise.resolve('request-time data');
  const { out } = await resume(h(Card, { data: data() }), clone(r.postponed));
  console.log('RESUME OUTPUT:', JSON.stringify(out));
  const l = await live(h(Card, { data: data() }));
  console.log('renderToPipeableStream:', JSON.stringify(l));
  console.log('static shell + resume === renderToPipeableStream?', r.prelude + out === l);
  setTimeout(() => process.exit(0), 50);
})();
```

```text
react 19.3.1 react-dom 19.3.1 NODE_ENV production
STATIC SHELL: "<div class=\"card\"><h2>static title</h2><!--$?--><template id=\"B:0\"></template><i>loading</i><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script>"
POSTPONED: {"nextSegmentId":1,"rootFormatContext":{"insertionMode":0,"selectedValue":null,"tagScope":0,"viewTransition":null},"progressiveChunkSize":12800,"resumableState":{"idPrefix":"","nextFormID":0,"streamingFormat":0,"instructions":96,"hasBody":false,"hasHtml":false,"unknownResources":{},"dnsResources":{},"connectResources":{"default":{},"anonymous":{},"credentials":{}},"imageResources":{},"styleResources":{},"scriptResources":{},"moduleUnknownResources":{},"moduleScriptResources":{}},"replayNodes":[["Card",0,[["div",0,[["Suspense",1,[],0,["Suspense Fallback",1,[],null],0]],null]],null]],"replaySlots":null}
RESUME OUTPUT: "<div hidden id=\"S:0\"><b>request-time data</b></div><script>$RB=[];$RV=function(a){$RT=performance.now();for(var b=0;b<a.length;b+=2){var c=a[b],e=a[b+1];null!==e.parentNode&&e.parentNode.removeChild(e);var f=c.parentNode;if(f){var g=c.previousSibling,h=0;do{if(c&&8===c.nodeType){var d=c.data;if(\"/$\"===d||\"/&\"===d)if(0===h)break;else h--;else\"$\"!==d&&\"$?\"!==d&&\"$~\"!==d&&\"$!\"!==d&&\"&\"!==d||h++}d=c.nextSibling;f.removeChild(c);c=d}while(c);for(;e.firstChild;)f.insertBefore(e.firstChild,c);g.data=\"$\";g._reactRetry&&requestAnimationFrame(g._reactRetry)}}a.length=0};\n$RC=function(a,b){if(b=document.getElementById(b))(a=document.getElementById(a))?(a.previousSibling.data=\"$~\",$RB.push(a,b),2===$RB.length&&(\"number\"!==typeof $RT?requestAnimationFrame($RV.bind(null,$RB)):(a=performance.now(),setTimeout($RV.bind(null,$RB),2300>a&&2E3<a?2300-a:$RT+300-a)))):b.parentNode.removeChild(b)};$RC(\"B:0\",\"S:0\")</script>"
renderToPipeableStream: "<div class=\"card\"><h2>static title</h2><!--$?--><template id=\"B:0\"></template><i>loading</i><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><div hidden id=\"S:0\"><b>request-time data</b></div><script>$RB=[];$RV=function(a){$RT=performance.now();for(var b=0;b<a.length;b+=2){var c=a[b],e=a[b+1];null!==e.parentNode&&e.parentNode.removeChild(e);var f=c.parentNode;if(f){var g=c.previousSibling,h=0;do{if(c&&8===c.nodeType){var d=c.data;if(\"/$\"===d||\"/&\"===d)if(0===h)break;else h--;else\"$\"!==d&&\"$?\"!==d&&\"$~\"!==d&&\"$!\"!==d&&\"&\"!==d||h++}d=c.nextSibling;f.removeChild(c);c=d}while(c);for(;e.firstChild;)f.insertBefore(e.firstChild,c);g.data=\"$\";g._reactRetry&&requestAnimationFrame(g._reactRetry)}}a.length=0};\n$RC=function(a,b){if(b=document.getElementById(b))(a=document.getElementById(a))?(a.previousSibling.data=\"$~\",$RB.push(a,b),2===$RB.length&&(\"number\"!==typeof $RT?requestAnimationFrame($RV.bind(null,$RB)):(a=performance.now(),setTimeout($RV.bind(null,$RB),2300>a&&2E3<a?2300-a:$RT+300-a)))):b.parentNode.removeChild(b)};$RC(\"B:0\",\"S:0\")</script>"
static shell + resume === renderToPipeableStream? true
```

- **No document parts.** The static shell has no `<!DOCTYPE html>`, `<html>`, `<head>`, `<body>` or postamble. It is
  the component's markup followed by one inline `<script>` (the shell paint-time script `$RT`, written because the
  root is not complete, `writeCompletedRoot`, `FizzConfigDOM:4587-4596`). It ends with `</script>`, not with the
  component's closing tag. [ran] [source]
- **The `$RT` script has no `id`.** In a document render it carries `id="_R_"` (ticket 01 E02) because React emits a
  `<link rel="expect" href="#_R_" blocking="render">` in `<head>` and needs a matching element. Without
  `<html>`/`<head>` chunks React skips that link and marks the shell id as already sent (`writePreambleStart`,
  `FizzConfigDOM:5673-5685`), so the `$RT` script gets no id (`writeShellTimeInstruction`,
  `FizzConfigDOM:4563-4585`). The postponed state records `instructions: 96` = `SentCompletedShellId` (`0b100000`) |
  `SentMarkShellTime` (`0b1000000`) (`FizzConfigDOM:128-137`). [ran] [source]
- **`hasHtml: false`, `hasBody: false`** in the postponed state, so the resume writes no `</body></html>`
  (`writePostamble` writes each tag only when its flag is set, `FizzConfigDOM:5777-5787`). [ran] [source]
- **Byte equality:** static shell + resume output is byte-equal to `renderToPipeableStream` output for the same tree and
  props, with no trimming. (In the document case the static shell's extra trailing `</body></html>` had to be removed
  first; ticket 01 E03.) [ran]

### Other shapes of a non-document root [ran]

```js
// e02-div-root-variants.js — how the static shell ends for other shapes of a non-document root.
const { React, h, S, never, pre, resume, clone } = require('./h');
const { live, short } = require('./d');
function Hole({ data }) {
  return h('b', null, React.use(data));
}
const variants = {
  // the boundary's content has a finished sibling next to the pending part (no inner Suspense)
  'partly finished boundary': ({ data }) =>
    h(
      'div',
      null,
      h('h2', null, 'static'),
      h(
        S,
        { fallback: h('i', null, 'loading') },
        h('section', null, h('span', null, 'sibling'), h(Hole, { data })),
      ),
    ),
  'two pending boundaries': ({ data }) =>
    h('div', null, h(S, { fallback: 'l1' }, h(Hole, { data })), h(S, { fallback: 'l2' }, h(Hole, { data }))),
  'fragment root with two elements': ({ data }) =>
    h(React.Fragment, null, h('p', null, 'first'), h(S, { fallback: 'l' }, h(Hole, { data }))),
  'hole outside any boundary (root postponed)': ({ data }) =>
    h('div', null, h('h2', null, 'static'), h(Hole, { data })),
  'nothing pending at abort': () => h('div', null, h('h2', null, 'static')),
};
(async () => {
  for (const [name, C] of Object.entries(variants)) {
    const r = await pre(h(C, { data: never }));
    const resumed = r.postponed
      ? (await resume(h(C, { data: Promise.resolve('data') }), clone(r.postponed))).out
      : '(postponed is null, no resume)';
    const l = await live(h(C, { data: Promise.resolve('data') }));
    console.log(
      `\n[${name}]\n  static shell : ${short(r.prelude) || '""'}\n  resume output: ${short(resumed)}`,
    );
    console.log(
      '  shell + resume === renderToPipeableStream:',
      r.prelude + (r.postponed ? resumed : '') === l,
      '| hasHtml/hasBody:',
      r.postponed && [r.postponed.resumableState.hasHtml, r.postponed.resumableState.hasBody].join('/'),
      '| replaySlots:',
      r.postponed && JSON.stringify(r.postponed.replaySlots),
    );
  }
  setTimeout(() => process.exit(0), 50);
})();
```

```text
[partly finished boundary]
  static shell : <div><h2>static</h2><!--$?--><template id="B:0"></template><i>loading</i><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><div hidden id="S:0"><section><span>sibling</span><template id="P:1"></template></section></div>
  resume output: <div hidden id="S:1"><b>data</b></div><script>/*defines $RS*/$RS("S:1","P:1")</script><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
  shell + resume === renderToPipeableStream: true | hasHtml/hasBody: false/false | replaySlots: null

[two pending boundaries]
  static shell : <div><!--$?--><template id="B:0"></template>l1<!--/$--><!--$?--><template id="B:1"></template>l2<!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script>
  resume output: <div hidden id="S:0"><b>data</b></div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script><div hidden id="S:1"><b>data</b></div><script>$RC("B:1","S:1")</script>
  shell + resume === renderToPipeableStream: true | hasHtml/hasBody: false/false | replaySlots: null

[fragment root with two elements]
  static shell : ""
  resume output: <p>first</p><!--$--><b>data</b><!--/$-->
  shell + resume === renderToPipeableStream: true | hasHtml/hasBody: false/false | replaySlots: -1

[hole outside any boundary (root postponed)]
  static shell : ""
  resume output: <div><h2>static</h2><b>data</b></div>
  shell + resume === renderToPipeableStream: true | hasHtml/hasBody: false/false | replaySlots: -1

[nothing pending at abort]
  static shell : <div><h2>static</h2></div>
  resume output: (postponed is null, no resume)
  shell + resume === renderToPipeableStream: true | hasHtml/hasBody: null | replaySlots: null
```

- A partly finished boundary puts a hidden segment `<div hidden id="S:0">…<template id="P:1">…</div>` **after** the
  `$RT` script, i.e. after the root's closing tag. The static shell then ends with that hidden `<div>`. [ran]
- Byte equality with `renderToPipeableStream` held in every variant. [ran]
- **A Suspense boundary with no host element above it postpones the whole root.** The "fragment root" variant has its
  hole inside a Suspense boundary, yet the static shell is empty and `replaySlots` is `-1` (the resume renders
  everything, ticket 01 section 2). E03 isolates the cause. [ran]

### A Suspense boundary at the top level of the root [ran] [source]

```js
// e03-fragment-root.js — which root shapes give an empty static shell although the hole is inside a Suspense boundary.
const { React, h, S, never, pre } = require('./h');
const { short } = require('./d');
function Hole() {
  return h('b', null, React.use(never));
}
const F = React.Fragment,
  b = () => h(S, { fallback: 'l' }, h(Hole));
const variants = {
  'Suspense as the root element': () => b(),
  '<div> as the root, Suspense its only child': () => h('div', null, b()),
  'Fragment root: <p> then Suspense': () => h(F, null, h('p', null, 'first'), b()),
  'Fragment root: Suspense then <p>': () => h(F, null, b(), h('p', null, 'after')),
  'Fragment root: <p> then <div> holding Suspense': () =>
    h(F, null, h('p', null, 'first'), h('div', null, b())),
  'array root: <p> then Suspense': () => [
    h('p', { key: 'p' }, 'first'),
    h(S, { key: 's', fallback: 'l' }, h(Hole)),
  ],
  '<div> root: <p> then Suspense': () => h('div', null, h('p', null, 'first'), b()),
};
(async () => {
  for (const [name, C] of Object.entries(variants)) {
    const r = await pre(h(C));
    console.log(
      `[${name}] replaySlots=${JSON.stringify(r.postponed?.replaySlots)} static shell: ${short(r.prelude) || '""'}`,
    );
  }
  setTimeout(() => process.exit(0), 50);
})();
```

```text
[Suspense as the root element] replaySlots=-1 static shell: ""
[<div> as the root, Suspense its only child] replaySlots=null static shell: <div><!--$?--><template id="B:0"></template>l<!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script>
[Fragment root: <p> then Suspense] replaySlots=-1 static shell: ""
[Fragment root: Suspense then <p>] replaySlots=-1 static shell: ""
[Fragment root: <p> then <div> holding Suspense] replaySlots=null static shell: <p>first</p><div><!--$?--><template id="B:0"></template>l<!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script>
[array root: <p> then Suspense] replaySlots=-1 static shell: ""
[<div> root: <p> then Suspense] replaySlots=null static shell: <div><p>first</p><!--$?--><template id="B:0"></template>l<!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script>
```

Whenever a pending Suspense boundary is reached from the root through components and fragments only (no host element
such as `<div>` in between), the static shell is empty and the whole root is postponed. Why, from the source:

- The root format context has `insertionMode: 0` (`ROOT_HTML_MODE`, `FizzConfigDOM:777`; visible in E01's
  `rootFormatContext`). A Suspense boundary created while `insertionMode < HTML_MODE` gets a `preamble` object,
  because it could contain `<html>`/`<head>`/`<body>` (`canHavePreamble`, `FizzConfigDOM:843-845`; used at
  `FizzServer:1527`). Any host element such as `<div>` switches the context to `HTML_MODE` (2), so boundaries below it
  get no preamble.
- Before the shell can be written, `preparePreamble` (`FizzServer:5745-5765`) asks every boundary that can hold a
  preamble whether it is done. In a prerender a postponed one answers "pending" ("When prerendering we consider this
  pending still because it can resume", `FizzServer:5718-5724`). The preamble counts as ready only if no such boundary
  is pending or both `<head>` and `<body>` were already seen (`isPreambleReady`, `FizzConfigDOM:4525-4540`).
- If the preamble is not ready, nothing is flushed ("The preamble isn't ready yet even though the root is so we omit
  flushing", `FizzServer:6198-6202`), and `getPostponedState` falls back to postponing the root: `replaySlots = -1`,
  `nextSegmentId = 0`, and `resetResumableState` ("We either postponed the root or we did not have a preamble to
  flush", `FizzServer:6667-6681`).

The same rule applies to `renderToPipeableStream`: with a top-level Suspense boundary it does not stream the fallback
first; the first bytes arrive only when the boundary's content is done (E04). So this is not new behavior for a
component that is streamed today, but in a prerender it turns "one hole" into "no static shell". [ran] [source]

```js
// e04-root-suspense-live.js — renderToPipeableStream timing when a Suspense boundary has no host element above it.
const { React, h, S, Server } = require('./h');
const { Writable } = require('stream');
const { short } = require('./d');
function Hole({ p }) {
  return h('b', null, React.use(p));
}
const later = (v, ms) => new Promise((r) => setTimeout(() => r(v), ms));
const run = (name, el) =>
  new Promise((done) => {
    const t0 = Date.now(),
      t = () => String(Date.now() - t0).padStart(4) + 'ms';
    const w = new Writable({
      write(c, _e, cb) {
        console.log(`  ${t()} chunk: ${short(String(c))}`);
        cb();
      },
    });
    w.on('finish', done);
    console.log(`[${name}]`);
    const s = Server.renderToPipeableStream(el, {
      onShellReady() {
        console.log(`  ${t()} onShellReady`);
        s.pipe(w);
      },
    });
  });
(async () => {
  await run(
    'Suspense as the root element',
    h(S, { fallback: 'loading' }, h(Hole, { p: later('data', 300) })),
  );
  await run(
    '<div> above the Suspense',
    h('div', null, h(S, { fallback: 'loading' }, h(Hole, { p: later('data', 300) }))),
  );
  setTimeout(() => process.exit(0), 50);
})();
```

```text
[Suspense as the root element]
     5ms onShellReady
   307ms chunk: <!--$--><b>data</b><!--/$-->
[<div> above the Suspense]
     1ms onShellReady
     2ms chunk: <div><!--$?--><template id="B:0"></template>loading<!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script>
   303ms chunk: <div hidden id="S:0"><b>data</b></div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
```

`onShellReady` fires at once in both cases, but with the top-level boundary nothing is written until the content is
done, and the content is then inlined as a complete boundary (`<!--$-->`). [ran]

## 2. Bootstrap scripts [ran] [source]

```js
// e05-bootstrap.js — where bootstrap scripts go when the root is a <div>.
const { React, h, S, never, pre, resume, clone } = require('./h');
const { live, short } = require('./d');
function Hole({ data }) {
  return h('b', null, React.use(data));
}
const inBoundary = ({ data }) =>
  h('div', null, h('h2', null, 'static'), h(S, { fallback: h('i', null, 'loading') }, h(Hole, { data })));
const rootPostponed = ({ data }) => h('div', null, h('h2', null, 'static'), h(Hole, { data }));
const boot = {
  bootstrapScriptContent: 'window.BOOT=1',
  bootstrapScripts: ['/a.js', '/b.js'],
  bootstrapModules: ['/m.mjs'],
};
(async () => {
  for (const [name, C, extra] of [
    ['hole inside a boundary', inBoundary, {}],
    ['hole inside a boundary, identifierPrefix "p1-"', inBoundary, { identifierPrefix: 'p1-' }],
    ['hole outside any boundary (root postponed)', rootPostponed, {}],
  ]) {
    const r = await pre(h(C, { data: never }), { ...boot, ...extra });
    const { out } = await resume(h(C, { data: Promise.resolve('data') }), clone(r.postponed));
    const l = await live(h(C, { data: Promise.resolve('data') }), { ...boot, ...extra });
    console.log(`\n[${name}]\n  static shell : ${short(r.prelude) || '""'}\n  resume output: ${short(out)}`);
    console.log(
      '  postponed bootstrap fields:',
      JSON.stringify({
        c: r.postponed.resumableState.bootstrapScriptContent,
        s: r.postponed.resumableState.bootstrapScripts,
        m: r.postponed.resumableState.bootstrapModules,
      }),
    );
    console.log('  shell + resume === renderToPipeableStream with the same options:', r.prelude + out === l);
  }
  setTimeout(() => process.exit(0), 50);
})();
```

```text
[hole inside a boundary]
  static shell : <link rel="preload" as="script" fetchPriority="low" href="/a.js"/><link rel="preload" as="script" fetchPriority="low" href="/b.js"/><link rel="modulepreload" fetchPriority="low" href="/m.mjs"/><div><h2>static</h2><!--$?--><template id="B:0"></template><i>loading</i><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">window.BOOT=1</script><script src="/a.js" async=""></script><script src="/b.js" async=""></script><script type="module" src="/m.mjs" async=""></script>
  resume output: <div hidden id="S:0"><b>data</b></div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
  postponed bootstrap fields: {}
  shell + resume === renderToPipeableStream with the same options: true

[hole inside a boundary, identifierPrefix "p1-"]
  static shell : <link rel="preload" as="script" fetchPriority="low" href="/a.js"/><link rel="preload" as="script" fetchPriority="low" href="/b.js"/><link rel="modulepreload" fetchPriority="low" href="/m.mjs"/><div><h2>static</h2><!--$?--><template id="p1-B:0"></template><i>loading</i><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_p1-R_">window.BOOT=1</script><script src="/a.js" async=""></script><script src="/b.js" async=""></script><script type="module" src="/m.mjs" async=""></script>
  resume output: <div hidden id="p1-S:0"><b>data</b></div><script>/*defines $RB,$RV,$RC*/$RC("p1-B:0","p1-S:0")</script>
  postponed bootstrap fields: {}
  shell + resume === renderToPipeableStream with the same options: true

[hole outside any boundary (root postponed)]
  static shell : ""
  resume output: <link rel="preload" as="script" fetchPriority="low" href="/a.js"/><link rel="preload" as="script" fetchPriority="low" href="/b.js"/><link rel="modulepreload" fetchPriority="low" href="/m.mjs"/><div><h2>static</h2><b>data</b></div><script id="_R_">window.BOOT=1</script><script src="/a.js" async=""></script><script src="/b.js" async=""></script><script type="module" src="/m.mjs" async=""></script>
  postponed bootstrap fields: {"c":"window.BOOT=1","s":["/a.js","/b.js"],"m":["/m.mjs"]}
  shell + resume === renderToPipeableStream with the same options: true
```

- **Which output:** the same rule as for a document root (ticket 01 section 4). With a non-empty static shell they are
  in the static shell and are cleared from the postponed state (`completeResumableState`, `FizzConfigDOM:754-759`);
  when the root is postponed they stay in the postponed state and the resume emits them. [ran] [source]
- **Where relative to the markup:** the bootstrap `<script>` tags come right after the root's markup and the `$RT`
  script, in the order `bootstrapScriptContent`, `bootstrapScripts`, `bootstrapModules` (`writeCompletedRoot` ends with
  `writeBootstrap`, `FizzConfigDOM:4587-4612`, `:4544-4559`). Their `<link rel="preload">` /
  `<link rel="modulepreload">` hints come **before** the root's markup: with no `<head>` to put them in, React writes
  resource hints at the start of the output, where the preamble would be (`writePreambleStart` flushes them,
  `FizzConfigDOM:5585-5697`). So the static shell no longer starts with the component's first element. [ran] [source]
- **The shell id moves to the first bootstrap script.** `id="_R_"` (with the prefix: `id="_p1-R_"`) is put on the first
  bootstrap script that React builds (`pushCompletedShellIdAttribute`, called from `createRenderState`,
  `FizzConfigDOM:419-428`, `:609`, `:666`), even though no `rel="expect"` link refers to it in a non-document render.
  [ran] [source]
- `renderToPipeableStream` with the same options gives the same bytes in all three cases. [ran]

## 3. Placement in a page

### Resume output after `</html>`, before `</body>`, and before the static shell [ran]

The component has three boundaries so that all three inline functions are used: one partly finished (`$RS` then
`$RC`), one plain (`$RC`), and one whose component throws during the resume (`$RX`).

```js
// e06-placement.js — static shell inside <div id="root"> of a hand-built page; resume output at different places.
const { React, h, S, never, pre, resume, clone } = require('./h');
const { load, sleep, short, noScripts } = require('./d');
function Hole({ data }) {
  return h('b', null, React.use(data));
}
function Boom({ go }) {
  if (go) throw new Error('fails at request time');
  return React.use(never);
}
const Card = ({ data, go }) =>
  h(
    'div',
    { className: 'card' },
    h('h2', null, 'static'),
    h(
      S,
      { fallback: h('i', null, 'loading A') },
      h('section', null, h('span', null, 'sibling'), h(Hole, { data })),
    ), // $RS + $RC
    h(S, { fallback: h('i', null, 'loading B') }, h(Hole, { data })), // $RC
    h(S, { fallback: h('i', null, 'loading C') }, h(Boom, { go })),
  ); // $RX
(async () => {
  const r = await pre(h(Card, { data: never, go: false }));
  const { out } = await resume(h(Card, { data: Promise.resolve('data'), go: true }), clone(r.postponed), {
    onError: () => 'DGST',
  });
  console.log('STATIC SHELL :', short(r.prelude));
  console.log('RESUME OUTPUT:', short(out));
  const head = '<!DOCTYPE html><html><head><title>Rails</title></head><body><header>Rails header</header>';
  const root = `<div id="root">${r.prelude}</div>`,
    footer = '<footer>Rails footer</footer>';
  const pages = {
    'resume output after </html>': head + root + footer + '</body></html>' + out,
    'resume output before </body>': head + root + footer + out + '</body></html>',
    'resume output BEFORE the static shell (wrong order)': head + out + root + footer + '</body></html>',
  };
  for (const [name, html] of Object.entries(pages)) {
    const errors = [];
    const dom = load(html, errors);
    await sleep(1000); // $RC reveals in a requestAnimationFrame / setTimeout batch
    const d = dom.window.document;
    console.log(`\n[${name}]\n  #root: ${noScripts(d.getElementById('root').innerHTML)}`);
    console.log(
      '  <body> children:',
      [...d.body.children]
        .map((e) => e.tagName.toLowerCase() + (e.id ? '#' + e.id : '') + (e.hidden ? '[hidden]' : ''))
        .join(' '),
    );
    console.log('  script errors:', errors);
  }
  process.exit(0);
})();
```

```text
STATIC SHELL : <div class="card"><h2>static</h2><!--$?--><template id="B:2"></template><i>loading A</i><!--/$--><!--$?--><template id="B:0"></template><i>loading B</i><!--/$--><!--$?--><template id="B:1"></template><i>loading C</i><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><div hidden id="S:2"><section><span>sibling</span><template id="P:3"></template></section></div>
RESUME OUTPUT: <script>/*defines $RX*/$RX("B:1","DGST")</script><div hidden id="S:3"><b>data</b></div><script>/*defines $RS*/$RS("S:3","P:3")</script><script>/*defines $RB,$RV,$RC*/$RC("B:2","S:2")</script><div hidden id="S:0"><b>data</b></div><script>$RC("B:0","S:0")</script>

[resume output after </html>]
  #root: <div class="card"><h2>static</h2><!--$--><section><span>sibling</span><b>data</b></section><!--/$--><!--$--><b>data</b><!--/$--><!--$!--><template id="B:1" data-dgst="DGST"></template><i>loading C</i><!--/$--></div>
  <body> children: header div#root footer script script script script
  script errors: []

[resume output before </body>]
  #root: <div class="card"><h2>static</h2><!--$--><section><span>sibling</span><b>data</b></section><!--/$--><!--$--><b>data</b><!--/$--><!--$!--><template id="B:1" data-dgst="DGST"></template><i>loading C</i><!--/$--></div>
  <body> children: header div#root footer script script script script
  script errors: []

[resume output BEFORE the static shell (wrong order)]
  #root: <div class="card"><h2>static</h2><!--$?--><template id="B:2"></template><i>loading A</i><!--/$--><!--$?--><template id="B:0"></template><i>loading B</i><!--/$--><!--$?--><template id="B:1"></template><i>loading C</i><!--/$--></div><div hidden="" id="S:2"><section><span>sibling</span><template id="P:3"></template></section></div>
  <body> children: header script script script script div#root footer
  script errors: [ "Cannot read properties of null (reading 'parentNode')" ]
```

- **After `</html>` and before `</body>` gave the same `#root`**, with the Rails `<footer>` between the static shell and
  the resume output in both. Both postponed boundaries show their content, the third is switched to client rendering
  (`<!--$!-->` with the digest), and no hidden `<div>` is left. jsdom put the nodes that followed `</html>` at the end
  of `<body>` (`header div#root footer script…`); the resume output's hidden `<div>`s are gone because `$RS`/`$RC`
  moved their children into `#root`. [ran]
- **The whole static shell sits inside the Rails container,** including what follows the component's closing tag: the
  `$RT` script and, for a partly finished boundary, the hidden `<div hidden id="S:2">`. The hidden `<div>` is removed
  when its boundary is revealed; the `$RT` script stays in `#root` after the component's markup (visible in E12). [ran]
- **Resume output before the static shell (wrong order):** nothing is revealed. `$RX` and `$RC` find no target and
  return; `$RS` throws `TypeError` because it does not check for a missing element; the static shell's hidden segment
  stays in `#root`. [ran]

### How each inline function finds its target [source]

All lookups are `document.getElementById` on the whole document; nothing is resolved relative to the script's own
position:

- **`$RC(boundaryId, segmentId)`** = `completeBoundary` (`InstrShared:408-461`): looks up the hidden
  `<div hidden id="S:n">` by `segmentId`, then `<template id="B:n">` by `boundaryId`. Segment not found: returns.
  Template not found: removes the hidden segment and returns. Otherwise sets the comment before the template to `$~`
  (queued), pushes `(template, segment)` onto the global array `$RB`, and, if that was the first pair, schedules
  `$RV($RB)`.
- **`$RV(batch)`** = `revealCompletedBoundaries` (`InstrShared:32-101`): no lookup. For each pair it detaches the
  segment, removes the template and the fallback nodes up to the matching `<!--/$-->` from `template.parentNode`,
  inserts the segment's children there, sets the start comment to `$`, and calls `_reactRetry` if hydration registered
  one. A pair whose template is already detached is skipped.
- **`$RS(segmentId, placeholderId)`** = `completeSegment` (`InstrShared:589-603`): looks up the hidden segment and the
  `<template id="P:n">` placeholder, moves the segment's children before the placeholder, removes both. No check for a
  missing element: it throws (E06 wrong order).
- **`$RX(boundaryId, digest, …)`** = `clientRenderBoundary` (`InstrShared:378-406`): looks up `<template id="B:n">`;
  returns if not found ("The user must have already navigated away from this tree"); otherwise sets the start comment
  to `$!` and stores the digest on the template.
- **`$RT`** (`fizz-instruction-set/ReactDOMFizzInlineShellTime.js`): no lookup;
  `requestAnimationFrame(() => { window['$RT'] = performance.now() })`.

`$RC` schedules the reveal with `requestAnimationFrame` if `$RT` is not yet a number, otherwise with `setTimeout`
until 300 ms after the last reveal (`FALLBACK_THROTTLE_MS`), except that between 2000 and 2300 ms after navigation
start it waits only until 2300 ms (`InstrShared:16-24`, `:439-459`). So the content moves into place where the
`<template id="B:n">` is, regardless of where the resume output was written, as long as the static shell was parsed
before the resume output's scripts run. [source]

## 4. Two roots on one page

The scripts in this section share one component. Each root has one boundary whose content has a finished sibling next
to the hole, so its static shell contains `B:0`, `S:0` and `P:1` and its resume output `S:1`; `Field` calls `useId`.

```js
// w.js — the component used by the two-root scripts, and two small extractors.
const { React, h, S } = require('./h');
function Field({ label }) {
  const id = React.useId();
  return h('label', { htmlFor: id }, label, h('input', { id }));
}
function Hole({ name, data }) {
  return h('b', null, name + ': ' + React.use(data), h(Field, { label: name + ' hole field' }));
}
// One boundary whose content has a finished sibling next to the hole: B:0, S:0 and P:1 in the shell, S:1 in the resume.
const Widget = ({ name, data }) =>
  h(
    'div',
    { className: 'widget' },
    h(Field, { label: name + ' static field' }),
    h(
      S,
      { fallback: h('i', null, 'loading ' + name) },
      h('section', null, h('span', null, name + ' sibling'), h(Hole, { name, data })),
    ),
  );
const ids = (html) => [...html.matchAll(/ id="([^"]*)"/g)].map((m) => m[1]).join(' ');
const calls = (html) => [...html.matchAll(/\$R[A-Z]\("[^)]*\)/g)].map((m) => m[0]).join(' ');
module.exports = { Widget, ids, calls };
```

### Ids with default options and with a distinct `identifierPrefix` [ran] [source]

Run with `NODE_ENV=development` so that hydration messages are not minified.

```js
// e07-two-roots.js — two independently prerendered and resumed roots on one page. Run as: node e07-two-roots.js default | prefixed
const { h, never, pre, resume, clone, req } = require('./h');
const { load, sleep, noScripts } = require('./d');
const { Widget, ids, calls } = require('./w');
(async () => {
  const mode = process.argv[2],
    opt = (name) => (mode === 'prefixed' ? { identifierPrefix: name.toLowerCase() + '-' } : {});
  const out = {};
  for (const name of ['A', 'B']) {
    const r = await pre(h(Widget, { name, data: never }), opt(name));
    const { out: res } = await resume(
      h(Widget, { name, data: Promise.resolve('data ' + name) }),
      clone(r.postponed),
    );
    console.log(
      `[${mode}] root ${name}: postponed.resumableState.idPrefix = ${JSON.stringify(r.postponed.resumableState.idPrefix)}`,
    );
    console.log(`  static shell ids: ${ids(r.prelude)}\n  resume ids: ${ids(res)} | calls: ${calls(res)}`);
    out[name] = { shell: r.prelude, res };
  }
  const page =
    '<!DOCTYPE html><html><head></head><body><header>Rails header</header>' +
    `<div id="root-a">${out.A.shell}</div><main>Rails content</main><div id="root-b">${out.B.shell}</div>` +
    '<footer>Rails footer</footer></body></html>' +
    out.A.res +
    out.B.res;
  const scriptErrors = [],
    dom = load(page, scriptErrors);
  await sleep(1000);
  const d = dom.window.document,
    show = (id) => noScripts(d.getElementById(id).innerHTML);
  console.log(
    `\n[${mode}] before hydration\n  #root-a: ${show('root-a')}\n  #root-b: ${show('root-b')}\n  script errors: ${JSON.stringify(scriptErrors)}`,
  );
  console.log(
    '  hidden divs left in <body>:',
    [...d.querySelectorAll('div[hidden]')]
      .map((e) => `${e.id} in ${e.parentNode.id || e.parentNode.tagName}`)
      .join(', ') || 'none',
  );
  const errors = [],
    orig = console.error;
  console.error = (...a) => errors.push('console.error: ' + String(a[0]).slice(0, 150));
  for (const name of ['A', 'B']) {
    req('react-dom/client').hydrateRoot(
      d.getElementById('root-' + name.toLowerCase()),
      h(Widget, { name, data: Promise.resolve('data ' + name) }),
      {
        ...opt(name),
        onRecoverableError: (e) => errors.push(`onRecoverableError (${name}): ` + e.message.slice(0, 150)),
      },
    );
  }
  await sleep(500);
  console.error = orig;
  console.log(
    `\n[${mode}] after hydration\n  #root-a: ${show('root-a')}\n  #root-b: ${show('root-b')}\n  errors:`,
    errors,
  );
  process.exit(0);
})();
```

```text
[default] root A: postponed.resumableState.idPrefix = ""
  static shell ids: _R_1_ B:0 S:0 P:1
  resume ids: S:1 _R_1a_ | calls: $RS("S:1","P:1") $RC("B:0","S:0")
[default] root B: postponed.resumableState.idPrefix = ""
  static shell ids: _R_1_ B:0 S:0 P:1
  resume ids: S:1 _R_1a_ | calls: $RS("S:1","P:1") $RC("B:0","S:0")

[default] before hydration
  #root-a: <div class="widget"><label for="_R_1_">A static field<input id="_R_1_"></label><!--$--><section><span>A sibling</span><b>A: data A<label for="_R_1a_">A hole field<input id="_R_1a_"></label></b></section><!--/$--></div>
  #root-b: <div class="widget"><label for="_R_1_">B static field<input id="_R_1_"></label><!--$?--><template id="B:0"></template><i>loading B</i><!--/$--></div><div hidden="" id="S:0"><section><span>B sibling</span><b>B: data B<label for="_R_1a_">B hole field<input id="_R_1a_"></label></b></section></div>
  script errors: []
  hidden divs left in <body>: S:0 in root-b

[default] after hydration
  #root-a: <div class="widget"><label for="_R_1_">A static field<input id="_R_1_"></label><!--$--><section><span>A sibling</span><b>A: data A<label for="_R_1a_">A hole field<input id="_R_1a_"></label></b></section><!--/$--></div>
  #root-b: <div class="widget"><label for="_R_1_">B static field<input id="_R_1_"></label><section><span>B sibling</span><b>B: data B<label for="_r_0_">B hole field<input id="_r_0_"></label></b></section></div><div hidden="" id="S:0"><section><span>B sibling</span><b>B: data B<label for="_R_1a_">B hole field<input id="_R_1a_"></label></b></section></div>
  errors: [
  'onRecoverableError (B): The server could not finish this Suspense boundary, likely due to an error during server rendering. Switched to client rendering.'
]
```

```text
[prefixed] root A: postponed.resumableState.idPrefix = "a-"
  static shell ids: _a-R_1_ a-B:0 a-S:0 a-P:1
  resume ids: a-S:1 _a-R_1a_ | calls: $RS("a-S:1","a-P:1") $RC("a-B:0","a-S:0")
[prefixed] root B: postponed.resumableState.idPrefix = "b-"
  static shell ids: _b-R_1_ b-B:0 b-S:0 b-P:1
  resume ids: b-S:1 _b-R_1a_ | calls: $RS("b-S:1","b-P:1") $RC("b-B:0","b-S:0")

[prefixed] before hydration
  #root-a: <div class="widget"><label for="_a-R_1_">A static field<input id="_a-R_1_"></label><!--$--><section><span>A sibling</span><b>A: data A<label for="_a-R_1a_">A hole field<input id="_a-R_1a_"></label></b></section><!--/$--></div>
  #root-b: <div class="widget"><label for="_b-R_1_">B static field<input id="_b-R_1_"></label><!--$--><section><span>B sibling</span><b>B: data B<label for="_b-R_1a_">B hole field<input id="_b-R_1a_"></label></b></section><!--/$--></div>
  script errors: []
  hidden divs left in <body>: none

[prefixed] after hydration
  #root-a: <div class="widget"><label for="_a-R_1_">A static field<input id="_a-R_1_"></label><!--$--><section><span>A sibling</span><b>A: data A<label for="_a-R_1a_">A hole field<input id="_a-R_1a_"></label></b></section><!--/$--></div>
  #root-b: <div class="widget"><label for="_b-R_1_">B static field<input id="_b-R_1_"></label><!--$--><section><span>B sibling</span><b>B: data B<label for="_b-R_1a_">B hole field<input id="_b-R_1a_"></label></b></section><!--/$--></div>
  errors: []
```

- **Which ids:** each render numbers its boundaries, segments and placeholders from 0 and builds `useId` values from
  the tree position, so two roots with default options produce identical ids: `B:0`, `S:0`, `P:1` in both static
  shells, `S:1` in both resume outputs, `useId` `_R_1_` and `_R_1a_` in both. With bootstrap scripts both would also
  carry `id="_R_"` (section 2). [ran]
- **What goes wrong with default ids (all scripts in one parse):** root A's scripts run first and work. Root B's
  `$RS("S:1","P:1")` also works, because A's `S:1` and `P:1` were already removed by A's `$RS`. Root B's
  `$RC("B:0","S:0")` finds root A's `<template id="B:0">` and A's hidden `S:0` (A's reveal is queued but has not run,
  so both are still in the document) and queues A's pair a second time. Root B's boundary stays on its fallback, and
  B's finished content is left in a hidden `<div id="S:0">` inside `#root-b`. The duplicate `useId` values also leave
  two `<input id="_R_1_">` elements, and two `<label for="_R_1_">`, on the page. [ran]
- **Hydration after that:** root A hydrates without errors. Root B's boundary is still `<!--$?-->` after the document
  finished loading, which the client treats as a server failure (`isSuspenseInstanceFallback`,
  `FiberConfigDOM:4326-4334`): `onRecoverableError` receives "The server could not finish this Suspense boundary …
  Switched to client rendering." (`ReactFiberBeginWork.js:2997-3040`, in `packages/react-reconciler/src`), the boundary
  is rendered on the client (its `useId` becomes a client id, `_r_0_`), and the stray hidden `<div id="S:0">` stays in
  `#root-b` after hydration. [ran] [source]
- **With `identifierPrefix` `a-` / `b-` at `prerender`,** every id is prefixed: `a-B:0`, `a-S:0`, `a-P:1`, `a-S:1`,
  `_a-R_1_` (the boundary, segment and placeholder prefixes are `idPrefix + 'B:'` etc., `FizzConfigDOM:500-502`;
  `useId` is `'_' + idPrefix + 'R_' + …`, `makeId`, `FizzConfigDOM:1155-1173`; the shell id is
  `'_' + idPrefix + 'R_'`, `FizzConfigDOM:5549-5562`). The prefix is stored in the postponed state as
  `resumableState.idPrefix` (`"a-"`, `"b-"` above), and the resume reads it from there (`createRenderState` takes
  `idPrefix` from the resumable state, `FizzConfigDOM:414`). Both roots completed, nothing was left hidden, and both
  hydrated with no errors (each `hydrateRoot` given the same `identifierPrefix`). [ran] [source]
- **What `identifierPrefix` does not prefix:** the inline runtime globals (`$RB`, `$RV`, `$RC`, `$RS`, `$RX`, `$RT`, and
  `$RM`/`$RR` for stylesheets) are plain `window` properties (`fizz-instruction-set/ReactDOMFizzInline*.js`). Their
  sharing is covered below. [source]

### Arrival order and timing with default ids [ran]

The default-id failure depends on what is still in the document when root B's scripts run.

```js
// e08-late-arrival.js — default ids: does root B's resume still collide when it arrives after root A's reveal ran?
const { h, never, pre, resume, clone } = require('./h');
const { load, sleep, noScripts } = require('./d');
const { Widget } = require('./w');
function inject(dom, html) {
  // append nodes as if they arrived later in the response; appended scripts run
  const d = dom.window.document,
    t = d.createElement('template');
  t.innerHTML = html;
  for (const n of [...t.content.childNodes]) {
    if (n.nodeName === 'SCRIPT') {
      const s = d.createElement('script');
      s.textContent = n.textContent;
      d.body.appendChild(s);
    } else d.body.appendChild(n);
  }
}
(async () => {
  const out = {};
  for (const name of ['A', 'B']) {
    const r = await pre(h(Widget, { name, data: never }));
    out[name] = {
      shell: r.prelude,
      res: (await resume(h(Widget, { name, data: Promise.resolve('data ' + name) }), clone(r.postponed))).out,
    };
  }
  for (const gap of [0, 1000]) {
    const dom = load(
      `<!DOCTYPE html><html><head></head><body><div id="root-a">${out.A.shell}</div><div id="root-b">${out.B.shell}</div></body></html>` +
        out.A.res,
    );
    await sleep(gap); // gap = 0: B's resume arrives before A's reveal ran; 1000: after
    inject(dom, out.B.res);
    await sleep(1000);
    const d = dom.window.document,
      show = (id) => noScripts(d.getElementById(id).innerHTML).replace(/<label.*?<\/label>/g, '<label/>');
    console.log(
      `[root B's resume ${gap} ms after root A's]\n  #root-a: ${show('root-a')}\n  #root-b: ${show('root-b')}`,
    );
  }
  process.exit(0);
})();
```

```text
[root B's resume 0 ms after root A's]
  #root-a: <div class="widget"><label/><!--$--><section><span>A sibling</span><b>A: data A<label/></b></section><!--/$--></div>
  #root-b: <div class="widget"><label/><!--$?--><template id="B:0"></template><i>loading B</i><!--/$--></div><div hidden="" id="S:0"><section><span>B sibling</span><b>B: data B<label/></b></section></div>
[root B's resume 1000 ms after root A's]
  #root-a: <div class="widget"><label/><!--$--><section><span>A sibling</span><b>A: data A<label/></b></section><!--/$--></div>
  #root-b: <div class="widget"><label/><!--$--><section><span>B sibling</span><b>B: data B<label/></b></section><!--/$--></div>
```

When root B's resume arrives after root A's reveal has run, A's `B:0` template and `S:0` segment are gone and B's
scripts find B's own elements, so it works. (`inject` re-creates `<script>` elements so that jsdom runs them; this
stands in for bytes arriving later in a streamed response.) [ran]

```js
// e09-reverse-order.js — default ids: root B's resume output arrives before root A's (A's boundary still pending).
const { h, never, pre, resume, clone } = require('./h');
const { load, sleep, noScripts } = require('./d');
const { Widget } = require('./w');
(async () => {
  const out = {};
  for (const name of ['A', 'B']) {
    const r = await pre(h(Widget, { name, data: never }));
    out[name] = {
      shell: r.prelude,
      res: (await resume(h(Widget, { name, data: Promise.resolve('data ' + name) }), clone(r.postponed))).out,
    };
  }
  const shells = `<!DOCTYPE html><html><head></head><body><div id="root-a">${out.A.shell}</div><div id="root-b">${out.B.shell}</div></body></html>`;
  for (const [name, html] of [
    ['only B resumed', shells + out.B.res],
    ['B resumed, then A', shells + out.B.res + out.A.res],
  ]) {
    const dom = load(html);
    await sleep(1000);
    const d = dom.window.document,
      show = (id) => noScripts(d.getElementById(id).innerHTML).replace(/<label.*?<\/label>/g, '<label/>');
    console.log(`[${name}]\n  #root-a: ${show('root-a')}\n  #root-b: ${show('root-b')}`);
  }
  process.exit(0);
})();
```

```text
[only B resumed]
  #root-a: <div class="widget"><label/><!--$--><section><span>A sibling</span><b>B: data B<label/></b></section><!--/$--></div>
  #root-b: <div class="widget"><label/><!--$?--><template id="B:0"></template><i>loading B</i><!--/$--></div><div hidden="" id="S:0"><section><span>B sibling</span><template id="P:1"></template></section></div>
[B resumed, then A]
  #root-a: <div class="widget"><label/><!--$--><section><span>A sibling</span><b>B: data B<label/></b></section><!--/$--></div>
  #root-b: <div class="widget"><label/><!--$?--><template id="B:0"></template><i>loading B</i><!--/$--></div><div hidden="" id="S:0"><section><span>B sibling</span><b>A: data A<label/></b></section></div>
```

When root B's resume output comes first, its `$RS("S:1","P:1")` finds root A's placeholder `P:1` (first in document
order) and moves **B's request-time content into root A's segment**, and its `$RC("B:0","S:0")` then reveals root A's
boundary. Root A shows "A sibling" next to "B: data B". When A's resume follows, A's `$RS` finds root B's `P:1` and
moves A's content into B's hidden segment; A's `$RC("B:0","S:0")` again finds root A's template and segment (still in
the document, waiting in the reveal batch), so root B stays on its fallback. [ran]

### One stored static shell used for two copies of a component [ran]

```js
// e10-two-copies.js — one stored static shell (identifierPrefix "w-") used for two copies of the same component on one page.
const { h, never, pre, resume, clone, req } = require('./h');
const { load, sleep, noScripts } = require('./d');
const { Widget, ids } = require('./w');
(async () => {
  const r = await pre(h(Widget, { name: 'W', data: never }), { identifierPrefix: 'w-' }); // prerendered once, stored
  const stored = JSON.stringify(r.postponed);
  const res1 = (
    await resume(h(Widget, { name: 'W', data: Promise.resolve('copy 1 data') }), JSON.parse(stored))
  ).out;
  const res2 = (
    await resume(h(Widget, { name: 'W', data: Promise.resolve('copy 2 data') }), JSON.parse(stored))
  ).out;
  console.log(
    'static shell ids (both copies):',
    ids(r.prelude),
    '\nresume 1 ids:',
    ids(res1),
    '\nresume 2 ids:',
    ids(res2),
  );
  const dom = load(
    `<!DOCTYPE html><html><head></head><body><div id="copy-1">${r.prelude}</div><div id="copy-2">${r.prelude}</div></body></html>` +
      res1 +
      res2,
  );
  await sleep(1000);
  const d = dom.window.document,
    show = (id) => noScripts(d.getElementById(id).innerHTML).replace(/<label.*?<\/label>/g, '<label/>');
  console.log(`before hydration\n  #copy-1: ${show('copy-1')}\n  #copy-2: ${show('copy-2')}`);
  const errors = [],
    orig = console.error;
  console.error = (...a) => errors.push('console.error: ' + String(a[0]).slice(0, 150));
  for (const n of [1, 2])
    req('react-dom/client').hydrateRoot(
      d.getElementById('copy-' + n),
      h(Widget, { name: 'W', data: Promise.resolve(`copy ${n} data`) }),
      {
        identifierPrefix: 'w-',
        onRecoverableError: (e) => errors.push(`onRecoverableError (copy ${n}): ` + e.message.slice(0, 150)),
      },
    );
  await sleep(500);
  console.error = orig;
  console.log(
    `after hydration\n  #copy-1: ${show('copy-1')}\n  #copy-2: ${show('copy-2')}\n  errors:`,
    errors,
  );
  process.exit(0);
})();
```

```text
static shell ids (both copies): _w-R_1_ w-B:0 w-S:0 w-P:1
resume 1 ids: w-S:1 _w-R_1a_
resume 2 ids: w-S:1 _w-R_1a_
before hydration
  #copy-1: <div class="widget"><label/><!--$--><section><span>W sibling</span><b>W: copy 1 data<label/></b></section><!--/$--></div>
  #copy-2: <div class="widget"><label/><!--$?--><template id="w-B:0"></template><i>loading W</i><!--/$--></div><div hidden="" id="w-S:0"><section><span>W sibling</span><b>W: copy 2 data<label/></b></section></div>
after hydration
  #copy-1: <div class="widget"><label/><!--$--><section><span>W sibling</span><b>W: copy 1 data<label/></b></section><!--/$--></div>
  #copy-2: <div class="widget"><label/><section><span>W sibling</span><b>W: copy 2 data<label/></b></section></div><div hidden="" id="w-S:0"><section><span>W sibling</span><b>W: copy 2 data<label/></b></section></div>
  errors: [
  'onRecoverableError (copy 2): The server could not finish this Suspense boundary, likely due to an error during server rendering. Switched to client rendering.'
]
```

The ids are part of the stored static shell bytes and of the postponed state, so both copies carry the same prefixed
ids and the second copy fails the same way as two default-option roots (E07), with the same dependence on order and
timing (E08, E09). `identifierPrefix` cannot be changed at resume time (ticket 01 E10: a prefix passed to the resume is
ignored). [ran]

### Inline runtime definitions shared by two renders [ran] [source]

Each render decides alone whether to write a function's definition: it checks bits in its own
`resumableState.instructions` (`SentCompleteSegmentFunction`, `SentCompleteBoundaryFunction`,
`SentClientRenderFunction`, `FizzConfigDOM:128-137`; checked at `:4941-4945`, `:5063-5070`, `:5171-5175`). A static
shell that already wrote `$RC` sets the bit in the postponed state, and the resume then only calls `$RC`. No render
looks at what another render wrote. The definitions themselves are global assignments, `window['$RB'] = []`,
`window['$RV'] = …`, `window['$RC'] = …` (`fizz-instruction-set/ReactDOMFizzInlineCompleteBoundary.js:8-12`), so a
later render overwrites them with the same code. One assignment resets state: `$RB = []`. A reveal already scheduled
holds the old array (`$RV.bind(null, $RB)`, `InstrShared:444`, `:458`), so the reset does not drop it.

E11 uses distinct prefixes (so ids do not interfere) and a root A whose static shell itself defines `$RC` (a finished
boundary larger than 500 bytes and than `progressiveChunkSize: 100` is sent as a hidden segment with `$RC` in the
static shell, `isEligibleForOutlining`, `FizzServer:511-527`, `:5932-5940`), so root A's resume calls `$RC` without
defining it while root B's resume defines it.

```js
// e11-runtime-defs.js — inline runtime definitions ($RB/$RV/$RC/$RS) when two renders share a page (distinct prefixes).
const { React, h, S, never, pre, resume, clone } = require('./h');
const { load, sleep, noScripts, short } = require('./d');
const { Widget } = require('./w');
const later = (v, ms) => new Promise((r) => setTimeout(() => r(v), ms));
const fast = later('fast', 2);
function Fast() {
  return h('p', null, React.use(fast) + ' ' + 'x'.repeat(600));
} // >500 bytes: outlined when it exceeds progressiveChunkSize
function Hole({ data }) {
  return h('b', null, React.use(data));
}
const RootA = ({ data }) =>
  h('div', null, h(S, { fallback: 'f1' }, h(Fast)), h(S, { fallback: 'loading A' }, h(Hole, { data })));
function inject(dom, html) {
  // same as e08
  const d = dom.window.document,
    t = d.createElement('template');
  t.innerHTML = html;
  for (const n of [...t.content.childNodes]) {
    if (n.nodeName === 'SCRIPT') {
      const s = d.createElement('script');
      s.textContent = n.textContent;
      d.body.appendChild(s);
    } else d.body.appendChild(n);
  }
}
(async () => {
  const a = await pre(h(RootA, { data: never }), { identifierPrefix: 'a-', progressiveChunkSize: 100 });
  const resA = (await resume(h(RootA, { data: Promise.resolve('data A') }), clone(a.postponed))).out;
  const b = await pre(h(Widget, { name: 'B', data: never }), { identifierPrefix: 'b-' });
  const resB = (await resume(h(Widget, { name: 'B', data: Promise.resolve('data B') }), clone(b.postponed)))
    .out;
  const x = (s) => short(s).replace(/x{10,}/g, 'x…');
  console.log(
    'shell A :',
    x(a.prelude),
    '\nresume A:',
    x(resA),
    '\nshell B :',
    x(b.prelude),
    '\nresume B:',
    x(resB),
  );
  const A = `<div id="root-a">${a.prelude}</div>`,
    B = `<div id="root-b">${b.prelude}</div>`,
    top = '<!DOCTYPE html><html><head></head><body>';
  const pages = {
    '1. shell A, shell B, </html>, resume A, resume B': top + A + B + '</body></html>' + resA + resB,
    "2. shell A, resume A, shell B, resume B (A's resume before B's shell)":
      top + A + resA + B + resB + '</body></html>',
    "3. shell B, resume B, shell A, resume A (A's shell redefines after B's resume)":
      top + B + resB + A + resA + '</body></html>',
  };
  const report = (name, dom, errors) => {
    const d = dom.window.document,
      show = (id) =>
        noScripts(d.getElementById(id).innerHTML)
          .replace(/x{10,}/g, 'x…')
          .replace(/<label.*?<\/label>/g, '<label/>');
    console.log(
      `\n[${name}]\n  #root-a: ${show('root-a')}\n  #root-b: ${show('root-b')}\n  script errors: ${JSON.stringify(errors)}`,
    );
  };
  for (const [name, html] of Object.entries(pages)) {
    const errors = [],
      dom = load(html, errors);
    await sleep(1000);
    report(name, dom, errors);
  }
  // 4. resume B runs `$RB=[]` while root A's reveal is already scheduled with setTimeout (after $RT was set)
  const errors = [],
    dom = load(top + A + B + '</body></html>', errors);
  await sleep(100);
  inject(dom, resA);
  const queued = dom.window.$RB.length;
  await sleep(1);
  inject(dom, resB);
  await sleep(1000);
  report(`4. shells, 100 ms, resume A ($RB had ${queued} entries), 1 ms, resume B`, dom, errors);
  process.exit(0);
})();
```

```text
shell A : <div><!--$?--><template id="a-B:1"></template>f1<!--/$--><!--$?--><template id="a-B:0"></template>loading A<!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><div hidden id="a-S:1"><p>fast x…</p></div><script>/*defines $RB,$RV,$RC*/$RC("a-B:1","a-S:1")</script>
resume A: <div hidden id="a-S:0"><b>data A</b></div><script>$RC("a-B:0","a-S:0")</script>
shell B : <div class="widget"><label for="_b-R_1_">B static field<input id="_b-R_1_"/></label><!--$?--><template id="b-B:0"></template><i>loading B</i><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><div hidden id="b-S:0"><section><span>B sibling</span><template id="b-P:1"></template></section></div>
resume B: <div hidden id="b-S:1"><b>B: data B<label for="_b-R_1a_">B hole field<input id="_b-R_1a_"/></label></b></div><script>/*defines $RS*/$RS("b-S:1","b-P:1")</script><script>/*defines $RB,$RV,$RC*/$RC("b-B:0","b-S:0")</script>

[1. shell A, shell B, </html>, resume A, resume B]
  #root-a: <div><!--$--><p>fast x…</p><!--/$--><!--$--><b>data A</b><!--/$--></div>
  #root-b: <div class="widget"><label/><!--$--><section><span>B sibling</span><b>B: data B<label/></b></section><!--/$--></div>
  script errors: []

[2. shell A, resume A, shell B, resume B (A's resume before B's shell)]
  #root-a: <div><!--$--><p>fast x…</p><!--/$--><!--$--><b>data A</b><!--/$--></div>
  #root-b: <div class="widget"><label/><!--$--><section><span>B sibling</span><b>B: data B<label/></b></section><!--/$--></div>
  script errors: []

[3. shell B, resume B, shell A, resume A (A's shell redefines after B's resume)]
  #root-a: <div><!--$--><p>fast x…</p><!--/$--><!--$--><b>data A</b><!--/$--></div>
  #root-b: <div class="widget"><label/><!--$--><section><span>B sibling</span><b>B: data B<label/></b></section><!--/$--></div>
  script errors: []

[4. shells, 100 ms, resume A ($RB had 2 entries), 1 ms, resume B]
  #root-a: <div><!--$--><p>fast x…</p><!--/$--><!--$--><b>data A</b><!--/$--></div>
  #root-b: <div class="widget"><label/><!--$--><section><span>B sibling</span><b>B: data B<label/></b></section><!--/$--></div>
  script errors: []
```

- In every order, including root A's resume output before root B's static shell and B's resume redefining `$RB`
  while A's reveal was queued, both roots completed with no script errors. [ran]
- A render skips a definition only because its own static shell wrote it, so the only way to call an undefined
  function is to place a render's resume output before its own static shell (E06 wrong order). [source] [ran]
- The static shell of root A here shows the fallback `f1` for a boundary whose content is already in the static
  shell; the inline `$RC` reveals it in the browser. A static shell is therefore not always free of runtime scripts or
  hidden segments. [ran]

## 5. `hydrateRoot` on the `<div>` [ran] [source]

The page layout is the same in both modes: the inline part goes inside `<div id="root">`, the rest after `</html>`.
For `renderToPipeableStream` the inline part is the first chunk written, as React on Rails streams it today. Bootstrap
scripts and `identifierPrefix` are on so that the container also holds the `<link>` and bootstrap `<script>` tags.

```js
// e12-hydrate-div.js — hydrateRoot(<div id="root">) on static shell + resume output vs renderToPipeableStream output.
// Run as: node e12-hydrate-div.js ppr | live   (one mode per process; the page layout is the same in both)
const { React, h, S, never, pre, resume, clone, Server, req } = require('./h');
const { Writable } = require('stream');
const { load, sleep, noScripts } = require('./d');
function Hole({ data }) {
  const [n, setN] = React.useState(0),
    id = React.useId();
  return h('button', { id, onClick: () => setN(n + 1) }, React.use(data) + ' clicks=' + n);
}
const Card = ({ data }) =>
  h(
    'div',
    { className: 'card' },
    h('h2', { id: React.useId() }, 'static'),
    h(S, { fallback: h('i', null, 'loading') }, h(Hole, { data })),
  );
const opts = { bootstrapScripts: ['/client.js'], identifierPrefix: 'c-' };
const chunks = (el) =>
  new Promise((res) => {
    // renderToPipeableStream, keeping chunk boundaries
    const list = [],
      w = new Writable({
        write(c, _e, cb) {
          list.push(String(c));
          cb();
        },
      });
    w.on('finish', () => res(list));
    const s = Server.renderToPipeableStream(el, {
      ...opts,
      onShellReady() {
        s.pipe(w);
      },
    });
  });
(async () => {
  const mode = process.argv[2],
    data = new Promise((r) => setTimeout(() => r('hello'), 30));
  let first, rest;
  if (mode === 'ppr') {
    const r = await pre(h(Card, { data: never }), opts);
    first = r.prelude;
    rest = (await resume(h(Card, { data }), clone(r.postponed))).out;
  } else {
    const list = await chunks(h(Card, { data }));
    first = list[0];
    rest = list.slice(1).join(''); // first chunk inline in the page, later chunks after </html>
  }
  console.log(
    `[${mode}] inline part : ${first.replace(/<script>\$RB[\s\S]*?<\/script>/, '<script>…</script>')}`,
  );
  console.log(
    `[${mode}] after </html>: ${rest.replace(/<script>\$RB[\s\S]*?(\$RC\([^)]*\))<\/script>/, '<script>…$1</script>')}`,
  );
  const dom = load(
    `<!DOCTYPE html><html><head></head><body><header>Rails header</header><div id="root">${first}</div><footer>Rails footer</footer></body></html>${rest}`,
  );
  await sleep(1000);
  const root = dom.window.document.getElementById('root'),
    show = () => root.innerHTML.replace(/<script>[^<]{60,}<\/script>/g, '<script>…</script>');
  console.log(`[${mode}] #root before hydration: ${show()}`);
  const errors = [],
    orig = console.error;
  console.error = (...a) => errors.push('console.error: ' + String(a[0]).slice(0, 150));
  req('react-dom/client').hydrateRoot(root, h(Card, { data }), {
    identifierPrefix: 'c-',
    onRecoverableError: (e) => errors.push('onRecoverableError: ' + e.message.slice(0, 150)),
  });
  await sleep(300);
  root.querySelector('button').dispatchEvent(new dom.window.MouseEvent('click', { bubbles: true }));
  await sleep(100);
  console.error = orig;
  console.log(`[${mode}] #root after hydration + 1 click: ${show()}\n[${mode}] errors:`, errors);
  process.exit(0);
})();
```

Output with `NODE_ENV=development` (so that React's console warnings are active):

```text
[ppr] inline part : <link rel="preload" as="script" fetchPriority="low" href="/client.js"/><div class="card"><h2 id="_c-R_0_">static</h2><!--$?--><template id="c-B:0"></template><i>loading</i><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script src="/client.js" id="_c-R_" async=""></script>
[ppr] after </html>: <div hidden id="c-S:0"><button id="_c-R_5_">hello clicks=0</button></div><script>…$RC("c-B:0","c-S:0")</script>
[ppr] #root before hydration: <link rel="preload" as="script" fetchpriority="low" href="/client.js"><div class="card"><h2 id="_c-R_0_">static</h2><!--$--><button id="_c-R_5_">hello clicks=0</button><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script src="/client.js" id="_c-R_" async=""></script>
[ppr] #root after hydration + 1 click: <link rel="preload" as="script" fetchpriority="low" href="/client.js"><div class="card"><h2 id="_c-R_0_">static</h2><!--$--><button id="_c-R_5_">hello clicks=1</button><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script src="/client.js" id="_c-R_" async=""></script>
[ppr] errors: []

[live] inline part : <link rel="preload" as="script" fetchPriority="low" href="/client.js"/><div class="card"><h2 id="_c-R_0_">static</h2><!--$?--><template id="c-B:0"></template><i>loading</i><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script src="/client.js" id="_c-R_" async=""></script>
[live] after </html>: <div hidden id="c-S:0"><button id="_c-R_5_">hello clicks=0</button></div><script>…$RC("c-B:0","c-S:0")</script>
[live] #root before hydration: <link rel="preload" as="script" fetchpriority="low" href="/client.js"><div class="card"><h2 id="_c-R_0_">static</h2><!--$--><button id="_c-R_5_">hello clicks=0</button><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script src="/client.js" id="_c-R_" async=""></script>
[live] #root after hydration + 1 click: <link rel="preload" as="script" fetchpriority="low" href="/client.js"><div class="card"><h2 id="_c-R_0_">static</h2><!--$--><button id="_c-R_5_">hello clicks=1</button><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script src="/client.js" id="_c-R_" async=""></script>
[live] errors: []
```

- **Same result:** the static shell equals the first chunk of `renderToPipeableStream`, the resume output equals the
  rest, and the DOM before hydration, the `useId` values, the DOM after hydration and the working click handler are the
  same in both. No `onRecoverableError` call and no `console.error` in either. [ran]
- **Extra nodes in the container:** the `<link rel="preload">` before the component's markup and the `$RT` and
  bootstrap `<script>` tags after it are not part of the React tree. Hydration of a root container skips elements whose
  tag does not match ("In root or singleton parents we skip past mismatched instances", `canHydrateInstance`,
  `FiberConfigDOM:4082-4105`) and never deletes leftover nodes of the root ("With float we never clear the Root",
  `popHydrationState`, `ReactFiberHydrationContext.js:781-798` in `packages/react-reconciler/src`). They stay in the
  container after hydration, as in the output. The same applies to the stray hidden `<div>` of E07 and E10. [ran]
  [source]

## Not determined

- **Real browsers.** Every DOM result above comes from jsdom 22.1.0. In particular, where a browser's parser puts
  nodes that follow `</html>`, and the timing of the `requestAnimationFrame`/`setTimeout` reveal batch (which decides
  whether the default-id collision of E07/E08 occurs), were not checked in a browser.
- **Hydration that starts before the resume output arrives.** jsdom parses the whole string at once and fires
  `DOMContentLoaded` right after, so a "static shell parsed, client bundle running, resume output still to come" state
  could not be produced. From the source only: while the document is loading, a pending boundary waits for
  `DOMContentLoaded` or for `$RC` to call `_reactRetry` (`registerSuspenseInstanceRetry`, `FiberConfigDOM:4371-4401`);
  once the document is no longer loading, a still-pending boundary is client-rendered as a server failure
  (`isSuspenseInstanceFallback`, `FiberConfigDOM:4326-4334`).
- **Hydration after the cross-root content case (E09)** was not run.
- **Stylesheets inside boundaries** (`$RR`, `$RM`, `precedence`) with two roots on a page were not tested. `$RM` is
  reset by each render's definition (`window['$RM'] = new Map()`,
  `fizz-instruction-set/ReactDOMFizzInlineCompleteBoundaryWithStyles.js:5`) and re-seeded from
  `link[data-precedence]` elements on each call (`InstrShared:472-486`); the effect of a reset with two roots was not
  measured.
- **Two different React versions on one page** (different `$RC` implementations overwriting each other) and the
  view-transition variant of `$RV` were not tested.
