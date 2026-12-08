# Experiments for the rule that ends the partial prerender (React 19.3.1, Next.js 16.5.0)

- **Ticket:** 06 (grilling). Written 2026-12-07 and 2026-12-08. E02, E03 and E04 ran on 2026-12-04. E05, E06 and E07
  ran on 2026-12-07. E08 and E09 ran on 2026-12-08.
- **React version:** `react` and `react-dom` 19.3.1 as resolved from `packages/react-on-rails-pro` (E02, E03).
  `react-server-dom-webpack` 19.3.1 from the root `node_modules`, with the `react` and `react-dom` 19.3.1 copies in its
  own `node_modules` (E04, E05).
- **Next.js version (E07, E08, E09):** 16.5.0, in copies of the test app of `nextjs-ppr.md`. The Next.js source paths
  are relative to `packages/next/src/` at the tag `v16.5.0`.
- **Evidence label:** every result in this note is **[ran]**: the script was run and its real output is pasted. Each
  script of E02 to E06 ran five or six times, and every run of one script printed the same lines. E07, E08 and E09 ran
  once. Their sections name each statement that comes from the Next.js source or docs and was not run.
- **Node:** 24.22.3 (`ASDF_NODEJS_VERSION=24.22.3`), with `NODE_ENV=production`.
- **Numbering:** E01 was a first version of E02 written with `React.createElement`. E02 replaces it, so E01 is not
  pasted.
- **Where the scripts lived:** E02, E03 and E04 were files in a session scratch folder that no longer exists. E05 and
  E06 ran from standard input and wrote no file. E07, E08 and E09 ran in copies of the Next.js test app in a temporary
  folder of the session. Every script and every new route is pasted in full here.

## Question

React leaves a part for the resume in one way only: the part is still pending when the `signal` given to `prerender`
aborts. Which parts are in the static shell for each moment of the abort?

## Short answer

1. **Speed does not show which part depends on the request (E02).** A part that reads a file is left for the resume
   when the abort comes after 0 ms, and is in the static shell when the abort comes after 20 ms. A part that waits for
   a promise that never resolves is left for the resume at every abort moment. React's `onError` names the component of
   each part that is pending at the abort.
2. **A value that arrives over time needs one macrotask (E03).** After the value arrives, React needs one macrotask to
   render the part. An abort in the same tick or in a microtask leaves the part as a fallback. When the code that
   delivers values rejects the missing values before the abort, the pending part becomes an error and the postponed
   state is `null`.
3. **A cache hit from memory finishes before an abort that comes one macrotask after the start (E04).** A cache hit
   from a store that answers after 5 ms does not.
4. **The same holds when an RSC render feeds an HTML render (E05).** With an abort one macrotask after the start, the
   static shell holds the sync part, the microtask part and the cache hit from memory. With an abort two or three
   macrotasks after the start, the static shell also holds a part that waits for a zero-delay timer.
5. **A component asks for an async prop only when React runs the line that asks (E06).** A child below a pending
   component does not run, so its prop is not asked for before the abort. A prop that the top component asks for is
   asked for before the abort, also when only a child below a pending component waits for the value.

6. **Next.js gives the error for a pending part outside `<Suspense>` also during a request (E07).** The request gets
   status 500, and Next.js stores nothing.
7. **A cached component in Next.js can take a request-dependent component as `children`, but cannot render one itself
   (E08).** On `main`, the cache key builder of `unstable_cache` throws for a React element.
8. **A client component in Next.js gets request data from the server component above it (E09).** The server component
   passes a value or a promise. A client component that reads request data with a hook is rendered in the browser.

A macrotask is one callback that the Node event loop runs, for example a `setImmediate` callback or a `setTimeout`
callback. Node runs all waiting promise callbacks before it starts the next macrotask.

## How the scripts were run

`<repo>` is the root of this worktree. E02 and E03 were compiled and run like this, in a folder that held the script
and a `node_modules` link:

```bash
ln -sfn <repo>/packages/react-on-rails-pro/node_modules node_modules
<repo>/node_modules/.bin/esbuild e02-abort-moment.jsx --jsx=automatic --format=esm --outfile=e02-abort-moment.mjs
NODE_ENV=production node e02-abort-moment.mjs
```

E04 needs the `react-server` condition:

```bash
mkdir -p node_modules
ln -sfn <repo>/node_modules/react-server-dom-webpack/node_modules/react node_modules/react
ln -sfn <repo>/node_modules/react-server-dom-webpack/node_modules/react-dom node_modules/react-dom
ln -sfn <repo>/node_modules/react-server-dom-webpack node_modules/react-server-dom-webpack
<repo>/node_modules/.bin/esbuild e04-cache-hit.jsx --jsx=automatic --format=esm --outfile=e04-cache-hit.mjs
NODE_ENV=production node --conditions react-server e04-cache-hit.mjs
```

E05 is one plain JavaScript file. It runs from `<repo>`, because it reads `process.cwd()`:

```bash
node - < e05-chain.js
```

## E02: the abort moment decides where a part goes

