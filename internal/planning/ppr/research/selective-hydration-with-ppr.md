# Selective hydration with a static shell and a resume (React 19.3.1, Chromium)

- **Ticket:** 15 (research). Written 2026-12-04. Builds on `react-prerender-resume.md` (ticket 01) and
  `react-prerender-resume-inside-a-page.md` (ticket 13). Those notes checked the DOM in jsdom only. This note uses a
  real browser and looks at hydration that starts while the HTML is still arriving.
- **React version studied:** `react` and `react-dom` 19.3.1 as resolved from `packages/react-on-rails-pro`. The
  development build is used on the server and in the browser, so that hydration messages are readable. Every script
  prints the versions. Source read at tag `v19.3.1` (commit `61aa00df822d0eb76d0362eb8b6fdd3527693efe`, cloned from
  `github.com/facebook/react`).
- **Browser:** Chromium 145.0.7632.6, headless, driven by Playwright 1.58.2 from the repository's root `node_modules`.
  No other browser was used.
- **Evidence labels:** **[ran]** (a script was run; its real output is pasted), **[source]** (read in React
  source at tag `v19.3.1`, or in this repository; path and line given).
- **Source paths are abbreviated** as in the earlier notes: `FizzServer` =
  `packages/react-server/src/ReactFizzServer.js`, `FizzConfigDOM` =
  `packages/react-dom-bindings/src/server/ReactFizzConfigDOM.js`, `InstrShared` =
  `packages/react-dom-bindings/src/server/fizz-instruction-set/ReactDOMFizzInstructionSetShared.js`, `FiberConfigDOM` =
  `packages/react-dom-bindings/src/client/ReactFiberConfigDOM.js`. New here: `BeginWork` =
  `packages/react-reconciler/src/ReactFiberBeginWork.js`, `WorkLoop` =
  `packages/react-reconciler/src/ReactFiberWorkLoop.js`, `EventListener` =
  `packages/react-dom-bindings/src/events/ReactDOMEventListener.js`. Other files are named by their file name; they
  are in `packages/react-reconciler/src/` unless a path is given.
- **How scripts were run:** Node 24.22.3 (`ASDF_NODEJS_VERSION=24.22.3`), `NODE_ENV=development`. No Rails. The
  experiment is a Node.js HTTP server on `127.0.0.1:3600` and a Playwright script. The JSX is compiled with esbuild
  0.28.1 from the repository's root `node_modules`. Scripts lived in the session scratchpad directory below
  (temporary). The scripts are not committed. The per-run output of every case is in the appendix.

```text
/tmp/scratchpad/research-15/
```

## Question

A page uses PPR. The static shell was stored, and a resume runs for each request. The page has the components A, B,
C and D. A and B are small and request-independent. C is huge (385 kB of HTML) and takes about 4 seconds to download.
D is request-dependent. Can A and B be hydrated, and react to a click, while C's HTML is still downloading? Does
React's selective hydration work with a static shell plus resume output in the same way as with
`renderToPipeableStream` output?

Two readings of where C is rendered:

- **Variant 1:** C is request-independent. Its HTML is in the stored static shell. The resume renders D.
- **Variant 2:** C is request-dependent. The static shell has a fallback for C. The resume renders C and D.

Three page layouts:

- **Layout 1:** one React root. A, B, C and D are each inside their own Suspense boundary.
- **Layout 2:** one React root. A, B and C are outside every Suspense boundary. Only D is inside one.
- **Layout 3:** separate React roots on one page. React on Rails renders each view-helper call this way.

## Short answer

Measured with React 19.3.1 (development build) in Chromium. C's HTML is 385 kB and the server takes about 3.9
seconds to send it.

1. **It depends on the layout and on where the script that starts hydration sits.**
   - **Layout 1** (A, B, C and D each in their own Suspense boundary): **yes**, in both variants, when the script
     sits right after the root's markup. In variant 1, A and B are hydrated at 138 ms and a click on A works at
     212 ms. C's last byte leaves the server at 3826 ms.
   - **Layout 1 with the script after the closing `</div>` of the container**, which is where React on Rails Pro
     puts it on `main`: **no** in variant 1 (A is hydrated at 4152 ms, after C), **yes** in variant 2 (147 ms).
   - **Layout 2** (A, B and C outside every Suspense boundary): **no**. C's HTML is part of the root's own markup.
     `hydrateRoot` cannot run without an error before C has arrived.
   - **Layout 3** (separate roots): **yes**, in both variants. A and B are hydrated at about 145 ms.
2. **React moves a huge finished boundary out of the root's markup.** The root's markup holds C's fallback. C's
   HTML follows in a hidden segment after the root's markup, with a `$RC` script. `prerender` and
   `renderToPipeableStream` do the same. The limit is `progressiveChunkSize`, 12800 bytes by default, counted as a
   running total over the boundaries. In variant 1, C's 385 kB are in the static shell, after React's own script
   position.
3. **Before `hydrateRoot` runs, the browser must have parsed all of the root's own markup**, which is everything
   outside the Suspense boundaries plus every boundary that React wrote in place. When `hydrateRoot` runs with only
   a part of C parsed, and C is outside every boundary, React reports a hydration error and renders the whole root
   again on the client. The same happens when C is in a boundary that React wrote in place and another element
   follows it. When C is in a boundary that React moved out, there is no error.
4. **While the resume output is arriving, A and B are hydrated and interactive.** A boundary whose content has not
   arrived keeps the server's fallback and is not hydrated. React hydrates it when its content has arrived. When
   the document finishes loading without that content, React renders the boundary on the client and reports an
   error. One more fact: React hydrates all boundaries that are ready at the same moment in one render, and commits
   them together. A and B are hydrated before C only when C's HTML is not complete at that moment.
5. **React hydrates first the boundary that the user clicks**, in the same way for a static shell plus resume
   output and for `renderToPipeableStream` output. With the click, the order of commits is `D A B C` in 5 of 5 runs
   of both. Without it, the order is `A B C D`.
6. **The script must run after the root's own markup has been parsed and before C's bytes arrive.** React's own
   bootstrap script sits exactly there. React on Rails Pro on `main` starts hydration from an inline script after
   the component's closing `</div>`, which is after the whole first chunk. The first chunk of
   `renderToPipeableStream` includes the hidden segments of finished boundaries.
7. **`renderToPipeableStream` gives the same results** in every pair of cases, with one exception: when the static
   shell is empty (layout 2, variant 2), the resume output is the root's markup, and it must be put inside the
   root's container.
8. **Not determined:** other browsers, React's production build, a real React on Rails Pro page, a real network,
   and the other points in the last section.

## How the experiment works

The page, as JSX:

```jsx
// Layout 1: one root, each component inside its own Suspense boundary.
function Layout1({ variant, rows, cData, dData }) {
  return (
    <div id="app">
      <Suspense fallback={<p id="fb-A">loading A</p>}>
        <Small name="A" />
      </Suspense>
      <Suspense fallback={<p id="fb-B">loading B</p>}>
        <Small name="B" />
      </Suspense>
      <Suspense fallback={<p id="fb-C">loading C</p>}>
        <Big rows={rows} data={variant === 2 ? cData : undefined} />
      </Suspense>
      <Suspense fallback={<p id="fb-D">loading D</p>}>
        <D data={dData} />
      </Suspense>
    </div>
  );
}
```

- `Small` is A or B: one button with a click counter (`useState`).
- `Big` is C: one button and 3400 list items, 385484 bytes of HTML. In variant 2 it reads request data with
  `use(data)`.
- `D` reads request data with `use(data)`.
- Each component records two times in the browser. `commit:X` is written from `useLayoutEffect`, which runs inside
  the React commit that hydrates the component. `effect:X` is written from `useEffect`.
- Layout 2 is the same tree without the first three `<Suspense>` elements. Layout 3 is four roots: `<Small name="A" />`,
  `<Small name="B" />`, C and D, each in its own `<div>` with its own `identifierPrefix` (ticket 13).
- The words used for the times: React **commits** a component when it has finished hydrating it (or rendering it on
  the client) and has attached it to the DOM. From that moment the component's event handlers work. A component is
  called **interactive** here when a real mouse click on its button changed its state.

The server, in short:

```jsx
// Once per case, ahead of any request: the partial prerender.
const r = await prerenderToNodeStream(<Layout1 variant={1} rows={3400} dData={never} />, {
  signal,
  ...options,
});
// ... read r.prelude to the end: that is the static shell. JSON.stringify(r.postponed): the postponed state.

// For each request: the stored static shell first, then the resume output, in one HTTP response.
pacer.push(head + `<div id="root">${staticShell}</div>` + afterDivScript + footer + '</body></html>');
resumeToPipeableStream(
  <Layout1 variant={1} rows={3400} dData={later('user-42', 40)} />,
  JSON.parse(postponedJson),
).pipe(sink((bytes) => pacer.push(bytes)));
```

- The partial prerender is aborted after 50 ms. Data that is "request-dependent" is a promise that never resolves
  during the partial prerender, so its boundary is left for the resume (ticket 01).
- `pacer` writes everything in order. The bytes of C, from `<section id="sec-C">` to its closing tag, are written in
  pieces of 10000 bytes, one piece every 100 ms. C therefore takes about 3.9 seconds. Everything else is written at
  once. Every write is logged with its time.
- The resume output is placed after the page's `</html>`, as React on Rails places later chunks today. Two cases
  (named `inside`) put the first chunk of the resume output inside the root's `<div>` instead. Section 1 says why.
- `mode=stream` renders the same page with `renderToPipeableStream`. The first chunk (everything React writes until
  its first `flush()` call) goes inside the `<div>`, the rest after `</html>`. This is how React on Rails Pro streams
  on `main` (section 6).

Where the script that starts hydration sits is a parameter of each case:

| `start=`    | Where `hydrateRoot` is called from                                                                           |
| ----------- | ------------------------------------------------------------------------------------------------------------ |
| `bootstrap` | React's own option `bootstrapScriptContent`. React decides where the `<script>` goes.                        |
| `afterdiv`  | An inline `<script>` right after the closing `</div>` of the root's container. React on Rails Pro does this. |
| `early`     | A `MutationObserver`, at the moment row 300 of C's 3400 rows has been parsed. Used in section 3 only.        |
| `manual`    | The test driver, after the page has loaded. Used in section 5 only.                                          |

