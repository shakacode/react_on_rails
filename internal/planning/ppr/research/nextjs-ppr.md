# How Next.js implements Partial Prerendering

- **Ticket:** 03 How does Next.js implement Partial Prerendering?
- **Date:** 2026-12-04
- **Next.js version:** 16.5.0. The npm dist-tag `latest` of `next` pointed to 16.5.0 on 2026-12-04. The GitHub release
  `v16.5.0` is marked "Latest" and was published 2026-12-02.
- **Tag and commit:** `v16.5.0`, commit `62f94d4a9a8fc30e79a6295413cfeba462ab75ac` (2026-12-02 14:23:49 +0000).
- **React build used by Next.js:** React canary `19.3.0-canary-89d7b2b4-20261123`. Next.js ships it inside the `next`
  package under `next/dist/compiled/`. The test app also installed `react@19.3.1` and `react-dom@19.3.1`, as the Next.js
  installation docs ask. The App Router does not render with those two packages (section 11).
- **Source paths:** every `path:line` below is relative to `packages/next/src/` at the commit above, unless the path
  starts with `docs/` or is the root `package.json`.
- **Evidence labels:**
  - **[ran]** = I ran it in the test app on this machine and pasted the real output.
  - **[source]** = I read it in the Next.js source at the commit above (`path:line`).
  - **[docs]** = the official Next.js documentation (URL). The docs pages are also in the tag under `docs/`.
- **How scripts were run:** Node v24.22.3 through `ASDF_NODEJS_VERSION=24.22.3`. The test app was built with
  `next build` (Turbopack, the default bundler) and served with `next start -H 127.0.0.1 -p 3555`. I did not run
  `next dev`. A second local server (`scripts/slow-server.mjs`, port 4100) answers every request after 1500 ms and logs
  each request.
- **Scratch directory:**
  `/tmp/scratchpad/research-03/`.
  It holds `src/nextjs/` (a shallow sparse clone of the tag, read only), `app/` (the test app), `scripts/` (my scripts)
  and `out/` (saved build logs, responses and stored files).

## Question

How does the latest stable Next.js implement Partial Prerendering? The ticket asks twelve points: enabling, the rule that
ends the partial prerender, data during the partial prerender, data during the resume, React Server Components, what is
stored, what happens when nothing is stored, invalidation, the response, failures, the React version, and the limits
that the docs state.

## Short answer

1. **Enabling.** The developer sets `cacheComponents: true` in `next.config`. Every App Router page then gets a partial
   prerender. There is no per-route switch to turn it on. Per route, the developer decides what goes into the static
   shell with `<Suspense>`, `use cache` and the segment config `instant = false`. The older names `experimental.ppr` and
   `experimental_ppr` were removed in Next.js 16. **[docs] [source] [ran]**
2. **The rule that ends the partial prerender.** Next.js renders twice. The first render (Next.js calls it the
   prospective render) waits until every `use cache` read and every module load has finished, then aborts and keeps only
   the filled caches. The second render (the final render) reads those caches and is aborted by a fixed sequence of five
   timer callbacks that Next.js forces into one turn of the Node event loop. Next.js does not prove that every finishable
   part has finished: whatever is still pending at that abort becomes request-time work. **[source] [ran]**
3. **Data during the partial prerender.** A component may read data that is cached with `use cache`, data that resolves
   in microtasks, and URL parameters listed in `generateStaticParams`. `cookies()`, `headers()`, `searchParams`,
   `connection()` and an uncached `fetch` return promises that never resolve during the partial prerender. Inside
   `<Suspense>`, the boundary becomes a fallback in the static shell. Outside every `<Suspense>`, `next build` fails,
   unless the route sets `instant = false`, which gives an empty static shell. **[source] [ran]**
4. **Data during the resume.** The resume is a new render of the whole page under a request store. The request store
   holds the real cookies, headers and URL, and the resume data cache read from the postponed state. `use cache`
   functions return the stored results, so the static parts render the same values as in the static shell. Request APIs
   resolve with the real request data. **[source] [ran]**
5. **React Server Components.** Next.js never resumes an RSC render. At request time it renders the complete RSC payload
   again, from the root row. The HTML resume reads that new payload, and the same bytes are sent inline after the static
   shell. The static shell holds no RSC rows. The browser gets one payload from one RSC render. It matches the shell
   because `use cache` results travel inside the postponed state. **[source] [ran]**
6. **What is stored.** For route `/ppr`, `next build` writes `.next/server/app/ppr.html` (the static shell, without
   `</body></html>`), `ppr.meta` (JSON with status, headers, cache tags and the postponed state string) and
   `ppr.segments/*.segment.rsc` (RSC data per route segment, used for client navigation). The key is the route path.
   Regenerated entries go to `.next/server/route-cache/APP_PAGE/<hash>/$/ppr.*`. **[ran] [source]**
7. **Nothing stored.** When the files for a known route are missing, the first request waits while Next.js runs a
   partial prerender, then gets the new static shell followed by the resume output. Next.js writes the new entry to the
   route cache directory. A path with an unknown URL parameter gets the route's fallback shell plus a resume. A second
   request for that path got a complete static page. **[ran] [source]**
8. **Invalidation.** `revalidatePath`, `revalidateTag` and `updateTag` mark cache tags. The stored entry carries its
   tags in `x-next-cache-tags`. Expired tags, or a passed `expire` time, make the next request wait for a new partial
   prerender. Stale tags, or a passed `revalidate` time, serve the old shell and regenerate in the background. A new
   build writes new files. **[source] [ran]**
9. **The response.** Next.js sends the stored static shell bytes unchanged as the first chunk. It then pipes the resume
   output into the same response. The resume output holds the HTML of the finished boundaries with React's `$RC`
   instructions, the inline RSC payload in `self.__next_f.push` scripts, and finally `</body></html>`. The response has
   `cache-control: private, no-cache, no-store` and `x-nextjs-postponed: 1`. **[ran] [source]**
10. **Failures.** An error in a resumed boundary gives that boundary a React `$RX` instruction (render on the client) and
    an `E` row in the RSC payload. The status stays 200, because the shell was already sent. A postponed state from an
    older build made React report a tree mismatch and client-render every postponed boundary. The `use cache` entries
    from the older build were not reused. **[ran] [source]**
11. **React version.** The App Router renders with the vendored React canary `19.3.0-canary-89d7b2b4-20261123`. It uses
    the experimental channel only when one of six named experimental flags is set, and none of them is about PPR. The
    PPR path uses `prerender` and `resumeToPipeableStream` from `react-dom`, and `prerender`, `renderToReadableStream`,
    `renderToPipeableStream`, `createFromReadableStream` and `createFromNodeStream` from the RSC packages. Every export
    name of the vendored entry points I could load also exists in stable 19.3.1. **[source] [ran]**
12. **Limits.** The docs state: Node.js runtime only; no static export; streaming required end to end; static shell and
    postponed state stored and replaced together; postponed state treated as opaque; `generateStaticParams` returns at
    least one param; no `dynamicParams`; no `cookies()` or `headers()` inside `use cache`; a 50 second limit for filling
    caches during the build; cached data with `revalidate: 0` or `expire` under 5 minutes is left out of the prerender;
    limited bots get a full render instead of the shell. **[docs] [source]**

## 1. Enabling

### App-wide

The test app config:

```js
// app/next.config.mjs
/** @type {import('next').NextConfig} */
const nextConfig = {
  cacheComponents: true,
  partialPrefetching: true,
};
export default nextConfig;
```

The build log names both features **[ran]**:

```text
▲ Next.js 16.5.0 (Turbopack)
✓ Running next.config.mjs took 26ms
- Cache Components enabled
- Partial Prefetching enabled
```

The docs page for `cacheComponents` gives the same config. It says that Cache Components makes PPR the default behavior
of the App Router **[docs]** (https://nextjs.org/docs/app/api-reference/config/next-config-js/cacheComponents,
`docs/01-app/03-api-reference/05-config/01-next-config-js/cacheComponents.mdx:16-27`, `:41`):

> Additionally, `cacheComponents` implements **Partial Prerendering (PPR)** as the default behavior in the App Router.
> This means the `experimental.ppr` configuration flag and the `experimental_ppr` route segment configuration are no
> longer necessary and have been removed.

Names used in this note:

- **Cache Components** is Next.js's name for the feature set enabled by `cacheComponents: true`. Its older names were
  `experimental.dynamicIO` and `experimental.useCache` (same docs page, line 39).
- **Partial Prefetching** (`partialPrefetching`) is a separate option about client navigation prefetches. Next.js logs a
  warning when `cacheComponents` is on and `partialPrefetching` is unset (`server/config.ts:707-717`) **[source]**. It is
  not needed for the partial prerender. It changes the request-time RSC render (section 5).