```jsx
// e02-abort-moment.jsx: React 19.3.1. Which parts are in the static shell for each abort moment?
import fs from 'node:fs';
import { Suspense, use } from 'react';
import { prerenderToNodeStream } from 'react-dom/static';

// Starts the work of one part when the part renders for the first time. Then waits for the work.
// `run` holds the promises of one partial prerender.
function waitFor(run, name, start) {
  run[name] ??= start();
  return use(run[name]);
}

function Microtasks({ run }) {
  waitFor(run, 'Microtasks', async () => {
    await null;
    await null;
    await null;
  });
  return <p>Microtasks=done</p>;
}

function Timer0({ run }) {
  waitFor(run, 'Timer0', () => new Promise((resolve) => setTimeout(resolve, 0)));
  return <p>Timer0=done</p>;
}

function ReadFile({ run }) {
  waitFor(run, 'ReadFile', () => fs.promises.readFile(process.argv[1]));
  return <p>ReadFile=done</p>;
}

function Timer50({ run }) {
  waitFor(run, 'Timer50', () => new Promise((resolve) => setTimeout(resolve, 50)));
  return <p>Timer50=done</p>;
}

function Never({ run }) {
  waitFor(run, 'Never', () => new Promise(() => {}));
  return <p>Never=done</p>;
}

function Page({ run }) {
  return (
    <div>
      <p>Sync=done</p>
      <Suspense fallback={<i>Microtasks=fallback</i>}>
        <Microtasks run={run} />
      </Suspense>
      <Suspense fallback={<i>Timer0=fallback</i>}>
        <Timer0 run={run} />
      </Suspense>
      <Suspense fallback={<i>ReadFile=fallback</i>}>
        <ReadFile run={run} />
      </Suspense>
      <Suspense fallback={<i>Timer50=fallback</i>}>
        <Timer50 run={run} />
      </Suspense>
      <Suspense fallback={<i>Never=fallback</i>}>
        <Never run={run} />
      </Suspense>
    </div>
  );
}

async function partialPrerender(delayMs) {
  const controller = new AbortController();
  const pendingAtAbort = [];
  const result = prerenderToNodeStream(<Page run={{}} />, {
    signal: controller.signal,
    // React calls onError one time for each part that is still pending at the abort.
    onError(error, info) {
      const firstStackLine = info.componentStack.trim().split('\n')[0].trim(); // "at Never (file:line:column)"
      pendingAtAbort.push(firstStackLine.split(' ')[1]);
    },
  });
  setTimeout(() => controller.abort(new Error('partial prerender ended')), delayMs);

  const { prelude, postponed } = await result;
  prelude.setEncoding('utf8');
  let staticShell = '';
  for await (const chunk of prelude) staticShell += chunk;
  return { staticShell, postponed, pendingAtAbort };
}

const NAMES = ['Sync', 'Microtasks', 'Timer0', 'ReadFile', 'Timer50', 'Never'];

for (const delayMs of [0, 20, 100]) {
  const { staticShell, postponed, pendingAtAbort } = await partialPrerender(delayMs);
  console.log(`\nsetTimeout(abort, ${delayMs})`);
  console.log(
    '  in the static shell :',
    NAMES.filter((name) => staticShell.includes(`${name}=done`)).join(', '),
  );
  console.log(
    '  left for the resume :',
    NAMES.filter((name) => !staticShell.includes(`${name}=done`)).join(', '),
  );
  console.log('  onError components  :', pendingAtAbort.join(', '));
  console.log('  postponed state is null:', postponed === null);
  if (delayMs === 20) console.log('  static shell:', staticShell);
  await new Promise((resolve) => setTimeout(resolve, 120)); // lets the timers of this run finish
}
```

```text
setTimeout(abort, 0)
  in the static shell : Sync, Microtasks
  left for the resume : Timer0, ReadFile, Timer50, Never
  onError components  : Timer0, ReadFile, Timer50, Never
  postponed state is null: false

setTimeout(abort, 20)
  in the static shell : Sync, Microtasks, Timer0, ReadFile
  left for the resume : Timer50, Never
  onError components  : Timer50, Never
  postponed state is null: false
  static shell: <div><p>Sync=done</p><!--$--><p>Microtasks=done</p><!--/$--><!--$--><p>Timer0=done</p><!--/$--><!--$--><p>ReadFile=done</p><!--/$--><!--$?--><template id="B:0"></template><i>Timer50=fallback</i><!--/$--><!--$?--><template id="B:1"></template><i>Never=fallback</i><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script>

setTimeout(abort, 100)
  in the static shell : Sync, Microtasks, Timer0, ReadFile, Timer50
  left for the resume : Never
  onError components  : Never
  postponed state is null: false
```

- `ReadFile` does real I/O. Its place changes with the abort moment.
- `Never` is the only part that is left for the resume at all three abort moments.
- `onError` receives one call for each pending part. The first line of `info.componentStack` names the component.

## E03: a value that arrives during the render

`createAsyncProps` is a small copy of `AsyncPropsManager` on `main`
(`packages/react-on-rails-pro/src/AsyncPropsManager.ts`). It keeps one promise for each prop name. Its `endStream()`
rejects every prop that did not arrive, as `AsyncPropsManager.endStream()` does (`AsyncPropsManager.ts:147-160`).

```jsx
// e03-async-prop-abort.jsx: React 19.3.1, HTML render only.
// The value "books" arrives 30 ms after the start. The value "user" never arrives.
import { Suspense, use } from 'react';
import { prerenderToNodeStream } from 'react-dom/static';

// One promise per prop name. AsyncPropsManager on main works in the same way.
function createAsyncProps() {
  const controllers = {};
  function controllerFor(name) {
    if (!controllers[name]) {
      const controller = {};
      controller.promise = new Promise((resolve, reject) => {
        controller.resolve = resolve;
        controller.reject = reject;
      });
      controller.promise.catch(() => {}); // stops the "unhandled rejection" warning of Node in this script
      controllers[name] = controller;
    }
    return controllers[name];
  }
  return {
    get: (name) => controllerFor(name).promise,
    set: (name, value) => controllerFor(name).resolve(value),
    // Same effect as endStream() on main: rejects every prop that did not arrive.
    endStream() {
      for (const [name, controller] of Object.entries(controllers)) {
        controller.reject(new Error(`The async prop "${name}" was not received`));
      }
    },
  };
}

function Books({ asyncProps }) {
  const books = use(asyncProps.get('books'));
  return <p>Books=done:{books.join(', ')}</p>;
}

function User({ asyncProps }) {
  const user = use(asyncProps.get('user'));
  return <p>User=done:{user.name}</p>;
}

function Page({ asyncProps }) {
  return (
    <div>
      <h1>Sync=done</h1>
      <Suspense fallback={<i>Books=fallback</i>}>
        <Books asyncProps={asyncProps} />
      </Suspense>
      <Suspense fallback={<i>User=fallback</i>}>
        <User asyncProps={asyncProps} />
      </Suspense>
    </div>
  );
}

// `afterDelivery(abort, asyncProps)` runs in the same tick as the delivery of "books".
async function partialPrerender(afterDelivery) {
  const asyncProps = createAsyncProps();
  const controller = new AbortController();
  const errors = [];
  const result = prerenderToNodeStream(<Page asyncProps={asyncProps} />, {
    signal: controller.signal,
    onError(error) {
      errors.push(error.message);
    },
  });
  setTimeout(() => {
    asyncProps.set('books', ['Clean Code']);
    afterDelivery(() => controller.abort(new Error('partial prerender ended')), asyncProps);
  }, 30);

  const { prelude, postponed } = await result;
  prelude.setEncoding('utf8');
  let staticShell = '';
  for await (const chunk of prelude) staticShell += chunk;
  return { staticShell, postponed, errors };
}

const CASES = {
  'abort in the same tick as the delivery': (abort) => abort(),
  'abort in a microtask after the delivery': (abort) => queueMicrotask(abort),
  'abort in setImmediate after the delivery': (abort) => setImmediate(abort),
  'abort in setTimeout 0 after the delivery': (abort) => setTimeout(abort, 0),
  'endStream() first, then abort in setImmediate': (abort, asyncProps) => {
    asyncProps.endStream();
    setImmediate(abort);
  },
  'abort in setImmediate, then endStream()': (abort, asyncProps) => {
    setImmediate(() => {
      abort();
      asyncProps.endStream();
    });
  },
};

for (const [label, afterDelivery] of Object.entries(CASES)) {
  const { staticShell, postponed, errors } = await partialPrerender(afterDelivery);
  console.log(`\n${label}`);
  console.log('  Books in the static shell:', staticShell.includes('Books=done'));
  console.log('  postponed state is null  :', postponed === null);
  console.log('  onError messages         :', JSON.stringify(errors));
  console.log('  static shell:', staticShell.replace(/<script>.*?<\/script>/gs, '<script>…</script>'));
}
```