The client bundle (`client.js`, React's development build) is loaded by a blocking `<script src>` in `<head>`. It is
therefore always available before the first byte of `<body>` is parsed, and the only thing that varies between cases
is the moment at which `hydrateRoot` is called. Loading the bundle takes about 110 ms in every case; no time below is
smaller than that.

What is measured:

- **On the server:** the time of every write. `C last byte sent` is the write of C's last piece.
- **In the browser:** `parsed:X` (the element is in the document), `visible:X` (it is in the document and not inside
  a hidden segment), `hydrateRoot:…` (the call, with what had been parsed at that moment), `commit:X`, `effect:X`,
  every call of React's inline functions `$RC` and `$RV`, `DOMContentLoaded`, every `onRecoverableError` call and
  every `console.error`.
- **The click:** the driver waits until `commit:A` is recorded and then clicks A's button with a real mouse click
  (`page.click`). `clicked:A` is the moment at which the button's text shows `clicks=1`.

All times are milliseconds after the server received the request. Server and browser run on one machine and both use
`performance.timeOrigin + performance.now()`. Every case ran 5 times, each time in a new browser context with an empty
cache. The tables show the median. The 5 runs of a case always had the same outcome (the same order of commits, the
same errors, the same final DOM). The per-run numbers of every case are in the appendix.

How to read the event records below:

- `hydrateRoot:root [readyState=loading A=1 B=1 C-rows=359 C-end=0 fallback-C=1 D=0 fallback-D=1]` is the call of
  `hydrateRoot` for the container `root`. The brackets show what the browser had parsed at that moment: A's button,
  B's button, 359 of C's rows, not yet C's last element, C's fallback, not yet D's button, D's fallback.
- `$RC(B:1,S:1) called`: React's inline script reports that the content of boundary `B:1` has arrived in the hidden
  segment `S:1`. `$RV(B:1) called`: React's inline code moves that content to its place. Section 4 explains both.

## 1. Do A and B become interactive before the last byte of C has arrived?

Case names are `L<layout>-V<variant>-<mode>-<start>`. `ppr` is the stored static shell plus the resume output.
`stream` is `renderToPipeableStream`. Times are medians of 5 runs, in milliseconds after the request.

| Case                         | C last byte sent | `hydrateRoot` called | A committed | B committed | Click on A changed A | Runs where the click worked before C's last byte was sent | C committed | D committed | Runs with an error |
| ---------------------------- | ---------------- | -------------------- | ----------- | ----------- | -------------------- | --------------------------------------------------------- | ----------- | ----------- | ------------------ |
| `L1-V1-ppr-afterdiv`         | 3824             | 3829                 | 4152        | 4152        | 4227                 | 0 of 5                                                    | 4152        | 4160        | 0 of 5             |
| `L1-V1-ppr-bootstrap`        | 3826             | 111                  | 138         | 138         | 212                  | 5 of 5                                                    | 4104        | 4104        | 0 of 5             |
| `L1-V1-stream-afterdiv`      | 3878             | 3880                 | 4189        | 4189        | 4263                 | 0 of 5                                                    | 4189        | 4190        | 0 of 5             |
| `L1-V1-stream-bootstrap`     | 3890             | 209                  | 237         | 237         | 308                  | 5 of 5                                                    | 4180        | 4180        | 0 of 5             |
| `L1-V2-ppr-afterdiv`         | 3988             | 119                  | 147         | 147         | 220                  | 5 of 5                                                    | 4265        | 4266        | 0 of 5             |
| `L1-V2-ppr-bootstrap`        | 3988             | 116                  | 144         | 144         | 216                  | 5 of 5                                                    | 4298        | 4299        | 0 of 5             |
| `L1-V2-stream-afterdiv`      | 4004             | 117                  | 143         | 143         | 206                  | 5 of 5                                                    | 4278        | 4278        | 0 of 5             |
| `L1-V2-stream-bootstrap`     | 4000             | 116                  | 143         | 143         | 210                  | 5 of 5                                                    | 4279        | 4280        | 0 of 5             |
| `L2-V1-ppr-afterdiv`         | 3820             | 3825                 | 3990        | 3990        | 4053                 | 0 of 5                                                    | 3990        | 3998        | 0 of 5             |
| `L2-V1-ppr-bootstrap`        | 3824             | 3826                 | 3988        | 3988        | 4059                 | 0 of 5                                                    | 3988        | 3995        | 0 of 5             |
| `L2-V1-stream-afterdiv`      | 3873             | 3875                 | 4051        | 4051        | 4116                 | 0 of 5                                                    | 4051        | 4056        | 0 of 5             |
| `L2-V1-stream-bootstrap`     | 3875             | 3879                 | 4053        | 4053        | 4127                 | 0 of 5                                                    | 4054        | 4062        | 0 of 5             |
| `L2-V2-ppr-afterdiv`         | 3995             | 137                  | 304         | 304         | 502                  | 5 of 5                                                    | 304         | 304         | 5 of 5             |
| `L2-V2-ppr-bootstrap`        | 3984             | 3985                 | 4155        | 4156        | 4394                 | 0 of 5                                                    | 4156        | 4156        | 5 of 5             |
| `L2-V2-ppr-inside-afterdiv`  | 3898             | 3904                 | 4079        | 4079        | 4144                 | 0 of 5                                                    | 4079        | 4099        | 0 of 5             |
| `L2-V2-ppr-inside-bootstrap` | 3910             | 3914                 | 4097        | 4097        | 4159                 | 0 of 5                                                    | 4097        | 4240        | 0 of 5             |
| `L2-V2-stream-afterdiv`      | 3911             | 3916                 | 4091        | 4091        | 4168                 | 0 of 5                                                    | 4091        | 4237        | 0 of 5             |
| `L2-V2-stream-bootstrap`     | 3897             | 3902                 | 4085        | 4085        | 4148                 | 0 of 5                                                    | 4085        | 4233        | 0 of 5             |
| `L3-V1-ppr-afterdiv`         | 3824             | 112                  | 145         | 148         | 206                  | 5 of 5                                                    | 3996        | 4004        | 0 of 5             |
| `L3-V1-stream-afterdiv`      | 3882             | 174                  | 209         | 211         | 278                  | 5 of 5                                                    | 4049        | 4056        | 0 of 5             |
| `L3-V2-ppr-afterdiv`         | 3994             | 121                  | 146         | 148         | 205                  | 5 of 5                                                    | 4278        | 4280        | 0 of 5             |
| `L3-V2-stream-afterdiv`      | 3994             | 115                  | 138         | 140         | 199                  | 5 of 5                                                    | 4274        | 4275        | 0 of 5             |

Read the table like this. `L1-V1-ppr-bootstrap`: the server sent C's last byte at 3826 ms. `hydrateRoot` was called
at 111 ms. React committed A and B at 138 ms. The mouse click on A changed A's text at 212 ms. That is 3.6 seconds
before C's last byte left the server.

The click column is an upper limit. The driver first waits until it sees `commit:A`, and then needs some tens of
milliseconds to send the click.

### Layout 1: every component in its own Suspense boundary [ran]

- **Variant 1, `bootstrap`: yes.** C's HTML is in the static shell as a hidden segment after the bootstrap script
  (section 2). `hydrateRoot` runs at 111 ms, when only A, B and the two fallbacks have been parsed. A and B are
  committed at 138 ms and the click works at 212 ms. C and D are committed at 4104 ms, after C has arrived.
- **Variant 1, `afterdiv`: no.** The whole static shell is inside the root's `<div>`, and that includes C's hidden
  segment. The script after `</div>` runs at 3829 ms, 5 ms after C's last byte. A is committed at 4152 ms, in one
  commit with B and C. Section 4 shows why A waits for C in that commit.
- **Variant 2, both positions: yes.** C's HTML is in the resume output, which comes after the static shell and
  after the page's `</html>`. Both script positions are in front of it. A and B are committed at 144 ms
  (`bootstrap`) and 147 ms (`afterdiv`).
- **`stream` gives the same answers as `ppr` in all four cases.** For variant 1 with `afterdiv`, the first chunk of
  `renderToPipeableStream` contains C's hidden segment, so the script after `</div>` also runs after C.

### Layout 2: A, B and C outside every Suspense boundary [ran]

- **Variant 1: no, with both script positions.** C's HTML is inside the root's markup, in the static shell. Both
  script positions come after the root's markup. `hydrateRoot` is called at about 3825 ms, after C's last byte. A, B
  and C are then hydrated in one render and committed together at about 3990 ms.
- **Variant 2: no.** The static shell is empty (section 2), because something request-dependent is outside every
  Suspense boundary. The resume writes the whole root's markup, C included. What happens next depends on where the
  server puts that output:
  - **After `</html>`**, where this experiment puts every resume output (`L2-V2-ppr-bootstrap`,
    `L2-V2-ppr-afterdiv`): the root's `<div>` stays empty. The browser parses the resume's markup into the document
    outside the root's `<div>`. `hydrateRoot` finds an empty container, reports "Hydration failed because the server
    rendered HTML didn't match the client", and renders the whole root on the client. That happened in 5 of 5 runs of
    both cases. With `afterdiv` it happens at 137 ms, so A is interactive early, but through a client render and
    not through hydration. The page then holds C twice: the client-rendered copy inside the root's `<div>` and the
    server's copy after it (6800 rows in the document; the record is below).
  - **Inside the root's `<div>`** (`L2-V2-ppr-inside-bootstrap`, `L2-V2-ppr-inside-afterdiv`): no error. The times
    equal those of `stream`: `hydrateRoot` is called after C's last byte, and A, B and C are committed together about
    180 ms later.
- Section 3 shows what happens when `hydrateRoot` is called earlier than these positions allow.

### Layout 3: A, B, C and D as separate roots [ran]

- **Yes, in every case.** Each root is hydrated by the script after its own `<div>`. The scripts of A and B come
  before C's `<div>` in the page. A is committed at about 145 ms and B at about 148 ms.
- A root never waits for another root.
- In variant 1, C's root is one plain component without a Suspense boundary. Its script runs after C's last byte,
  and C is committed at 3996 ms.
- In variant 2, C's root has a Suspense boundary around C. That root is hydrated early with C's fallback, and C
  itself is committed at 4278 ms, after its HTML has arrived in the resume output.

### The full record of one run of three cases

`L1-V1-ppr-bootstrap`: hydration starts before C.

```text
=== L1-V1-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                   1     1     1     1     1       1
    srv C last                 3826  3826  3831  3826  3839    3826
    srv end                    3826  3827  3832  3826  3839    3827
    parsed A                    113   110   115   110   110     110
    hydrateRoot                 113   111   116   110   111     111
    commit A                    147   137   142   136   138     138
    commit B                    147   138   143   136   138     138
    effect A                    148   138   143   137   139     139
    click A                     211   200   206   208   209     208
    clicked A                   214   202   210   212   212     212
    parsed C-last              3833  3834  3833  3833  3846    3833
    visible C-last             3838  3838  3841  3837  3851    3838
    commit C                   4101  4104  4102  4104  4112    4104
    effect C                   4102  4105  4103  4105  4114    4105
    visible D                  3838  3838  3841  3837  3851    3838
    commit D                   4101  4104  4102  4104  4112    4104
    effect D                   4102  4105  4103  4105  4114    4105
    DCL                        3834  3834  3841  3833  3847    3834
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none
    --- run1: every browser mark
         112  client.js executed
         113  parsed:A
         113  visible:A
         113  parsed:B
         113  visible:B
         113  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
         117  parsed:C-first
         147  commit:A
         147  commit:B
         148  effect:A
         148  effect:B
         211  click event on #btn-A (isTrusted=true)
         214  clicked:A (button text shows clicks=1)
        3833  parsed:C-last
        3834  $RC(B:1,S:1) called
        3834  parsed:D
        3834  $RC(B:0,S:0) called
        3834  DOMContentLoaded
        3835  load
        3836  $RV(B:1,B:0) called
        3838  visible:C-first
        3838  visible:C-last
        3838  visible:D
        4101  commit:C
        4101  commit:D
        4102  effect:C
        4102  effect:D
    --- run1: what the server had ready, and when (consecutive entries of one kind are shown as one line)
           1  stored static shell queued                              386826 bytes
          42  react wrote resume output (root)                           138 bytes
    --- run1: what the server wrote to the socket (consecutive pieces of C are shown as one line)
           1  everything else queued so far                             5205 bytes  (total sent 5205)
           1 to 3826  C, 39 pieces                                    385484 bytes  (total sent 390689)
        3826  everything else queued so far                             1070 bytes  (total sent 391759)
        3826  end of the response                                          0 bytes  (total sent 391759)
```

`L1-V1-ppr-afterdiv`: hydration starts after C.

```text
=== L1-V1-ppr-afterdiv   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                   1     1     1     1     1       1
    srv C last                 3824  3825  3823  3824  3817    3824
    srv end                    3824  3825  3824  3824  3817    3824
    parsed A                    111   113   110   110   115     111
    hydrateRoot                3836  3838  3828  3829  3818    3829
    commit A                   4143  4153  4152  4157  4132    4152
    commit B                   4143  4153  4152  4158  4132    4152
    effect A                   4143  4154  4153  4163  4133    4153
    click A                    4222  4224  4225  4244  4197    4224
    clicked A                  4224  4227  4228  4246  4199    4227
    parsed C-last              3833  3835  3825  3826  3818    3826
    visible C-last             3851  3855  3851  3852  3826    3851
    commit C                   4143  4153  4152  4158  4132    4152
    effect C                   4144  4155  4154  4164  4135    4154
    visible D                  4171  4154  4152  4154  3826    4154
    commit D                   4187  4160  4160  4158  4132    4160
    effect D                   4188  4161  4160  4164  4135    4161
    DCL                        3872  3876  3874  3870  3841    3872
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none
    --- run1: every browser mark
         110  client.js executed
         111  parsed:A
         111  visible:A
         111  parsed:B
         111  visible:B
         111  parsed:C-first
        3833  parsed:C-last
        3834  $RC(B:1,S:1) called
        3836  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 D=0 fallback-D=1]
        3846  $RV(B:1) called
        3851  visible:C-first
        3851  visible:C-last
        3871  parsed:D
        3871  $RC(B:0,S:0) called
        3872  DOMContentLoaded
        3889  load
        4143  commit:A
        4143  commit:B
        4143  commit:C
        4143  effect:A
        4143  effect:B
        4144  effect:C
        4171  $RV(B:0) called
        4171  visible:D
        4187  commit:D
        4188  effect:D
        4222  click event on #btn-A (isTrusted=true)
        4224  clicked:A (button text shows clicks=1)
    --- run1: what the server had ready, and when (consecutive entries of one kind are shown as one line)
           0  stored static shell queued                              386785 bytes
          40  react wrote resume output (root)                           138 bytes
    --- run1: what the server wrote to the socket (consecutive pieces of C are shown as one line)
           1  everything else queued so far                             5160 bytes  (total sent 5160)
           1 to 3824  C, 39 pieces                                    385484 bytes  (total sent 390644)
        3824  everything else queued so far                             1102 bytes  (total sent 391746)
        3824  end of the response                                          0 bytes  (total sent 391746)
```

`L2-V2-ppr-afterdiv`: the static shell is empty and the resume output is after `</html>`.

```text
=== L2-V2-ppr-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                0     0     0     0     0       0
    srv C first                  84   160    85    79    74      84
    srv C last                 4000  4089  3995  3992  3987    3995
    srv end                    4003  4089  3995  3992  3987    3995
    parsed A                    140   284   151   119   121     140
    hydrateRoot                 137   278   148   116   118     137
    commit A                    306   584   304   270   267     304
    commit B                    306   584   304   270   267     304
    effect A                    437   835   429   402   395     429
    click A                     512  1015   500   481   465     500
    clicked A                   514  1019   502   485   467     502
    parsed C-last               306   585   304   271   268     304
    visible C-last              306   585   304   271   268     304
    commit C                    306   584   304   270   267     304
    effect C                    438   838   431   404   396     431
    visible D                   306   585   304   271   268     304
    commit D                    306   584   304   270   267     304
    effect D                    438   838   432   405   397     432
    DCL                        4072  4114  4014  4013  4007    4014
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 6800, not hidden 6800, #sec-C elements 2
          errors and warnings:
            - onRecoverableError:root: Hydration failed because the server rendered HTML didn't match the client. As a result this tree will be regenerated on the client. This can happ […]
    --- run1: every browser mark
         136  client.js executed
         137  hydrateRoot:root [readyState=loading A=0 B=0 C-rows=0 C-end=0 fallback-C=0 D=0 fallback-D=0]
         140  parsed:A
         140  visible:A
         140  parsed:B
         140  visible:B
         140  parsed:C-first
         140  visible:C-first
         306  commit:A
         306  commit:B
         306  commit:C
         306  commit:D
         306  onRecoverableError:root: Hydration failed because the server rendered HTML didn't match the client. As a result this tree will be regenerated on the client. This can happ […]
         306  parsed:C-last
         306  visible:C-last
         306  parsed:D
         306  visible:D
         437  effect:A
         437  effect:B
         438  effect:C
         438  effect:D
         512  click event on #btn-A (isTrusted=true)
         514  clicked:A (button text shows clicks=1)
        4002  $RC(B:0,S:0) called
        4039  $RV(B:0) called
        4072  DOMContentLoaded
        4072  load
    --- run1: what the server had ready, and when (consecutive entries of one kind are shown as one line)
           0  stored static shell queued                                   0 bytes
          84 to 88  react wrote resume output (root), 96 writes       386755 bytes
    --- run1: what the server wrote to the socket (consecutive pieces of C are shown as one line)
           0  everything else queued so far                             4823 bytes  (total sent 4823)
          84  everything else queued so far                              150 bytes  (total sent 4973)
          84 to 4000  C, 40 pieces                                    385484 bytes  (total sent 390457)
        4000  everything else queued so far                             1121 bytes  (total sent 391578)
        4003  end of the response                                          0 bytes  (total sent 391578)
```

## 2. What React writes for a huge finished Suspense boundary

`shape.jsx` renders the layouts in Node, without a browser, and prints the output in a short form. `[A]`,
`[B]` and `[D]` stand for the `<section>` of that component. `[C: n bytes]` stands for C's `<section>`. An inline
script of React is shown as the function names it defines and the calls it makes.

```text
react 19.3.1 react-dom 19.3.1 node v24.22.3 NODE_ENV=development

===== 1. Layout 1 (C inside its own Suspense boundary), C finished, D pending. By size of C. =====

--- rows=2, progressiveChunkSize=default (stored in postponed state: 12800)
prerender static shell : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$-->[C: 320 bytes]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script>
                         total 716 bytes; bootstrap script at 692; C from 192 to 512; bootstrap script is AFTER C
resume output          : <div hidden id="S:0">[D]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
renderToPipeableStream : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$-->[C: 320 bytes]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:0">[D]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
                         total 1683 bytes; bootstrap script at 692; C from 192 to 512; bootstrap script is AFTER C; flush() calls at output length 716, 716, 1683
static shell + resume output === renderToPipeableStream output: true

--- rows=100, progressiveChunkSize=default (stored in postponed state: 12800)
prerender static shell : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$-->[C: 11084 bytes]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script>
                         total 11480 bytes; bootstrap script at 11456; C from 192 to 11276; bootstrap script is AFTER C
resume output          : <div hidden id="S:0">[D]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
renderToPipeableStream : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$-->[C: 11084 bytes]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:0">[D]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
                         total 12447 bytes; bootstrap script at 11456; C from 192 to 11276; bootstrap script is AFTER C; flush() calls at output length 11480, 11480, 12447
static shell + resume output === renderToPipeableStream output: true

--- rows=110, progressiveChunkSize=default (stored in postponed state: 12800)
prerender static shell : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$-->[C: 12204 bytes]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script>
                         total 12600 bytes; bootstrap script at 12576; C from 192 to 12396; bootstrap script is AFTER C
resume output          : <div hidden id="S:0">[D]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
renderToPipeableStream : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$-->[C: 12204 bytes]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:0">[D]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
                         total 13567 bytes; bootstrap script at 12576; C from 192 to 12396; bootstrap script is AFTER C; flush() calls at output length 12600, 12600, 13567
static shell + resume output === renderToPipeableStream output: true

--- rows=200, progressiveChunkSize=default (stored in postponed state: 12800)
prerender static shell : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$?--><template id="B:1"></template><p id="fb-C">loading C</p><!--/$--><!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:1">[C: 22284 bytes]</div><script>/*defines $RB,$RV,$RC*/$RC("B:1","S:1")</script>
                         total 23626 bytes; bootstrap script at 429; C from 474 to 22758; bootstrap script is BEFORE C
resume output          : <div hidden id="S:0">[D]</div><script>$RC("B:0","S:0")</script>
renderToPipeableStream : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-C">loading C</p><!--/$--><!--$?--><template id="B:1"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:0">[C: 22284 bytes]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script><div hidden id="S:1">[D]</div><script>$RC("B:1","S:1")</script>
                         total 23764 bytes; bootstrap script at 429; C from 474 to 22758; bootstrap script is BEFORE C; flush() calls at output length 23626, 23626, 23764
static shell + resume output === renderToPipeableStream output: false

--- rows=3400, progressiveChunkSize=default (stored in postponed state: 12800)
prerender static shell : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$?--><template id="B:1"></template><p id="fb-C">loading C</p><!--/$--><!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:1">[C: 385484 bytes]</div><script>/*defines $RB,$RV,$RC*/$RC("B:1","S:1")</script>
                         total 386826 bytes; bootstrap script at 429; C from 474 to 385958; bootstrap script is BEFORE C
resume output          : <div hidden id="S:0">[D]</div><script>$RC("B:0","S:0")</script>
renderToPipeableStream : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-C">loading C</p><!--/$--><!--$?--><template id="B:1"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:0">[C: 385484 bytes]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script><div hidden id="S:1">[D]</div><script>$RC("B:1","S:1")</script>
                         total 386964 bytes; bootstrap script at 429; C from 474 to 385958; bootstrap script is BEFORE C; flush() calls at output length 386826, 386826, 386964
static shell + resume output === renderToPipeableStream output: false

--- rows=200, progressiveChunkSize=1000000000 (stored in postponed state: 1000000000)
prerender static shell : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$-->[C: 22284 bytes]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script>
                         total 22680 bytes; bootstrap script at 22656; C from 192 to 22476; bootstrap script is AFTER C
resume output          : <div hidden id="S:0">[D]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
renderToPipeableStream : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$-->[C: 22284 bytes]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:0">[D]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
                         total 23647 bytes; bootstrap script at 22656; C from 192 to 22476; bootstrap script is AFTER C; flush() calls at output length 22680, 22680, 23647
static shell + resume output === renderToPipeableStream output: true

--- rows=3400, progressiveChunkSize=1000000000 (stored in postponed state: 1000000000)
prerender static shell : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$-->[C: 385484 bytes]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script>
                         total 385880 bytes; bootstrap script at 385856; C from 192 to 385676; bootstrap script is AFTER C
resume output          : <div hidden id="S:0">[D]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
renderToPipeableStream : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$-->[C: 385484 bytes]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:0">[D]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
                         total 386847 bytes; bootstrap script at 385856; C from 192 to 385676; bootstrap script is AFTER C; flush() calls at output length 385880, 385880, 386847
static shell + resume output === renderToPipeableStream output: true

===== 2. Same, but nothing is pending: prerender runs to the end (postponed === null). rows=3400 =====
postponed === null: true
prerender output       : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-C">loading C</p><!--/$--><!--$-->[D]<!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:0">[C: 385484 bytes]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
                         total 386847 bytes; bootstrap script at 450; C from 495 to 385979; bootstrap script is BEFORE C

===== 3. Layout 2 (C outside every Suspense boundary), rows=3400 =====
variant 1 prerender static shell : <div id="app">[A][B][C: 385484 bytes]<!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script>
                                   total 385829 bytes; bootstrap script at 385805; C from 150 to 385634; bootstrap script is AFTER C
variant 1 renderToPipeableStream : <div id="app">[A][B][C: 385484 bytes]<!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:0">[D]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
variant 2 prerender static shell : "" (replaySlots=-1)
variant 2 resume output          : <div id="app">[A][B][C: 385484 bytes]<!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:0">[D]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script>
                                   total 386796 bytes; bootstrap script at 385805; C from 150 to 385634; bootstrap script is AFTER C

===== 4. Layout 1 variant 2: C is request-dependent, so the resume writes it. rows=3400 =====
prerender static shell : <div id="app"><!--$-->[A]<!--/$--><!--$-->[B]<!--/$--><!--$?--><template id="B:0"></template><p id="fb-C">loading C</p><!--/$--><!--$?--><template id="B:1"></template><p id="fb-D">loading D</p><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script>
resume output          : <div hidden id="S:0">[C: 385484 bytes]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script><div hidden id="S:1">[D]</div><script>$RC("B:1","S:1")</script>
                         flush() calls at output length 0, 0, 386373, 386511

===== 5. Is the limit per boundary or a running total? Eight finished boundaries of about 4 kB each. =====
prerender static shell : <div><!--$-->[chunk 0: 4015 bytes]<!--/$--><!--$-->[chunk 1: 4015 bytes]<!--/$--><!--$-->[chunk 2: 4015 bytes]<!--/$--><!--$?--><template id="B:1"></template><i>fallback 3</i><!--/$--><!--$?--><template id="B:2"></template><i>fallback 4</i><!--/$--><!--$?--><template id="B:3"></template><i>fallback 5</i><!--/$--><!--$?--><template id="B:4"></template><i>fallback 6</i><!--/$--><!--$?--><template id="B:5"></template><i>fallback 7</i><!--/$--><!--$?--><template id="B:0"></template><i>fallback hole</i><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:1">[chunk 3: 4015 bytes]</div><script>/*defines $RB,$RV,$RC*/$RC("B:1","S:1")</script><div hidden id="S:2">[chunk 4: 4015 bytes]</div><script>$RC("B:2","S:2")</script><div hidden id="S:3">[chunk 5: 4015 bytes]</div><script>$RC("B:3","S:3")</script><div hidden id="S:4">[chunk 6: 4015 bytes]</div><script>$RC("B:4","S:4")</script><div hidden id="S:5">[chunk 7: 4015 bytes]</div><script>$RC("B:5","S:5")</script>
renderToPipeableStream : <div><!--$-->[chunk 0: 4015 bytes]<!--/$--><!--$-->[chunk 1: 4015 bytes]<!--/$--><!--$-->[chunk 2: 4015 bytes]<!--/$--><!--$?--><template id="B:0"></template><i>fallback 3</i><!--/$--><!--$?--><template id="B:1"></template><i>fallback 4</i><!--/$--><!--$?--><template id="B:2"></template><i>fallback 5</i><!--/$--><!--$?--><template id="B:3"></template><i>fallback 6</i><!--/$--><!--$?--><template id="B:4"></template><i>fallback 7</i><!--/$--><!--$?--><template id="B:5"></template><i>fallback hole</i><!--/$--></div><script>requestAnimationFrame(function(){$RT=performance.now()});</script><script id="_R_">__start("root")</script><div hidden id="S:0">[chunk 3: 4015 bytes]</div><script>/*defines $RB,$RV,$RC*/$RC("B:0","S:0")</script><div hidden id="S:1">[chunk 4: 4015 bytes]</div><script>$RC("B:1","S:1")</script><div hidden id="S:2">[chunk 5: 4015 bytes]</div><script>$RC("B:2","S:2")</script><div hidden id="S:3">[chunk 6: 4015 bytes]</div><script>$RC("B:3","S:3")</script><div hidden id="S:4">[chunk 7: 4015 bytes]</div><script>$RC("B:4","S:4")</script><div hidden id="S:5"><b>x</b></div><script>$RC("B:5","S:5")</script>
```

### React moves a large finished boundary out of the root's markup [ran] [source]

Look at `rows=3400, progressiveChunkSize=default`. C is finished during the partial prerender. The static shell is:

```text
<div id="app">
  <!--$-->[A]<!--/$-->
  <!--$-->[B]<!--/$-->
  <!--$?--><template id="B:1"></template><p id="fb-C">loading C</p><!--/$-->
  <!--$?--><template id="B:0"></template><p id="fb-D">loading D</p><!--/$-->
</div>
<script>requestAnimationFrame(function(){$RT=performance.now()});</script>
<script id="_R_">__start("root")</script>
<div hidden id="S:1">[C: 385484 bytes]</div>
<script>$RC("B:1","S:1")</script>
```

(Line breaks added here. React writes no whitespace between these tags.)

- C's place in the root's markup holds C's **fallback**, with the marker `<!--$?-->`. This is the same marker that a
  boundary gets when it is still pending.
- C's HTML follows later, inside `<div hidden id="S:1">`. The script `$RC("B:1","S:1")` after it moves that HTML to
  the place of the fallback.
- The bootstrap script (`__start("root")`, at byte 429) is written **before** C's HTML (bytes 474 to 385958).

React's source calls this "outlining". The decision is made when the output is written, in `flushSegment`
(`FizzServer:5933-5954`):

```js
!flushingPartialBoundaries &&
  isEligibleForOutlining(request, boundary) &&
  (flushedByteSize + boundary.byteSize > request.progressiveChunkSize ||
    hasSuspenseyContent(boundary.contentState, flushingShell) ||
    boundary.defer);
```

- `isEligibleForOutlining` (`FizzServer:511-527`) is true when the boundary's own HTML is larger than 500 bytes and
  the boundary cannot hold `<html>`, `<head>` or `<body>`.
- `request.progressiveChunkSize` is 12800 bytes by default (`DEFAULT_PROGRESSIVE_CHUNK_SIZE`, `FizzServer:474`).
- `flushedByteSize` is a running total, not the size of this boundary alone. It starts at the size of the root's own
  markup (`FizzServer:6204`). Each boundary that is written in place adds its size (`FizzServer:5971-5973`).

The output above confirms each part of the rule: [ran]

- C of 12204 bytes stays in place (192 bytes before it, total 12396, below 12800). C of 22284 bytes is moved out.
- With eight finished boundaries of 4015 bytes each (part 5 of the output), the first three stay in place (12045
  bytes). The fourth would bring the total to 16060 bytes. It and all later ones are moved out, although each is far
  below 12800 bytes on its own.
- C of 320 bytes stays in place.

### The size limit changes the output of all three APIs in the same way [ran] [source]

- **`prerender`** uses the rule above. The condition does not look at whether the render is a prerender
  (`FizzServer:5933-5954` reads no prerender state). The same holds when nothing is left to resume (part 2 of the
  output, `postponed === null`): C is still moved out.
- **`renderToPipeableStream`** uses the same rule and gives the same structure.
- **The resume** uses the limit that the partial prerender used. It is stored in the postponed state as
  `"progressiveChunkSize":12800` and read back when the resume starts (`FizzServer:722-735`). In this test the resume
  writes only boundaries that the static shell left as fallbacks. Such a boundary is always written as a hidden
  segment plus `$RC` (part 4 of the output), whatever its size, because its fallback is already in the browser.
- **With `progressiveChunkSize: 1000000000`** nothing is moved out. C stays in the root's markup, and the bootstrap
  script comes after it (at byte 385856 of 385880).

One more difference shows in the output. When C is moved out, the static shell plus the resume output is **not**
byte-equal to the `renderToPipeableStream` output (`=== ... : false`). The structure is the same, but the ids differ:
the partial prerender numbers D's boundary `B:0` and C's `B:1`, and `renderToPipeableStream` numbers them the other
way round. Ticket 01 found byte-equal output; that holds here only when no finished boundary is moved out. [ran]

### What this means for where C's bytes sit in the response [ran]

| Case                                                                  | Where C's bytes are                                                        | Where the bootstrap script is  |
| --------------------------------------------------------------------- | -------------------------------------------------------------------------- | ------------------------------ |
| Layout 1, variant 1 (C finished, in its own boundary, over the limit) | In the static shell, as a hidden segment after the root's markup           | Before C                       |
| Layout 1, variant 1, with `progressiveChunkSize` raised               | In the static shell, inside the root's markup                              | After C                        |
| Layout 1, variant 2 (C rendered by the resume)                        | In the resume output, as a hidden segment                                  | Before C (in the static shell) |
| Layout 2, variant 1 (C outside every boundary)                        | In the static shell, inside the root's markup                              | After C                        |
| Layout 2, variant 2 (C request-dependent, outside every boundary)     | In the resume output, inside the root's markup. The static shell is empty. | After C (in the resume output) |

The last row repeats a finding of ticket 01: something pending outside every Suspense boundary leaves the static
shell empty, and the resume renders the whole root.

For `renderToPipeableStream`, the hidden segment of a boundary that was finished when the shell was written is part of
the **same flush cycle** as the root's markup. The line `flush() calls at output length 386826, 386826, 386964` shows
it: at the first `flush()` call React had written 386826 bytes, which is the root's markup, the bootstrap script, C's
hidden segment and its `$RC` script. The order inside one flush cycle is fixed in `flushCompletedQueues`: root
segment, then `writeCompletedRoot` (which writes the bootstrap scripts), then the hidden segments of finished
boundaries (`FizzServer:6226-6281`). [ran] [source]

## 3. What must have arrived before `hydrateRoot` can run without an error?

In the cases named `early`, `hydrateRoot` is called at the moment row 300 of C's 3400 rows has been parsed. A and B
have been parsed. The rest of C is still arriving. The medians of 5 runs:

| Case                                   | C last byte sent | `hydrateRoot` called | A committed | B committed | Click on A changed A | Runs where the click worked before C's last byte was sent | C committed | D committed | Runs with an error |
| -------------------------------------- | ---------------- | -------------------- | ----------- | ----------- | -------------------- | --------------------------------------------------------- | ----------- | ----------- | ------------------ |
| `P3-inline-boundary-last-ppr-early`    | 3824             | 308                  | 587         | 587         | 769                  | 5 of 5                                                    | 587         | 3851        | 5 of 5             |
| `P3-inline-boundary-last-stream-early` | 3893             | 372                  | 657         | 657         | 846                  | 5 of 5                                                    | 657         | 3923        | 5 of 5             |
| `P3-inline-boundary-ppr-bootstrap`     | 3822             | 3827                 | 4029        | 4029        | 4097                 | 0 of 5                                                    | 4029        | 4161        | 0 of 5             |
| `P3-inline-boundary-ppr-early`         | 3831             | 308                  | 477         | 478         | 668                  | 5 of 5                                                    | 478         | 478         | 5 of 5             |
| `P3-inline-boundary-stream-early`      | 3890             | 371                  | 551         | 551         | 740                  | 5 of 5                                                    | 551         | 551         | 5 of 5             |
| `P3-outlined-ppr-early`                | 3828             | 305                  | 351         | 351         | 408                  | 5 of 5                                                    | 4110        | 4110        | 0 of 5             |
| `P3-outside-ppr-early`                 | 3825             | 307                  | 559         | 559         | 749                  | 5 of 5                                                    | 559         | 559         | 5 of 5             |
| `P3-outside-stream-early`              | 3884             | 368                  | 625         | 626         | 816                  | 5 of 5                                                    | 626         | 626         | 5 of 5             |
| `P3-root-C-early`                      | 3827             | 309                  | 354         | 356         | 750                  | 5 of 5                                                    | 569         | –           | 5 of 5             |

What happened in each case: [ran]

| Case                                   | Where C is                                                             | Result of the early `hydrateRoot`                                                                     |
| -------------------------------------- | ---------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------- |
| `P3-outlined-ppr-early`                | In its own boundary, moved out into a hidden segment (the default)     | No error. A and B are committed 46 ms later. C and D are hydrated after C has arrived.                |
| `P3-inline-boundary-ppr-early`         | In its own boundary, written in place. D's boundary follows it.        | Error. The whole root is rendered again on the client.                                                |
| `P3-inline-boundary-stream-early`      | The same, from `renderToPipeableStream`                                | The same error and the same result.                                                                   |
| `P3-inline-boundary-last-ppr-early`    | In its own boundary, written in place. C's boundary is the last child. | Error. Only C's boundary is rendered again on the client. A, B and D are hydrated.                    |
| `P3-inline-boundary-last-stream-early` | The same, from `renderToPipeableStream`                                | The same error and the same result.                                                                   |
| `P3-outside-ppr-early`                 | Outside every boundary (layout 2)                                      | Error. The whole root is rendered again on the client.                                                |
| `P3-outside-stream-early`              | The same, from `renderToPipeableStream`                                | The same error and the same result.                                                                   |
| `P3-root-C-early`                      | In its own root (layout 3), without a boundary                         | The roots of A and B are hydrated without an error. C's root reports the error and is rendered again. |
| `P3-inline-boundary-ppr-bootstrap`     | In its own boundary, written in place                                  | For comparison: React's bootstrap script comes after C here. No error.                                |

"Written in place" means that the case sets `progressiveChunkSize` to 1000000000, so that React does not move C out
(section 2).

The error is reported through `onRecoverableError`. Its text is "Hydration failed because the server rendered HTML
didn't match the client. As a result this tree will be regenerated on the client." In the cases where the parser
stopped in the middle of a row's text, the text says "the server rendered text" instead of "the server rendered HTML".

### C outside every boundary: the whole root is rendered again [ran]

```text
=== P3-outside-ppr-early   ?layout=2&variant=1&mode=ppr&start=early   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                   1     1     1     1     1       1
    srv C last                 3825  3819  3827  3823  3825    3825
    srv end                    3825  3820  3828  3824  3825    3825
    parsed A                    109   109   111   115   111     111
    hydrateRoot                 307   308   307   304   306     307
    commit A                    557   559   568   532   569     559
    commit B                    557   559   569   532   569     559
    effect A                    681   686   697   656   697     686
    click A                     743   746   750   716   747     746
    clicked A                   745   749   753   719   749     749
    parsed C-last               557   560   569   532   569     560
    visible C-last              557   560   569   532   569     560
    commit C                    557   559   569   532   569     559
    effect C                    683   688   699   657   699     688
    visible D                   557   560   569   532   569     560
    commit D                    557   559   569   532   569     559
    effect D                    683   689   699   658   699     689
    DCL                        3848  3831  3835  3851  3833    3835
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - onRecoverableError:root: Hydration failed because the server rendered text didn't match the client. As a result this tree will be regenerated on the client. This can happ […]
    --- run1: every browser mark
         108  client.js executed
         109  parsed:A
         109  visible:A
         109  parsed:B
         109  visible:B
         109  parsed:C-first
         109  visible:C-first
         307  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=359 C-end=0 fallback-C=0 D=0 fallback-D=0]
         557  commit:A
         557  commit:B
         557  commit:C
         557  commit:D
         557  onRecoverableError:root: Hydration failed because the server rendered text didn't match the client. As a result this tree will be regenerated on the client. This can happ […]
         557  parsed:C-last
         557  visible:C-last
         557  parsed:D
         557  visible:D
         681  effect:A
         681  effect:B
         683  effect:C
         683  effect:D
         743  click event on #btn-A (isTrusted=true)
         745  clicked:A (button text shows clicks=1)
        3828  $RC(B:0,S:0) called
        3848  DOMContentLoaded
        3848  load
    --- run1: what the server had ready, and when (consecutive entries of one kind are shown as one line)
           0  stored static shell queued                              385788 bytes
          40  react wrote resume output (root)                           967 bytes
    --- run1: what the server wrote to the socket (consecutive pieces of C are shown as one line)
           1  everything else queued so far                             4870 bytes  (total sent 4870)
           1 to 3825  C, 39 pieces                                    385484 bytes  (total sent 390354)
        3825  everything else queued so far                             1185 bytes  (total sent 391539)
        3825  end of the response                                          0 bytes  (total sent 391539)
```

- `hydrateRoot` runs at 307 ms with 359 rows of C in the document.
- At 557 ms React commits A, B, C and D in one commit and reports the error. That commit is a client render of the
  whole root. D shows `user-42` although D's HTML has not arrived: the browser rendered D from the data it has.
- The server's HTML of the root is removed. The rest of C keeps arriving for 3.3 more seconds and is not used.
- A's button works at 745 ms. So A is interactive before C's last byte, but not through hydration. The browser
  needed 250 ms to render C's 3400 rows itself, and it needs every prop and all data of the root to do that.

### C inside a boundary that is written in place [ran]

```text
=== P3-inline-boundary-ppr-early   ?layout=1&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                   1     1     1     1     1       1
    srv C last                 3829  3831  3827  3833  3834    3831
    srv end                    3829  3831  3827  3833  3834    3831
    parsed A                    113   114   110   113   112     113
    hydrateRoot                 306   308   307   308   308     308
    commit A                    476   490   477   515   473     477
    commit B                    476   490   478   515   473     478
    effect A                    607   618   607   646   600     607
    click A                     666   680   661   710   660     666
    clicked A                   668   683   663   713   663     668
    parsed C-last               477   490   478   516   473     478
    visible C-last              477   490   478   516   473     478
    commit C                    476   490   478   515   473     478
    effect C                    608   619   608   647   602     608
    visible D                   477   490   478   516   473     478
    commit D                    476   490   478   515   473     478
    effect D                    609   619   609   647   602     609
    DCL                        3833  3842  3841  3837  3847    3841
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - onRecoverableError:root: Hydration failed because the server rendered HTML didn't match the client. As a result this tree will be regenerated on the client. This can happ […]
    --- run1: every browser mark
         112  client.js executed
         113  parsed:A
         113  visible:A
         113  parsed:B
         113  visible:B
         113  parsed:C-first
         113  visible:C-first
         306  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=359 C-end=0 fallback-C=0 D=0 fallback-D=0]
         476  commit:A
         476  commit:B
         476  commit:C
         476  commit:D
         476  onRecoverableError:root: Hydration failed because the server rendered HTML didn't match the client. As a result this tree will be regenerated on the client. This can happ […]
         477  parsed:C-last
         477  visible:C-last
         477  parsed:D
         477  visible:D
         607  effect:A
         607  effect:B
         608  effect:C
         609  effect:D
         666  click event on #btn-A (isTrusted=true)
         668  clicked:A (button text shows clicks=1)
        3833  $RC(B:0,S:0) called
        3833  DOMContentLoaded
        3834  load
    --- run1: what the server had ready, and when (consecutive entries of one kind are shown as one line)
           0  stored static shell queued                              385839 bytes
          40  react wrote resume output (root)                           967 bytes
    --- run1: what the server wrote to the socket (consecutive pieces of C are shown as one line)
           1  everything else queued so far                             4923 bytes  (total sent 4923)
           1 to 3829  C, 39 pieces                                    385484 bytes  (total sent 390407)
        3829  everything else queued so far                             1194 bytes  (total sent 391601)
        3829  end of the response                                          0 bytes  (total sent 391601)
```

- The result is the same as for C outside every boundary: one error and a client render of the whole root.
- The Suspense boundary around C does not limit the damage here, because D's boundary comes after C's.

```text
=== P3-inline-boundary-last-ppr-early   ?layout=4&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                   1     1     1     1     1       1
    srv C last                 3821  3822  3824  3826  3828    3824
    srv end                    3822  3822  3824  3826  3828    3824
    parsed A                    122   114   113   112   112     113
    hydrateRoot                 308   306   308   306   308     308
    commit A                    590   587   588   581   584     587
    commit B                    590   587   588   582   584     587
    effect A                    591   588   589   582   585     588
    click A                     768   767   773   758   762     767
    clicked A                   770   769   775   760   764     769
    parsed C-last               590   587   589   582   584     587
    visible C-last              590   587   589   582   584     587
    commit C                    590   587   588   582   584     587
    effect C                    593   589   591   584   587     589
    visible D                  3825  3835  3838  3829  3832    3832
    commit D                   3855  3848  3851  3850  3852    3851
    effect D                   3855  3848  3851  3850  3852    3851
    DCL                        3851  3829  3833  3847  3849    3847
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - onRecoverableError:root: Hydration failed because the server rendered text didn't match the client. As a result this tree will be regenerated on the client. This can happ […]
    --- run1: every browser mark
         121  client.js executed
         122  parsed:A
         122  visible:A
         122  parsed:B
         122  visible:B
         122  parsed:C-first
         122  visible:C-first
         308  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=359 C-end=0 fallback-C=0 D=0 fallback-D=1]
         590  commit:A
         590  commit:B
         590  commit:C
         590  onRecoverableError:root: Hydration failed because the server rendered text didn't match the client. As a result this tree will be regenerated on the client. This can happ […]
         590  parsed:C-last
         590  visible:C-last
         591  effect:A
         591  effect:B
         593  effect:C
         768  click event on #btn-A (isTrusted=true)
         770  clicked:A (button text shows clicks=1)
        3823  parsed:D
        3824  $RC(B:0,S:0) called
        3825  $RV(B:0) called
        3825  visible:D
        3851  DOMContentLoaded
        3852  load
        3855  commit:D
        3855  effect:D
    --- run1: what the server had ready, and when (consecutive entries of one kind are shown as one line)
           0  stored static shell queued                              385839 bytes
          40  react wrote resume output (root)                           967 bytes
    --- run1: what the server wrote to the socket (consecutive pieces of C are shown as one line)
           1  everything else queued so far                             5241 bytes  (total sent 5241)
           1 to 3821  C, 39 pieces                                    385484 bytes  (total sent 390725)
        3821  everything else queued so far                             1120 bytes  (total sent 391845)
        3822  end of the response                                          0 bytes  (total sent 391845)
```

- When C's boundary is the last child, the error stays inside C's boundary. React renders C on the client at 590 ms.
- D is not touched by this: D's fallback stays, and D is hydrated at 3855 ms, when its HTML has arrived. That shows
  that the root was not rendered again.
- A and B are committed in the same commit as C, at 590 ms. They waited for the client render of C (section 4
  explains why one commit holds all three).

### C in a boundary that React moved out: no error [ran]

```text
=== P3-outlined-ppr-early   ?layout=1&variant=1&mode=ppr&start=early   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     2     1     1       1
    srv C first                   1     1     2     1     1       1
    srv C last                 3829  3828  3826  3828  3832    3828
    srv end                    3830  3829  3826  3829  3832    3829
    parsed A                    111   115   111   110   111     111
    hydrateRoot                 308   305   305   307   305     305
    commit A                    354   351   326   352   326     351
    commit B                    354   351   326   353   326     351
    effect A                    354   351   327   353   327     351
    click A                     418   410   390   405   389     405
    clicked A                   421   413   393   408   392     408
    parsed C-last              3831  3838  3828  3830  3833    3831
    visible C-last             3847  3849  3836  3838  3839    3839
    commit C                   4131  4125  4104  4110  4097    4110
    effect C                   4132  4126  4105  4112  4098    4112
    visible D                  3847  3849  3836  3838  3839    3839
    commit D                   4131  4125  4104  4110  4097    4110
    effect D                   4132  4126  4105  4112  4098    4112
    DCL                        3848  3840  3837  3839  3839    3839
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none
    --- run1: every browser mark
         110  client.js executed
         111  parsed:A
         111  visible:A
         111  parsed:B
         111  visible:B
         112  parsed:C-first
         308  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=359 C-end=0 fallback-C=1 D=0 fallback-D=1]
         354  commit:A
         354  commit:B
         354  effect:A
         354  effect:B
         418  click event on #btn-A (isTrusted=true)
         421  clicked:A (button text shows clicks=1)
        3831  parsed:C-last
        3832  $RC(B:1,S:1) called
        3832  parsed:D
        3832  $RC(B:0,S:0) called
        3841  $RV(B:1,B:0) called
        3847  visible:C-first
        3847  visible:C-last
        3847  visible:D
        3848  DOMContentLoaded
        3881  load
        4131  commit:C
        4131  commit:D
        4132  effect:C
        4132  effect:D
    --- run1: what the server had ready, and when (consecutive entries of one kind are shown as one line)
           0  stored static shell queued                              386785 bytes
          41  react wrote resume output (root)                           138 bytes
    --- run1: what the server wrote to the socket (consecutive pieces of C are shown as one line)
           1  everything else queued so far                             5154 bytes  (total sent 5154)
           1 to 3829  C, 39 pieces                                    385484 bytes  (total sent 390638)
        3829  everything else queued so far                             1070 bytes  (total sent 391708)
        3830  end of the response                                          0 bytes  (total sent 391708)
```

- `hydrateRoot` runs at 308 ms. C's fallback is in the root's markup. 359 rows of C are in the hidden segment, which
  is not part of the root's markup.
- A and B are committed at 354 ms. No error is reported.
- C and D are hydrated after C has arrived, as in section 1.

### C in its own root [ran]

`P3-root-C-early` is layout 3. The record is in the appendix.

- A's root and B's root are committed at 354 ms and 356 ms, without an error.
- C's root reports the error and is rendered again on the client at 569 ms. The other roots are not affected.
- The click on A reaches the page only at 748 ms. That is after the client render of C's root has finished (C's
  effects run at 708 ms). A root does not wait for another root, but all roots share one thread of the browser.