- The older PPR switches were `experimental.ppr` (app-wide) and `export const experimental_ppr = true` (per route). The
  migration guide says both were removed in Next.js 16 **[docs]**
  (https://nextjs.org/docs/app/guides/migrating-to-cache-components, `docs/01-app/02-guides/migrating-to-cache-components.mdx:953-955`).

### Per route

There is no per-route switch in 16.5.0. The build decides per route with one line **[source]**:

```ts
// build/utils.ts:1039-1042
// A page supports partial prerendering when it is an app page and
// Cache Components is enabled.
isRoutePPREnabled = routeModule.definition.kind === RouteKind.APP_PAGE && cacheComponents;
```

Per route, the developer controls the content of the static shell:

- A `<Suspense>` boundary around request-time data makes that part a fallback in the static shell (section 3).
- `use cache` puts data into the static shell (section 3).
- `export const instant = false` lets a route read request data outside every `<Suspense>` boundary. The route then gets
  an empty static shell (section 3) **[docs]**
  (https://nextjs.org/docs/app/api-reference/file-conventions/route-segment-config/instant,
  `docs/01-app/03-api-reference/03-file-conventions/02-route-segment-config/instant.mdx:87`, `:117`).

The build output marks each page **[ran]**:

```text
Route (app)        Revalidate  Expire
┌ ○ /
├ ○ /_not-found
├ ƒ /blocking
├   /items/[id]
│ ├ ◐ /items/[id]
│ └ ○ /items/1
└ ◐ /ppr                   1h      1d

○  (Static)             prerendered as static content
◐  (Partial Prerender)  prerendered as static HTML with dynamic server-streamed content
ƒ  (Dynamic)            server-rendered on demand
```

`/blocking` is the route with `instant = false`. It was prerendered with an empty static shell (section 3).

## 2. The rule that ends the partial prerender

### The test page

Most runs below use this page. Each async component waits on one kind of work.

```jsx
// app/app/ppr/page.jsx (build 1; trimmed: imports and two components omitted)
// A cached component. Its work takes 300 ms.
async function CachedPart() {
  'use cache';
  cacheLife('hours');
  await new Promise((r) => setTimeout(r, 300));
  return <p id="cached">cached at {new Date().toISOString()}</p>;
}

// Finishes after microtasks only.
async function MicrotaskPart() {
  await Promise.resolve();
  await Promise.resolve();
  return <p id="microtask">microtask done</p>;
}

// Waits for one zero-delay timer.
async function ZeroTimerPart() {
  await new Promise((r) => setTimeout(r, 0));
  return <p id="zero-timer">zero timer done</p>;
}

// Reads a request cookie.
async function CookiePart() {
  const theme = (await cookies()).get('theme')?.value ?? 'none';
  return <p id="cookie">theme cookie: {theme}</p>;
}

// Uncached fetch to a local server that answers after 1500 ms.
async function SlowFetchPart() {
  const res = await fetch('http://127.0.0.1:4100/slow');
  const text = await res.text();
  return <p id="fetch">fetched: {text}</p>;
}

// Uncached I/O that is not fetch: a 1000 ms timer.
async function SlowTimerPart() {
  await new Promise((r) => setTimeout(r, 1000));
  return <p id="timer">timer done</p>;
}

export default function Page({ searchParams }) {
  // …
  return (
    <main>
      <h1>PPR test</h1>
      <CachedPart />
      <MicrotaskPart />
      <ClientCounter />
      <Suspense fallback={<p id="zero-timer-fallback">loading zero timer</p>}>
        <ZeroTimerPart />
      </Suspense>
      <Suspense fallback={<p id="cookie-fallback">loading cookie</p>}>
        <CookiePart />
      </Suspense>
      {/* SearchPart (reads searchParams), SlowFetchPart, SlowTimerPart and ThrowPart
          (awaits connection()) each sit in their own <Suspense> in the same way. */}
    </main>
  );
}
```

The stored static shell for this page ends like this (trimmed to the last boundaries) **[ran]**:

```html
…<p id="cached">cached at <!-- -->2026-12-04T09:47:39.989Z</p><p id="microtask">microtask done</p><button>clicked
<!-- -->0</button><!--$?--><template id="B:0"></template><p id="zero-timer-fallback">loading zero timer</p><!--/$-->
<!--$?--><template id="B:1"></template><p id="cookie-fallback">loading cookie</p><!--/$-->
…<!--$?--><template id="B:4"></template><p id="timer-fallback">loading timer</p><!--/$-->
<!--$?--><template id="B:5"></template><p id="throw-fallback">loading throw</p><!--/$--></main>…
<script src="/_next/static/chunks/0uyl-6artxdov.js" id="_R_" async=""></script>
```

The 300 ms cached part and the microtask part are in the static shell. The zero-delay timer part, the cookie part, the
search part, the fetch part, the 1000 ms timer part and the `connection()` part are fallbacks.

### Two renders

`prerenderToStream` in `server/app-render/app-render.tsx:9057` runs the partial prerender. It has two phases.

**Phase 1: the prospective render.** Next.js creates three abort controllers **[source]**:

```ts
// server/app-render/app-render.tsx:9351-9367 (comments trimmed)
const initialServerPrerenderController = new AbortController();
// This controller is used to abort the React prerender.
const initialServerReactController = new AbortController();
// … Its signal can be used for any I/O operation to abort the I/O and/or to
// reject, when prerendering aborts. This includes our own hanging
// promises for accessing request data, and for fetch calls. … It's aborted after the
// React controller, so that no pending I/O can register abort listeners
// that are called before React's abort listener is called.
const initialServerRenderController = new AbortController();
```

It starts React's RSC `prerender` with the React signal, then waits for the caches **[source]**:

```ts
// server/app-render/app-render.tsx:9530-9564 (trimmed)
  signal: initialServerReactController.signal,
}
const pendingInitialServerResult = workUnitAsyncStorage.run(
  initialServerPrerenderStore,
  runWithNativeImmediateTracking.bind(null, immediateTracker, getServerPrerender(ComponentMod)),
  initialServerPayload,
  clientModules,
  initialPrerenderOptions
)

// The listener to abort our own render controller must be added after
// React has added its listener, to ensure that pending I/O is not
// aborted/rejected too early.
initialServerReactController.signal.addEventListener(
  'abort',
  () => {
    initialServerRenderController.abort()
    initialServerPrerenderController.abort()
  },
  { once: true }
)

// Wait for all caches to be finished filling and for async imports to resolve
trackPendingModules(cacheSignal)
await cacheSignal.cacheReady()

initialServerReactController.abort()
```

`getServerPrerender` returns `ComponentMod.prerender`, which is `prerender` from `react-server-dom-webpack/static`
(`server/app-render/stream-ops.node.ts:1191-1195`, `server/app-render/entry-base.ts:11`) **[source]**.

`CacheSignal` (Next.js's name) counts reads that are still filling a cache. A `use cache` call and a cached `fetch`
call `beginRead()` and `endRead()`. `cacheReady()` resolves when the count is 0 after one native immediate and one 0 ms
timer **[source]**:

```ts
// server/app-render/cache-signal.ts:99-106
cacheReady() {
  return new Promise<void>((resolve) => {
    this.listeners.push(resolve)
    if (this.count === 0) {
      this.noMorePendingCaches()
    }
  })
}
```

```ts
// server/app-render/cache-signal.ts:201-224 (trimmed)
function scheduleTimeout() {
  unsubscribe = null;
  if (!cancelled) {
    timeout = setTimeout(() => {
      timeout = null;
      // Repeat the wait only if the tracker reports pending native
      // immediates. The initial immediate wait has already completed.
      if (immediateTracker?.hasPendingImmediates()) {
        unsubscribe = immediateTracker.onIdle(scheduleTimeout);
      } else {
        callback();
      }
    }, 0);
  }
}
// Always wait for an immediate before the first readiness timer, …
if (immediateTracker === null) {
  immediate = setImmediate(scheduleTimeout);
} else {
  unsubscribe = immediateTracker.onIdle(scheduleTimeout);
}
```

After the RSC prospective render, Next.js runs a prospective HTML render with `prerender` from `react-dom/static` and
aborts it once client modules have loaded (`server/app-render/app-render.tsx:9628-9716`) **[source]**. Next.js keeps no
output from phase 1. It keeps the filled caches. Next.js calls this store the resume data cache (RDC) **[source]**:

```ts
// server/app-render/app-render.tsx:9378-9379
let resumeDataCache: ResumeDataCache = renderOpts.renderResumeDataCache ?? createPrerenderResumeDataCache();
```

**Phase 2: the final render.** The RSC render uses `renderToReadableStream` from `react-server-dom-webpack/server` with
its own React signal. The render and four more steps run in `runInSequentialTasks` **[source]**:

```ts
// server/app-render/app-render.tsx:9858-9981 (trimmed)
await runInSequentialTasks(
  async () => {
    finalStageController.advanceStage(RenderStage.ShellStatic)
    let stream = workUnitAsyncStorage.run(
      finalServerPrerenderStore,
      ComponentMod.renderToReadableStream,
      finalServerPayload,
      clientModules,
      {
        filterStackFrame,
        onError: (err: unknown) => {
          return serverComponentsErrorHandler(err)
        },
        signal: finalServerReactController.signal,
      }
    )
    // The listener to abort our own render controller must be added
    // after React has added its listener, …
    finalServerReactController.signal.addEventListener(
      'abort',
      () => {
        finalServerRenderController.abort()
      },
      { once: true }
    )
    // Note: this await will only resolve after the last task (unless sync IO aborts the render earlier)
    await iterateStreamingPrerenderChunks(stream, finalServerReactController.signal, collectChunk, streamState, …)
  },
  () => {
    if (checkUnexpectedAbort()) return
    finalStageController.advanceStage(RenderStage.PrefetchStatic)
  },
  () => {
    if (checkUnexpectedAbort()) return
    finalStageController.advanceStage(RenderStage.NavigationStatic)
  },
  () => {
    if (checkUnexpectedAbort()) return
    // … close the stale time iterable, resolve vary params and stage byte lengths …
  },
  () => {
    if (checkUnexpectedAbort()) return

    if (streamState.isPending) {
      // If prerenderIsPending then we have blocked for longer than a Task and we assume
      // there is something unfinished.
      resultIsPartial = true
    }

    workUnitAsyncStorage.run(
      finalServerPrerenderStore,
      finalServerReactController.abort.bind(finalServerReactController)
    )
  }
)
```

`runInSequentialTasks` schedules each function in its own `setTimeout` and resolves one timer later **[source]**:

```ts
// server/app-render/app-render-render-utils.ts:27-84 (trimmed)
return new Promise((resolve, reject) => {
  const scheduleTimeout = createAtomicTimerGroup()
  const ids: ReturnType<typeof scheduleTimeout>[] = []
  let result: R
  ids.push(
    scheduleTimeout(() => {
      try {
        DANGEROUSLY_runPendingImmediatesAfterCurrentTask()
        result = first()
        // …
  for (let i = 0; i < rest.length; i++) {
    const fn = rest[i]
    // …
    ids.push(
      scheduleTimeout(() => {
        try {
          DANGEROUSLY_runPendingImmediatesAfterCurrentTask()
          fn()
        // …
  // We wait a task before resolving
  ids.push(
    scheduleTimeout(() => {
      try {
        expectNoPendingImmediates()
        resolve(result as Awaited<R>)
```

`createAtomicTimerGroup` copies the `_idleStart` of the first timer onto every timer in the group. Node then runs all of
them in the same timers phase of one event loop turn **[source]**:

```ts
// server/app-render/app-render-scheduling.ts:166-175
if ('_idleStart' in timer && typeof timer._idleStart === 'number') {
  // If this is the first timer that was scheduled, save its `_idleStart`.
  // We'll copy it onto subsequent timers to guarantee that they'll all be
  // considered expired in the same iteration of the event loop
  // and thus will all be executed in the same timer phase.
  if (firstTimerIdleStart === null) {
    firstTimerIdleStart = timer._idleStart
  } else {
    timer._idleStart = firstTimerIdleStart
  }
```

So between the start of the final RSC render and its abort, only these run: microtasks, `process.nextTick` callbacks,
and immediates that Next.js runs inside the task (`DANGEROUSLY_runPendingImmediatesAfterCurrentTask`). A new timer or
real I/O started by a component does not complete before the abort.

**Chunks after the abort are dropped.** Next.js keeps only the RSC chunks that React wrote before the signal aborted
**[source]**:

```ts
// server/app-render/app-render.tsx:11119-11130
function collectPrerenderChunk(chunks: PrerenderChunksAccumulator, signal: AbortSignal, chunk: Uint8Array) {
  // The chunks emitted after an abort are not part of the prerender...
  if (!signal.aborted) {
    chunks.prerenderChunks.push(chunk);
  }
  // Retain the complete stream when recovery or debug information needs it.
  chunks.allChunks?.push(chunk);
}
```

The source comment at `server/app-render/app-render.tsx:9984-9986` names this "The way we simulate a halt in a render
(ignoring all chunks emitted after an abort)". **[source]**

**The final HTML prerender.** Next.js runs `prerender` from `react-dom/static`. The app element reads the kept RSC
chunks through a stream that never closes. A second timer callback aborts the HTML prerender **[source]**:

```ts
// server/app-render/app-render.tsx:10066-10156 (trimmed)
let { prelude: unprocessedPrelude, postponed } =
  await runInSequentialTasks(
    () => {
      const stream = … reactServerResult.asUnclosingStream()
      const pendingFinalClientResult = workUnitAsyncStorage.run(
        finalClientPrerenderStore,
        getClientPrerender,
        <App reactServerStream={stream} … />,
        {
          signal: finalClientReactController.signal,
          onError: …,
          onHeaders: finalClientOnHeaders,
          maxHeadersLength: reactMaxHeadersLength,
          bootstrapScriptContent,
          bootstrapScripts: [bootstrapScript],
          unstable_externalRuntimeSrc: externalRuntimeSrc,
        }
      )
      // …
      return pendingFinalClientResult
    },
    () => {
      workUnitAsyncStorage.run(
        finalClientPrerenderStore,
        finalClientReactController.abort.bind(finalClientReactController)
      )
    }
  )
```

```ts
// server/app-render/app-render-prerender-utils.ts:336-350
function createUnclosingStream(chunks: Array<Uint8Array>): ReadableStream<Uint8Array> {
  let i = 0;
  return new ReadableStream({
    async pull(controller) {
      if (i < chunks.length) {
        controller.enqueue(chunks[i++]);
      }
      // we intentionally keep the stream open. …
    },
  });
}
```

An RSC reference whose row was not written before the RSC abort stays pending in the HTML render. React's HTML
`prerender` then leaves that boundary for the resume.

### What decides the stored result

After the final render, Next.js has two facts: `resultIsPartial` (the RSC stream was still pending at the last timer)
and `postponed` (React's HTML postponed state, or `null`). The four combinations **[source]**:

| `resultIsPartial` | `postponed` | What Next.js stores                                                                                                                                                                 | Source                                         |
| ----------------- | ----------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------- |
| true              | not null    | HTML postponed state. Static shell without inline RSC and without closing tags.                                                                                                     | `server/app-render/app-render.tsx:10247-10288` |
| true              | null        | Data postponed state. The HTML is complete, but the RSC payload must be rendered at request time.                                                                                   | `server/app-render/app-render.tsx:10259-10266` |
| false             | not null    | Next.js runs `resumeAndAbort` with a stream that never sends data, so every postponed boundary is marked for client rendering. The page is stored as complete HTML with inline RSC. | `server/app-render/app-render.tsx:10289-10317` |
| false             | null        | Complete static page with inline RSC.                                                                                                                                               | `server/app-render/app-render.tsx:10325`       |

### How request data stays pending

`cookies()` checks the type of the current work unit. During the partial prerender the type is `prerender` **[source]**:

```ts
// server/request/cookies.ts:75-76
case 'prerender':
  return makeHangingCookies(workStore, workUnitStore)
```

```ts
// server/request/cookies.ts:159-177 (trimmed)
function makeHangingCookies(
  workStore: WorkStore,
  prerenderStore: PrerenderStoreModern
): Promise<ReadonlyRequestCookies> {
  // …
  const promise = makeSessionDataHangingPromise<ReadonlyRequestCookies>(
    prerenderStore.renderSignal,
    workStore.route,
    '`cookies()`',
    prerenderStore
  )
```

Next.js calls these "hanging promises". The promise never resolves. It rejects only when `renderSignal` aborts
**[source]**:

```ts
// server/dynamic-rendering-utils.ts:702-727 (trimmed)
function makeHangingPromiseWithError<T>(
  signal: AbortSignal,
  error: Error
): Promise<T> {
  if (signal.aborted) {
    return Promise.reject(error)
  } else {
    const hangingPromise = new Promise<T>((_, reject) => {
      const boundRejection = reject.bind(null, error)
      // …
        signal.addEventListener(
          'abort',
          () => {
            for (let i = 0; i < listeners.length; i++) {
              listeners[i]()
            }
          },
          { once: true }
        )
```

`renderSignal` is the signal of `finalServerRenderController`. Next.js aborts it inside a listener that it adds after
React's own listener on the React signal (`server/app-render/app-render.tsx:9889-9898`, quoted above). So React aborts
first and sees the component still pending. The rejection comes after React has recorded the boundary as postponed.

An uncached `fetch` in a partial prerender is not sent. The patched `fetch` returns a hanging promise **[source]**:

```ts
// server/lib/patch-fetch.ts:680-699 (trimmed)
// If we have no cache config, and we're in Dynamic I/O prerendering,
// it'll be a dynamic call. We don't have to issue that dynamic call.
if (hasNoExplicitCacheConfig && workUnitStore !== undefined) {
  switch (workUnitStore.type) {
    case 'prerender':
    case 'prerender-runtime':
    case 'prerender-client':
      // …
      return makeDynamicHangingPromise<Response>(
        workUnitStore.renderSignal,
        workStore.route,
        'fetch()'
      )
```

The slow server log confirms it **[ran]**. The slow server started at 11:47:32. The first `next build` started after it
and its log was complete at 11:47:40. Three more builds finished between 11:51:25 and 11:51:54. The first logged request
is at +76781 ms (11:48:49), which is the first `GET /ppr` to `next start`. No request falls inside a build window:

```text
[slow-server] listening on 4100
[slow-server] +76781ms GET /slow
[slow-server] +114643ms GET /slow
[slow-server] +197729ms GET /slow
[slow-server] +272672ms GET /slow
… (8 more lines, all during `next start` requests)
```

Work that is not a Next.js data API is not tracked. The 1000 ms timer in `SlowTimerPart` is not a cache read, so the
prospective render does not wait for it. It is still pending at the final abort and becomes request-time work. The zero
delay timer in `ZeroTimerPart` also became request-time work. **[ran]** (static shell above).

### When the abort fires early

`checkUnexpectedAbort` (`server/app-render/app-render.tsx:9848-9854`) stops the sequence if the React signal already
aborted. The comment at `:9900` says "unless sync IO aborts the render earlier". After the sequence,
`throwIfSyncIOUsed` (`:9989`) ends the prerender with an error. **[source]** I did not run a case that triggers this.

## 3. Data during the partial prerender

| Read                                               | During the partial prerender                                                         | Evidence                                                                        |
| -------------------------------------------------- | ------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------- |
| `use cache` function or component                  | Runs. The prospective render waits for it. The final render reads the stored result. | **[ran]** 300 ms `CachedPart` in shell; **[source]** `app-render.tsx:9560-9564` |
| Work that ends in microtasks                       | Included.                                                                            | **[ran]** `MicrotaskPart` in shell                                              |
| A zero-delay `setTimeout`                          | Pending at the abort. Becomes request-time work.                                     | **[ran]** `ZeroTimerPart` fallback in shell                                     |
| Uncached I/O that is not `fetch` (a 1000 ms timer) | Pending at the abort. Becomes request-time work.                                     | **[ran]** `SlowTimerPart` fallback in shell                                     |
| Uncached `fetch`                                   | Not sent. Hanging promise.                                                           | **[ran]** slow server log; **[source]** `patch-fetch.ts:680-699`                |
| `cookies()`, `headers()`                           | Hanging promise.                                                                     | **[source]** `cookies.ts:75-76`; **[ran]** `CookiePart` fallback                |
| `searchParams`                                     | Hanging promise.                                                                     | **[ran]** `SearchPart` fallback                                                 |
| `connection()`                                     | Hanging promise.                                                                     | **[ran]** `ThrowPart` fallback                                                  |
| `params` listed in `generateStaticParams`          | Known value.                                                                         | **[ran]** `/items/1` stored as complete page (section 7)                        |
| `params` not listed                                | Hanging promise in the fallback shell.                                               | **[ran]** `/items/[id]` fallback shell (section 7)                              |
| `cookies()` or `headers()` inside `use cache`      | Error.                                                                               | **[source]** `cookies.ts:63-68`; **[docs]** use-cache page line 249             |

The docs list `fetch`, `cookies()`, `headers()`, `params`, `searchParams` and `connection()` as the reads that must sit
inside `<Suspense>` (the build error text below). The docs also say that `use cache` data with `revalidate: 0`, or with
`expire` under 5 minutes, is left out of prerenders and resolved at request time **[docs]**
(https://nextjs.org/docs/app/api-reference/functions/cacheLife, `docs/01-app/03-api-reference/04-functions/cacheLife.mdx:266-274`).

### Inside a Suspense boundary

The boundary's fallback goes into the static shell. React records the boundary in the postponed state. The shell above
shows the fallbacks with `<template id="B:n">` markers. **[ran]**

### Outside every Suspense boundary

`next build` stops with an error. I built two extra routes, one at a time **[ran]**:

```jsx
// app/app/bad-cookie/page.jsx
import { cookies } from 'next/headers';

export default async function Page() {
  const theme = (await cookies()).get('theme')?.value ?? 'none';
  return <p>theme {theme}</p>;
}
```

```text
Error: Route "/bad-cookie": Next.js encountered uncached or runtime data during prerendering.

`fetch(...)`, `cookies()`, `headers()`, `params`, `searchParams`, or `connection()` accessed outside of `<Suspense>`
prevents the route from being prerendered, blocking the page load and leading to a slower user experience.

Ways to fix this:
  - [stream] Provide a placeholder with `<Suspense fallback={...}>` around the data access
  - [cache] For uncached data (`fetch`, database calls): cache the access with `"use cache"` (does not apply to `connection()`)
  - [block] Set `export const instant = false` to allow a blocking route

Learn more: https://nextjs.org/docs/messages/blocking-prerender-dynamic
…
Export encountered an error on /bad-cookie/page: /bad-cookie, exiting the build.
```

A route that awaits a 1000 ms timer at the top level (`app/bad-timer/page.jsx`, no Next.js API involved) failed with the
same message **[ran]** (`out/build-bad-timer.log`). The build detects a pending part outside every boundary, not only a
request API.

With `export const instant = false`, the same cookie read builds **[ran]**:

```jsx
// app/app/blocking/page.jsx
import { cookies } from 'next/headers';

// Allows this route to block: no Suspense boundary around the cookie read.
export const instant = false;

export default async function Page() {
  const theme = (await cookies()).get('theme')?.value ?? 'none';
  return <p id="blocking">theme {theme}</p>;
}
```

```text
$ ls -la .next/server/app/blocking.*
-rw-rw-r-- 1 user user    0 Dec  4 11:51 blocking.html
-rw-rw-r-- 1 user user 1444 Dec  4 11:51 blocking.meta
```

The stored HTML is 0 bytes. The postponed state starts with `599:[0,` (prelude state 0 = Empty, see section 6). The
prerender manifest entry says `"response":"empty","compute":"dynamic","htmlSize":0` **[ran]**.

## 4. Data during the resume

The resume is one request-time render of the whole page. Next.js reads the resume data cache out of the postponed state
and puts it into the request store **[source]**:

```ts
// server/app-render/app-render.tsx:2882-2919 (trimmed)
// We're rendering dynamically
const renderResumeDataCache =
  renderOpts.renderResumeDataCache ?? postponedState?.renderResumeDataCache ?? null;
// …
// MPA form submissions need a complete document with the submitted form
// state. Their new render can still reuse the extracted RDC.
if (isPossibleActionRequest && !serverActionRequestMetadata.isFetchAction) {
  postponedState = null;
}

const createRequestStore = createRequestStoreForRender.bind(
  null,
  requestHeaders,
  res,
  url,
  rootParams,
  implicitTags,
  // …
  renderResumeDataCache,
  stagedFallbackParamNames,
  dev?.hmrRefreshHash,
);
const requestStore = createRequestStore();
```

In the request store, `cookies()` takes the `request` branch and returns the real cookies **[source]**:

```ts
// server/request/cookies.ts:107-138 (trimmed)
case 'request':
  trackDynamicDataInDynamicRender(workUnitStore)
  let underlyingCookies: ReadonlyRequestCookies
  // …
    underlyingCookies = workUnitStore.cookies
  // …
  } else if (workUnitStore.asyncApiPromises) {
    // …
      return workUnitStore.asyncApiPromises.cookies
  } else {
    return makeUntrackedCookies(underlyingCookies)
  }
```

With the default config of 16.5.0 (`experimental.cachedNavigations` is set to `true` whenever `cacheComponents` is on,
`server/config.ts:2639-2654`), the request-time render is staged. Request APIs resolve only when the stage controller
reaches their stage **[source]**:

```ts
// server/app-render/app-render.tsx:6592-6624 (trimmed)
const cookiesStage = RENDER_STAGES_BY_DATA_KIND.sessionData;
const headersStage = RENDER_STAGES_BY_DATA_KIND.sessionData;
const paramsStage = RENDER_STAGES_BY_DATA_KIND.runtimeUrlData;
const searchParamsStage = RENDER_STAGES_BY_DATA_KIND.runtimeUrlData;

return {
  cookies: stagedRendering.delayUntilStage(cookiesStage, 'cookies', cookies),
  // …
  connection: stagedRendering.delayUntilStage(RenderStage.Dynamic, 'connection', undefined),
  io: stagedRendering.delayUntilStage(RenderStage.Dynamic, 'io', undefined),
};
```

The stages advance in the same kind of timer sequence as the build-time final render
(`server/app-render/app-render.tsx:3994-4031`) **[source]**.

The run shows real request data in the resumed parts. The request was `GET /ppr?q=hello` with `Cookie: theme=dark`.
The inline RSC payload of the response contains **[ran]** (trimmed to the resumed rows and the cached row):

```text
8:["$","p",null,{"id":"cached","children":["cached at ","2026-12-04T09:47:39.989Z"]}]
e:["$","p",null,{"id":"cookie","children":["theme cookie: ","dark"]}]
12:["$","p",null,{"id":"throw","children":"no throw"}]
f:["$","p",null,{"id":"search","children":["q: ","hello"]}]
d:["$","p",null,{"id":"zero-timer","children":"zero timer done"}]
11:["$","p",null,{"id":"timer","children":"timer done"}]
10:["$","p",null,{"id":"fetch","children":["fetched: ","slow-ok"]}]
```

The cached part has the same timestamp as the static shell (`2026-12-04T09:47:39.989Z`). The `use cache` function did
not run again. It returned the entry from the resume data cache. The fetch part waited for the real slow server.

## 5. React Server Components

### Functions used

| Render                             | React function                                                                             | Source                                                                |
| ---------------------------------- | ------------------------------------------------------------------------------------------ | --------------------------------------------------------------------- |
| Partial prerender, prospective RSC | `prerender` from `react-server-dom-webpack/static`                                         | `server/app-render/entry-base.ts:11`, `stream-ops.node.ts:1191-1195`  |
| Partial prerender, final RSC       | `renderToReadableStream` from `react-server-dom-webpack/server`                            | `server/app-render/entry-base.ts:2-8`, `app-render.tsx:9875-9887`     |
| Partial prerender, HTML            | `prerender` from `react-dom/static`                                                        | `server/app-render/stream-ops.node.ts:16`, `:1197-1198`               |
| Request time, RSC (Node)           | `renderToPipeableStream` from `react-server-dom-webpack/server.node`                       | `server/app-render/entry-base.ts:28-31`, `stream-ops.node.ts:546-553` |
| Request time, HTML resume          | `resumeToPipeableStream` from `react-dom/server`                                           | `server/app-render/stream-ops.node.ts:12-15`, `:655-693`              |
| Prerender with no RSC left pending | `resumeToPipeableStream` then `abort()` (`resumeAndAbort`)                                 | `server/app-render/stream-ops.node.ts:695-709`                        |
| SSR reads the RSC payload          | `createFromReadableStream` / `createFromNodeStream` from `react-server-dom-webpack/client` | `server/app-render/use-flight-response.tsx:57-62`, `:96-100`          |
| Browser reads the RSC payload      | `createFromReadableStream` from `react-server-dom-webpack/client`                          | `client/app-index.tsx:358-366`                                        |

The source imports `react-server-dom-webpack/*`. My Turbopack build ships `react-server-dom-turbopack` at the same
canary version in `next/dist/compiled/` **[ran]**. I did not trace the alias between the two names.

### The RSC payload of the partial prerender

The final RSC render writes rows until the abort. Next.js keeps those rows (section 2). They are used for two things:

1. They feed the HTML `prerender` through the stream that never closes.
2. `collectSegmentData` splits them into per-segment files for client navigation
   (`server/app-render/app-render.tsx:10022-10029`) **[source]**.

For a route with a postponed state, Next.js does not write a route `.rsc` file **[source]**:

```ts
// export/routes/app-page.ts:166-182 (trimmed)
const shouldWriteRsc = !renderOpts.experimental.isRoutePPREnabled || (!postponed && !hasFallbackParams);
hasStaticRsc = shouldWriteRsc;

// With PPR enabled, we normally skip writing .rsc because it may contain
// dynamic data. However, for fully static outputs (no postponed state and
// no fallback params), we can safely emit the route .rsc to support
// static navigations.
if (shouldWriteRsc) {
  fileWriter.append(htmlFilepath.replace(/\.html$/, RSC_SUFFIX), flightData);
}
```

The static shell holds no RSC rows **[ran]**:

```text
$ grep -c '__next_f' out/build1/ppr.html
0
```

The page segment file holds the static rows and lazy references (`$Lf` … `$L14`) for the postponed parts, with no rows
for them **[ran]** (`ppr.segments/ppr/__PAGE__.segment.rsc`, trimmed):

```text
b:[["children",{"s":"__PAGE__","h":162,"d":{"r":["$","$1","c",{"children":[["$","main",null,{"children":[["$","h1",null,
{"children":"PPR test"}],["$","p",null,{"id":"cached","children":["cached at ","2026-12-04T09:47:39.989Z"]}],["$","p",null,
{"id":"microtask","children":"microtask done"}],["$","$Ld",null,{}],["$","$e",null,{"fallback":["$","p",null,
{"id":"zero-timer-fallback","children":"loading zero timer"}],"children":"$Lf"}],["$","$e",null,{"fallback":["$","p",null,
{"id":"cookie-fallback","children":"loading cookie"}],"children":"$L10"}], … "children":"$L14"}]]}], …
```

```text
$ grep -o 'zero timer done\|theme cookie\|fetched:\|timer done\|no throw' ppr.segments/_full.segment.rsc ppr.segments/ppr/__PAGE__.segment.rsc
(no output, exit 1)
```

### The RSC payload of the resume

Next.js does not resume RSC. At request time it renders the RSC payload of the whole page again, from the root. With the
default config the render runs in stages **[source]**:

```ts
// server/app-render/app-render.tsx:3994-4035 (trimmed)
const flightStream = await runRenderTasks(
  () => {
    stageController.advanceStage(RenderStage.ShellStatic);
    const stream = workUnitAsyncStorage.run(
      requestStore,
      renderToNodeFlightStream,
      ctx.componentMod,
      RSCPayload,
      clientModules,
      { onError: serverComponentsErrorHandler, filterStackFrame },
    ) as Readable;
    // …
    return dynamicStream;
  },
  () => stageController.advanceStage(RenderStage.PrefetchStatic),
  () => stageController.advanceStage(RenderStage.NavigationStatic),
  () => {
    staleTimeIterable.close();
  },
  () => stageController.advanceStage(RenderStage.Dynamic),
);
void startRuntimePrefetchRender?.();
reactServerResult = new ReactServerResult(flightStream);
```

When `experimental.cachedNavigations` is off, the non-staged branch calls the same `renderToNodeFlightStream` once
(`server/app-render/app-render.tsx:4036-4078`) **[source]**.

The HTML resume reads one copy of this stream. The inline data stream reads another copy of the same stream
**[source]**:

```ts
// server/app-render/app-render.tsx:4155-4208 (trimmed)
} else if (postponedState) {
  // We assume we have dynamic HTML requiring a resume render to complete
  const { postponed, preludeState } = getPostponedFromState(postponedState)
  const resumeAppElement = (
    <App reactServerStream={reactServerResult.tee()} … />
  )
  // …
  const { stream: htmlStream } = await workUnitAsyncStorage.run(
    requestStore,
    resumeToFizzStream,
    resumeAppElement,
    postponed,
    { onError: htmlRendererErrorHandler, onAllReady: finishHtmlRender, nonce }
  )
  return await continueDynamicHTMLResumeNode(htmlStream, {
    delayDataUntilFirstHtmlChunk: preludeState === DynamicHTMLPreludeState.Empty,
    inlinedDataStream: withTurbopackBootstrap(
      createNodeInlinedDataStream(reactServerResult.consume(), nonce, formState, externalBrowserRuntime),
      turbopackBootstrap,
      nonce
    ),
    getServerInsertedHTML,
    getServerInsertedMetadata,
    deploymentId: ctx.sharedContext.deploymentId,
  })
}
```

The inline payload in the response starts at the root row and includes the static parts **[ran]** (output of
`scripts/inline-rsc.mjs` on the response, trimmed):

```text
push #0: type 0
push #1: type 1, 4492 chars
push #2: type 1, 66 chars
push #3: type 1, 57 chars
push #4: type 1, 68 chars
push #5: type 1, 4471 chars
--- concatenated RSC text ---
1:"$Sreact.fragment"
…
7:[["children",{"s":"__PAGE__","h":162,"d":{"r":["$","$1","c",{"children":[["$","main",null,{"children":[["$","h1",null,
{"children":"PPR test"}],"$L8","$L9",["$","$Lb",null,{}],["$","$c",null,{"fallback":…,"children":"$Ld"}], …
0:{"P":null,"c":["","ppr?q=hello"],"q":"?q=hello","i":false,"t":{…},"h":{…},"m":"$undefined","G":["$1b",[]],"S":true,
"r":"$undefined","s":"$1c","a":"$@1d","p":"$1e","d":"$undefined","b":"pi89UyNJmHjRiFbLDjzSN"}
…
9:["$","p",null,{"id":"microtask","children":"microtask done"}]
8:["$","p",null,{"id":"cached","children":["cached at ","2026-12-04T09:47:39.989Z"]}]
…
e:["$","p",null,{"id":"cookie","children":["theme cookie: ","dark"]}]
…
1e:o1,~1e:o759,2:"$Sreact.fragment"
…
```

The row ids differ from the stored segment file (`$Lf` there, `$Ld` here for the zero timer part). The two payloads come
from different renders.

### How the browser gets one payload

The browser collects every `self.__next_f.push([1, "…"])` string into one `ReadableStream` and passes it to
`createFromReadableStream` **[source]**:

```ts
// client/app-index.tsx:275
const nextServerDataLoadingGlobal = (self.__next_f = self.__next_f || []);
```

```ts
// client/app-index.tsx:357-366
} else {
  initialServerResponse = createFromReadableStream<InitialRSCPayload>(
    readable,
    {
      callServer,
      findSourceMapURL,
      debugChannel,
      startTime: 0,
    }
  )
}
```

The stream closes on `DOMContentLoaded` (`client/app-index.tsx:184-198`) **[source]**. All rows come from the request-time
render. None come from the build. **[ran]** (the shell has 0 `__next_f` scripts).

### Relation to the ticket 02 facts

- React cannot resume an RSC payload. Next.js does not try. It renders the RSC payload again at request time. **[source]
  [ran]**
- Rows from two RSC renders cannot be mixed. Next.js never puts build-time rows into the HTML response. Build-time rows go
  only to the segment files for client navigation. **[source] [ran]**
- With Partial Prefetching on, the request-time render starts a second RSC render (Next.js calls it the "runtime
  prefetch") after the caches fill (`server/app-render/app-render.tsx:3935-3964`). Its output is not mixed as rows. It is
  carried as a byte stream value in the root field `p` (`shared/lib/app-router-types.ts:473-474`: "runtimePrefetchStream
  — Embedded runtime prefetch Flight stream"). In the response, these are the rows `1e:o1,~1e:o759,…` that contain a
  whole second payload starting with `2:"$Sreact.fragment"`. **[source] [ran]**

### The cache record that carries static parts to the resume

The static parts render again at request time. They produce the same output because their `use cache` results are
stored in the resume data cache, inside the postponed state. Decoded from `ppr.meta` of build 1 **[ran]**
(`scripts/decode-postponed.mjs`):

```text
total postponed string length: 2951
declared length of React part: 2458
preludeState (0 = Empty, 1 = Full): 1
React postponed state keys: [
  'nextSegmentId',
  'rootFormatContext',
  'progressiveChunkSize',
  'resumableState',
  'replayNodes',
  'replaySlots'
]
resume data cache tail length: 488
store.fetch: 0 entries
store.cache: 1 entries
  key: ["80ea358b56e5418ed1d327c7f2998f0198f3a7d119",[],["251d0c6c12a4b8ef061e8e7a50d24f96","16.5.0"]]
  other fields: {"hasExplicitRevalidate":true,"hasExplicitExpire":true,"readRootParamNames":[]}
  fields: {"tags":[],"stale":300,"timestamp":1796377659688.4197,"expire":86400,"revalidate":3600}
  value (base64-decoded, Flight rows):
    0:"$@1"
    1:["$","p",null,{"id":"cached","children":["cached at ","2026-12-04T09:47:39.989Z"]}]

store.encryptedBoundArgs: 0 entries
```

The key is `[id, args, implementationPart]` **[source]**:

```ts
// server/use-cache/use-cache-wrapper.ts:2489-2491
const { implementationPart, runtimeEnvVarStateHash } = await computeCacheKeyImplementationPart(
  workStore,
  workUnitStore,
  id,
);
const cacheKeyParts: CacheKeyParts = [id, args, implementationPart];
```

```ts
// server/use-cache/use-cache-wrapper.ts:4144-4147
return {
  implementationPart: [durability.codeHash, nextVersion],
  runtimeEnvVarStateHash,
};
```

Without a durability entry, the implementation part is the build id or deployment id (`:4149-4168`) **[source]**.

Parts that are not cached and do not wait on anything (for example the `<h1>`) render again from code. Their output
matches as long as the code is the same build.

## 6. What is stored

### Files for one route

After `next build`, for route `/ppr` **[ran]**:

```text
.next/server/app/ppr.html                            1618 bytes   static shell
.next/server/app/ppr.meta                            3922 bytes   JSON: status, headers, postponed state, segment list
.next/server/app/ppr.segments/_tree.segment.rsc       156 bytes   route tree
.next/server/app/ppr.segments/_full.segment.rsc      4340 bytes   RSC rows of the whole static part
.next/server/app/ppr.segments/ppr/__PAGE__.segment.rsc  3784 bytes  RSC rows of the page segment
```

No `ppr.rsc` file exists (section 5).

The static shell starts with `<!DOCTYPE html>` and ends with the last bootstrap script. It has no `</body></html>`
**[ran]**:

```text
<!DOCTYPE html><html lang="en"><head><meta charSet="utf-8"/><meta name="viewport" content="width=device-width, initial-scale=1"/>
<link rel="preload" as="script" fetchPriority="low" href="/_next/static/chunks/0uyl-6artxdov.js"/> …
… <script src="/_next/static/chunks/0uyl-6artxdov.js" id="_R_" async=""></script>
```

`ppr.meta` **[ran]** (the postponed string is cut):

```json
{
  "status": 200,
  "headers": {
    "x-nextjs-stale-time": "300",
    "x-nextjs-prerender": "1",
    "x-next-cache-tags": "_N_T_/layout,_N_T_/ppr/layout,_N_T_/ppr/page,_N_T_/ppr"
  },
  "postponed": "2458:[1,{\"nextSegmentId\":6,\"rootFormatContext\":{\"insertionMode\":0, … (2951 chars)",
  "segmentPaths": ["/_tree", "/_full", "/ppr/__PAGE__"],
  "prefetchHints": {
    "hints": 64,
    "slots": { "children": { "hints": 96, "slots": { "children": { "hints": 160, "slots": null } } } }
  },
  "routeCache": {
    "key": "/route-cache/APP_PAGE/0f9a10bd3f20e1fd1676b04334f86c7c05a9676f9bf3c187b980e467703d725d/$/ppr",
    "owner": { "kind": "APP_PAGE", "sourceRoute": "/ppr/page" },
    "isFallback": false
  }
}
```

The writer is `export/routes/app-page.ts:204-250` **[source]**:

```ts
// export/routes/app-page.ts:213-250 (trimmed)
// Writing static HTML to a file.
fileWriter.append(htmlFilepath, html);
// …
// Writing the request metadata to a file.
const meta: RouteMetadata = {
  status,
  headers,
  postponed,
  segmentPaths,
  prefetchHints,
  routeCache,
};
fileWriter.append(htmlFilepath.replace(/\.html$/, NEXT_META_SUFFIX), JSON.stringify(meta, null, 2));
```

### Format of the postponed state

The postponed state is one string **[source]**:

```text
<length of P>:<P><resume data cache>
P = JSON.stringify([preludeState, reactPostponedState])
  or, with unknown URL parameters: <length of N><N><JSON as above>, where N = JSON array of parameter names
  or "null" when there is no HTML to resume (data postponed state)
resume data cache = base64(zlib deflate(JSON { store: { cache, fetch, encryptedBoundArgs } }))
```

```ts
// server/app-render/postponed-state.ts:95-118 (trimmed)
const prefix = `${postponedString.length}:${postponedString}`;
let serializedResumeDataCache = await stringifyResumeDataCache(resumeDataCache, isCacheComponentsEnabled);
if (!disableResumeDataCacheCompression) {
  // … warning when larger than experimental.maxPostponedStateSize …
  serializedResumeDataCache = deflateResumeDataCache(serializedResumeDataCache);
}
return prefix + serializedResumeDataCache;
```

```ts
// server/app-render/postponed-state.ts:153-154
// Serialized as `<fallbackParams.length><fallbackParams><data>`
const postponedString = `${fallbackParamsString.length}${fallbackParamsString}${dataString}`;
```

`preludeState` is `0` (Empty) or `1` (Full) (`server/app-render/postponed-state.ts:76-77`). The parsed state has type
`DynamicState.DATA` (1) or `DynamicState.HTML` (2) (`:11-20`). The deflate call is `deflateSync(…).toString('base64')`
(`server/resume-data-cache/resume-data-cache.ts:191-193`). **[source]**

The fallback shell of `/items/[id]` stores a postponed state that starts with the parameter list **[ran]**:

```text
6["id"][1,{"nextSegmentId":1,"rootFormatContext":{"insertionMode":0, …
```

### Key and index

The file path is the route path under `.next/server/app/`. The build also writes `.next/prerender-manifest.json` with one
entry per path **[ran]** (trimmed):

```json
"/ppr": {
  "renderingMode": "PARTIALLY_STATIC",
  "routeType": "page",
  "response": "initial",
  "compute": "resuming",
  "htmlSize": 1618,
  "experimentalPPR": true,
  "experimentalBypassFor": [
    { "type": "header", "key": "next-action" },
    { "type": "header", "key": "content-type", "value": "multipart/form-data;.*" },
    { "type": "header", "key": "user-agent", "value": ".*(?:[\\w-]-Google|Google-[\\w-]|Chrome-Lighthouse|Slurp|… " }
  ],
  "initialRevalidateSeconds": 3600,
  "initialExpireSeconds": 86400,
  "srcRoute": "/ppr",
  "dataRoute": "/ppr.rsc",
  …
},
"/items/1": { "renderingMode": "PARTIALLY_STATIC", "response": "complete", "compute": "static", "htmlSize": 6108, … }
```

`/blocking` has `"response":"empty","compute":"dynamic","htmlSize":0`. `/items/[id]` is a dynamic route with
`"fallback":"/items/[id]"` and `"fallbackRouteParams":[{"paramName":"id","paramType":"dynamic"}]`. **[ran]**

The manifest names `dataRoute: "/ppr.rsc"`, but no `ppr.rsc` file was written. **[ran]**

The revalidate and expire values (1 h, 1 d) come from `cacheLife('hours')` in `CachedPart`. The route takes the shortest
lifetime of the cached data it read. **[ran]** (build output and manifest).

Entries regenerated at request time are written under `.next/server/route-cache/` with the key from `routeCache.key`
**[ran]**:

```text
.next/server/route-cache/APP_PAGE/0f9a10bd3f20e1fd1676b04334f86c7c05a9676f9bf3c187b980e467703d725d/$/ppr.html
.next/server/route-cache/APP_PAGE/0f9a10bd3f20e1fd1676b04334f86c7c05a9676f9bf3c187b980e467703d725d/$/ppr.meta
.next/server/route-cache/APP_PAGE/0f9a10bd3f20e1fd1676b04334f86c7c05a9676f9bf3c187b980e467703d725d/$/ppr.segments/…
```

The hash part of the key was the same in build 1 and build 2. `next start` served the route cache entry instead of
`.next/server/app/ppr.html` when both existed. I saw this when a regenerated entry hid a file I had copied into
`.next/server/app/`. **[ran]**

The platform guide says the shell and the postponed state "must be stored and updated atomically" **[docs]**
(https://nextjs.org/docs/app/guides/ppr-platform-guide, `docs/01-app/02-guides/ppr-platform-guide.mdx:45`).

## 7. Nothing stored

### A known route whose files are missing

I deleted `ppr.html`, `ppr.meta`, `ppr.segments` and the route cache directory, then restarted `next start` **[ran]**:

```text
=== request 1 (nothing stored)
+546.0ms status 200
  header content-type: text/html; charset=utf-8
  header cache-control: private, no-cache, no-store, max-age=0, must-revalidate
  header x-nextjs-postponed: 1
  header transfer-encoding: chunked
+547.2ms chunk 0 (1649 bytes): "<!DOCTYPE html><html lang=\"en\"><head><meta charSet=\"utf-8\"/><meta name … /static/chunks/0uyl-6artxdov.js\" id=\"_R_\" async=\"\"></s
+575.2ms chunk 1 (5665 bytes): "<script>(globalThis[\"TURBOPACK\"] || …
…
+2117.1ms chunk 10 (14 bytes): "</body></html>"
+2118.0ms end, total 14507 bytes
=== files written:
.next/server/route-cache/APP_PAGE/0f9a10bd…/$/ppr.segments
.next/server/route-cache/APP_PAGE/0f9a10bd…/$/ppr.meta
.next/server/route-cache/APP_PAGE/0f9a10bd…/$/ppr.html
.next/server/route-cache/APP_PAGE/0f9a10bd…/$/ppr.segments/ppr
=== request 2
+13.0ms status 200
…
+14.1ms chunk 0 (1649 bytes): "<!DOCTYPE html>…
```

The first byte came after 546 ms. The usual first byte was near 65 ms. The 300 ms `use cache` part ran again inside a
new partial prerender. The first chunk was a complete 1649-byte static shell. The resume output followed it, in the
same response. The second request was served from the new route cache entry (first byte after 13 ms).

The page runtime treats a missing or expired entry as a blocking render (`FallbackMode.BLOCKING_STATIC_RENDER`,
`build/templates/app-page-runtime.ts:1282-1333`) **[source]**.

### A path with an unknown URL parameter

`/items/[id]` lists only `id: '1'` in `generateStaticParams`:

```jsx
// app/app/items/[id]/page.jsx
export function generateStaticParams() {
  return [{ id: '1' }];
}

async function ItemId({ params }) {
  const { id } = await params;
  return <p id="item">item {id}</p>;
}

export default function ItemPage({ params }) {
  return (
    <main>
      <h1>Item page</h1>
      <Suspense fallback={<p id="item-fallback">loading item</p>}>
        <ItemId params={params} />
      </Suspense>
    </main>
  );
}
```

The build wrote `items/1.html` (6108 bytes, complete, with `items/1.rsc`) and a fallback shell `items/[id].html` (979
bytes) with its own postponed state. **[ran]**

```text
=== GET /items/2
+21.9ms status 200
  header cache-control: private, no-cache, no-store, max-age=0, must-revalidate
  header x-nextjs-postponed: 1
  header x-nextjs-prerender: 1
+23.1ms chunk 0 (979 bytes): "<!DOCTYPE html><html lang=\"en\"><head><meta charSet=\"utf-8\"/>…
+39.8ms chunk 1 (4862 bytes): "<script>(globalThis[\"TURBOPACK\"] … id\\\":\\\"item\\\",\\\"children\\\":[\\\"item \\\",\\\"2\\\"]}]\\n\"])</script>"
…
+42.4ms end, total 11433 bytes
response starts with the stored static shell (979 bytes): true
=== second GET /items/2
+11.4ms status 200
  header cache-control: s-maxage=31536000
  header x-nextjs-cache: HIT
  header x-nextjs-prerender: 1
+12.8ms chunk 0 (6120 bytes): "<!DOCTYPE html>… </script></body></html>"
+13.4ms end, total 6120 bytes
```

The first request got the fallback shell plus a resume. Between the two requests Next.js produced a complete static
page for `/items/2`. The source calls this upgrading a fallback shell (`build/templates/app-page-runtime.ts:1071-1078`,
`:1440-1451`) **[source]**.

### The resume protocol for platforms

The platform guide says a CDN can send `POST` with header `next-resume: 1` and the postponed state as the body **[docs]**
(https://nextjs.org/docs/app/guides/ppr-platform-guide, `docs/01-app/02-guides/ppr-platform-guide.mdx:76-84`). The
handler reads that body (`build/templates/app-page-runtime.ts:468-490`) **[source]**. Under `next start`, my request with
an empty `Content-Type` returned `405 Method Not Allowed` **[ran]**. A request with curl's default form content type was
treated as a possible form submission and rendered a complete page. The guide also says: "If the postponed state is
unavailable or stale, fall back to a full server render" (`ppr-platform-guide.mdx:112`) **[docs]**.

## 8. Invalidation

### On demand

```js
// app/app/api/revalidate/route.js
import { revalidatePath } from 'next/cache';

export async function POST() {
  revalidatePath('/ppr');
  return Response.json({ revalidated: true });
}
```

**[ran]** (build 2, trimmed):

```text
=== request A (before revalidation)
  cached part in body: cached at <!-- -->2026-12-04T09:51:54.381Z
=== POST /api/revalidate
{"revalidated":true}
=== request B (first after revalidation)
  cached part in body: cached at <!-- -->2026-12-04T09:52:07.209Z
=== request C
  cached part in body: cached at <!-- -->2026-12-04T09:52:07.209Z
```

A second run measured the wait:

```text
{"revalidated":true}
+373.3ms status 200
…
+374.5ms chunk 0 (1649 bytes): "<!DOCTYPE html>…
cached at <!-- -->2026-12-04T09:52:22.320Z
=== next request
+11.4ms status 200
cached at <!-- -->2026-12-04T09:52:22.320Z
D and E share the same first 1649 bytes
```

The first request after `revalidatePath` waited for a new partial prerender (373 ms). It got the new static shell and the
new `use cache` value. The next request used the new stored entry.

The staleness rules **[source]**:

```ts
// server/lib/incremental-cache/index.ts:716-751 (trimmed)
// If the route's `expire` time has passed, force a blocking revalidation
// by signalling `isStale = -1`. …
if (expireAfter !== undefined && expireAfter < now) {
  isStale = -1
} else {
  isStale = revalidateAfter !== false && revalidateAfter < now ? true : undefined
  // …
  if (isStale === undefined && (cacheData?.value?.kind === CachedRouteKind.APP_PAGE || …)) {
    const tagsHeader = cacheData.value.headers?.[NEXT_CACHE_TAGS_HEADER]
    // …
        if (areTagsExpired(cacheTags, lastModified)) {
          isStale = -1
        } else if (areTagsStale(cacheTags, lastModified)) {
          isStale = true
        }
```

```ts
// build/templates/app-page-runtime.ts:1325-1333
if (previousIncrementalCacheEntry?.isStale === -1) {
  isOnDemandRevalidate = true;
}

// On-demand revalidation blocks for admitted paths. Cache contents
// must not make an otherwise closed path eligible for generation.
if (isOnDemandRevalidate && fallbackMode !== FallbackMode.NOT_FOUND) {
  fallbackMode = FallbackMode.BLOCKING_STATIC_RENDER;
}
```

So:

- Tags expired, or `expire` passed: the next request waits for a new partial prerender. **[source] [ran]** (observed for
  `revalidatePath`).
- Tags stale, or `revalidate` passed: the old entry is served and regenerated in the background. **[source]** (not run).

The tags come from `x-next-cache-tags` in `ppr.meta`: `_N_T_/layout,_N_T_/ppr/layout,_N_T_/ppr/page,_N_T_/ppr`
**[ran]**. The docs say `revalidateTag(tag, 'max')` serves stale content while new content loads, and `updateTag`
expires data at once **[docs]** (https://nextjs.org/docs/app/getting-started/revalidating,
`docs/01-app/01-getting-started/09-revalidating.mdx:93-121`).

The docs say Next.js regenerates the shell and the postponed state together **[docs]** (`ppr-platform-guide.mdx:45`).

### A new build

A new build writes new files. The `use cache` key changed between my two builds: `251d0c6c…` in build 1, `47dd063c…` in
build 2 (section 10). **[ran]**

## 9. The response

### What the client receives

`GET /ppr?q=hello` with `Cookie: theme=dark`, logged chunk by chunk (`scripts/chunks.mjs`) **[ran]**:

```text
+66.9ms status 200
  header content-type: text/html; charset=utf-8
  header cache-control: private, no-cache, no-store, max-age=0, must-revalidate
  header x-nextjs-postponed: 1
  header x-nextjs-prerender: 1
  header transfer-encoding: chunked
+96.7ms chunk 0 (1618 bytes): "<!DOCTYPE html><html lang=\"en\"><head><meta charSet=\"utf-8\"/><meta name … /static/chunks/0uyl-6artxdov.js\" id=\"_R_\" async=\"\"></script>"
+169.2ms chunk 1 (5618 bytes): "<script>(globalThis[\"TURBOPACK\"] || (globalThis[\"TURBOPACK\"] = [])).pu … :\\\"search\\\",\\\"children\\\":[\\\"q: \\\",\\\"hello\\\"]}]\\n\"])</script>"
+171.6ms chunk 2 (1188 bytes): "<script src=\"/_next/static/chunks/0cz1d0mv5g_q7.js\" noModule=\"\"></scri … =\"throw\">no throw</p></div><script>$RC(\"B:5\",\"S:5\")</script>"
+172.2ms chunk 3 (98 bytes): "<div hidden id=\"S:0\"><p id=\"zero-timer\">zero timer done</p></div><script>$RC(\"B:0\",\"S:0\")</script>"
+172.4ms chunk 4 (122 bytes): "<script>self.__next_f.push([1,\"d:[\\\"$\\\",\\\"p\\\",null,{\\\"id\\\":\\\"zero-timer\\\",\\\"children\\\":\\\"zero timer done\\\"}]\\n\"])</script>"
+1110.8ms chunk 5 (88 bytes): "<div hidden id=\"S:4\"><p id=\"timer\">timer done</p></div><script>$RC(\"B:4\",\"S:4\")</script>"
+1111.4ms chunk 6 (113 bytes): "<script>self.__next_f.push([1,\"11:[\\\"$\\\",\\\"p\\\",null,{\\\"id\\\":\\\"timer\\\",\\\"children\\\":\\\"timer done\\\"}]\\n\"])</script>"
+1655.7ms chunk 7 (102 bytes): "<div hidden id=\"S:3\"><p id=\"fetch\">fetched: <!-- -->slow-ok</p></div><script>$RC(\"B:3\",\"S:3\")</script>"
+1656.0ms chunk 8 (126 bytes): "<script>self.__next_f.push([1,\"10:[\\\"$\\\",\\\"p\\\",null,{\\\"id\\\":\\\"fetch\\\",\\\"children\\\":[\\\"fetched: \\\",\\\"slow-ok\\\"]}]\\n\"])</script>"
+1670.2ms chunk 9 (5288 bytes): "<script>self.__next_f.push([1,\"1e:o1,~1e:o759,2:\\\"$Sreact.fragment\\\"\\n … 21,1f:C\\n1e:C\\n1:C\\n17:C\\n6:C\\n20:[4285]\\n1e:C\\n\"])</script>"
+1670.2ms chunk 10 (14 bytes): "</body></html>"
+1671.9ms end, total 14375 bytes
response starts with the stored static shell (1618 bytes): true
```

The bytes after the shell, one tag per line (cut at 150 characters) **[ran]**:

```text
<script>(globalThis["TURBOPACK"] || (globalThis["TURBOPACK"] = [])).push({"otherChunks":["static/chunks/0uyl-6artxdov.js",…
<script>(self.__next_f=self.__next_f||[]).push([0])</script>
<script>self.__next_f.push([1,"1:\"$Sreact.fragment\"\n2:\"/_next/static/chunks/3-tnfsmfboyis.js\"\n3:I[39756,[\"$2\"],\"default\"]\n4:…
<script src="/_next/static/chunks/0cz1d0mv5g_q7.js" noModule=""></script>
<div hidden id="S:1"><p id="cookie">theme cookie: <!-- -->dark</p></div>
<script>$RB=[];$RV=function(a){$RT=performance.now();for(var b=0;b<a.length;b+=2){…
$RC=function(a,b){if(b=document.getElementById(b))(a=document.getElementById(a))?(a.previousSibling.data="$~",…
<div hidden id="S:2"><p id="search">q: <!-- -->hello</p></div>
<script>$RC("B:2","S:2")</script>
<div hidden id="S:5"><p id="throw">no throw</p></div>
<script>$RC("B:5","S:5")</script>
<div hidden id="S:0"><p id="zero-timer">zero timer done</p></div>
<script>$RC("B:0","S:0")</script>
<script>self.__next_f.push([1,"d:[\"$\",\"p\",null,{\"id\":\"zero-timer\",\"children\":\"zero timer done\"}]\n"])</script>
<div hidden id="S:4"><p id="timer">timer done</p></div>
<script>$RC("B:4","S:4")</script>
<script>self.__next_f.push([1,"11:[\"$\",\"p\",null,{\"id\":\"timer\",\"children\":\"timer done\"}]\n"])</script>
<div hidden id="S:3"><p id="fetch">fetched: <!-- -->slow-ok</p></div>
<script>$RC("B:3","S:3")</script>
<script>self.__next_f.push([1,"10:[\"$\",\"p\",null,{\"id\":\"fetch\",\"children\":[\"fetched: \",\"slow-ok\"]}]\n"])</script>
<script>self.__next_f.push([1,"1e:o1,~1e:o759,2:\"$Sreact.fragment\"\n3:\"/_next/static/chunks/3-tnfsmfboyis.js\"\n…
</body></html>
```

The resume output contains, in order: the Turbopack bootstrap script (left out of the shell), the first inline RSC
rows, the HTML of each finished boundary in a `<div hidden id="S:n">` with a `$RC("B:n","S:n")` call, the RSC row for that
boundary, the embedded runtime prefetch stream, and `</body></html>`. The HTML chunk and the RSC row of each boundary
are sent next to each other.

### How Next.js joins the two

The page runtime puts the stored shell into the response body first. It then attaches a stream for the resume and
starts the resume without waiting **[source]**:

```ts
// build/templates/app-page-runtime.ts:1876-1928 (trimmed)
const resumeRender = (body: RenderResult, postponed: string | undefined, span?: Span) => {
  // Attach the continuation before rendering so the prelude can start
  // streaming immediately.
  const transformer = new TransformStream<Uint8Array, Uint8Array>();
  body.push(transformer.readable);
  // …
  // Start the resume without awaiting it. The response consumes the
  // continuation stream attached above.
  doRender({
    span,
    postponed,
    fallbackRouteParams: null,
    stagedFallbackParams,
    renderOperation: 'render',
  })
    .then(async (result) => {
      // …
      // Pipe the resume result to the transformer.
      await result.value.html.pipeTo(transformer.writable);
    })
    .catch((err) => {
      // An error occurred during piping or preparing the render, abort
      // the transformers writer so we can terminate the stream.
      transformer.writable.abort(err).catch((e) => {
        console.error("couldn't abort transformer", e);
      });
    });
};
```

```ts
// build/templates/app-page-runtime.ts:2591-2603
resumeRender(body, cachedData.postponed, span);

return sendRenderResult({
  req,
  res,
  generateEtags: nextConfig.generateEtags,
  poweredByHeader: nextConfig.poweredByHeader,
  result: body,
  // We don't want to cache the response if it has postponed data because
  // the response being sent to the client it's dynamic parts are streamed
  // to the client on the same request.
  cacheControl: { revalidate: 0, expire: undefined },
});
```

`continueDynamicHTMLResumeNode` merges the HTML resume stream and the inline RSC stream and adds the closing tags
(`server/app-render/app-render.tsx:4192-4208`). With an empty static shell (`preludeState === Empty`), Next.js holds the
inline data until the first HTML chunk (`delayDataUntilFirstHtmlChunk`). **[source]**

For a data postponed state (complete HTML in the shell, RSC still needed), the resume sends only the inline RSC and the
closing tags (`server/app-render/app-render.tsx:4134-4154`). **[source]**

The platform guide describes the same split for a CDN: the CDN sends the stored shell, then streams the origin's resume
response **[docs]** (`ppr-platform-guide.mdx:57-66`). In minimal mode the page runtime sends only the resume output
(`build/templates/app-page-runtime.ts:2529-2553`) **[source]**.

## 10. Failures

### An error inside a resumed boundary

`ThrowPart` awaits `connection()` and throws when `THROW_IN_RESUME=1` is set for `next start` **[ran]**:

```text
+64.0ms status 200
  header x-nextjs-postponed: 1
+94.9ms chunk 0 (1618 bytes): "<!DOCTYPE html>…
+180.1ms chunk 1 (5566 bytes): "<script>(globalThis[\"TURBOPACK\"] … \",\\\"none\\\"]}]\\n12:E{\\\"digest\\\":\\\"1064797682\\\"}\\n\"])</script>"
…
+1668.2ms chunk 10 (14 bytes): "</body></html>"
response starts with the stored static shell (1618 bytes): true
---
$RX("B:5","1064797682")
--- inline RSC row for the throw part:
12:E{"digest":"1064797682"}
--- server log:
⨯ Error: boom in resume
    at r (…/.next/server/chunks/ssr/[root-of-the-server]__113zw6ekx454w._.js:1:1883)
    … {
  digest: '1064797682'
}
```

The other boundaries resumed normally. The failed boundary got `$RX`, React's instruction to render that boundary on
the client. The status was 200.

### An error outside every postponed boundary

The page component throws at request time when `THROW_OUTSIDE=1` is set. At build time it did not throw, so the static
shell is the normal one **[ran]**:

```text
+65.3ms status 200
+96.1ms chunk 0 (1618 bytes): "<!DOCTYPE html>…
+166.0ms chunk 1 (4182 bytes): "<script>(globalThis[\"TURBOPACK\"] …
+168.3ms chunk 2 (508 bytes): "<script src=…noModule=\"\"></scri … \"506501297\")</script><script>$RX(\"B:5\",\"506501297\")</script>"
+170.1ms chunk 3 (3905 bytes): "<script>self.__next_f.push([1,\"15:o1,#15:o3f1,2:\\\"$Sreact.fragment\\\"\\n …
+171.2ms chunk 4 (14 bytes): "</body></html>"
response starts with the stored static shell (1618 bytes): true

$RX("B:0","506501297")
$RX("B:1","506501297")
$RX("B:2","506501297")
$RX("B:3","506501297")
$RX("B:4","506501297")
$RX("B:5","506501297")
--- root RSC rows:
8:E{"digest":"506501297"}
```

The static shell was sent. Every postponed boundary got `$RX`. The RSC payload has an error row in place of the page.
The status stayed 200.

### A fatal error in the resume stream

If the resume render or the piping fails, the page runtime aborts the attached stream with the error
(`build/templates/app-page-runtime.ts:1922-1927`, quoted in section 9). **[source]** I did not trigger this case.

### A postponed state from an older build

Build 2 wraps the six `<Suspense>` boundaries in `<div id="build2-wrapper">`. I copied build 1's `ppr.html` and
`ppr.meta` into build 2's `.next/server/app/`, removed `.next/server/route-cache/`, and started `next start` **[ran]**:

```text
app/ppr.html is build 1's shell
+64.2ms status 200
+93.7ms chunk 0 (1618 bytes): "<!DOCTYPE html>…
+463.5ms chunk 1 (5736 bytes): "<script>(globalThis[\"TURBOPACK\"] … \\\"cached at \\\",\\\"2026-12-04T09:53:22.253Z\\\"]}]\\n\"])</script>"
+467.8ms chunk 2 (508 bytes): "<script src=…\"490288278\")</script><script>$RX(\"B:5\",\"490288278\")</script>"
+1108.4ms chunk 3 (113 bytes): "<script>self.__next_f.push([1,\"11:[…timer done…]\\n\"])</script>"
+1650.8ms chunk 4 (126 bytes): "<script>self.__next_f.push([1,\"10:[…slow-ok…]\\n\"])</script>"
+1664.5ms chunk 5 (5343 bytes): "<script>self.__next_f.push([1,\"1e:o1,~1e:o78f,…
+1665.4ms chunk 6 (14 bytes): "</body></html>"
response starts with the stored static shell (1618 bytes): true
--- instructions in the resume output:
$RX("B:0","490288278")
$RX("B:1","490288278")
$RX("B:2","490288278")
$RX("B:3","490288278")
$RX("B:4","490288278")
$RX("B:5","490288278")
--- server log:
⨯ Error: Expected the resume to render <Suspense> in this slot but instead it rendered <div>. The tree doesn't match so React will fallback to client rendering.
    at am (…/node_modules/next/dist/compiled/next-server/app-page-turbo.runtime.prod.js:2:109104)
    …
```

```text
== build1
  key: ["80ea358b56e5418ed1d327c7f2998f0198f3a7d119",[],["251d0c6c12a4b8ef061e8e7a50d24f96","16.5.0"]]
    1:["$","p",null,{"id":"cached","children":["cached at ","2026-12-04T09:47:39.989Z"]}]
== build2
  key: ["80ea358b56e5418ed1d327c7f2998f0198f3a7d119",[],["47dd063c99ed0b4b5ed04cb6175d54a5","16.5.0"]]
    1:["$","p",null,{"id":"cached","children":["cached at ","2026-12-04T09:51:54.381Z"]}]
== shell timestamp vs RSC timestamp in swap response:
cached at <!-- -->2026-12-04T09:47:39.989Z
"cached at ","2026-12-04T09:53:22.253Z"
```

Observed facts:

- React's HTML resume detected the changed tree and client-rendered every postponed boundary. The status was 200.
- The `use cache` key of build 2 has a different implementation hash. The stored entry from build 1 was not found. The
  function ran again (first byte of the resume after 463 ms) and produced a new timestamp.
- The static shell shows `09:47:39.989Z`. The inline RSC payload shows `09:53:22.253Z`. The browser received a payload
  that does not match the shell HTML. I did not test what the browser does with it.

In this run, Next.js resumed the older postponed state without refusing it. The parse code in
`server/app-render/postponed-state.ts:245-327` reads no build id. **[ran] [source]** Whether another layer checks the build
is listed under "Not determined".

### A postponed state that does not parse

`parsePostponedState` catches parse errors, logs "Failed to parse postponed state", and returns a data postponed state
(`server/app-render/postponed-state.ts:308-325`). With an unreadable resume data cache it uses an empty one. The resume
then has no HTML to continue; it renders the RSC payload and sends it inline with the closing tags. **[source]** Not run.

## 11. React version

### Channel

The root `package.json` of the tag pins the vendored React packages **[source]**:

```json
// package.json:261-271
"react": "19.0.0",
"react-builtin": "npm:react@19.3.0-canary-89d7b2b4-20261123",
"react-dom": "19.0.0",
"react-dom-builtin": "npm:react-dom@19.3.0-canary-89d7b2b4-20261123",
"react-dom-experimental-builtin": "npm:react-dom@0.0.0-experimental-89d7b2b4-20261123",
"react-experimental-builtin": "npm:react@0.0.0-experimental-89d7b2b4-20261123",
"react-is-builtin": "npm:react-is@19.3.0-canary-89d7b2b4-20261123",
"react-server-dom-turbopack": "npm:react-server-dom-turbopack@19.3.0-canary-89d7b2b4-20261123",
"react-server-dom-turbopack-experimental": "npm:react-server-dom-turbopack@0.0.0-experimental-89d7b2b4-20261123",
"react-server-dom-webpack": "npm:react-server-dom-webpack@19.3.0-canary-89d7b2b4-20261123",
"react-server-dom-webpack-experimental": "npm:react-server-dom-webpack@0.0.0-experimental-89d7b2b4-20261123",
```

The experimental channel is used only when one of six flags is set **[source]**:

```ts
// lib/needs-experimental-react.ts:4-21
export function needsExperimentalReact(config: NextConfig) {
  const {
    blockingSSR,
    taint,
    transitionIndicator,
    gestureTransition,
    hydrationChangeEvent,
    externalBrowserRuntime,
  } = config.experimental || {};
  return Boolean(
    blockingSSR ||
      taint ||
      transitionIndicator ||
      gestureTransition ||
      hydrationChangeEvent ||
      externalBrowserRuntime,
  );
}
```

`cacheComponents` and `partialPrefetching` are not in the list.

The installed `next@16.5.0` package confirms the canary build **[ran]**:

```text
$ grep -o '19\.3\.0-canary-[0-9a-f]*-[0-9]*' next/dist/compiled/react/cjs/react.production.js | sort -u
19.3.0-canary-89d7b2b4-20261123
$ grep -o '19\.3\.[0-9]-canary-[0-9a-f]*-[0-9]*\|"19\.3\.1"' next/dist/compiled/next-server/app-page-turbo.runtime.prod.js | sort | uniq -c
      7 19.3.0-canary-89d7b2b4-20261123
```

The page runtime that served every request in this note contains the canary version string seven times and no
`19.3.1`. The app's own `node_modules/react` (19.3.1) is not in that bundle.

### APIs compared with stable 19.3.1

The React functions in the PPR path are listed in section 5. I compared export names between Next.js's vendored entry
points (`next/dist/compiled/*`) and stable `react@19.3.1`, `react-dom@19.3.1` and `react-server-dom-webpack@19.3.1` (the
stable copies were resolved from this repository's `node_modules`). Script: `scripts/exports.cjs` loads each entry point
with `NODE_ENV=production` and prints `Object.keys`. Output of the final run **[ran]**:

```text
### condition: default
react: only in Next.js build: []; only in stable 19.3.1: []
react-dom: only in Next.js build: []; only in stable 19.3.1: []
react-dom/server: only in Next.js build: []; only in stable 19.3.1: []
react-dom/server.node: only in Next.js build: []; only in stable 19.3.1: []
react-dom/static: only in Next.js build: []; only in stable 19.3.1: []
react-dom/static.node: only in Next.js build: []; only in stable 19.3.1: []
react-server-dom-webpack/client.node: only in Next.js build: []; only in stable 19.3.1: []
react-server-dom-webpack/client.edge: only in Next.js build: []; only in stable 19.3.1: []
### condition: react-server
react: only in Next.js build: []; only in stable 19.3.1: []
react-dom stable: ok | next: ERROR The "react" package in this environment is not configured correctly. The "react-server" condition must be enabled in any environment that runs React Server Components.
react-server-dom-webpack/server: only in Next.js build: []; only in stable 19.3.1: []
react-server-dom-webpack/server.node: only in Next.js build: []; only in stable 19.3.1: []
react-server-dom-webpack/static: only in Next.js build: []; only in stable 19.3.1: []
```

No export name used by Next.js is missing from stable 19.3.1 in these entry points. One entry point (`react-dom` under
the `react-server` condition) did not load from Next.js's copy in my script. It is not in the PPR path.

One option outside the default path: the Instant Navigation Testing branch of the browser entry passes
`unstable_allowPartialStream: true` to `createFromFetch` (`client/app-index.tsx:321-331`) **[source]**. The string
`allowPartialStream` is present in the stable 19.3.1 `react-server-dom-webpack` client builds **[ran]** (`grep -l`).

## 12. Limits

Limits stated by the docs at the tag **[docs]**:

| Limit                                                                                                                                                                                     | Docs page                                                                                                                              |
| ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| Cache Components needs the Node.js runtime. The `runtime` segment config is not supported, not even `runtime = 'nodejs'`.                                                                 | https://nextjs.org/docs/app/api-reference/config/next-config-js/cacheComponents (`cacheComponents.mdx:31`); migrating guide `:949-951` |
| Cache Components and Partial Prefetching are not supported with `output: 'export'`.                                                                                                       | https://nextjs.org/docs/app/guides/static-exports (`static-exports.mdx:312`)                                                           |
| Streaming must work end to end. Without it, the shell and the request-time parts arrive together after the full render.                                                                   | https://nextjs.org/docs/app/guides/self-hosting (`self-hosting.mdx:239`)                                                               |
| The static shell and the postponed state must be stored and updated together. A new shell with an old postponed state, or the reverse, gives wrong output.                                | https://nextjs.org/docs/app/guides/ppr-platform-guide (`ppr-platform-guide.mdx:45`)                                                    |
| The postponed state is opaque. Changing it gives wrong output.                                                                                                                            | `ppr-platform-guide.mdx:25`                                                                                                            |
| `generateStaticParams` must return at least one param. An empty array is an error.                                                                                                        | https://nextjs.org/docs/app/guides/migrating-to-cache-components (`migrating-to-cache-components.mdx:609-613`)                         |
| `dynamicParams` is not supported.                                                                                                                                                         | `migrating-to-cache-components.mdx:649-651`                                                                                            |
| Route-level `dynamic = 'force-dynamic'` and `unstable_noStore` are not needed. Route `revalidate` is replaced by `cacheLife`. `fetchCache` is replaced by `use cache` at the data source. | `migrating-to-cache-components.mdx:137-140`, `:263-265`, `:311-315`, `:563-565`                                                        |
| `cookies()`, `headers()` and `searchParams` cannot be read inside `use cache`, also through called helpers.                                                                               | https://nextjs.org/docs/app/api-reference/directives/use-cache (`use-cache.mdx:249`, `:281`)                                           |
| Filling a cache during the build times out after 50 seconds when a cached function waits on request data or uncached data.                                                                | `use-cache.mdx:708-716`                                                                                                                |
| `use cache` data with `revalidate: 0` or `expire` under 5 minutes is left out of prerenders; `stale` under 30 seconds also.                                                               | https://nextjs.org/docs/app/api-reference/functions/cacheLife (`cacheLife.mdx:266-274`)                                                |
| Each page must produce a non-empty static shell, unless the highest `instant` config in its tree is `false`.                                                                              | https://nextjs.org/docs/app/api-reference/file-conventions/route-segment-config/instant (`instant.mdx:117-119`)                        |
| With several instances, `revalidateTag` on one instance does not invalidate the others without cache tag coordination.                                                                    | `self-hosting.mdx:241-245`                                                                                                             |

Limits found in the source, not in the docs pages above **[source]**:

- Requests from bots that need blocking metadata skip the static shell and get a full render
  (`build/templates/app-page-runtime.ts:602-613`).
- The prerender manifest lists bypass rules for `next-action` and `multipart/form-data` requests (server actions and form
  posts) **[ran]** (section 6). Form submissions that are not fetch actions drop the postponed state
  (`server/app-render/app-render.tsx:2898-2902`).
- `experimental.maxPostponedStateSize` limits the size of the postponed state. A resume request body larger than the
  limit gets status 413 (`build/templates/app-page-runtime.ts:474-486`; warning text at
  `server/app-render/postponed-state.ts:106-109`).

### Docs compared with source

The caching docs say the static shell consists of "HTML for initial page loads and a serialized RSC Payload for
client-side navigation" (`docs/01-app/01-getting-started/08-caching.mdx:450`). The platform guide lists "An RSC payload
for the static portions of the page" (`ppr-platform-guide.mdx:26`). In 16.5.0, a route with a postponed state stores no
route `.rsc` file. The RSC data is stored per segment in `ppr.segments/`, and the prerender manifest still names
`/ppr.rsc` as `dataRoute`. **[ran] [source]** The docs do not say that the HTML response for a direct visit carries an
RSC payload rendered at request time, not the stored one. **[ran]**

## Differences in setting between Next.js and React on Rails

Facts about the React on Rails setting, as given for this research:

- Rails renders the page. React renders components inside it.
- Each React component is placed in its own `<div>`.
- One page can hold several React components.
- A separate Node process renders React.
- Rails writes the HTTP response.

Facts about what the Next.js mechanisms above depend on:

- **The whole document.** The static shell is one whole HTML document from `<!DOCTYPE html>` up to the last bootstrap
  script, stored without `</body></html>` (section 6). Next.js appends the resume output and the closing tags
  (`server/app-render/app-render.tsx:4151-4154`, `:4192-4208`). React's postponed state records document facts:
  `"hasBody":true,"hasHtml":true` and the bootstrap script URLs in `resumableState` **[ran]** (`out/ppr-postponed-build1.txt`).
- **One RSC payload per page.** The browser entry reads one global `self.__next_f` array into one
  `createFromReadableStream` call (`client/app-index.tsx:275`, `:358`). The root row `0:` carries the router state of the
  whole page (`shared/lib/app-router-types.ts:424-474`). **[source]**
- **The router.** The stored RSC data is split by route segment (`/_tree`, `/_full`, `/ppr/__PAGE__`). Fallback shells
  are keyed by route parameters. Request data such as `params` and `searchParams` comes from the router. **[ran]
  [source]**
- **The build step.** The partial prerender runs in `next build` workers ("Generating static pages using 6 workers") or
  in the server during regeneration. `use cache` keys include a code hash from the build's server reference manifest
  (`server/use-cache/use-cache-wrapper.ts:4110-4147`). **[ran] [source]**
- **The data-fetching functions.** Next.js knows a read is request data because `cookies()`, `headers()`, `params`,
  `searchParams`, `connection()` and the patched `fetch` check the work unit type in AsyncLocalStorage
  (`server/request/cookies.ts:61-138`, `server/lib/patch-fetch.ts:680-699`). Other I/O (a timer, or a database client)
  is not seen. It is left for the resume only if it is still pending at the abort, and it fails the build when it sits
  outside every `<Suspense>` boundary. **[source] [ran]**
- **The caches.** The static parts of the resume match the shell only through `use cache` entries in the resume data
  cache (section 5). Uncached output is rendered again from code. **[source] [ran]**
- **The HTTP response.** The Next.js server writes the response itself: it sends the stored shell, starts the resume in
  the same process, and sets `cache-control: private, no-cache, no-store` (section 9). **[source] [ran]**
- **The process.** Under `next start` one Node process handles HTTP, the request-time RSC render and the HTML resume.
  **[ran]**

## Not determined

1. **Browser behavior.** I did not load any response in a browser. Not checked: hydration of shell plus resume, client
   rendering of `$RX` boundaries, and what the browser does when the RSC payload disagrees with the shell HTML (the
   older-build case). Would verify: open the saved responses in a browser with console capture.
2. **The CDN resume protocol.** `POST` with `next-resume: 1` returned 405 under `next start`. I did not trace where the
   405 comes from, and I did not run minimal mode or an adapter. Would verify: run the handler in minimal mode or through
   an adapter, as in the platform guide.
3. **Time-based regeneration.** I ran only `revalidatePath`. Background regeneration after `revalidate`, and blocking
   regeneration after `expire`, are from source only. Would verify: a `cacheLife` profile with a short `revalidate`, and
   waiting past it.
4. **Fatal resume errors.** The path that aborts the response stream (`build/templates/app-page-runtime.ts:1922-1927`) was
   not triggered. What the client receives is not known. Would verify: make `doRender` reject, for example by corrupting
   the route module.
5. **Unparseable postponed state.** The fallback to a data postponed state (`server/app-render/postponed-state.ts:308-325`)
   was not run. Would verify: edit `ppr.meta` to a broken string and request the page.
6. **What the `use cache` code hash covers.** The hash changed between build 1 and build 2, although `CachedPart` did not
   change; the page module around it did. Would verify: rebuild with a change only in another file, and with no change.
7. **The exact limit of the abort rule.** One zero-delay timer was enough to be left out. I did not test chains of
   immediates, `process.nextTick`, or slow synchronous work. Would verify: a page with one component per kind of
   scheduling, run several times.
8. **Other build and run modes.** `next dev`, the webpack bundler, and `experimental.cachedNavigations: false` or
   `partialPrefetching: false` were not run. The non-staged request-time branch (`server/app-render/app-render.tsx:4036-4122`)
   is source only. The export comparison covered `react-server-dom-webpack`, not `react-server-dom-turbopack`, which the
   Turbopack build ships. Would verify: repeat the runs with these settings.
9. **Where the upgraded `/items/2` page is stored.** It was served with `x-nextjs-cache: HIT`, but no file appeared under
   `.next/server/app/items/`. Would verify: list `.next/server/route-cache/` after the upgrade.
10. **Persistence of `.next/server/route-cache/`.** Not checked: whether it survives restarts by design and how several
    instances share it. Would verify: read the cache handler code and restart tests.
11. **Synchronous time and random values.** The source has a sync I/O check (`server/app-render/app-render.tsx:9983-9989`).
    I did not run a page that reads `Date.now()` or `Math.random()` outside `use cache` and outside `<Suspense>`. Would
    verify: build such a page.
12. **A build check on the postponed state.** The parse code reads no build id, and the older-build run was resumed. I
    did not read every layer between the cache handler and `app-render`. Would verify: search the cache handler and
    response cache code for build id or deployment id checks on stored entries.
13. **React canary compared with stable 19.3.1 beyond export names.** Behavior of `prerender`, `resume` and RSC functions
    in `19.3.0-canary-89d7b2b4-20261123` was not compared with 19.3.1. Would verify: run ticket 01 and 02 scripts against
    the vendored copy.