```text
abort in the same tick as the delivery
  Books in the static shell: false
  postponed state is null  : false
  onError messages         : ["partial prerender ended","partial prerender ended"]
  static shell: <div><h1>Sync=done</h1><!--$?--><template id="B:0"></template><i>Books=fallback</i><!--/$--><!--$?--><template id="B:1"></template><i>User=fallback</i><!--/$--></div><script>…</script>

abort in a microtask after the delivery
  Books in the static shell: false
  postponed state is null  : false
  onError messages         : ["partial prerender ended","partial prerender ended"]
  static shell: <div><h1>Sync=done</h1><!--$?--><template id="B:0"></template><i>Books=fallback</i><!--/$--><!--$?--><template id="B:1"></template><i>User=fallback</i><!--/$--></div><script>…</script>

abort in setImmediate after the delivery
  Books in the static shell: true
  postponed state is null  : false
  onError messages         : ["partial prerender ended"]
  static shell: <div><h1>Sync=done</h1><!--$--><p>Books=done:<!-- -->Clean Code</p><!--/$--><!--$?--><template id="B:0"></template><i>User=fallback</i><!--/$--></div><script>…</script>

abort in setTimeout 0 after the delivery
  Books in the static shell: true
  postponed state is null  : false
  onError messages         : ["partial prerender ended"]
  static shell: <div><h1>Sync=done</h1><!--$--><p>Books=done:<!-- -->Clean Code</p><!--/$--><!--$?--><template id="B:0"></template><i>User=fallback</i><!--/$--></div><script>…</script>

endStream() first, then abort in setImmediate
  Books in the static shell: true
  postponed state is null  : true
  onError messages         : ["The async prop \"user\" was not received"]
  static shell: <div><h1>Sync=done</h1><!--$--><p>Books=done:<!-- -->Clean Code</p><!--/$--><!--$!--><template></template><i>User=fallback</i><!--/$--></div>

abort in setImmediate, then endStream()
  Books in the static shell: true
  postponed state is null  : false
  onError messages         : ["The async prop \"user\" was not received"]
  static shell: <div><h1>Sync=done</h1><!--$--><p>Books=done:<!-- -->Clean Code</p><!--/$--><!--$?--><template id="B:0"></template><i>User=fallback</i><!--/$--></div><script>…</script>
```

- React needs one macrotask after the delivery to render `Books`.
- When `endStream()` runs before the abort, `User` becomes an error. React writes the boundary as `<!--$!-->`, which
  means that the browser renders it. The postponed state is `null`, so nothing is left to resume.
- When the abort runs before `endStream()`, `User` is left for the resume.
- Limit: the script uses the HTML render only. On `main`, a component reads an async prop in the RSC render.

## E04: a cache hit in the RSC render

`replayHit` copies the hit path of `unstable_cache` on `main`
(`packages/react-on-rails-pro/src/cache/unstable_cache.ts:68-73`). The copy leaves out the line
`await getClientRenderer()`. After its first call, `getClientRenderer()` returns a stored promise
(`packages/react-on-rails-pro/src/cache/manifestLoader.ts:37-60`).

```jsx
// e04-cache-hit.jsx: React 19.3.1, RSC render only. Run with: node --conditions react-server e04-cache-hit.mjs
// Does a cache hit finish before an abort that comes one macrotask after the start of the render?
import { PassThrough } from 'node:stream';
import { Suspense } from 'react';
import { createFromNodeStream } from 'react-server-dom-webpack/client.node';
import { renderToPipeableStream } from 'react-server-dom-webpack/server';
import { prerenderToNodeStream } from 'react-server-dom-webpack/static';

const clientManifest = {}; // no client components in this script
const consumerManifest = { moduleMap: {}, serverModuleMap: null, moduleLoading: null };

// Copy of chunksToNodeStream in unstable_cache.ts:34-41.
function chunksToNodeStream(chunks) {
  const stream = new PassThrough();
  for (const chunk of chunks) stream.push(chunk);
  stream.push(null);
  return stream;
}

// Makes one cache entry: the RSC payload bytes of a small tree. The MISS path of unstable_cache stores the same thing.
function makeEntry(tree) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    const stream = new PassThrough();
    stream.on('data', (chunk) => chunks.push(chunk));
    stream.on('end', () => resolve({ value: chunks }));
    stream.on('error', reject);
    renderToPipeableStream(tree, clientManifest).pipe(stream);
  });
}

// Copy of the HIT path in unstable_cache.ts:68-73. `get` stands for handler.get(cacheKey).
async function replayHit(get) {
  const entry = await get();
  return createFromNodeStream(chunksToNodeStream(entry.value), consumerManifest);
}

// The store answers like InMemoryLRUCacheHandler.get: an async function that reads a Map.
function InMemoryHit({ entry }) {
  return replayHit(async () => entry);
}

// The store answers after 5 ms. A Redis read also waits for the network.
function SlowStoreHit({ entry }) {
  return replayHit(() => new Promise((resolve) => setTimeout(() => resolve(entry), 5)));
}

async function Never() {
  await new Promise(() => {});
  return <p>Never=done</p>;
}

function Page({ inMemoryEntry, slowStoreEntry }) {
  return (
    <div>
      <p>Sync=done</p>
      <Suspense fallback={<i>InMemoryHit=fallback</i>}>
        <InMemoryHit entry={inMemoryEntry} />
      </Suspense>
      <Suspense fallback={<i>SlowStoreHit=fallback</i>}>
        <SlowStoreHit entry={slowStoreEntry} />
      </Suspense>
      <Suspense fallback={<i>Never=fallback</i>}>
        <Never />
      </Suspense>
    </div>
  );
}

async function rscPrerender(scheduleAbort, entries) {
  const controller = new AbortController();
  const result = prerenderToNodeStream(<Page {...entries} />, clientManifest, { signal: controller.signal });
  scheduleAbort(() => controller.abort(new Error('partial prerender ended')));
  const { prelude } = await result;
  prelude.setEncoding('utf8');
  let payload = '';
  for await (const chunk of prelude) payload += chunk;
  return payload;
}

const entries = {
  inMemoryEntry: await makeEntry(<p>InMemoryHit=done</p>),
  slowStoreEntry: await makeEntry(<p>SlowStoreHit=done</p>),
};

const MOMENTS = {
  'setImmediate(abort)': (abort) => setImmediate(abort),
  'setTimeout(abort, 0)': (abort) => setTimeout(abort, 0),
  'setTimeout(abort, 20)': (abort) => setTimeout(abort, 20),
};
const NAMES = ['Sync', 'InMemoryHit', 'SlowStoreHit', 'Never'];

for (const [label, scheduleAbort] of Object.entries(MOMENTS)) {
  const payload = await rscPrerender(scheduleAbort, entries);
  console.log(`\n${label}`);
  console.log(
    '  finished in the RSC payload:',
    NAMES.filter((name) => payload.includes(`${name}=done`)).join(', '),
  );
  if (label === 'setTimeout(abort, 0)') console.log(payload.replace(/^/gm, '    '));
  await new Promise((resolve) => setTimeout(resolve, 40));
}
```