### Why: React reads the DOM as it is at that moment [source]

- When the DOM node that React expects next is not there, React treats that as a mismatch and throws
  (`throwOnHydrationMismatch`, `ReactFiberHydrationContext.js:388-416`). No code on this path asks whether the
  document is still loading. `document.readyState` is read for one thing only: the marker `<!--$?-->` (section 4).
- The mismatch goes to the nearest Suspense boundary above the place where it happened. React renders that
  boundary again without hydration. When there is no boundary above it, React renders the whole root again
  (`ReactFiberThrow.js:552-612`; for the root, `recoverFromConcurrentError`, `WorkLoop:1327-1357`).
- To step over a boundary that it will hydrate later, React searches for the boundary's end marker `<!--/$-->`
  (`getNextHydratableInstanceAfterHydrationBoundary`, `FiberConfigDOM:4662-4693`). When the end marker has not been
  parsed yet, that search returns nothing. The next sibling of the boundary then finds no DOM node. That mismatch
  belongs to the parent, which is outside C's boundary. This is why `P3-inline-boundary-ppr-early` loses the whole
  root, and why the case with C's boundary as the last child does not.

### What must have arrived, as conditions [ran] [source]

For one root, `hydrateRoot` runs without an error when the browser has parsed all of the root's own markup. The
root's own markup is everything that is outside every Suspense boundary. It includes the start marker and the end
marker of every boundary, and so it includes all the HTML of each boundary that React wrote in place.

These things need not have arrived:

- The content of a boundary whose place holds a fallback with the marker `<!--$?-->`. That is a boundary that was
  pending, and also a finished boundary that React moved out into a hidden segment.
- The HTML of other roots.

In layout 2 and in `P3-inline-boundary-…`, C's HTML is part of the root's own markup. In layout 1 with the default
size limit it is not.

## 4. Hydration while the resume output is arriving

### A and B are hydrated and interactive while the resume output arrives [ran]

`L1-V2-ppr-bootstrap` is layout 1 with C and D rendered by the resume. The stored static shell holds A, B and the two
fallbacks. The resume output holds C (385 kB, slow) and D.

```text
=== L1-V2-ppr-bootstrap   ?layout=1&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                0     0     0     1     0       0
    srv C first                  77    76    85   163    69      77
    srv C last                 3988  3987  4013  4086  3981    3988
    srv end                    3988  3987  4013  4086  3981    3988
    parsed A                    116   112   115   284   137     116
    hydrateRoot                 116   113   116   285   138     116
    commit A                    144   139   144   333   163     144
    commit B                    144   139   144   334   163     144
    effect A                    144   140   144   335   164     144
    click A                     212   213   205   432   222     213
    clicked A                   216   216   207   440   225     216
    parsed C-last              3989  3988  4026  4087  3982    3989
    visible C-last             3994  3995  4036  4092  3987    3995
    commit C                   4288  4298  4481  4376  4270    4298
    effect C                   4290  4301  4483  4378  4272    4301
    visible D                  3994  3995  4036  4092  3987    3995
    commit D                   4288  4299  4481  4376  4270    4299
    effect D                   4290  4301  4483  4378  4273    4301
    DCL                        3995  3996  4027  4092  3987    3996
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none
    --- run1: every browser mark
         115  client.js executed
         116  parsed:A
         116  visible:A
         116  parsed:B
         116  visible:B
         116  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
         119  parsed:C-first
         144  commit:A
         144  commit:B
         144  effect:A
         144  effect:B
         212  click event on #btn-A (isTrusted=true)
         216  clicked:A (button text shows clicks=1)
        3989  parsed:C-last
        3989  $RC(B:0,S:0) called
        3989  parsed:D
        3989  $RC(B:1,S:1) called
        3992  $RV(B:0,B:1) called
        3994  visible:C-first
        3994  visible:C-last
        3994  visible:D
        3995  DOMContentLoaded
        4013  load
        4288  commit:C
        4288  commit:D
        4290  effect:C
        4290  effect:D
    --- run1: what the server had ready, and when (consecutive entries of one kind are shown as one line)
           0  stored static shell queued                                 453 bytes
          77 to 83  react wrote resume output (root), 96 writes       386511 bytes
    --- run1: what the server wrote to the socket (consecutive pieces of C are shown as one line)
           0  everything else queued so far                             5248 bytes  (total sent 5248)
          77  everything else queued so far                               21 bytes  (total sent 5269)
          77 to 3988  C, 40 pieces                                    385484 bytes  (total sent 390753)
        3988  everything else queued so far                             1006 bytes  (total sent 391759)
        3988  end of the response                                          0 bytes  (total sent 391759)
```

- `hydrateRoot` runs at 116 ms (median). At that moment the document holds A, B, C's fallback and D's fallback.
- A and B are committed at 144 ms. The click on A works at 216 ms.
- The server sends C's last byte at 3988 ms. C and D are committed at about 4298 ms.
- No error and no warning in 5 runs.

### What React does with a boundary whose content has not arrived [source] [ran]

The static shell marks such a boundary like this:

```text
<!--$?--><template id="B:1"></template><p id="fb-C">loading C</p><!--/$-->
```

1. **During hydration.** React sees the marker `<!--$?-->` and treats the boundary as pending
   (`isSuspenseInstancePending`, `FiberConfigDOM:4319-4324`). It does not hydrate the boundary and does not touch the
   fallback's DOM. The fallback stays on the screen as the server wrote it (`BeginWork:3122-3136`). React stores a
   function on the marker's DOM node, as the property `_reactRetry`, and adds a `DOMContentLoaded` listener
   (`registerSuspenseInstanceRetry`, `FiberConfigDOM:4371-4402`). The rest of the root is hydrated as usual.
2. **When the content arrives.** The resume output holds the content in a hidden segment, followed by an inline
   script:

   ```text
   <div hidden id="S:1">[C]</div>
   <script>$RC("B:1","S:1")</script>
   ```

   `$RC` changes the marker to `<!--$~-->` and puts the boundary in a list (`InstrShared:434-459`). `$RV` then
   moves the content to the place of the fallback, changes the marker to `<!--$-->`, and calls `_reactRetry` in the
   next animation frame (`InstrShared:96-97`).

3. **After that call** React hydrates the boundary.

The following trace shows these steps. `trace.js` adds time marks to a copy of the browser bundle: one
in `performWorkOnRoot`, which React calls to render, and one in the function that `_reactRetry` leads to. The number
after `lanes=` is React's priority for that render: 16 is the first hydration of a root, and 536870912 is
`OffscreenLane`, a low priority that React uses to hydrate boundaries afterwards (`BeginWork:2949-2970`). A render
that React cuts into time slices calls `performWorkOnRoot` once for each slice.

```text
playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
browser bundle: react 19.3.1, react-dom 19.3.1, development build
=== ?layout=1&variant=1&mode=ppr&start=bootstrap   (lanes: 16 = DefaultHydrationLane, 32 = DefaultLane, 4194304 to 33554432 = retry lanes, 536870912 = OffscreenLane)
   176  client.js executed
   177  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
   192  React: performWorkOnRoot called (lanes=16)
   206  React: performWorkOnRoot called (lanes=536870912)
   209  commit:A
   209  commit:B
   210  effect:A
   210  effect:B
  3832  $RC(B:1,S:1) called
  3832  $RC(B:0,S:0) called
  3837  $RV(B:1,B:0) called
  3839  DOMContentLoaded
  3839  React: retryDehydratedSuspenseBoundary (stored retryLane=536870912)
  3839  React: retryDehydratedSuspenseBoundary (stored retryLane=536870912)
  3857  load
  3950  React: retryDehydratedSuspenseBoundary (stored retryLane=536870912)
  3950  React: retryDehydratedSuspenseBoundary (stored retryLane=536870912)
  3970  React: performWorkOnRoot called (lanes=536870912)
  4052  React: performWorkOnRoot called (lanes=536870912)
  4058  React: performWorkOnRoot called (lanes=536870912)
  4063  React: performWorkOnRoot called (lanes=536870912)
  4068  React: performWorkOnRoot called (lanes=536870912)
  4073  React: performWorkOnRoot called (lanes=536870912)
  4078  React: performWorkOnRoot called (lanes=536870912)
  4083  React: performWorkOnRoot called (lanes=536870912)
  4088  React: performWorkOnRoot called (lanes=536870912)
  4093  React: performWorkOnRoot called (lanes=536870912)
  4098  React: performWorkOnRoot called (lanes=536870912)
  4103  React: performWorkOnRoot called (lanes=536870912)
  4109  React: performWorkOnRoot called (lanes=536870912)
  4114  React: performWorkOnRoot called (lanes=536870912)
  4116  commit:C
  4116  commit:D
  4117  effect:C
  4117  effect:D
```

- 192 ms: the first render hydrates the root's own markup.
- 206 ms: a second render hydrates A and B. They are committed at 209 ms. C and D are pending and are left alone.
- 3832 ms to 3837 ms: C has arrived. `$RC` is called for C and for D, and `$RV` moves both into place.
- 3839 ms and 3950 ms: React is told to try again, first by the `DOMContentLoaded` listener and then by `$RV`'s
  animation-frame callback. Each one calls React once for C's boundary and once for D's.
- 3970 ms to 4114 ms: React hydrates C and D, in 14 time slices. This takes 146 ms. C has 3400 rows and this is
  React's development build.
- 4116 ms: C and D are committed.

About 280 ms pass between "C is on the screen" (3837 ms) and "C is hydrated" (4116 ms). The trace shows two parts.
From 3837 ms to 3950 ms the browser lays out and paints the 385 kB that `$RV` has just moved into place;
`_reactRetry` runs in the first animation frame after that. From 3970 ms to 4116 ms React hydrates C.

React also has a rule that delays some commits until 300 ms after the last time a fallback was shown
(`FALLBACK_THROTTLE_MS`, `WorkLoop:528`, used at `WorkLoop:1503-1560`). `trace.js` puts a mark on that code path. The
mark never appeared, so that rule did not cause this delay. [ran]

### React hydrates every boundary that is ready in one render and commits them together [ran]

The same trace for `afterdiv`, where `hydrateRoot` runs after C has arrived:

```text
playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
browser bundle: react 19.3.1, react-dom 19.3.1, development build
=== ?layout=1&variant=1&mode=ppr&start=afterdiv   (lanes: 16 = DefaultHydrationLane, 32 = DefaultLane, 4194304 to 33554432 = retry lanes, 536870912 = OffscreenLane)
   158  client.js executed
  3828  $RC(B:1,S:1) called
  3830  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 D=0 fallback-D=1]
  3833  $RC(B:0,S:0) called
  3834  $RV(B:1,B:0) called
  3837  React: performWorkOnRoot called (lanes=16)
  3852  DOMContentLoaded
  3869  load
  3980  React: performWorkOnRoot called (lanes=536870912)
  4058  React: performWorkOnRoot called (lanes=536870912)
  4066  React: performWorkOnRoot called (lanes=536870912)
  4072  React: performWorkOnRoot called (lanes=536870912)
  4077  React: performWorkOnRoot called (lanes=536870912)
  4082  React: performWorkOnRoot called (lanes=536870912)
  4087  React: performWorkOnRoot called (lanes=536870912)
  4092  React: performWorkOnRoot called (lanes=536870912)
  4097  React: performWorkOnRoot called (lanes=536870912)
  4102  React: performWorkOnRoot called (lanes=536870912)
  4107  React: performWorkOnRoot called (lanes=536870912)
  4112  React: performWorkOnRoot called (lanes=536870912)
  4117  React: performWorkOnRoot called (lanes=536870912)
  4122  React: performWorkOnRoot called (lanes=536870912)
  4127  React: performWorkOnRoot called (lanes=536870912)
  4129  commit:A
  4129  commit:B
  4129  commit:C
  4129  commit:D
  4130  effect:A
  4130  effect:B
  4131  effect:C
  4131  effect:D
```

- 3834 ms: `$RV` moves C and D into place, 4 ms after the `hydrateRoot` call.
- 3837 ms: the first render hydrates the root's own markup.
- 3837 ms to 3980 ms: React does nothing. The browser lays out and paints C.
- 3980 ms to 4127 ms: one render hydrates A, B, C and D. React cuts it into 15 time slices, but it is one render
  with one commit.
- 4129 ms: A, B, C and D are committed together.

So A and B are committed early only when C is **not** ready at the moment that render starts. When C's HTML is
already complete, A and B are committed together with C, and they wait for C's hydration. Here that costs about
150 ms. This is why `L1-V1-ppr-afterdiv` commits A about 300 ms after `hydrateRoot`: about 140 ms of layout and
paint, then about 150 ms of hydration, most of it for C.

A click changes this order. Section 5 shows it.

### React's inline code shows several boundaries at once, at most every 300 ms [source] [ran]

`$RC` does not move the content at once. It collects boundaries and calls `$RV` once for all of them
(`InstrShared:434-459`):

- When the page has not been painted yet, `$RV` runs in the next animation frame.
- Otherwise `$RV` runs 300 ms after the previous time it ran, or after the first paint (`FALLBACK_THROTTLE_MS`,
  `InstrShared:16`). When that time has already passed, it runs at once.
- One exception: between 2000 ms and 2300 ms after the navigation started, `$RV` runs at 2300 ms
  (`TARGET_VANITY_METRIC`, `InstrShared:24`).