```text
setImmediate(abort)
  finished in the RSC payload: Sync, InMemoryHit

setTimeout(abort, 0)
  finished in the RSC payload: Sync, InMemoryHit
    1:"$Sreact.suspense"
    0:["$","div",null,{"children":[["$","p",null,{"children":"Sync=done"}],["$","$1",null,{"fallback":["$","i",null,{"children":"InMemoryHit=fallback"}],"children":"$L2"}],["$","$1",null,{"fallback":["$","i",null,{"children":"SlowStoreHit=fallback"}],"children":"$L3"}],["$","$1",null,{"fallback":["$","i",null,{"children":"Never=fallback"}],"children":"$L4"}]]}]
    2:["$","p",null,{"children":"InMemoryHit=done"}]


setTimeout(abort, 20)
  finished in the RSC payload: Sync, InMemoryHit, SlowStoreHit
```

- A hit from memory finishes before the abort. A hit from a store that answers after 5 ms does not.
- In the payload, `$L3` and `$L4` are references to rows that React never wrote. Ticket 02 describes them.
- Limit: the script uses React's RSC `prerenderToNodeStream`. `react-on-rails-rsc` 19.3.2 does not export it (ticket
  02).

## E05: an RSC render that feeds an HTML render

The script builds two bundles in one Node process, as `main` does: an RSC bundle with the `react-server` condition,
and an HTML bundle. Each bundle holds its own copy of React. The RSC bundle renders with `renderToPipeableStream`,
which is the function that `main` calls (`packages/react-on-rails-pro/src/capabilities/proRSC.ts:166-167`).

The script runs each abort moment in two orders:

- **A:** the RSC render and the HTML render run at the same time. One callback aborts the HTML render and then the RSC
  render.
- **B:** the RSC render runs first and is aborted. The script keeps the bytes that the RSC render wrote before its
  abort. The HTML render then reads the kept bytes from a stream that never ends, and is aborted at the same kind of
  moment. Next.js uses this order (`research/nextjs-ppr.md`, section 2).

```js
// e05-chain.js (driver). React 19.3.1. Two bundles in one Node process, as on main:
// an RSC bundle (condition react-server) and an HTML bundle. No file is written.
const { execFileSync } = require('node:child_process');
const { PassThrough } = require('node:stream');
const W = process.cwd();
const RESOLVE_DIR = W + '/node_modules/react-server-dom-webpack';

const RSC_SOURCE = `
import { PassThrough } from 'node:stream';
import { Suspense } from 'react';
import { createFromNodeStream } from 'react-server-dom-webpack/client.node';
import { renderToPipeableStream } from 'react-server-dom-webpack/server';

const clientManifest = {};
const consumerManifest = { moduleMap: {}, serverModuleMap: null, moduleLoading: null };

function chunksToNodeStream(chunks) {
  const stream = new PassThrough();
  for (const chunk of chunks) stream.push(chunk);
  stream.push(null);
  return stream;
}

// Copy of the HIT path in unstable_cache.ts:68-73, with a store that answers from memory.
async function replayHit(entry) {
  const found = await (async () => entry)();
  return createFromNodeStream(chunksToNodeStream(found.value), consumerManifest);
}

function InMemoryHit({ entry }) {
  return replayHit(entry);
}

async function Microtasks() {
  await null;
  await null;
  await null;
  return <p>Microtasks=done</p>;
}

async function Timer0() {
  await new Promise((resolve) => setTimeout(resolve, 0));
  return <p>Timer0=done</p>;
}

async function Never() {
  await new Promise(() => {});
  return <p>Never=done</p>;
}

function Page({ entry }) {
  return (
    <div>
      <p>Sync=done</p>
      <Suspense fallback={<i>Microtasks=fallback</i>}>
        <Microtasks />
      </Suspense>
      <Suspense fallback={<i>InMemoryHit=fallback</i>}>
        <InMemoryHit entry={entry} />
      </Suspense>
      <Suspense fallback={<i>Timer0=fallback</i>}>
        <Timer0 />
      </Suspense>
      <Suspense fallback={<i>Never=fallback</i>}>
        <Never />
      </Suspense>
    </div>
  );
}

// One cache entry: the RSC payload bytes of a small tree.
export function createEntry() {
  return new Promise((resolve, reject) => {
    const chunks = [];
    const stream = new PassThrough();
    stream.on('data', (chunk) => chunks.push(chunk));
    stream.on('end', () => resolve({ value: chunks }));
    stream.on('error', reject);
    renderToPipeableStream(<p>InMemoryHit=done</p>, clientManifest).pipe(stream);
  });
}

// Starts the RSC render with renderToPipeableStream. main uses the same function (proRSC.ts:166-167).
export function startRscRender(entry) {
  const stream = new PassThrough();
  const { pipe, abort } = renderToPipeableStream(<Page entry={entry} />, clientManifest, { onError() {} });
  pipe(stream);
  return { stream, abort: () => abort(new Error('partial prerender ended')) };
}
`;

const HTML_SOURCE = `
import { use } from 'react';
import { prerenderToNodeStream } from 'react-dom/static';
import { createFromNodeStream } from 'react-server-dom-webpack/client.node';

const consumerManifest = { moduleMap: {}, serverModuleMap: null, moduleLoading: null };

function Root({ payload }) {
  return use(payload);
}