This is visible in the records. In the two traces above, one `$RV(B:1,B:0)` call moves C and D together. In the
record of `L1-V1-ppr-afterdiv` in section 1, D's `$RC` call (3871 ms) comes after C's `$RV` call (3846 ms), and D is
moved into place at 4171 ms, 325 ms after C.

This code is the same for the static shell, the resume output and `renderToPipeableStream` output.

### When the resume output never arrives [ran] [source]

`P4-resume-output-missing` sends the static shell and then ends the response.

```text
=== P4-resume-output-missing   ?layout=1&variant=2&mode=ppr&start=bootstrap&drop=1   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                0     0     0     0     0       0
    srv end                       0     0     0     0     0       0
    parsed A                    109   107   109   112   109     109
    hydrateRoot                 109   108   109   113   109     109
    commit A                    270   265   278   272   267     270
    commit B                    270   265   278   272   267     270
    effect A                    396   390   404   398   392     396
    click A                     460   447   453   464   445     453
    clicked A                   462   449   456   466   447     456
    parsed C-last               270   265   278   272   267     270
    visible C-last              270   265   278   272   267     270
    commit C                    270   265   278   272   267     270
    effect C                    398   392   406   400   393     398
    visible D                   270   265   278   272   267     270
    commit D                    270   265   278   272   267     270
    effect D                    398   392   406   401   394     398
    DCL                         131   129   132   135   131     131
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server rendering. Switched to client rendering.
            - onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server rendering. Switched to client rendering.
    --- run1: every browser mark
         108  client.js executed
         109  parsed:A
         109  visible:A
         109  parsed:B
         109  visible:B
         109  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
         131  DOMContentLoaded
         131  load
         270  commit:A
         270  commit:B
         270  commit:C
         270  commit:D
         270  onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server rendering. Switched to client rendering.
         270  onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server rendering. Switched to client rendering.
         270  parsed:C-first
         270  visible:C-first
         270  parsed:C-last
         270  visible:C-last
         270  parsed:D
         270  visible:D
         396  effect:A
         396  effect:B
         398  effect:C
         398  effect:D
         460  click event on #btn-A (isTrusted=true)
         462  clicked:A (button text shows clicks=1)
    --- run1: what the server had ready, and when (consecutive entries of one kind are shown as one line)
           0  stored static shell queued                                 453 bytes
    --- run1: what the server wrote to the socket (consecutive pieces of C are shown as one line)
           0  everything else queued so far                             5253 bytes  (total sent 5253)
           0  end of the response                                          0 bytes  (total sent 5253)
```

```text
playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
browser bundle: react 19.3.1, react-dom 19.3.1, development build
=== ?layout=1&variant=2&mode=ppr&start=bootstrap&drop=1   (lanes: 16 = DefaultHydrationLane, 32 = DefaultLane, 4194304 to 33554432 = retry lanes, 536870912 = OffscreenLane)
   161  client.js executed
   162  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
   176  React: performWorkOnRoot called (lanes=16)
   189  DOMContentLoaded
   189  load
   190  React: performWorkOnRoot called (lanes=536870912)
   275  React: performWorkOnRoot called (lanes=536870912)
   283  React: performWorkOnRoot called (lanes=536870912)
   288  React: performWorkOnRoot called (lanes=536870912)
   293  React: performWorkOnRoot called (lanes=536870912)
   298  React: performWorkOnRoot called (lanes=536870912)
   303  React: performWorkOnRoot called (lanes=536870912)
   308  React: performWorkOnRoot called (lanes=536870912)
   313  React: performWorkOnRoot called (lanes=536870912)
   318  React: performWorkOnRoot called (lanes=536870912)
   323  React: performWorkOnRoot called (lanes=536870912)
   328  React: performWorkOnRoot called (lanes=536870912)
   333  commit:A
   333  commit:B
   333  commit:C
   333  commit:D
   333  onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server rendering. Switched to client rendering.
   333  onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server rendering. Switched to client rendering.
   458  effect:A
   458  effect:B
   460  effect:C
   461  effect:D
```

- A pending boundary stays pending only while the document is loading. Once `document.readyState` is no longer
  `loading`, React treats the marker `<!--$?-->` like the marker `<!--$!-->`, which means "render this boundary on
  the client" (`isSuspenseInstanceFallback`, `FiberConfigDOM:4326-4334`).
- React then renders C and D on the client and calls `onRecoverableError` once for each boundary, with the text
  "The server could not finish this Suspense boundary, likely due to an error during server rendering. Switched to
  client rendering." (`BeginWork:2997-3040`).
- In the traced run the document finished loading at 189 ms, before the render that hydrates A and B had started
  (190 ms). That one render hydrated A and B and rendered C and D on the client. All four were committed at 333 ms.
- The client render of C and D needs their data in the browser. The test page has it.

Stated as a condition: the content of a pending boundary must arrive in the same HTML document, before the
document finishes loading. HTML that arrives later finds boundaries that React has already rendered on the client.
In that case `$RC` removes the hidden segment and does nothing else (`InstrShared:408-431`).

## 5. Does React hydrate first the boundary that the user clicks?

Yes. The behaviour is the same for the static shell plus resume output and for `renderToPipeableStream` output.

### The test [ran]

The cases `P5-ppr-…` and `P5-stream-…` use layout 1, variant 2, with a small C (30 rows) and no slow download. Each
component's render in the browser is made slow on purpose: it blocks for 300 ms (`slow=300`).

1. The driver waits until the whole page has loaded. Nothing is hydrated yet.
2. The driver calls `hydrateRoot`.
3. In the `click-D` cases, the driver clicks D's button with the mouse right after that call. D is the last of the
   four components in the tree.

```text
=== P5-ppr-no-click   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                0     0     0     0     0       0
    srv C first                  21    22    21    21    22      21
    srv C last                   21    22    21    21    22      21
    srv end                      41    40    40    41    41      41
    parsed A                    108   111   109   108   117     109
    hydrateRoot                 726   719   716   686   715     716
    commit A                   1972  1945  1958  1910  1944    1945
    commit B                   1972  1945  1958  1911  1944    1945
    effect A                   1972  1945  1958  1911  1945    1945
    parsed C-last               109   111   109   109   117     109
    visible C-last              110   112   110   110   118     110
    commit C                   1972  1945  1958  1911  1944    1945
    effect C                   1973  1945  1958  1911  1945    1945
    visible D                   110   112   110   110   118     110
    commit D                   1972  1945  1958  1911  1944    1945
    effect D                   1973  1945  1958  1911  1945    1945
    DCL                         120   121   120   120   128     120
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 30, not hidden 30, #sec-C elements 1
          errors and warnings: none

=== P5-ppr-click-D   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                0     0     0     0     0       0
    srv C first                  22    21    21    20    21      21
    srv C last                   22    21    21    20    21      21
    srv end                      41    40    41    41    40      41
    parsed A                    109   109   109   110   111     109
    hydrateRoot                 714   714   712   689   724     714
    commit A                   2251  2246  2259  2221  2269    2251
    commit B                   2251  2246  2259  2221  2269    2251
    effect A                   2252  2246  2259  2221  2269    2252
    click D                    1042  1037  1050  1012  1060    1042
    clicked D                  1345  1340  1353  1315  1363    1345
    parsed C-last               109   109   109   110   111     109
    visible C-last              110   110   110   111   112     110
    commit C                   2251  2246  2259  2221  2269    2251
    effect C                   2252  2246  2259  2221  2269    2252
    visible D                   110   110   110   111   112     110
    commit D                   1041  1036  1049  1011  1059    1041
    effect D                   1041  1036  1049  1011  1059    1041
    DCL                         120   121   120   121   122     121
    runs 1,2,3,4,5: commits in order: D A B C
          final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
          rows of C in document 30, not hidden 30, #sec-C elements 1
          errors and warnings: none

=== P5-stream-no-click   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                  21    21    21    20    21      21
    srv C last                   21    21    21    20    21      21
    srv end                      41    40    41    40    41      41
    parsed A                    109   110   109   109   109     109
    hydrateRoot                 688   718   712   714   684     712
    commit A                   1912  1943  1937  1953  1909    1937
    commit B                   1912  1944  1937  1953  1909    1937
    effect A                   1912  1944  1938  1954  1909    1938
    parsed C-last               109   111   109   109   110     109
    visible C-last              110   112   110   110   111     110
    commit C                   1912  1944  1937  1953  1909    1937
    effect C                   1912  1944  1938  1954  1909    1938
    visible D                   110   112   110   110   111     110
    commit D                   1912  1944  1937  1953  1909    1937
    effect D                   1912  1944  1938  1954  1909    1938
    DCL                         120   122   120   120   121     120
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 30, not hidden 30, #sec-C elements 1
          errors and warnings: none

=== P5-stream-click-D   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                  21    21    21    21    21      21
    srv C last                   21    21    21    21    21      21
    srv end                      41    41    40    41    41      41
    parsed A                    109   108   108   108   108     108
    hydrateRoot                 713   681   738   707   721     713
    commit A                   2250  2213  2292  2245  2261    2250
    commit B                   2250  2213  2292  2245  2261    2250
    effect A                   2250  2213  2292  2245  2261    2250
    click D                    1041  1004  1083  1036  1052    1041
    clicked D                  1343  1307  1386  1339  1355    1343
    parsed C-last               110   108   108   108   109     108
    visible C-last              111   109   109   109   110     109
    commit C                   2250  2213  2292  2245  2261    2250
    effect C                   2250  2213  2293  2245  2262    2250
    visible D                   111   109   109   109   110     109
    commit D                   1040  1003  1082  1035  1051    1040
    effect D                   1040  1004  1082  1035  1051    1040
    DCL                         121   119   119   119   120     119
    runs 1,2,3,4,5: commits in order: D A B C
          final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
          rows of C in document 30, not hidden 30, #sec-C elements 1
          errors and warnings: none
```

- **Without a click:** React hydrates A, B, C and D in the order of the tree and commits all four together, about
  1230 ms after `hydrateRoot` (four renders of 300 ms each).
- **With the click on D:** D is committed first, 327 ms after `hydrateRoot`. D's click handler then runs: the button
  shows `clicks=1` (300 ms later, because D's render is slow by construction). A, B and C are committed after that.
- The order of commits is `D A B C` in 5 of 5 runs with the click and `A B C D` in 5 of 5 runs without it, in both
  modes. The medians of `ppr` and `stream` differ by at most 8 ms.

`events.js` repeats the click case once and also records each DOM event of the mouse click:

```text
playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
browser bundle: react 19.3.1, react-dom 19.3.1, development build
=== ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300
   768  hydrateRoot:root [readyState=complete A=1 B=1 C-rows=30 C-end=1 fallback-C=0 D=1 fallback-D=0]
   787  DOM event pointerdown on #btn-D
  1091  commit:D
  1091  DOM event mousedown on #btn-D
  1092  DOM event pointerup on #btn-D
  1092  DOM event mouseup on #btn-D
  1092  DOM event click on #btn-D
  1395  clicked:D (button text shows clicks=1)
  2301  commit:A
  2301  commit:B
  2301  commit:C
```

- The `pointerdown` event arrives at 787 ms. D is committed 304 ms later, and only then do `mousedown`, `pointerup`,
  `mouseup` and `click` arrive. So React hydrated D inside its handling of `pointerdown`, and it blocked the browser
  while it did that.
- The `click` event then reaches D's `onClick` handler. The click is not lost.

### Why [source]

React listens for events on the root's container from the moment `hydrateRoot` is called. For each event
(`dispatchEvent`, `EventListener:163-235`):

1. React finds out whether the event's target is inside a boundary that is not hydrated yet
   (`findInstanceBlockingEvent`).
2. For a **discrete** event, React hydrates that boundary at once, synchronously
   (`attemptSynchronousHydration`, `ReactFiberReconciler.js:486-512`), and then delivers the event to the component.
   The list of discrete events contains `pointerdown`, `mousedown`, `mouseup`, `click`, `keydown`, `input`, `change`
   and others (`ReactDOMEventReplaying.js:98-127` in `packages/react-dom-bindings/src/events/`).
3. When the boundary still cannot be hydrated, because its HTML has not arrived, React stops the event
   (`nativeEvent.stopPropagation()`, `EventListener:220-222`). React does not deliver that event later. Not run here:
   the fallbacks of the test page have nothing to click.
4. For a **continuous** event (`mouseover`, `pointerover`, `focusin`, `dragenter`), React keeps the event, raises the
   priority of that boundary's hydration, and delivers the event after the boundary is hydrated
   (`ReactDOMEventReplaying.js:228-300`, `attemptContinuousHydration`, `ReactFiberReconciler.js:534-548`).

None of this code looks at where the HTML came from.

### The same effect in the slow-C page [ran]

`P5-early-click-A-ppr` is the case `L1-V1-ppr-afterdiv` of section 1 (`hydrateRoot` runs after C has arrived), with a
mouse click on A sent right after the `hydrateRoot` call.

```text
=== P5-early-click-A-ppr   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A-early   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                2     1     1     1     1       1
    srv C first                   2     1     1     1     1       1
    srv C last                 3818  3819  3823  3822  3826    3822
    srv end                    3819  3820  3823  3823  3827    3823
    parsed A                    112   110   109   110   109     110
    hydrateRoot                3823  3833  3827  3827  3838    3827
    commit A                   3992  3992  3995  4000  4007    3995
    commit B                   4147  4144  4147  4154  4158    4147
    effect A                   3993  3992  3995  4001  4007    3995
    click A                    3994  3993  3996  4002  4008    3996
    clicked A                  3996  3995  3998  4004  4010    3998
    parsed C-last              3820  3830  3825  3824  3835    3825
    visible C-last             3846  3847  3850  3850  3853    3850
    commit C                   4147  4144  4147  4154  4158    4147
    effect C                   4148  4146  4148  4160  4164    4148
    visible D                  4147  4147  4149  4153  4154    4149
    commit D                   4154  4154  4156  4154  4158    4154
    effect D                   4155  4154  4156  4160  4164    4156
    DCL                        4090  4089  4087  4091  4092    4090
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none
    --- run1: every browser mark
         111  client.js executed
         112  parsed:A
         112  visible:A
         112  parsed:B
         112  visible:B
         113  parsed:C-first
        3820  parsed:C-last
        3821  $RC(B:1,S:1) called
        3823  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 D=0 fallback-D=1]
        3840  $RV(B:1) called
        3846  visible:C-first
        3846  visible:C-last
        3992  commit:A
        3993  effect:A
        3994  click event on #btn-A (isTrusted=true)
        3996  clicked:A (button text shows clicks=1)
        4078  parsed:D
        4079  $RC(B:0,S:0) called
        4090  DOMContentLoaded
        4090  load
        4147  commit:B
        4147  commit:C
        4147  $RV(B:0) called
        4147  visible:D
        4147  effect:B
        4148  effect:C
        4154  commit:D
        4155  effect:D
    --- run1: what the server had ready, and when (consecutive entries of one kind are shown as one line)
           0  stored static shell queued                              386785 bytes
          40  react wrote resume output (root)                           138 bytes
    --- run1: what the server wrote to the socket (consecutive pieces of C are shown as one line)
           2  everything else queued so far                             5162 bytes  (total sent 5162)
           2 to 3818  C, 39 pieces                                    385484 bytes  (total sent 390646)
        3818  everything else queued so far                             1102 bytes  (total sent 391748)
        3819  end of the response                                          0 bytes  (total sent 391748)
```

- With the click, A is committed at 3995 ms and the click has changed A at 3998 ms. B and C are committed at
  4147 ms.
- Without the click (section 1), A is committed at 4152 ms, together with B and C.
- `P5-early-click-A-stream` gives the same result for `renderToPipeableStream` output (appendix).

## 6. Where the script that starts hydration must sit

### Two conditions [ran] [source]

Sections 1 and 3 give two conditions for the call of `hydrateRoot` for one root:

1. **Not too early.** The browser must have parsed all of the root's own markup (section 3). A call before that
   point ends in a client render of the root, or of one boundary.
2. **Not too late.** For A and B to be hydrated before C has arrived, the call must happen before the browser has
   received C's bytes. A script tag that sits after C's bytes in the response runs after them.

Both conditions can hold only when C's bytes come after the root's own markup. That is the case when C is in a
boundary whose place holds a fallback (pending, or moved out by React), or when C is in another root.

### Where React puts its own script [ran] [source]

`bootstrapScriptContent`, `bootstrapScripts` and `bootstrapModules` are options of `prerender` and of
`renderToPipeableStream`. React writes the script tag right after the root's markup, in the same flush cycle, and
before the hidden segments of the boundaries (`writeCompletedRoot`, `FizzConfigDOM:4587-4623`, called at
`FizzServer:6244-6249`; the hidden segments follow at `FizzServer:6264-6281`). That position meets both conditions.

Section 2 shows the result in bytes:

- Layout 1, variant 1: the script is at byte 429 of the static shell. C's hidden segment is at bytes 474 to 385958.
- When the root's markup is complete during the partial prerender, the script is part of the **static shell**.
- When the static shell is empty (layout 2, variant 2), the resume writes the root's markup and then the script.
  The resume call in this experiment passes no bootstrap option. The script's text comes from the postponed state.

### The two positions that were measured [ran]

| Position of the script                                           | Layout 1, variant 1 (C finished, moved out)      | Layout 1, variant 2 (C from the resume) | Layout 2 (C in the root's markup) |
| ---------------------------------------------------------------- | ------------------------------------------------ | --------------------------------------- | --------------------------------- |
| `bootstrap`: React's own position, right after the root's markup | `hydrateRoot` at 111 ms, A committed at 138 ms   | 116 ms, 144 ms                          | after C's last byte               |
| `afterdiv`: after the `</div>` that closes the root's container  | `hydrateRoot` at 3829 ms, A committed at 4152 ms | 119 ms, 147 ms                          | after C's last byte               |

The two positions differ in one situation: a finished boundary that React moved out. Its hidden segment is part of
the static shell (and part of the first chunk of `renderToPipeableStream`). It sits after React's own script and
before the `</div>` of the container.

When the static shell is empty and the resume output is placed after `</html>`, neither position works: the
container is empty when `hydrateRoot` runs (section 1, `L2-V2-ppr-bootstrap` and `L2-V2-ppr-afterdiv`).

### How React on Rails Pro starts hydration during streaming on `main` [source]

This part is read from the code only. No Rails app was run for this ticket.

Background, from the beginning:

- **Streaming.** The Pro view helper `stream_react_component` renders a component with React's
  `renderToPipeableStream` in the Node renderer. The Node renderer is a separate Node.js process that React on Rails
  Pro uses for server rendering. The HTML reaches Rails in chunks. The call is in
  `packages/react-on-rails-pro/src/streamServerRenderedReactComponent.ts:194`. Its options are `identifierPrefix`
  (set to the component's DOM id, line 286) and `nonce`. It passes no `bootstrapScripts`, no `bootstrapScriptContent`
  and no `progressiveChunkSize`, so React writes no bootstrap script and uses the default limit of 12800 bytes.
- **Chunks.** One chunk is everything that React writes until it calls `flush()` on its destination. React calls
  `flush()` at the end of each flush cycle. The comment in `packages/react-on-rails-pro/src/injectRSCPayload.ts:1915-1951`
  describes this.
- **Where the chunks go in the page.** Rails renders the whole view template first. Each `stream_react_component`
  call returns the component's first chunk. Rails writes the finished template as one piece
  (`react_on_rails_pro/lib/react_on_rails_pro/concerns/stream.rb:282-284`). Later chunks of every component are
  written after it, as they arrive (`stream.rb:286` and `:474-478`). They therefore sit after the page's closing
  `</html>`. Ticket 13 found that React's inline scripts still find their targets from there.
- **Immediate hydration.** For Pro, each component is followed by an inline script that starts hydration of that one
  component as soon as the browser reaches the script. Without Pro, hydration of all components starts when the page
  has loaded.

The tags of one component, in the order in which they are written:

```text
<div id="DOM_ID">FIRST CHUNK OF THE COMPONENT'S HTML</div>
<script
  type="application/json"
  class="js-react-on-rails-component"
  id="js-react-on-rails-component-DOM_ID"
  data-component-name="..."
  data-dom-id="DOM_ID"
  data-ssr-identifier-prefix="DOM_ID"
>
  {"the":"props"}
</script>
<script>
  typeof ReactOnRails === 'object' && ReactOnRails.reactOnRailsComponentLoaded('DOM_ID');
</script>
<script id="consoleReplayLog">
  ...
</script>
```

- The `<div>` is built in `build_react_component_result_for_server_rendered_string`
  (`react_on_rails/lib/react_on_rails/helper.rb:689-713`). For a streamed component the first chunk goes through the
  same method (`react_on_rails_pro/app/helpers/react_on_rails_pro_helper.rb:2050-2057`). Later chunks get no `<div>`
  and no script tags of this kind (`:2058-2066`).
- The second tag holds the props as JSON. The third tag is the script that starts hydration. Both are built in
  `generate_component_script` (`react_on_rails/lib/react_on_rails/pro_helper.rb:7-42`). The comment at line 27 says:
  "Add immediate invocation script for Pro users to enable hydration during streaming".
- `compose_react_component_html_with_spec_and_console` (`helper.rb:791-798`) puts the pieces together. The line that
  fixes the order is `"#{rendered_output}#{added_html}"`: the `<div>` first, then the two script tags, then the
  console replay script.

**So the script that starts hydration sits after the closing `</div>` of the component.** The browser runs it only
after it has parsed the whole first chunk.

What the script does in the browser:

- `ReactOnRails.reactOnRailsComponentLoaded(domId)` calls `renderOrHydrateComponent(domId)`
  (`packages/react-on-rails-pro/src/capabilities/proLifecycle.ts:38-40`,
  `packages/react-on-rails-pro/src/ClientSideRenderer.ts:561`). That reads the props from the JSON tag, waits until
  the component is registered and its stylesheets are loaded, and calls `hydrateRoot` on the `<div>` with
  `identifierPrefix` set to the DOM id (`ClientSideRenderer.ts:370`, `:404-408`, `:426`).
- The script does nothing when the client bundle has not run yet (`typeof ReactOnRails === 'object'` is false). In
  that case the bundle starts hydration when it runs: `proClientStartup` calls
  `renderOrHydrateCompleteComponents()` (`packages/react-on-rails-pro/src/proClientStartup.ts:83-87`). That
  hydrates every component whose JSON tag already has a next sibling, which means that the tag has been parsed to its
  end (`ClientSideRenderer.ts:608-621`).
- The Pro test app loads the client bundle with `async: true`
  (`react_on_rails_pro/spec/dummy/app/views/layouts/application.html.erb:58-64`). An `async` script runs as soon as it
  has downloaded, while the HTML is still arriving.

So on `main`, hydration of one streamed component starts when both of these are true: the client bundle has run, and
the browser has parsed the component's first chunk and the JSON tag after it.

What the first chunk contains decides what "has parsed the first chunk" costs. Section 2 shows it: the first flush
cycle of `renderToPipeableStream` holds the root's markup and also the hidden segment of every finished Suspense
boundary that React moved out of the root's markup. For the test page that is 386826 of 386964 bytes. On `main` all of
that is inside the component's `<div>`, in front of the script that starts hydration. The cases named `afterdiv` in
this note model that position.

## 7. The same page with `renderToPipeableStream`

Every case was run in both modes. The tables in sections 1, 3 and 5 hold the pairs. `stream` renders the whole page
with `renderToPipeableStream` for each request. The first chunk goes inside the root's `<div>`, the rest after
`</html>`.

### What is the same [ran]

- **Which components are hydrated before C's last byte.** Every `ppr` case has the same outcome as its `stream`
  case, with one exception that is listed below.
- **The markers and the inline code.** Both outputs use `<!--$-->`, `<!--$?-->`, `<template id="B:n">`,
  `<div hidden id="S:n">` and the functions `$RC` and `$RV`. A finished boundary over the size limit is moved out
  in both (section 2).
- **What happens when `hydrateRoot` runs too early** (section 3): the same error and the same client render.
- **Click priority** (section 5): the same order of commits, with medians within 8 ms.
- **Errors:** apart from that one exception, a case has an error in one mode exactly when it has one in the other.

The browser part of React has no code for "this HTML came from a resume". `hydrateRoot` reads the markers in the
document, and the markers are the same. [source]

### What differs [ran]

- **The first byte.** In variant 1, `ppr` sends the stored static shell at 1 ms. `stream` sends its first byte at
  about 63 ms, because the server renders C's 3400 rows for every request. In `L1-V1-…-bootstrap` this moves the
  hydration of A from 138 ms (`ppr`) to 237 ms (`stream`).
- **An empty static shell.** In layout 2, variant 2, the static shell is empty and the resume writes the root's
  markup. When that output is put after `</html>`, the container stays empty and React renders the root on the
  client, with an error (5 of 5 runs). `renderToPipeableStream` has no such case in this experiment, because its
  first chunk goes inside the container. When the first chunk of the resume output is put inside the container
  too, the results equal those of `stream` (`L2-V2-ppr-inside-…`).
- **The ids of the boundaries.** When a finished boundary is moved out, the static shell plus the resume output is
  not byte-equal to the `renderToPipeableStream` output: `B:0` and `B:1` change places (section 2). Hydration is
  not affected.
- **Where C's bytes are in variant 1.** In `ppr` they are in the stored static shell. In `stream` they are in the
  first chunk. In both they come after the root's markup and after React's own script position.

## Not determined

- **Other browsers.** Only Chromium 145 (headless) was run. The results depend on how a browser hands partly
  received HTML to scripts: when an inline script runs, what the DOM holds at that moment, and when animation
  frames run. The Firefox and WebKit builds for Playwright 1.58.2 are not installed on this machine. To determine:
  install them and run `BROWSER=firefox node run.js collect . 5` and `BROWSER=webkit node run.js collect . 5`. The
  driver passes that name to Playwright. `trace.js` and `events.js` use Chromium only.
- **React's production build.** All times are from the development build, which is slower. The 150 ms to hydrate C
  and the 250 ms to render C on the client would be smaller. Whether an outcome changes was not checked. To
  determine: build `client.jsx` with `process.env.NODE_ENV` set to `"production"`, run the server with
  `NODE_ENV=production`, and collect again.
- **A real React on Rails Pro page.** Section 6 describes `main` from the code. No Rails app and no Node renderer
  ran. Not measured: where Rails cuts the response, what the first chunk of a real streamed component holds, the
  `async` client bundle (in this experiment the bundle has always run before `<body>` is parsed), and the wait for
  the component's registration and stylesheets in `ClientSideRenderer.ts`. To determine: a streamed page in the Pro
  test app with a slow, large component, measured with the same marks.
- **A real network.** Server and browser ran on one machine, without compression and without a proxy. A proxy or a
  CDN that buffers the response, and compression, change when the browser receives each byte. With full buffering
  the browser receives everything at once and no case above applies. To determine: the same run through the proxy
  and the compression that production uses.
- **Other sizes of the pieces.** The server sent C in pieces of 10000 bytes every 100 ms. Other piece sizes and
  delays were not run.
- **A click on a fallback.** The source says that a discrete event on a boundary whose content has not arrived is
  stopped and not delivered later (section 5). Not run.
- **Nested Suspense boundaries**, and a C that itself holds boundaries. Not run.
- **Stylesheets and images inside a boundary.** The rule that moves a boundary out also looks at them
  (`hasSuspenseyContent`, section 2), and React can delay showing a boundary until its stylesheets have loaded.
  Not run.
- **A root that renders the whole document** (`<html>`, `<head>`, `<body>`). The rule in section 2 treats
  boundaries that can hold those tags differently. Not run. React on Rails renders into a `<div>`.
- **React Server Components.** React on Rails Pro can send an RSC payload inside the same response. Not run.
- **The cost of moving a large hidden segment into place.** In the traces the browser needed 110 to 140 ms to lay
  out and paint C after `$RV` moved it. That number is for this machine, headless Chromium and this C.
- **Any other `progressiveChunkSize`** than the default and 1000000000.
- **Variation.** Each case ran 5 times. The 5 runs always had the same outcome. Times varied by some tens of
  milliseconds between runs (appendix).

## Appendix: the output of every case

One block per case: the 5 runs, the median, and the outcome. The cases named in the sections above are included
again, without the per-event record.

```text
=== L1-V1-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                   1     1     1     1     1       1
    srv C last                 3826  3826  3831  3826  3839    3826
    srv end                    3826  3827  3832  3826  3839    3827
    parsed A                    113   110   115   110   110     110
    hydrateRoot                 113   111   116   110   111     111
    commit A                    147   137   142   136   138     138
    commit B                    147   138   143   136   138     138
    effect A                    148   138   143   137   139     139
    click A                     211   200   206   208   209     208
    clicked A                   214   202   210   212   212     212
    parsed C-last              3833  3834  3833  3833  3846    3833
    visible C-last             3838  3838  3841  3837  3851    3838
    commit C                   4101  4104  4102  4104  4112    4104
    effect C                   4102  4105  4103  4105  4114    4105
    visible D                  3838  3838  3841  3837  3851    3838
    commit D                   4101  4104  4102  4104  4112    4104
    effect D                   4102  4105  4103  4105  4114    4105
    DCL                        3834  3834  3841  3833  3847    3834
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L1-V1-ppr-afterdiv   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                   1     1     1     1     1       1
    srv C last                 3824  3825  3823  3824  3817    3824
    srv end                    3824  3825  3824  3824  3817    3824
    parsed A                    111   113   110   110   115     111
    hydrateRoot                3836  3838  3828  3829  3818    3829
    commit A                   4143  4153  4152  4157  4132    4152
    commit B                   4143  4153  4152  4158  4132    4152
    effect A                   4143  4154  4153  4163  4133    4153
    click A                    4222  4224  4225  4244  4197    4224
    clicked A                  4224  4227  4228  4246  4199    4227
    parsed C-last              3833  3835  3825  3826  3818    3826
    visible C-last             3851  3855  3851  3852  3826    3851
    commit C                   4143  4153  4152  4158  4132    4152
    effect C                   4144  4155  4154  4164  4135    4154
    visible D                  4171  4154  4152  4154  3826    4154
    commit D                   4187  4160  4160  4158  4132    4160
    effect D                   4188  4161  4160  4164  4135    4161
    DCL                        3872  3876  3874  3870  3841    3872
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L1-V1-stream-bootstrap   ?layout=1&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte               71    78    92    96    68      78
    srv C first                  71    78    92    96    68      78
    srv C last                 3886  3890  3904  3905  3880    3890
    srv end                    3886  3891  3905  3906  3880    3891
    parsed A                    191   246   208   209   179     208
    hydrateRoot                 191   247   209   210   180     209
    commit A                    219   285   237   238   208     237
    commit B                    219   285   237   238   208     237
    effect A                    219   287   238   239   209     238
    click A                     276   349   308   306   269     306
    clicked A                   278   351   311   308   273     308
    parsed C-last              3886  3894  3908  3909  3885    3894
    visible C-last             3892  3898  3913  3913  3891    3898
    commit C                   4180  4171  4284  4176  4210    4180
    effect C                   4183  4172  4286  4177  4212    4183
    visible D                  3892  3898  3913  3913  3891    3898
    commit D                   4180  4171  4284  4176  4210    4180
    effect D                   4183  4172  4286  4177  4212    4183
    DCL                        3892  3894  3909  3909  3886    3894
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L1-V1-stream-afterdiv   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte               65    66    65    74    75      66
    srv C first                  65    67    65    74    75      67
    srv C last                 3877  3878  3874  3884  3887    3878
    srv end                    3877  3878  3874  3884  3887    3878
    parsed A                    178   187   176   198   209     187
    hydrateRoot                3880  3879  3876  3888  3891    3880
    commit A                   4239  4176  4241  4189  4189    4189
    commit B                   4240  4177  4242  4189  4189    4189
    effect A                   4241  4177  4242  4189  4190    4190
    click A                    4317  4242  4318  4259  4260    4260
    clicked A                  4320  4245  4320  4261  4263    4263
    parsed C-last              3878  3878  3874  3887  3890    3878
    visible C-last             3890  3887  3888  3894  3898    3890
    commit C                   4240  4177  4242  4189  4189    4189
    effect C                   4243  4179  4244  4191  4192    4192
    visible D                  3890  3887  3888  3894  3898    3890
    commit D                   4240  4177  4242  4189  4190    4190
    effect D                   4243  4179  4244  4191  4192    4192
    DCL                        3907  3900  3909  3891  3894    3900
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L1-V2-ppr-bootstrap   ?layout=1&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                0     0     0     1     0       0
    srv C first                  77    76    85   163    69      77
    srv C last                 3988  3987  4013  4086  3981    3988
    srv end                    3988  3987  4013  4086  3981    3988
    parsed A                    116   112   115   284   137     116
    hydrateRoot                 116   113   116   285   138     116
    commit A                    144   139   144   333   163     144
    commit B                    144   139   144   334   163     144
    effect A                    144   140   144   335   164     144
    click A                     212   213   205   432   222     213
    clicked A                   216   216   207   440   225     216
    parsed C-last              3989  3988  4026  4087  3982    3989
    visible C-last             3994  3995  4036  4092  3987    3995
    commit C                   4288  4298  4481  4376  4270    4298
    effect C                   4290  4301  4483  4378  4272    4301
    visible D                  3994  3995  4036  4092  3987    3995
    commit D                   4288  4299  4481  4376  4270    4299
    effect D                   4290  4301  4483  4378  4273    4301
    DCL                        3995  3996  4027  4092  3987    3996
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L1-V2-ppr-afterdiv   ?layout=1&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                0     0     0     0     0       0
    srv C first                  71   102   181    69    76      76
    srv C last                 3979  4023  4121  3979  3988    3988
    srv end                    3979  4023  4124  3980  3988    3988
    parsed A                    136   119   493   111   117     119
    hydrateRoot                 136   119   494   112   118     119
    commit A                    162   147   554   140   145     147
    commit B                    163   147   554   140   145     147
    effect A                    163   148   556   141   146     148
    click A                     236   218   644   210   210     218
    clicked A                   239   220   655   213   213     220
    parsed C-last              3979  4028  4130  3980  3991    3991
    visible C-last             3985  4043  4136  3985  3995    3995
    commit C                   4265  4655  4499  4252  4264    4265
    effect C                   4268  4660  4501  4254  4265    4268
    visible D                  3985  4043  4136  3985  3995    3995
    commit D                   4266  4655  4499  4252  4264    4266
    effect D                   4268  4660  4501  4254  4265    4268
    DCL                        3985  4030  4131  3985  3992    3992
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L1-V2-stream-bootstrap   ?layout=1&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                  84    95    69    68    78      78
    srv C last                 4015  4025  3998  3995  4000    4000
    srv end                    4015  4026  3998  3996  4000    4000
    parsed A                    121   116   110   109   115     115
    hydrateRoot                 121   117   111   110   116     116
    commit A                    148   144   137   137   143     143
    commit B                    148   144   137   137   143     143
    effect A                    148   145   137   137   143     143
    click A                     207   199   208   205   207     207
    clicked A                   210   202   211   208   212     210
    parsed C-last              4016  4027  4005  3997  4001    4005
    visible C-last             4024  4042  4009  4005  4009    4009
    commit C                   4292  4343  4273  4274  4279    4279
    effect C                   4294  4345  4275  4275  4281    4281
    visible D                  4024  4042  4009  4005  4009    4009
    commit D                   4292  4343  4274  4274  4280    4280
    effect D                   4294  4345  4275  4275  4281    4281
    DCL                        4024  4044  4006  4005  4009    4009
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L1-V2-stream-afterdiv   ?layout=1&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                  69    95    69    77    71      71
    srv C last                 3988  4021  3988  4008  4004    4004
    srv end                    3989  4022  3988  4008  4004    4004
    parsed A                    116   123   114   119   111     116
    hydrateRoot                 117   123   114   120   112     117
    commit A                    143   150   141   146   139     143
    commit B                    143   150   141   147   139     143
    effect A                    144   150   141   147   139     144
    click A                     215   224   200   204   203     204
    clicked A                   218   230   203   206   206     206
    parsed C-last              3990  4023  3991  4009  4006    4006
    visible C-last             3998  4030  3995  4016  4013    4013
    commit C                   4278  4295  4271  4281  4276    4278
    effect C                   4280  4296  4272  4282  4278    4280
    visible D                  3998  4030  3995  4016  4013    4013
    commit D                   4278  4295  4271  4281  4276    4278
    effect D                   4280  4296  4273  4282  4278    4280
    DCL                        3998  4031  3992  4016  4014    4014
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L2-V1-ppr-bootstrap   ?layout=2&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                   1     1     1     1     1       1
    srv C last                 3813  3826  3825  3821  3824    3824
    srv end                    3813  3826  3825  3821  3824    3824
    parsed A                    112   111   114   110   110     111
    hydrateRoot                3814  3831  3826  3822  3829    3826
    commit A                   3982  4025  3988  3985  4012    3988
    commit B                   3982  4025  3988  3985  4012    3988
    effect A                   3986  4034  3992  3989  4021    3992
    click A                    4044  4086  4055  4047  4076    4055
    clicked A                  4046  4088  4059  4050  4079    4059
    parsed C-last              3814  3828  3826  3822  3826    3826
    visible C-last             3814  3828  3826  3822  3826    3826
    commit C                   3982  4025  3988  3985  4012    3988
    effect C                   3987  4035  3993  3990  4022    3993
    visible D                  3820  4148  3832  3828  4146    3832
    commit D                   3991  4156  3995  3992  4155    3995
    effect D                   3991  4156  3996  3993  4155    3996
    DCL                        3983  4026  3989  3985  4013    3989
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L2-V1-ppr-afterdiv   ?layout=2&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                   1     1     1     1     1       1
    srv C last                 3817  3813  3829  3824  3820    3820
    srv end                    3818  3814  3829  3824  3820    3820
    parsed A                    110   113   112   111   115     112
    hydrateRoot                3825  3818  3831  3826  3824    3825
    commit A                   3986  3998  3990  3990  3994    3990
    commit B                   3986  3998  3990  3990  3994    3990
    effect A                   3987  4007  3994  3994  3995    3994
    click A                    4045  4066  4050  4048  4050    4050
    clicked A                  4048  4069  4053  4050  4053    4053
    parsed C-last              3824  3816  3830  3825  3823    3824
    visible C-last             3824  3816  3830  3825  3823    3824
    commit C                   3986  3998  3990  3990  3994    3990
    effect C                   3988  4008  3995  3995  3996    3995
    visible D                  3835  4132  3834  3833  3834    3834
    commit D                   3991  4142  3998  3997  3999    3998
    effect D                   3992  4142  3998  3998  4000    3998
    DCL                        3829  3999  3991  3991  3827    3991
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L2-V1-stream-bootstrap   ?layout=2&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte               62    71    57    64    64      64
    srv C first                  62    71    58    64    64      64
    srv C last                 3886  3885  3869  3875  3872    3875
    srv end                    3887  3885  3869  3875  3872    3875
    parsed A                    172   183   176   181   197     181
    hydrateRoot                3893  3887  3871  3879  3874    3879
    commit A                   4070  4053  4041  4046  4062    4053
    commit B                   4070  4053  4041  4046  4062    4053
    effect A                   4079  4058  4045  4047  4066    4058
    click A                    4134  4124  4109  4103  4129    4124
    clicked A                  4136  4127  4111  4106  4132    4127
    parsed C-last              3889  3886  3870  3879  3873    3879
    visible C-last             3889  3886  3870  3879  3873    3879
    commit C                   4070  4054  4041  4046  4063    4054
    effect C                   4080  4059  4046  4048  4068    4059
    visible D                  4211  3893  3877  3891  3882    3891
    commit D                   4229  4062  4049  4051  4070    4062
    effect D                   4230  4062  4050  4051  4071    4062
    DCL                        4071  4054  4042  3883  4063    4054
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L2-V1-stream-afterdiv   ?layout=2&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte               61    57    58    64    78      61
    srv C first                  61    57    58    64    78      61
    srv C last                 3873  3867  3869  3876  3890    3873
    srv end                    3873  3867  3869  3876  3890    3873
    parsed A                    177   169   174   189   202     177
    hydrateRoot                3875  3873  3871  3878  3892    3875
    commit A                   4039  4051  4039  4136  4052    4051
    commit B                   4039  4051  4039  4136  4053    4051
    effect A                   4043  4052  4043  4141  4056    4052
    click A                    4098  4113  4097  4199  4118    4113
    clicked A                  4100  4116  4100  4201  4121    4116
    parsed C-last              3874  3871  3870  3877  3891    3874
    visible C-last             3874  3871  3870  3877  3891    3874
    commit C                   4039  4051  4039  4136  4053    4051
    effect C                   4044  4053  4044  4142  4058    4053
    visible D                  3881  3887  3877  3888  3898    3887
    commit D                   4046  4056  4047  4144  4060    4056
    effect D                   4047  4056  4047  4145  4061    4056
    DCL                        4039  3878  4040  4137  4053    4040
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L2-V2-ppr-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                0     0     0     0     0       0
    srv C first                  71    71    72    89    72      72
    srv C last                 3985  3978  3982  4000  3984    3984
    srv end                    3985  3978  3982  4000  3984    3984
    parsed A                    116   110   117   134   130     117
    hydrateRoot                3989  3979  3983  4001  3985    3985
    commit A                   4155  4130  4134  4157  4161    4155
    commit B                   4156  4130  4134  4157  4161    4156
    effect A                   4323  4306  4303  4336  4333    4323
    click A                    4394  4371  4358  4403  4391    4391
    clicked A                  4397  4374  4360  4406  4394    4394
    parsed C-last              3988  3978  3982  4000  3984    3984
    visible C-last             3988  3978  3982  4000  3985    3985
    commit C                   4156  4130  4134  4157  4161    4156
    effect C                   4324  4307  4304  4337  4335    4324
    visible D                  3998  3985  3989  4008  3992    3992
    commit D                   4156  4130  4134  4157  4161    4156
    effect D                   4324  4308  4305  4337  4336    4324
    DCL                        3993  4302  4298  4332  4328    4302
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 6800, not hidden 6800, #sec-C elements 2
          errors and warnings:
            - onRecoverableError:root: Hydration failed because the server rendered HTML didn't match the client. As a result this tree will be regenerated on the client. This can happ […]

=== L2-V2-ppr-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                0     0     0     0     0       0
    srv C first                  84   160    85    79    74      84
    srv C last                 4000  4089  3995  3992  3987    3995
    srv end                    4003  4089  3995  3992  3987    3995
    parsed A                    140   284   151   119   121     140
    hydrateRoot                 137   278   148   116   118     137
    commit A                    306   584   304   270   267     304
    commit B                    306   584   304   270   267     304
    effect A                    437   835   429   402   395     429
    click A                     512  1015   500   481   465     500
    clicked A                   514  1019   502   485   467     502
    parsed C-last               306   585   304   271   268     304
    visible C-last              306   585   304   271   268     304
    commit C                    306   584   304   270   267     304
    effect C                    438   838   431   404   396     431
    visible D                   306   585   304   271   268     304
    commit D                    306   584   304   270   267     304
    effect D                    438   838   432   405   397     432
    DCL                        4072  4114  4014  4013  4007    4014
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 6800, not hidden 6800, #sec-C elements 2
          errors and warnings:
            - onRecoverableError:root: Hydration failed because the server rendered HTML didn't match the client. As a result this tree will be regenerated on the client. This can happ […]

=== L2-V2-stream-bootstrap   ?layout=2&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte              164    87    71    72    75      75
    srv C first                 165    87    71    72    75      75
    srv C last                 4004  3900  3884  3893  3897    3897
    srv end                    4010  3900  3884  3894  3897    3897
    parsed A                    411   215   188   189   184     189
    hydrateRoot                4007  3902  3885  3909  3901    3902
    commit A                   4440  4085  4060  4087  4083    4085
    commit B                   4440  4085  4060  4087  4083    4085
    effect A                   4487  4089  4064  4096  4091    4091
    click A                    4664  4155  4113  4146  4144    4146
    clicked A                  4672  4157  4116  4148  4146    4148
    parsed C-last              4006  3901  3884  3906  3899    3901
    visible C-last             4006  3901  3884  3906  3899    3901
    commit C                   4440  4085  4060  4088  4083    4085
    effect C                   4495  4090  4065  4098  4093    4093
    visible D                  4496  3910  3893  4218  4218    4218
    commit D                   4571  4093  4067  4234  4233    4233
    effect D                   4586  4094  4068  4235  4234    4234
    DCL                        4442  4086  4061  4089  4084    4086
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L2-V2-stream-afterdiv   ?layout=2&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte              102    85    85    86    94      86
    srv C first                 102    86    85    86    94      86
    srv C last                 3928  3911  3905  3904  3920    3911
    srv end                    3928  3912  3906  3904  3920    3912
    parsed A                    217   198   199   198   204     199
    hydrateRoot                3929  3916  3910  3909  3926    3916
    commit A                   4091  4093  4090  4091  4112    4091
    commit B                   4091  4093  4090  4091  4112    4091
    effect A                   4095  4101  4099  4100  4121    4100
    click A                    4175  4166  4157  4158  4172    4166
    clicked A                  4177  4168  4160  4161  4175    4168
    parsed C-last              3928  3913  3908  3906  3922    3913
    visible C-last             3928  3913  3908  3906  3922    3913
    commit C                   4091  4093  4090  4091  4112    4091
    effect C                   4096  4103  4100  4101  4122    4101
    visible D                  3935  4232  4228  4226  4239    4228
    commit D                   4098  4240  4236  4237  4247    4237
    effect D                   4099  4241  4237  4238  4248    4238
    DCL                        4092  4094  4091  4092  4113    4092
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L2-V2-ppr-inside-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap&resumeFirst=inside   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte              102    94    80    88    83      88
    srv C first                 102    94    80    88    83      88
    srv C last                 3930  3911  3898  3910  3905    3910
    srv end                    3931  3911  3899  3910  3905    3910
    parsed A                    218   212   191   197   196     197
    hydrateRoot                3935  3915  3902  3914  3906    3914
    commit A                   4124  4097  4086  4099  4066    4097
    commit B                   4124  4097  4086  4099  4066    4097
    effect A                   4133  4106  4095  4108  4070    4106
    click A                    4201  4157  4152  4171  4127    4157
    clicked A                  4204  4159  4154  4173  4130    4159
    parsed C-last              3933  3913  3900  3912  3906    3912
    visible C-last             3933  3913  3900  3912  3906    3912
    commit C                   4124  4097  4086  4099  4066    4097
    effect C                   4134  4107  4097  4109  4071    4107
    visible D                  4253  4232  4220  4230  3912    4230
    commit D                   4267  4248  4228  4240  4073    4240
    effect D                   4267  4249  4229  4241  4073    4241
    DCL                        4125  4098  4087  4100  4067    4098
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L2-V2-ppr-inside-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv&resumeFirst=inside   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte               76    75    77    90    71      76
    srv C first                  77    75    77    90    71      77
    srv C last                 3892  3898  3903  3913  3892    3898
    srv end                    3892  3898  3903  3913  3893    3898
    parsed A                    187   185   189   200   184     187
    hydrateRoot                3904  3902  3906  3918  3896    3904
    commit A                   4069  4071  4092  4079  4079    4079
    commit B                   4070  4071  4092  4079  4079    4079
    effect A                   4078  4075  4096  4080  4088    4080
    click A                    4142  4127  4160  4135  4142    4142
    clicked A                  4144  4130  4163  4137  4144    4144
    parsed C-last              3902  3900  3904  3917  3894    3902
    visible C-last             3902  3900  3904  3917  3894    3902
    commit C                   4070  4071  4092  4079  4079    4079
    effect C                   4079  4076  4097  4081  4089    4081
    visible D                  4213  3910  3923  3930  4214    3930
    commit D                   4223  4079  4099  4084  4224    4099
    effect D                   4224  4080  4100  4084  4224    4100
    DCL                        4071  4072  4093  3923  4080    4072
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L3-V1-ppr-afterdiv   ?layout=3&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     2       1
    srv C first                   1     2     1     1     2       1
    srv C last                 3824  3832  3823  3818  3825    3824
    srv end                    3824  3833  3824  3818  3826    3824
    parsed A                    111   124   110   114   112     112
    hydrateRoot                 111   125   110   115   112     112
    commit A                    144   156   143   147   145     145
    commit B                    146   159   145   149   148     148
    effect A                    145   158   145   149   147     147
    click A                     201   230   200   207   203     203
    clicked A                   204   234   203   212   206     206
    parsed C-last              3826  3834  3826  3828  3829    3828
    visible C-last             3826  3834  3826  3828  3829    3828
    commit C                   3996  4005  3998  3987  3977    3996
    effect C                   4001  4009  4003  3988  3978    4001
    visible D                  3861  3871  3859  3856  3841    3859
    commit D                   4004  4012  4006  3991  3981    4004
    effect D                   4004  4013  4007  3992  3981    4004
    DCL                        3997  4006  3999  3836  3831    3997
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L3-V1-stream-afterdiv   ?layout=3&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte               62    61    58    64    70      62
    srv C first                  62    61    58    64    70      62
    srv C last                 3882  3882  3885  3876  3879    3882
    srv end                    3882  3882  3885  3876  3879    3882
    parsed A                    172   173   168   179   194     173
    hydrateRoot                 172   174   168   179   195     174
    commit A                    204   209   199   212   227     209
    commit B                    206   211   201   214   230     211
    effect A                    206   211   201   214   229     211
    click A                     275   263   262   275   299     275
    clicked A                   282   265   265   278   304     278
    parsed C-last              3884  3892  3887  3879  3879    3884
    visible C-last             3884  3892  3887  3879  3879    3884
    commit C                   4049  4056  4062  4034  4028    4049
    effect C                   4053  4058  4066  4036  4032    4053
    visible D                  3920  3923  3921  3892  3893    3920
    commit D                   4056  4061  4069  4039  4036    4056
    effect D                   4057  4061  4070  4040  4036    4057
    DCL                        4050  3899  4062  3882  4029    4029
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L3-V2-ppr-afterdiv   ?layout=3&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                0     0     0     0     0       0
    srv C first                  84    89    74    90    78      84
    srv C last                 3994  3999  3986  4004  3989    3994
    srv end                    3995  3999  3986  4004  3990    3995
    parsed A                    152   109   121   110   133     121
    hydrateRoot                 152   109   121   110   133     121
    commit A                    176   133   146   134   156     146
    commit B                    179   135   148   136   158     148
    effect A                    178   134   147   136   158     147
    click A                     245   201   203   199   221     203
    clicked A                   247   204   205   202   224     205
    parsed C-last              3995  4002  3987  4005  3990    3995
    visible C-last             4000  4006  3992  4010  3995    4000
    commit C                   4265  4307  4269  4284  4278    4278
    effect C                   4267  4308  4271  4285  4279    4279
    visible D                  4000  4006  3992  4010  3996    4000
    commit D                   4268  4309  4271  4286  4280    4280
    effect D                   4268  4309  4271  4286  4280    4280
    DCL                        4000  4003  3992  4011  3996    4000
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== L3-V2-stream-afterdiv   ?layout=3&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                  91    84    88    72    71      84
    srv C last                 4002  3994  3998  3992  3993    3994
    srv end                    4003  3994  3998  3992  3993    3994
    parsed A                    126   115   131   110   110     115
    hydrateRoot                 126   115   131   110   110     115
    commit A                    151   138   156   134   134     138
    commit B                    153   140   158   136   136     140
    effect A                    152   140   157   135   135     140
    click A                     218   196   223   190   189     196
    clicked A                   221   199   225   192   192     199
    parsed C-last              4003  3995  3999  3993  3994    3995
    visible C-last             4008  4000  4004  4001  4002    4002
    commit C                   4274  4287  4273  4277  4268    4274
    effect C                   4275  4288  4274  4279  4270    4275
    visible D                  4008  4000  4004  4001  4002    4002
    commit D                   4275  4289  4275  4279  4270    4275
    effect D                   4276  4289  4275  4280  4271    4276
    DCL                        4009  4000  4004  4001  4003    4003
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== P3-outside-ppr-early   ?layout=2&variant=1&mode=ppr&start=early   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                   1     1     1     1     1       1
    srv C last                 3825  3819  3827  3823  3825    3825
    srv end                    3825  3820  3828  3824  3825    3825
    parsed A                    109   109   111   115   111     111
    hydrateRoot                 307   308   307   304   306     307
    commit A                    557   559   568   532   569     559
    commit B                    557   559   569   532   569     559
    effect A                    681   686   697   656   697     686
    click A                     743   746   750   716   747     746
    clicked A                   745   749   753   719   749     749
    parsed C-last               557   560   569   532   569     560
    visible C-last              557   560   569   532   569     560
    commit C                    557   559   569   532   569     559
    effect C                    683   688   699   657   699     688
    visible D                   557   560   569   532   569     560
    commit D                    557   559   569   532   569     559
    effect D                    683   689   699   658   699     689
    DCL                        3848  3831  3835  3851  3833    3835
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - onRecoverableError:root: Hydration failed because the server rendered text didn't match the client. As a result this tree will be regenerated on the client. This can happ […]

=== P3-outside-stream-early   ?layout=2&variant=1&mode=stream&start=early   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte               64    66    60    61    61      61
    srv C first                  64    66    60    61    61      61
    srv C last                 3886  3882  3879  3884  3892    3884
    srv end                    3886  3883  3879  3884  3892    3884
    parsed A                    175   177   173   174   169     174
    hydrateRoot                 369   373   367   367   368     368
    commit A                    644   625   621   620   633     625
    commit B                    644   626   621   620   634     626
    effect A                    768   750   749   744   758     750
    click A                     833   814   805   804   818     814
    clicked A                   836   816   808   806   820     816
    parsed C-last               644   626   621   620   634     626
    visible C-last              644   626   621   620   634     626
    commit C                    644   626   621   620   634     626
    effect C                    770   752   751   746   760     752
    visible D                   644   626   621   620   634     626
    commit D                    644   626   621   620   634     626
    effect D                    771   752   751   746   760     752
    DCL                        3893  3891  3889  3892  3900    3892
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - onRecoverableError:root: Hydration failed because the server rendered text didn't match the client. As a result this tree will be regenerated on the client. This can happ […]

=== P3-inline-boundary-ppr-early   ?layout=1&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                   1     1     1     1     1       1
    srv C last                 3829  3831  3827  3833  3834    3831
    srv end                    3829  3831  3827  3833  3834    3831
    parsed A                    113   114   110   113   112     113
    hydrateRoot                 306   308   307   308   308     308
    commit A                    476   490   477   515   473     477
    commit B                    476   490   478   515   473     478
    effect A                    607   618   607   646   600     607
    click A                     666   680   661   710   660     666
    clicked A                   668   683   663   713   663     668
    parsed C-last               477   490   478   516   473     478
    visible C-last              477   490   478   516   473     478
    commit C                    476   490   478   515   473     478
    effect C                    608   619   608   647   602     608
    visible D                   477   490   478   516   473     478
    commit D                    476   490   478   515   473     478
    effect D                    609   619   609   647   602     609
    DCL                        3833  3842  3841  3837  3847    3841
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - onRecoverableError:root: Hydration failed because the server rendered HTML didn't match the client. As a result this tree will be regenerated on the client. This can happ […]

=== P3-inline-boundary-stream-early   ?layout=1&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte               66    63    59    60    66      63
    srv C first                  66    63    60    60    66      63
    srv C last                 3892  3890  3885  3888  3894    3890
    srv end                    3892  3890  3885  3889  3894    3890
    parsed A                    174   177   168   169   174     174
    hydrateRoot                 372   371   365   365   374     371
    commit A                    547   540   553   551   552     551
    commit B                    547   540   553   551   552     551
    effect A                    674   666   678   675   682     675
    click A                     737   718   736   740   746     737
    clicked A                   740   720   739   743   748     740
    parsed C-last               547   540   553   551   552     551
    visible C-last              547   540   553   551   552     551
    commit C                    547   540   553   551   552     551
    effect C                    676   667   679   677   683     677
    visible D                   547   540   553   551   552     551
    commit D                    547   540   553   551   552     551
    effect D                    676   667   680   677   683     677
    DCL                        3906  3900  3898  3897  3898    3898
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - onRecoverableError:root: Hydration failed because the server rendered HTML didn't match the client. As a result this tree will be regenerated on the client. This can happ […]

=== P3-inline-boundary-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap&pcs=1000000000   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                   1     1     1     1     1       1
    srv C last                 3822  3824  3817  3822  3825    3822
    srv end                    3822  3824  3817  3823  3825    3823
    parsed A                    110   115   113   110   110     110
    hydrateRoot                3824  3828  3821  3827  3830    3827
    commit A                   4003  4031  4029  4029  4032    4029
    commit B                   4004  4031  4029  4029  4032    4029
    effect A                   4004  4031  4030  4029  4033    4030
    click A                    4058  4096  4094  4095  4087    4094
    clicked A                  4060  4099  4097  4098  4089    4097
    parsed C-last              3823  3826  3819  3824  3827    3824
    visible C-last             3823  3826  3819  3824  3827    3824
    commit C                   4004  4031  4029  4029  4032    4029
    effect C                   4005  4032  4031  4030  4034    4031
    visible D                  3830  4146  4137  4143  4147    4143
    commit D                   4004  4162  4166  4161  4160    4161
    effect D                   4005  4162  4167  4161  4160    4161
    DCL                        3854  3880  3873  3875  3880    3875
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== P3-outlined-ppr-early   ?layout=1&variant=1&mode=ppr&start=early   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     2     1     1       1
    srv C first                   1     1     2     1     1       1
    srv C last                 3829  3828  3826  3828  3832    3828
    srv end                    3830  3829  3826  3829  3832    3829
    parsed A                    111   115   111   110   111     111
    hydrateRoot                 308   305   305   307   305     305
    commit A                    354   351   326   352   326     351
    commit B                    354   351   326   353   326     351
    effect A                    354   351   327   353   327     351
    click A                     418   410   390   405   389     405
    clicked A                   421   413   393   408   392     408
    parsed C-last              3831  3838  3828  3830  3833    3831
    visible C-last             3847  3849  3836  3838  3839    3839
    commit C                   4131  4125  4104  4110  4097    4110
    effect C                   4132  4126  4105  4112  4098    4112
    visible D                  3847  3849  3836  3838  3839    3839
    commit D                   4131  4125  4104  4110  4097    4110
    effect D                   4132  4126  4105  4112  4098    4112
    DCL                        3848  3840  3837  3839  3839    3839
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== P3-inline-boundary-last-ppr-early   ?layout=4&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                   1     1     1     1     1       1
    srv C last                 3821  3822  3824  3826  3828    3824
    srv end                    3822  3822  3824  3826  3828    3824
    parsed A                    122   114   113   112   112     113
    hydrateRoot                 308   306   308   306   308     308
    commit A                    590   587   588   581   584     587
    commit B                    590   587   588   582   584     587
    effect A                    591   588   589   582   585     588
    click A                     768   767   773   758   762     767
    clicked A                   770   769   775   760   764     769
    parsed C-last               590   587   589   582   584     587
    visible C-last              590   587   589   582   584     587
    commit C                    590   587   588   582   584     587
    effect C                    593   589   591   584   587     589
    visible D                  3825  3835  3838  3829  3832    3832
    commit D                   3855  3848  3851  3850  3852    3851
    effect D                   3855  3848  3851  3850  3852    3851
    DCL                        3851  3829  3833  3847  3849    3847
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - onRecoverableError:root: Hydration failed because the server rendered text didn't match the client. As a result this tree will be regenerated on the client. This can happ […]

=== P3-inline-boundary-last-stream-early   ?layout=4&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte               62    65    74    70    66      66
    srv C first                  62    65    74    70    66      66
    srv C last                 3889  3890  3899  3905  3893    3893
    srv end                    3889  3890  3899  3905  3893    3893
    parsed A                    173   177   184   179   176     177
    hydrateRoot                 370   372   380   379   372     372
    commit A                    652   657   659   657   650     657
    commit B                    653   657   660   657   650     657
    effect A                    653   658   660   658   651     658
    click A                     838   843   847   838   842     842
    clicked A                   840   846   850   840   847     846
    parsed C-last               653   657   660   658   651     657
    visible C-last              653   657   660   658   651     657
    commit C                    653   657   660   657   650     657
    effect C                    655   659   662   660   653     659
    visible D                  3902  3892  3912  3908  3905    3905
    commit D                   3915  3914  3925  3951  3923    3923
    effect D                   3915  3914  3925  3951  3924    3924
    DCL                        3896  3910  3907  3946  3898    3907
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - onRecoverableError:root: Hydration failed because the server rendered text didn't match the client. As a result this tree will be regenerated on the client. This can happ […]

=== P3-root-C-early   ?layout=3&variant=1&mode=ppr&start=early   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                2     1     2     1     2       2
    srv C first                   2     1     2     2     2       2
    srv C last                 3830  3827  3830  3827  3827    3827
    srv end                    3830  3828  3831  3827  3827    3828
    parsed A                    112   111   111   111   111     111
    hydrateRoot                 308   308   309   309   310     309
    commit A                    353   354   348   355   355     354
    commit B                    355   356   350   357   357     356
    effect A                    354   355   349   356   356     355
    click A                     749   745   746   748   760     748
    clicked A                   752   747   748   750   762     750
    parsed C-last               579   568   569   563   581     569
    visible C-last              579   568   569   563   581     569
    commit C                    579   568   569   563   581     569
    effect C                    717   708   708   704   719     708
    visible D                  3834  3840  3840  3831  3831    3834
    DCL                        3853  3835  3835  3855  3850    3850
    runs 1,2,3,4,5: commits in order: A B C
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - onRecoverableError:root-C: Hydration failed because the server rendered text didn't match the client. As a result this tree will be regenerated on the client. This can ha […]

=== P4-resume-output-missing   ?layout=1&variant=2&mode=ppr&start=bootstrap&drop=1   click=A   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                0     0     0     0     0       0
    srv end                       0     0     0     0     0       0
    parsed A                    109   107   109   112   109     109
    hydrateRoot                 109   108   109   113   109     109
    commit A                    270   265   278   272   267     270
    commit B                    270   265   278   272   267     270
    effect A                    396   390   404   398   392     396
    click A                     460   447   453   464   445     453
    clicked A                   462   449   456   466   447     456
    parsed C-last               270   265   278   272   267     270
    visible C-last              270   265   278   272   267     270
    commit C                    270   265   278   272   267     270
    effect C                    398   392   406   400   393     398
    visible D                   270   265   278   272   267     270
    commit D                    270   265   278   272   267     270
    effect D                    398   392   406   401   394     398
    DCL                         131   129   132   135   131     131
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server rendering. Switched to client rendering.
            - onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server rendering. Switched to client rendering.

=== P5-early-click-A-ppr   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A-early   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                2     1     1     1     1       1
    srv C first                   2     1     1     1     1       1
    srv C last                 3818  3819  3823  3822  3826    3822
    srv end                    3819  3820  3823  3823  3827    3823
    parsed A                    112   110   109   110   109     110
    hydrateRoot                3823  3833  3827  3827  3838    3827
    commit A                   3992  3992  3995  4000  4007    3995
    commit B                   4147  4144  4147  4154  4158    4147
    effect A                   3993  3992  3995  4001  4007    3995
    click A                    3994  3993  3996  4002  4008    3996
    clicked A                  3996  3995  3998  4004  4010    3998
    parsed C-last              3820  3830  3825  3824  3835    3825
    visible C-last             3846  3847  3850  3850  3853    3850
    commit C                   4147  4144  4147  4154  4158    4147
    effect C                   4148  4146  4148  4160  4164    4148
    visible D                  4147  4147  4149  4153  4154    4149
    commit D                   4154  4154  4156  4154  4158    4154
    effect D                   4155  4154  4156  4160  4164    4156
    DCL                        4090  4089  4087  4091  4092    4090
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== P5-early-click-A-stream   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A-early   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte               66    61    61    65    63      63
    srv C first                  66    61    61    65    63      63
    srv C last                 3888  3882  3878  3889  3887    3887
    srv end                    3888  3882  3878  3890  3888    3888
    parsed A                    177   170   176   173   175     175
    hydrateRoot                3892  3895  3882  3894  3900    3894
    commit A                   4063  4059  4055  4066  4060    4060
    commit B                   4213  4211  4210  4227  4226    4213
    effect A                   4063  4060  4055  4067  4061    4061
    click A                    4064  4061  4056  4067  4061    4061
    clicked A                  4066  4063  4059  4070  4064    4064
    parsed C-last              3890  3892  3880  3891  3897    3891
    visible C-last             3915  3910  3904  3917  3915    3915
    commit C                   4213  4211  4210  4227  4226    4213
    effect C                   4214  4213  4216  4228  4228    4216
    visible D                  4213  4212  4205  4216  4214    4213
    commit D                   4221  4219  4210  4227  4226    4221
    effect D                   4221  4219  4216  4228  4228    4221
    DCL                        4153  4155  4148  4159  4147    4153
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings: none

=== P5-ppr-no-click   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                0     0     0     0     0       0
    srv C first                  21    22    21    21    22      21
    srv C last                   21    22    21    21    22      21
    srv end                      41    40    40    41    41      41
    parsed A                    108   111   109   108   117     109
    hydrateRoot                 726   719   716   686   715     716
    commit A                   1972  1945  1958  1910  1944    1945
    commit B                   1972  1945  1958  1911  1944    1945
    effect A                   1972  1945  1958  1911  1945    1945
    parsed C-last               109   111   109   109   117     109
    visible C-last              110   112   110   110   118     110
    commit C                   1972  1945  1958  1911  1944    1945
    effect C                   1973  1945  1958  1911  1945    1945
    visible D                   110   112   110   110   118     110
    commit D                   1972  1945  1958  1911  1944    1945
    effect D                   1973  1945  1958  1911  1945    1945
    DCL                         120   121   120   120   128     120
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 30, not hidden 30, #sec-C elements 1
          errors and warnings: none

=== P5-ppr-click-D   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                0     0     0     0     0       0
    srv C first                  22    21    21    20    21      21
    srv C last                   22    21    21    20    21      21
    srv end                      41    40    41    41    40      41
    parsed A                    109   109   109   110   111     109
    hydrateRoot                 714   714   712   689   724     714
    commit A                   2251  2246  2259  2221  2269    2251
    commit B                   2251  2246  2259  2221  2269    2251
    effect A                   2252  2246  2259  2221  2269    2252
    click D                    1042  1037  1050  1012  1060    1042
    clicked D                  1345  1340  1353  1315  1363    1345
    parsed C-last               109   109   109   110   111     109
    visible C-last              110   110   110   111   112     110
    commit C                   2251  2246  2259  2221  2269    2251
    effect C                   2252  2246  2259  2221  2269    2252
    visible D                   110   110   110   111   112     110
    commit D                   1041  1036  1049  1011  1059    1041
    effect D                   1041  1036  1049  1011  1059    1041
    DCL                         120   121   120   121   122     121
    runs 1,2,3,4,5: commits in order: D A B C
          final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
          rows of C in document 30, not hidden 30, #sec-C elements 1
          errors and warnings: none

=== P5-stream-no-click   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                  21    21    21    20    21      21
    srv C last                   21    21    21    20    21      21
    srv end                      41    40    41    40    41      41
    parsed A                    109   110   109   109   109     109
    hydrateRoot                 688   718   712   714   684     712
    commit A                   1912  1943  1937  1953  1909    1937
    commit B                   1912  1944  1937  1953  1909    1937
    effect A                   1912  1944  1938  1954  1909    1938
    parsed C-last               109   111   109   109   110     109
    visible C-last              110   112   110   110   111     110
    commit C                   1912  1944  1937  1953  1909    1937
    effect C                   1912  1944  1938  1954  1909    1938
    visible D                   110   112   110   110   111     110
    commit D                   1912  1944  1937  1953  1909    1937
    effect D                   1912  1944  1938  1954  1909    1938
    DCL                         120   122   120   120   121     120
    runs 1,2,3,4,5: commits in order: A B C D
          final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
          rows of C in document 30, not hidden 30, #sec-C elements 1
          errors and warnings: none

=== P5-stream-click-D   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3; browser bundle: react 19.3.1, react-dom 19.3.1, development build
    time (ms after request)    run1  run2  run3  run4  run5  median
    srv first byte                1     1     1     1     1       1
    srv C first                  21    21    21    21    21      21
    srv C last                   21    21    21    21    21      21
    srv end                      41    41    40    41    41      41
    parsed A                    109   108   108   108   108     108
    hydrateRoot                 713   681   738   707   721     713
    commit A                   2250  2213  2292  2245  2261    2250
    commit B                   2250  2213  2292  2245  2261    2250
    effect A                   2250  2213  2292  2245  2261    2250
    click D                    1041  1004  1083  1036  1052    1041
    clicked D                  1343  1307  1386  1339  1355    1343
    parsed C-last               110   108   108   108   109     108
    visible C-last              111   109   109   109   110     109
    commit C                   2250  2213  2292  2245  2261    2250
    effect C                   2250  2213  2293  2245  2262    2250
    visible D                   111   109   109   109   110     109
    commit D                   1040  1003  1082  1035  1051    1040
    effect D                   1040  1004  1082  1035  1051    1040
    DCL                         121   119   119   119   120     119
    runs 1,2,3,4,5: commits in order: D A B C
          final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
          rows of C in document 30, not hidden 30, #sec-C elements 1
          errors and warnings: none
```

The server logs every write. This is the complete log of one run. Each line with `C` is one piece of C's HTML.

```text
=== L1-V1-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap   run 1: every entry of the server's log
     1  stored static shell queued                    386826 bytes
     1  other                                           5205 bytes  (total sent 5205)
     1  C                                              10000 bytes  (total sent 15205)
    42  react wrote resume output (root)                 138 bytes
   103  C                                              10000 bytes  (total sent 25205)
   203  C                                              10000 bytes  (total sent 35205)
   305  C                                              10000 bytes  (total sent 45205)
   405  C                                              10000 bytes  (total sent 55205)
   505  C                                              10000 bytes  (total sent 65205)
   606  C                                              10000 bytes  (total sent 75205)
   706  C                                              10000 bytes  (total sent 85205)
   808  C                                              10000 bytes  (total sent 95205)
   908  C                                              10000 bytes  (total sent 105205)
  1009  C                                              10000 bytes  (total sent 115205)
  1109  C                                              10000 bytes  (total sent 125205)
  1211  C                                              10000 bytes  (total sent 135205)
  1312  C                                              10000 bytes  (total sent 145205)
  1412  C                                              10000 bytes  (total sent 155205)
  1512  C                                              10000 bytes  (total sent 165205)
  1613  C                                              10000 bytes  (total sent 175205)
  1713  C                                              10000 bytes  (total sent 185205)
  1815  C                                              10000 bytes  (total sent 195205)
  1916  C                                              10000 bytes  (total sent 205205)
  2016  C                                              10000 bytes  (total sent 215205)
  2116  C                                              10000 bytes  (total sent 225205)
  2217  C                                              10000 bytes  (total sent 235205)
  2318  C                                              10000 bytes  (total sent 245205)
  2419  C                                              10000 bytes  (total sent 255205)
  2520  C                                              10000 bytes  (total sent 265205)
  2620  C                                              10000 bytes  (total sent 275205)
  2721  C                                              10000 bytes  (total sent 285205)
  2822  C                                              10000 bytes  (total sent 295205)
  2922  C                                              10000 bytes  (total sent 305205)
  3022  C                                              10000 bytes  (total sent 315205)
  3124  C                                              10000 bytes  (total sent 325205)
  3225  C                                              10000 bytes  (total sent 335205)
  3325  C                                              10000 bytes  (total sent 345205)
  3426  C                                              10000 bytes  (total sent 355205)
  3526  C                                              10000 bytes  (total sent 365205)
  3626  C                                              10000 bytes  (total sent 375205)
  3726  C                                              10000 bytes  (total sent 385205)
  3826  C                                               5484 bytes  (total sent 390689)
  3826  other                                           1070 bytes  (total sent 391759)
  3826  end                                                0 bytes  (total sent 391759)
```