// The HTML render reads the RSC payload stream. scheduleAbort decides the moment of the abort.
export async function htmlPrerender(rscStream, scheduleAbort) {
  const payload = createFromNodeStream(rscStream, consumerManifest);
  const controller = new AbortController();
  const result = prerenderToNodeStream(<Root payload={payload} />, {
    signal: controller.signal,
    onError() {},
  });
  scheduleAbort(() => controller.abort(new Error('partial prerender ended')));
  const { prelude, postponed } = await result;
  prelude.setEncoding('utf8');
  let staticShell = '';
  for await (const chunk of prelude) staticShell += chunk;
  return { staticShell, postponed };
}
`;

function bundle(source, conditions) {
  const args = [
    '--bundle',
    '--platform=node',
    '--format=cjs',
    '--loader=jsx',
    '--jsx=automatic',
    '--define:process.env.NODE_ENV="production"',
    '--log-level=error',
  ];
  if (conditions) args.push('--conditions=' + conditions);
  // esbuild resolves the imports of stdin from its working directory.
  const code = execFileSync(W + '/node_modules/.bin/esbuild', args, {
    input: source,
    cwd: RESOLVE_DIR,
    maxBuffer: 64 * 1024 * 1024,
  });
  const mod = { exports: {} };
  new Function('require', 'module', 'exports', code.toString())(require, mod, mod.exports);
  return mod.exports;
}

const RSC = bundle(RSC_SOURCE, 'react-server');
const HTML = bundle(HTML_SOURCE, null);

const NAMES = ['Sync', 'Microtasks', 'InMemoryHit', 'Timer0', 'Never'];
const MOMENTS = {
  '1 x setImmediate': (fn) => setImmediate(fn),
  '2 x setImmediate': (fn) => setImmediate(() => setImmediate(fn)),
  '3 x setImmediate': (fn) => setImmediate(() => setImmediate(() => setImmediate(fn))),
  '1 x setTimeout 0': (fn) => setTimeout(fn, 0),
  '2 x setTimeout 0': (fn) => setTimeout(() => setTimeout(fn, 0), 0),
  'setTimeout 20': (fn) => setTimeout(fn, 20),
};
const report = (label, { staticShell, postponed }) => {
  const done = NAMES.filter((name) => staticShell.includes(name + '=done'));
  const text = staticShell === '' ? '(empty static shell)' : done.join(', ');
  console.log(
    '  ' +
      label.padEnd(18) +
      ' in the static shell: ' +
      text +
      (postponed === null ? '  [postponed state is null]' : ''),
  );
};

(async () => {
  const entry = await RSC.createEntry();
  await new Promise((resolve) => setTimeout(resolve, 20));

  console.log('A. The RSC render and the HTML render run at the same time. One abort ends both.');
  for (const [label, schedule] of Object.entries(MOMENTS)) {
    const rsc = RSC.startRscRender(entry);
    const result = await HTML.htmlPrerender(rsc.stream, (abortHtml) =>
      schedule(() => {
        abortHtml(); // the HTML render first, so that pending parts are postponed
        rsc.abort();
      }),
    );
    report(label, result);
    await new Promise((resolve) => setTimeout(resolve, 40));
  }

  console.log(
    'B. The RSC render runs first. Then the HTML render reads the kept bytes (the order in Next.js).',
  );
  for (const [label, schedule] of Object.entries(MOMENTS)) {
    const rsc = RSC.startRscRender(entry);
    const kept = [];
    let stopped = false;
    rsc.stream.on('data', (chunk) => {
      if (!stopped) kept.push(chunk);
    });
    await new Promise((resolve) =>
      schedule(() => {
        stopped = true;
        rsc.abort();
        resolve();
      }),
    );
    const neverEnds = new PassThrough();
    for (const chunk of kept) neverEnds.write(chunk);
    const result = await HTML.htmlPrerender(neverEnds, (abortHtml) => schedule(abortHtml));
    report(label, result);
    await new Promise((resolve) => setTimeout(resolve, 40));
  }
})().catch((error) => {
  console.error('FAILED:', error);
  process.exit(1);
});
```

```text
A. The RSC render and the HTML render run at the same time. One abort ends both.
  1 x setImmediate   in the static shell: Sync, Microtasks, InMemoryHit
  2 x setImmediate   in the static shell: Sync, Microtasks, InMemoryHit
  3 x setImmediate   in the static shell: Sync, Microtasks, InMemoryHit, Timer0
  1 x setTimeout 0   in the static shell: Sync, Microtasks, InMemoryHit
  2 x setTimeout 0   in the static shell: Sync, Microtasks, InMemoryHit, Timer0
  setTimeout 20      in the static shell: Sync, Microtasks, InMemoryHit, Timer0
B. The RSC render runs first. Then the HTML render reads the kept bytes (the order in Next.js).
  1 x setImmediate   in the static shell: Sync, Microtasks, InMemoryHit
  2 x setImmediate   in the static shell: Sync, Microtasks, InMemoryHit
  3 x setImmediate   in the static shell: Sync, Microtasks, InMemoryHit, Timer0
  1 x setTimeout 0   in the static shell: Sync, Microtasks, InMemoryHit
  2 x setTimeout 0   in the static shell: Sync, Microtasks, InMemoryHit, Timer0
  setTimeout 20      in the static shell: Sync, Microtasks, InMemoryHit, Timer0
```

- One macrotask after the start is enough for a cache hit from memory to pass through both renders.
- A longer wait lets a part that waits for a zero-delay timer into the static shell.
- Orders A and B gave the same lines.

## E06: which async props a component asked for before the abort

`createAsyncProps` keeps one record for each prop name that a component asked for, as `AsyncPropsManager` on `main`
does (`packages/react-on-rails-pro/src/AsyncPropsManager.ts:258-286`). No value arrives in this script. The script
aborts one macrotask after the start and prints the names that have a record.

```js
// e06-asked-props.js (driver). React 19.3.1, RSC render only. No file is written.
// Which async prop names did a component ask for before the abort?
const { execFileSync } = require('node:child_process');
const W = process.cwd();
const RESOLVE_DIR = W + '/node_modules/react-server-dom-webpack';

const RSC_SOURCE = `
import { PassThrough } from 'node:stream';
import { Suspense } from 'react';
import { renderToPipeableStream } from 'react-server-dom-webpack/server';

// Small copy of AsyncPropsManager: one record for each prop name that a component asked for.
// No value arrives in this script, as in a partial prerender that is aborted after one macrotask.
function createAsyncProps() {
  const records = {};
  return {
    get(name) {
      records[name] ??= { resolved: false, promise: new Promise(() => {}) };
      return records[name].promise;
    },
    pendingNames: () => Object.keys(records).filter((name) => !records[name].resolved),
  };
}

// Case 1: the child calls asyncProps.get('recommendations') itself.
async function RecommendationsWithOwnCall({ asyncProps }) {
  const list = await asyncProps.get('recommendations');
  return <p>{list.length} recommendations</p>;
}

async function DashboardA({ asyncProps }) {
  await asyncProps.get('currentUser'); // request-dependent: does not arrive in the partial prerender
  return <RecommendationsWithOwnCall asyncProps={asyncProps} />;
}

// Case 2: the top component calls asyncProps.get('recommendations') and passes the promise down.
async function RecommendationsWithPromise({ items }) {
  const list = await items;
  return <p>{list.length} recommendations</p>;
}

async function DashboardB({ user, items }) {
  await user;
  return <RecommendationsWithPromise items={items} />;
}

function PageB({ asyncProps }) {
  return <DashboardB user={asyncProps.get('currentUser')} items={asyncProps.get('recommendations')} />;
}

const PAGES = {
  'case 1: the child calls get("recommendations")': DashboardA,
  'case 2: the top component calls get("recommendations")': PageB,
};
export const LABELS = Object.keys(PAGES);

export function run(label) {
  return new Promise((resolve) => {
    const asyncProps = createAsyncProps();
    const Page = PAGES[label];
    const { pipe, abort } = renderToPipeableStream(
      <div>
        <Suspense fallback={<i>fallback</i>}>
          <Page asyncProps={asyncProps} />
        </Suspense>
      </div>,
      {},
      { onError() {} },
    );
    pipe(new PassThrough().resume());
    setImmediate(() => {
      const pending = asyncProps.pendingNames();
      abort(new Error('partial prerender ended'));
      resolve(pending);
    });
  });
}
`;

const args = [
  '--bundle',
  '--platform=node',
  '--format=cjs',
  '--loader=jsx',
  '--jsx=automatic',
  '--define:process.env.NODE_ENV="production"',
  '--log-level=error',
  '--conditions=react-server',
];
const code = execFileSync(W + '/node_modules/.bin/esbuild', args, {
  input: RSC_SOURCE,
  cwd: RESOLVE_DIR,
  maxBuffer: 64 * 1024 * 1024,
});
const mod = { exports: {} };
new Function('require', 'module', 'exports', code.toString())(require, mod, mod.exports);
const RSC = mod.exports;

(async () => {
  for (const label of RSC.LABELS) {
    const pending = await RSC.run(label);
    console.log(label);
    console.log('  asked for and pending at the abort:', pending.join(', '));
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
})().catch((error) => {
  console.error('FAILED:', error);
  process.exit(1);
});
```

```text
case 1: the child calls get("recommendations")
  asked for and pending at the abort: currentUser
case 2: the top component calls get("recommendations")
  asked for and pending at the abort: currentUser, recommendations
```

- Case 1: `DashboardA` waits for `currentUser`. React never runs `RecommendationsWithOwnCall`, so no component asks
  for `recommendations`.
- Case 2: `PageB` is a sync component. It asks for both props when React runs it. Only `RecommendationsWithPromise`,
  below the pending `DashboardB`, waits for the value of `recommendations`.

## E07: Next.js gives the error for a part outside Suspense also during a request

**Question.** `next build` fails when a part outside every `<Suspense>` boundary is pending at the abort
(`nextjs-ppr.md`, section 3). Does Next.js give the same error when it runs the partial prerender during a request?

**Answer.** Yes. The request gets status 500 and the Next.js error page. The server log holds the same message as the
build. Nothing is stored, so the next request fails in the same way.

**How it was run.** Next.js 16.5.0, Node v24.22.3, a copy of the test app of `nextjs-ppr.md` with two new routes. Both
routes have the same code:

```jsx
// app/late-a/page.jsx and app/late-b/page.jsx
import { cookies } from 'next/headers';

// With READ_COOKIE_OUTSIDE unset (as during `next build`), the page reads no request data.
// With READ_COOKIE_OUTSIDE=1 (set only for `next start`), it reads a cookie outside every <Suspense> boundary.
export default async function Page() {
  if (process.env.READ_COOKIE_OUTSIDE === '1') {
    const theme = (await cookies()).get('theme')?.value ?? 'none';
    return <p id="late">theme {theme}</p>;
  }
  return <p id="late">no cookie read</p>;
}
```

```js
// app/api/revalidate-late/route.js
import { revalidatePath } from 'next/cache';

export async function POST() {
  revalidatePath('/late-b');
  return Response.json({ revalidated: true });
}
```

Steps:

1. `next build` without the variable. The build passed and listed both routes as `○ (Static)`.
2. Deleted the stored files of `/late-a` (`.next/server/app/late-a.html`, `.meta`, `.rsc`, `.segments`).
3. `READ_COOKIE_OUTSIDE=1 next start -H 127.0.0.1 -p 3577`.
4. Requested the routes with `curl` and the header `Cookie: theme=dark`.

**Output.**

```text
=== late-a request 1 (stored files deleted)
status 500, first byte 0.126020s, total 0.126149s, 5100 bytes
  body start: <!DOCTYPE html><html id="__next_error__"><head>…
=== late-a request 2
status 500, first byte 0.036090s, total 0.036223s, 5100 bytes
=== late-b request 1 (stored entry from the build)
status 200, first byte 0.007823s, total 0.007953s, 5250 bytes
  header x-nextjs-cache: HIT
  body has <p id="late">: <p id="late">no cookie read</p>
=== POST /api/revalidate-late
status 200
=== late-b request 2 (first after revalidatePath)
status 500, first byte 0.032752s, total 0.032894s, 5100 bytes
=== late-b request 3
status 500, first byte 0.032237s, total 0.032371s, 5100 bytes
```

The server log holds this block four times, once for each request that got status 500:

```text
Error: Route "/late-a": Next.js encountered uncached or runtime data during prerendering.

`fetch(...)`, `cookies()`, `headers()`, `params`, `searchParams`, or `connection()` accessed outside of `<Suspense>`
prevents the route from being prerendered, blocking the page load and leading to a slower user experience.

Ways to fix this:
  - [stream] Provide a placeholder with `<Suspense fallback={...}>` around the data access
  - [cache] For uncached data (`fetch`, database calls): cache the access with `"use cache"` (does not apply to `connection()`)
  - [block] Set `export const instant = false` to allow a blocking route
…
⨯ tv [Error]
    …
    at async rF.handleRevalidate (…/next/dist/compiled/next-server/app-page-turbo.runtime.prod.js:18:17374)
    … {
  code: 'NEXT_STATIC_GEN_BAILOUT'
}
```

After the run, `.next/server/app/` held no stored files for `/late-a`.

**Source.** Paths are relative to `packages/next/src/` at the tag `v16.5.0`.

- `server/app-render/app-render.tsx:10174` calls `throwIfDisallowedDynamic` after the final render. No condition around
  the call asks whether the render runs in `next build`.
- `server/app-render/dynamic-rendering-validation.ts:838-908` logs the errors and throws `StaticGenBailoutError`. It
  returns early only when the route allows an empty static shell (`instant = false`) or has a `<Suspense>` boundary
  above `<body>`.
- `server/app-render/app-render.tsx:10472` throws the error again when the render runs in `next build`. That stops the
  build.
- `server/app-render/app-render.tsx:10523-10545` handles the same error during a request. It sets the status code 500
  and renders the error page.

**Limits.** The route passed the build only because an environment variable switched the cookie read on later. A path
with a URL parameter that `generateStaticParams` does not list was not run. `next dev` was not run. Regeneration after a
`revalidate` time was not run.

## E08: a request-dependent component inside a cached component

**Question.** In Next.js, a component with `use cache` has a request-dependent component inside it. Is that an error?
What does `unstable_cache` on `main` do in the same two arrangements?

**Answer.** It depends on who renders the inner component.

- The cached component renders it in its own JSX: `next build` fails.
- The cached component gets it as `children` from its parent: no error. The cached output is in the static shell, and
  the inner component is left for the resume.
- On `main`, an `unstable_cache` function cannot take `children`. The cache key builder throws.

**How it was run.** Next.js 16.5.0, Node v24.22.3, the same copy of the test app as in E07. The two routes were built
one at a time.

```jsx
// app/nested-children/page.jsx
import { Suspense } from 'react';
import { cookies } from 'next/headers';

// Request-dependent: reads a cookie.
async function Theme() {
  const theme = (await cookies()).get('theme')?.value ?? 'none';
  return <p id="theme">theme {theme}</p>;
}

// Cached. It does not render Theme itself. It gets it from its parent as `children`.
async function CachedFrame({ children }) {
  'use cache';
  return (
    <section id="frame">
      <p id="cached">cached at {new Date().toISOString()}</p>
      {children}
    </section>
  );
}

export default function Page() {
  return (
    <CachedFrame>
      <Suspense fallback={<p id="theme-fallback">loading theme</p>}>
        <Theme />
      </Suspense>
    </CachedFrame>
  );
}
```

```text
BUILD 1 OK
├ ◐ /nested-children             15m      1y
--- stored static shell (nested-children.html), body part:
<section id="frame"><p id="cached">cached at <!-- -->2026-12-07T22:20:08.664Z</p><!--$?--><template id="B:0"></template><p id="theme-fallback">loading theme</p><!--/$--></section>
request with theme=dark: status 200
  <p id="cached">cached at <!-- -->2026-12-07T22:20:08.664Z</p>
  <p id="theme">theme <!-- -->dark</p>
request with theme=light: status 200
  <p id="cached">cached at <!-- -->2026-12-07T22:20:08.664Z</p>
  <p id="theme">theme <!-- -->light</p>
```

```jsx
// app/nested-direct/page.jsx (Theme is the same function as above)
// Cached. It renders Theme itself, inside its own JSX.
async function CachedFrame() {
  'use cache';
  return (
    <section id="frame">
      <p id="cached">cached at {new Date().toISOString()}</p>
      <Suspense fallback={<p id="theme-fallback">loading theme</p>}>
        <Theme />
      </Suspense>
    </section>
  );
}

export default function Page() {
  return <CachedFrame />;
}
```

```text
BUILD 2 FAILED (exit 1)
⨯ Error: Route "/nested-direct": `cookies()` can't be read inside `"use cache"`. Read it outside the cached function and pass what you need as an argument.
Learn more: https://nextjs.org/docs/messages/next-request-in-use-cache
  5 | async function Theme() {
> 6 |   const theme = (await cookies()).get('theme')?.value ?? 'none';
…
Export encountered an error on /nested-direct/page: /nested-direct, exiting the build.
```

The Next.js docs describe both arrangements (`docs/01-app/03-api-reference/01-directives/use-cache.mdx` at the tag
`v16.5.0`): `:199-215` "Pass-through (non-serializable arguments)", `:249` the restriction "follows the call stack", and
`:472-476` "Interleaving".

**`unstable_cache` on `main`.** The script was sent to esbuild on standard input, with the working directory
`packages/react-on-rails-pro`, and the output was run with `node --input-type=module`:

```jsx
import { buildCacheKey } from './src/cache/buildCacheKey.ts';

const children = <p>request-dependent part</p>;

try {
  console.log('key with a plain argument:', buildCacheKey('build-1', 'frame', [{ postId: 7 }]));
  console.log('key with children:', buildCacheKey('build-1', 'frame', [{ postId: 7, children }]));
} catch (error) {
  console.log('buildCacheKey threw:', error.message);
}
```

```text
key with a plain argument: rorp:rsc-cache:bacfe06bec57fad71f13332e73787046c18f30f328ef59815f683f4d88ef5786
buildCacheKey threw: Type "symbol" is not supported as a cache key argument.
```

A React element holds a symbol in its `$$typeof` field. `unstable_cache` calls `buildCacheKey` with every argument
(`packages/react-on-rails-pro/src/cache/unstable_cache.ts:65`), so a cached function that gets `children` throws before
it renders.

**Limits.** The check on `main` ran `buildCacheKey` alone, not a full render with `unstable_cache`. The Next.js direct
case was run in `next build` only.

## E09: how a client component gets request data in Next.js

**Question.** In Next.js, a sync client component needs request data, for example the name of the current user. How
does it get the data, and what is in the static shell?

**Answer.** Three ways were run. In none of them does the client component render with request data during the partial
prerender.

1. A server component above it awaits the data and passes the value as a normal prop. The server component is pending
   during the partial prerender, so React does not render the client component. The resume renders both.
2. A server component passes a promise, and the client component reads it with `use`. Same result.
3. The client component reads the data with a Next.js hook (`useSearchParams`). The server never renders the component.
   The stored HTML holds the fallback and tells React to render the boundary in the browser.

A client component cannot import `cookies()`.

**How it was run.** Next.js 16.5.0, Node v24.22.3, a new copy of the test app of `nextjs-ppr.md`. `next build`, then
`next start -H 127.0.0.1 -p 3578`, then `curl` with a `Cookie` header.

```jsx
// app/client-prop/page.jsx
import { Suspense } from 'react';
import { cookies } from 'next/headers';
import NameButton from './NameButton';

// Server component. It awaits the cookie and passes the value to the client component as a normal prop.
async function UserMenu() {
  const user = (await cookies()).get('user')?.value ?? 'nobody';
  return <NameButton name={user} />;
}

export default function Page() {
  return (
    <nav id="menu">
      <Suspense fallback={<button id="fallback">...</button>}>
        <UserMenu />
      </Suspense>
    </nav>
  );
}
```

```jsx
// app/client-prop/NameButton.jsx
'use client';

import { useState } from 'react';

// Sync client component. It gets the name as a normal prop.
export default function NameButton({ name }) {
  const [open, setOpen] = useState(false);
  return (
    <button id="name" type="button" onClick={() => setOpen(!open)}>
      {name}
      {open ? ' (open)' : ''}
    </button>
  );
}
```

```jsx
// app/client-use/page.jsx
import { Suspense } from 'react';
import { cookies } from 'next/headers';
import NameFromPromise from './NameFromPromise';

// Server component. It does not await. It passes a promise to the client component.
export default function Page() {
  const namePromise = cookies().then((store) => store.get('user')?.value ?? 'nobody');
  return (
    <nav id="menu">
      <Suspense fallback={<button id="fallback">...</button>}>
        <NameFromPromise namePromise={namePromise} />
      </Suspense>
    </nav>
  );
}
```

```jsx
// app/client-use/NameFromPromise.jsx
'use client';

import { use } from 'react';

// Client component. It gets a promise as a prop and reads it with use().
export default function NameFromPromise({ namePromise }) {
  const name = use(namePromise);
  return (
    <button id="name" type="button">
      {name}
    </button>
  );
}
```

```jsx
// app/client-hook/page.jsx
import { Suspense } from 'react';
import QueryText from './QueryText';

export default function Page() {
  return (
    <nav id="menu">
      <Suspense fallback={<button id="fallback">...</button>}>
        <QueryText />
      </Suspense>
    </nav>
  );
}
```

```jsx
// app/client-hook/QueryText.jsx
'use client';

import { useSearchParams } from 'next/navigation';

// Sync client component. It reads request data with a Next.js hook. No server component gives it a prop.
export default function QueryText() {
  const q = useSearchParams().get('q') ?? 'none';
  return <button id="name">q: {q}</button>;
}
```

**Output.**

```text
BUILD 1 OK
├ ○ /client-hook
├ ◐ /client-prop
├ ◐ /client-use
--- stored static shell of /client-prop:
<nav id="menu"><!--$?--><template id="B:0"></template><button id="fallback">...</button><!--/$--></nav>
--- stored static shell of /client-use:
<nav id="menu"><!--$?--><template id="B:0"></template><button id="fallback">...</button><!--/$--></nav>
--- stored static shell of /client-hook:
<nav id="menu"><!--$?--><template id="B:0"></template><button id="fallback">...</button><!--/$--></nav>

/client-prop, cookie user=User1: status 200
  <button id="name" type="button">User1</button>
/client-prop, cookie user=User2: status 200
  <button id="name" type="button">User2</button>
/client-use, cookie user=User1: status 200
  <button id="name" type="button">User1</button>
/client-use, cookie user=User2: status 200
  <button id="name" type="button">User2</button>
/client-hook?q=hello: status 200
  (no <button id="name"> in the response)
/client-hook?q=other: status 200
  (no <button id="name"> in the response)
```

Each of the six responses started with the stored static shell.

`/client-hook` is listed as `○ (Static)`. Its stored HTML, and the body of both responses, hold the fallback and then
this script. The text `q:` is not in the response:

```text
<nav id="menu"><!--$?--><template id="B:0"></template><button id="fallback">...</button><!--/$--></nav> …
<script>$RX=function(b,c,d,e,f){…};;$RX("B:0","")</script></body></html>
```

`$RX` is React's instruction to render that boundary in the browser.

**The hook without a Suspense boundary.** The route `/client-hook-bare` renders `<QueryText />` directly inside `<nav>`.
`next build` failed:

```text
Error: Route "/client-hook-bare": Next.js encountered URL data `useSearchParams()` in a Client Component outside of `<Suspense>`.

This blocks prerendering because the value is only available at runtime.

Ways to fix this:
  - [stream] Wrap the component in `<Suspense fallback={...}>` so the hook value streams in after prerendering
  - [block] Set `export const instant = false` to allow a blocking route
…
  digest: 'CLIENT_HOOK_DYNAMIC'
```

**A client component that imports `cookies()`.** The route `/client-cookies` has a `'use client'` file with
`import { cookies } from 'next/headers'`. `next build` failed:

```text
./app/client-cookies/CookieButton.jsx:4:1
Error: You're importing a module that depends on "next/headers" into a React Client Component module. This API is only
available in Server Components but one of its parents is marked with "use client", so this module is also a Client
Component.
```

**Source.** Paths are relative to `packages/next/src/` at the tag `v16.5.0`.

- `client/components/navigation.ts:55-56`: `useSearchParams` first calls `useDynamicSearchParams`.
- `server/app-render/dynamic-rendering-client.ts:98-106`: during the HTML prerender, `useDynamicSearchParams` calls
  `React.use` with a promise made by `makeClientHookHangingPromise`.
- `server/dynamic-rendering-utils.ts:695-727`: that promise stays pending until the render signal aborts. Then it
  rejects with `ClientHookDynamicError`.

**Limits.** No response was loaded in a browser, so the content that the browser shows for `/client-hook` was not
checked. Only `useSearchParams` was run, not `usePathname` or `useParams`. A page file that is itself a client component
was not run.

## Not determined

1. **The real `unstable_cache`.** E04 and E05 copy its hit path. They do not call the function, and they do not use a
   real cache handler. Would verify: a prototype in the Pro test app.
2. **The real bundles.** On `main`, the RSC payload passes more stream steps between the RSC bundle and the HTML
   bundle than in E05 (`RSCRequestTracker`, `injectRSCPayload`). Would verify: the same prototype.
3. **Client components.** No script renders a client component. The client manifests are empty.
4. **Why one macrotask is enough in E05.** The scripts measured the result. They did not trace which React callbacks
   run in which phase of the event loop.
5. **Other Node versions.** Every run used Node 24.22.3.
6. **Next.js in a browser and in `next dev`.** E07, E08 and E09 read the responses with `curl`. No response was loaded
   in a browser, and `next dev` was not run.
7. **`unstable_cache` with `children` in a full render.** E08 ran `buildCacheKey` alone. Would verify: the research of
   the ticket `issues/19-unstable-cache-with-children.md`.
