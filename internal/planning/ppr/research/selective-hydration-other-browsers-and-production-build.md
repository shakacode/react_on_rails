# Selective hydration with a static shell in Firefox and WebKit, and with React's production build (React 19.3.1)

- **Ticket:** 17 (research). Written 2026-12-07. Builds on `selective-hydration-with-ppr.md` (ticket 15). That note
  ran 38 cases in Chromium with React's development build. This note runs the same 38 cases in Firefox and in
  WebKit, and again with React's production build.
- **React:** `react` and `react-dom` 19.3.1 as resolved from `packages/react-on-rails-pro`. Source read at tag
  `v19.3.1` (commit `61aa00df822d0eb76d0362eb8b6fdd3527693efe`, cloned from `github.com/facebook/react`).
- **Browsers:** Chromium 145.0.7632.6, Firefox 146.0.1 and WebKit 26.0. These are the builds that Playwright 1.58.2
  installs. All ran headless on Linux. Safari itself was not run.
- **No Rails.** The experiment is the Node.js test server of ticket 15 and a Playwright driver. Node 24.22.3, esbuild
  0.28.1.
- **Evidence labels:** **[ran]** (a program was run; its real output is pasted), **[source]** (read in React's
  source at tag `v19.3.1`; path and line given).
- **Programs** lived in the session scratchpad directory below. It is temporary. The programs are not committed.
  Section 1 shows the two changes to the programs of ticket 15.

```text
/tmp/scratchpad/research-17/
```

## Question

Ticket 15 measured when the small components of a page become interactive while a huge component is still
downloading. It used one browser, Chromium, and React's development build. Two questions follow:

1. Do the same cases have the same outcome in Firefox and in WebKit?
2. Do they have the same outcome with React's production build?

## Terms used in this note

> **Partial prerender**: a render that runs ahead of the request. It stops early and leaves the unfinished parts for
> later. React's API for it is `prerender`.

> **Static shell**: the HTML that the partial prerender produced. The server stores it and sends it first.

> **Resume**: the render that runs for each request and finishes the parts that the partial prerender left.
> React's API is `resume`. Its HTML is the **resume output**.

> **Suspense boundary**: a `<Suspense>` element. React can send a fallback for it first and its content later.

> **Hydration**: React attaches to HTML that the server sent, so that the components react to events.
> `hydrateRoot` is the call that starts it.

> **Commit**: the moment React has finished hydrating (or rendering) a component and has attached it. From then on
> the component's event handlers work. The page records it as `commit:A`, `commit:B` and so on.

> **Interactive**: a real mouse click on the component's button changed its state.

> **Development build / production build**: React ships two builds of the same version. The development build
> checks more and prints full error messages. The production build is faster and reports an error as a number, for
> example `Minified React error #418`. A bundler picks the build from `process.env.NODE_ENV`.

> **Playwright**: the library that starts a browser and drives it from a Node.js program.

> **Outcome of a run**: the order of the commits, the errors that React reported, and the final DOM (the text of
> the four buttons and the number of rows of C in the document). This is the definition in the ticket.

## Short answer

**Yes for the question that ticket 15 answered. Three of the 38 cases have a different order of commits in Firefox
or in WebKit. The production build changed no outcome in Chromium.**

The 38 cases ran 5 times each in six configurations. The table counts the cases whose outcome equals the outcome
in Chromium with the development build. The ticket asks for the first three rows.

| Configuration              | Cases with the same outcome | Cases that differ                                                         |
| -------------------------- | --------------------------- | ------------------------------------------------------------------------- |
| Firefox, development build | 36 of 38                    | `P4-resume-output-missing`, `L3-V2-ppr-afterdiv`                          |
| WebKit, development build  | 37 of 38                    | `P4-resume-output-missing`                                                |
| Chromium, production build | 38 of 38                    | none                                                                      |
| Firefox, production build  | 35 of 38                    | `P4-resume-output-missing`, `L3-V2-ppr-afterdiv`, `L3-V2-stream-afterdiv` |
| WebKit, production build   | 37 of 38                    | `P4-resume-output-missing`                                                |

1. **The answer of ticket 15 holds in all configurations.** Ticket 15 asked, for 22 cases: does a click on A work
   before C's last byte? In every one of the 22 cases, every configuration gave the same count as Chromium: 5 of 5
   runs or 0 of 5 runs. (Sections 3, 4 and 5.)
2. **Difference 1, Firefox and WebKit: `P4-resume-output-missing`.** In this case the response ends after the
   static shell and the resume output never arrives. Chromium committed A, B, C and D in one commit. Firefox and
   WebKit committed C and D first and A and B 170 ms (Firefox) or 422 ms (WebKit) later, in 5 of 5 runs. The errors
   (two times error 419) and the final DOM are equal. The cause is in React: a boundary whose content has not
   arrived gets a higher priority when `document.readyState` is no longer `loading`. In this case the whole
   response arrives before the client bundle runs, so the document finishes loading a few milliseconds after the
   `hydrateRoot` call. In Chromium the document was still `loading` when React first rendered. In Firefox and
   WebKit it was not. (Section 3.)
3. **Difference 2, Firefox: `L3-V2-ppr-afterdiv`.** C and D are separate React roots. In 1 of 5 runs Firefox
   committed D before C. In the other runs and in the other browsers C came first. Nothing in React orders two
   roots. The final DOM is equal. (Section 3.)
4. **The production build changed no outcome in Chromium.** It changed the text of the errors: the production
   build reports `Minified React error #418`, the development build reports a sentence. It also made every step
   shorter. For example React hydrated A, B and C in 62 ms where the development build needed 177 ms. (Section 5.)
5. **Three timing differences do not change the outcome.**
   - Firefox sometimes committed A and B before C in the cases where `hydrateRoot` is called after C's last byte
     (5 of 10 runs with the development build). Chromium and WebKit committed them together with C in every run.
     (Section 3.)
   - Chromium sometimes committed D up to 276 ms later than C. In Firefox and WebKit D followed C within 26 ms in
     every run. Chromium parsed D's content late in those runs, and React's inline code then waits 300 ms.
     (Section 6.)
   - WebKit committed C about 230 ms later than Chromium when C is inside a Suspense boundary. The cause was not
     determined. (Section 4.)
6. **One change to the test driver was necessary.** In WebKit, Playwright's `page.click` waits until the page has
   loaded. The driver of this note sends raw mouse events. The Chromium results did not change with the new driver
   (38 of 38 cases). (Sections 1 and 2.)
7. **The production build in Firefox and in WebKit was run in addition.** The ticket asks for Chromium only. In
   WebKit the build changed no outcome (38 of 38 cases). In Firefox one more case showed the order of difference
   2: in `L3-V2-stream-afterdiv`, D was committed before C in 3 of 5 runs. Firefox also committed A and B before C
   in 10 of 10 runs (development build: 5 of 10) where `hydrateRoot` is called after C's last byte. (Section 5.)

## 1. What was run

### The page and the cases (unchanged from ticket 15)

The page has four components. A and B are small: one button with a click counter each. C is huge: one button and
3400 list items, 385 kB of HTML. The server sends C's bytes in pieces of 10000 bytes, one piece every 100 ms, so C
takes about 3.8 seconds. D is small and request-dependent.

```jsx
// Layout 1: one React root, each component inside its own Suspense boundary.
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

The parameters of a case, as in ticket 15:

- **Variant 1:** C is in the stored static shell. **Variant 2:** C comes from the resume.
- **Layout 1:** the tree above. **Layout 2:** A, B and C outside every Suspense boundary. **Layout 3:** A, B, C and D
  as four separate React roots.
- **`ppr`:** the server sends the stored static shell and then the resume output. **`stream`:** the server renders
  the same page with `renderToPipeableStream`.
- **`bootstrap`:** `hydrateRoot` is called from React's own bootstrap script, right after the root's markup.
  **`afterdiv`:** it is called from an inline script after the closing `</div>` of the root's container, as React
  on Rails Pro does on `main`.

The 38 cases, in four groups:

| Group                      | Cases | What they test                                                                                       |
| -------------------------- | ----- | ---------------------------------------------------------------------------------------------------- |
| `L1-…`, `L2-…`, `L3-…`     | 22    | Section 1 of ticket 15: do A and B become interactive before C's last byte?                          |
| `P3-…`                     | 9     | `hydrateRoot` is called when only 300 of C's 3400 rows have been parsed. Does React report an error? |
| `P4-resume-output-missing` | 1     | The response ends after the static shell. The resume output never arrives.                           |
| `P5-…`                     | 6     | A click during hydration: does React hydrate first the boundary that the user clicks?                |

Every case ran 5 times in every configuration, each time in a new browser context with an empty cache. Times are
milliseconds after the server received the request. Tables show the median of the 5 runs.

### The configurations

| Name                   | Browser  | Build of React (server and browser) | Server port |
| ---------------------- | -------- | ----------------------------------- | ----------- |
| `chromium-development` | Chromium | development                         | 3700        |
| `firefox-development`  | Firefox  | development                         | 3700        |
| `webkit-development`   | WebKit   | development                         | 3700        |
| `chromium-production`  | Chromium | production                          | 3701        |
| `firefox-production`   | Firefox  | production                          | 3701        |
| `webkit-production`    | WebKit   | production                          | 3701        |

`chromium-development` is the base of every comparison. It repeats the runs of ticket 15 with the driver of this
note, because the driver changed (see below). The ticket asks for the first four configurations. The last two were
run in addition.

### Two changes to the programs of ticket 15

`components.jsx`, `server.jsx`, `head.js`, `client.jsx` and `table.js` are byte for byte the files of ticket 15.
`build.js` and `run.js` changed.

**Change 1: `build.js` can build with React's production build.**

```diff
+const BUILD = process.env.BUILD || 'development';
+const OUT = `${__dirname}/dist-${BUILD}`;
 // ...
   await esbuild.build({
     ...common,
     entryPoints: [`${__dirname}/client.jsx`],
-    outfile: `${__dirname}/dist/client.js`,
+    outfile: `${OUT}/client.js`,
     platform: 'browser',
     format: 'iife',
-    define: { 'process.env.NODE_ENV': '"development"' },
+    define: { 'process.env.NODE_ENV': JSON.stringify(BUILD) },
   });
```

- `define` replaces `process.env.NODE_ENV` in the browser bundle. React's package entry files read it and load
  either `react-dom-client.development.js` or `react-dom-client.production.js`.
- The server process is started with `NODE_ENV=production` for the production configurations, so the server
  renders with React's production build too.
- The bundle is not minified in either build. Only React's build differs.

```text
$ for b in development production; do echo "$b: $(wc -c < dist-$b/client.js) bytes"; grep -o 'node_modules/react-dom/cjs/[a-z.-]*\.js' dist-$b/client.js | sort -u; done
development: 1251489 bytes
node_modules/react-dom/cjs/react-dom-client.development.js
node_modules/react-dom/cjs/react-dom.development.js
production: 714037 bytes
node_modules/react-dom/cjs/react-dom-client.production.js
node_modules/react-dom/cjs/react-dom.production.js
```

**Change 2: `run.js` sends the click with raw mouse events.**

```diff
-  const centre = async (selector) => {
-    await page.locator(selector).scrollIntoViewIfNeeded();
-    const box = await page.locator(selector).boundingBox();
-    return [box.x + box.width / 2, box.y + box.height / 2];
-  };
+  const centre = (selector) =>
+    page.evaluate((sel) => {
+      const el = document.querySelector(sel);
+      el.scrollIntoView({ block: 'nearest' });
+      const r = el.getBoundingClientRect();
+      return [r.x + r.width / 2, r.y + r.height / 2];
+    }, selector);
 // ...
-    await page.click('#btn-A', { timeout: 5000 }).catch(fail);
+    const [x, y] = await centre('#btn-A');
+    await page.mouse.click(x, y).catch(fail);
```

- Before: Playwright's click helper `page.click`. It scrolls the element into view, checks that it is visible and
  stable, and then sends the mouse events.
- After: one script call reads the position of the button, and `page.mouse.click(x, y)` sends the mouse events.

The reason is a behaviour of Playwright in WebKit, found with `probe-click.js` [ran]. The probe loads the case
`L1-V1-ppr-bootstrap`, waits for `commit:A`, clicks A with one method, and prints how long each step took.

```text
$ BROWSER=webkit METHOD=locator node probe-click.js
webkit 26.0 method=locator: commit:A 83 ms, click event 4376 ms, clicked:A 4379 ms, DOMContentLoaded 3835 ms
    steps: page.click: 4297 ms
$ BROWSER=webkit METHOD=steps node probe-click.js
webkit 26.0 method=steps: commit:A 106 ms, click event null ms, clicked:A null ms, DOMContentLoaded 3840 ms
    steps: locator.boundingBox: 66 ms, locator.scrollIntoViewIfNeeded: 4114 ms, locator.isVisible: 6 ms, page.click trial: 130 ms
$ BROWSER=webkit METHOD=force node probe-click.js
webkit 26.0 method=force: commit:A 83 ms, click event 133 ms, clicked:A 137 ms, DOMContentLoaded 3836 ms
    steps: page.click force: 52 ms
$ BROWSER=webkit METHOD=mouse node probe-click.js
webkit 26.0 method=mouse: commit:A 83 ms, click event 95 ms, clicked:A 98 ms, DOMContentLoaded 3829 ms
    steps: evaluate getBoundingClientRect: 4 ms, mouse.move: 4 ms, mouse.down: 2 ms, mouse.up: 4 ms
$ BROWSER=chromium METHOD=locator node probe-click.js
chromium 145.0.7632.6 method=locator: commit:A 151 ms, click event 213 ms, clicked:A 216 ms, DOMContentLoaded 3841 ms
    steps: page.click: 64 ms
$ BROWSER=chromium METHOD=mouse node probe-click.js
chromium 145.0.7632.6 method=mouse: commit:A 155 ms, click event 177 ms, clicked:A 180 ms, DOMContentLoaded 3832 ms
    steps: evaluate getBoundingClientRect: 2 ms, mouse.move: 15 ms, mouse.down: 2 ms, mouse.up: 4 ms
$ BROWSER=firefox METHOD=locator node probe-click.js
firefox 146.0.1 method=locator: commit:A 336 ms, click event 537 ms, clicked:A 540 ms, DOMContentLoaded 3829 ms
    steps: page.click: 202 ms
$ BROWSER=firefox METHOD=mouse node probe-click.js
firefox 146.0.1 method=mouse: commit:A 361 ms, click event 405 ms, clicked:A 408 ms, DOMContentLoaded 3829 ms
    steps: evaluate getBoundingClientRect: 3 ms, mouse.move: 19 ms, mouse.down: 13 ms, mouse.up: 13 ms
```

- With `page.click` in WebKit (`method=locator`), the click event reached the page at 4376 ms. That is after the
  page had finished loading (`DOMContentLoaded` at 3835 ms). React had committed A at 83 ms.
- The step that waits is `locator.scrollIntoViewIfNeeded` (4114 ms in `method=steps`).
- With `page.mouse` (`method=mouse`), the click event reached the page 12 ms after A's commit in WebKit, 22 ms after
  it in Chromium and 44 ms after it in Firefox.
- In Chromium and Firefox `page.click` does not wait for the page. It needs 64 ms and 202 ms.

This is a property of the test driver and not of React or of WebKit's handling of real input. With the old driver,
every "click before C's last byte" result in WebKit would have been "no" for a reason that has nothing to do with
hydration.

## 2. The outcome of every case in every configuration [ran]

`compare.js` reads the saved results. For each case it builds the set of outcomes that the 5 runs had, and compares
that set with the set of `chromium-development`. `same` means the sets are equal. The words "grouping differs" are
explained below the table.

```text
$ node compare.js outcomes chromium-development firefox-development webkit-development chromium-production firefox-production webkit-production
case                                  firefox-development           webkit-development            chromium-production           firefox-production            webkit-production                (compared with chromium-development)
L1-V1-ppr-afterdiv                    same (grouping differs)       same (grouping differs)       same                          same (grouping differs)       same (grouping differs)
L1-V1-ppr-bootstrap                   same                          same                          same                          same                          same
L1-V1-stream-afterdiv                 same (grouping differs)       same (grouping differs)       same                          same (grouping differs)       same (grouping differs)
L1-V1-stream-bootstrap                same                          same                          same                          same                          same
L1-V2-ppr-afterdiv                    same                          same                          same                          same                          same
L1-V2-ppr-bootstrap                   same                          same                          same                          same                          same
L1-V2-stream-afterdiv                 same                          same                          same                          same                          same
L1-V2-stream-bootstrap                same                          same                          same                          same                          same
L2-V1-ppr-afterdiv                    same                          same                          same                          same                          same
L2-V1-ppr-bootstrap                   same                          same                          same (grouping differs)       same (grouping differs)       same
L2-V1-stream-afterdiv                 same                          same                          same                          same                          same (grouping differs)
L2-V1-stream-bootstrap                same                          same                          same                          same (grouping differs)       same
L2-V2-ppr-afterdiv                    same                          same                          same                          same                          same
L2-V2-ppr-bootstrap                   same                          same                          same                          same                          same
L2-V2-ppr-inside-afterdiv             same                          same                          same                          same (grouping differs)       same
L2-V2-ppr-inside-bootstrap            same                          same                          same                          same (grouping differs)       same
L2-V2-stream-afterdiv                 same                          same                          same                          same                          same (grouping differs)
L2-V2-stream-bootstrap                same                          same                          same                          same (grouping differs)       same
L3-V1-ppr-afterdiv                    same                          same                          same                          same                          same
L3-V1-stream-afterdiv                 same                          same                          same                          same                          same
L3-V2-ppr-afterdiv                    DIFFERS                       same                          same                          DIFFERS                       same
L3-V2-stream-afterdiv                 same                          same                          same                          DIFFERS                       same
P3-inline-boundary-last-ppr-early     same                          same                          same                          same                          same
P3-inline-boundary-last-stream-early  same                          same                          same                          same                          same
P3-inline-boundary-ppr-bootstrap      same (grouping differs)       same (grouping differs)       same (grouping differs)       same (grouping differs)       same (grouping differs)
P3-inline-boundary-ppr-early          same                          same                          same                          same                          same
P3-inline-boundary-stream-early       same                          same                          same                          same                          same
P3-outlined-ppr-early                 same                          same                          same                          same                          same
P3-outside-ppr-early                  same                          same                          same                          same                          same
P3-outside-stream-early               same                          same                          same                          same                          same
P3-root-C-early                       same                          same                          same                          same                          same
P4-resume-output-missing              DIFFERS (grouping differs)    DIFFERS (grouping differs)    same                          DIFFERS (grouping differs)    DIFFERS (grouping differs)
P5-early-click-A-ppr                  same (grouping differs)       same (grouping differs)       same (grouping differs)       same (grouping differs)       same (grouping differs)
P5-early-click-A-stream               same (grouping differs)       same (grouping differs)       same                          same (grouping differs)       same (grouping differs)
P5-ppr-click-D                        same                          same                          same                          same                          same
P5-ppr-no-click                       same                          same                          same                          same                          same
P5-stream-click-D                     same                          same                          same                          same                          same
P5-stream-no-click                    same                          same                          same                          same                          same
total                                 36 same, 2 differ; grouping differs in 6  37 same, 1 differ; grouping differs in 6  38 same, 0 differ; grouping differs in 3  35 same, 3 differ; grouping differs in 11  37 same, 1 differ; grouping differs in 8
```

- **Outcome** = the order of the commits, the errors, and the final DOM. An error is compared by React's error
  number, because the production build reports only the number. `compare.js` finds the number of a development
  message in React's own table (`scripts/error-codes/codes.json`).
- **Grouping** = which parts React committed together. `A+B, C+D` means two commits: A with B, then C with D. The
  ticket does not count this as part of the outcome. The table marks it because it differs between browsers in
  some cases. Sections 3 to 6 show each one.

### Does the changed driver change the Chromium results?

`chromium-ticket15` is the folder with the saved results of ticket 15 (old driver, `page.click`).
`chromium-development` is the same browser and build with the driver of this note.

```text
$ node compare.js outcomes chromium-ticket15 chromium-development | grep -v '  same *$'
case                                  chromium-development             (compared with chromium-ticket15)
L1-V1-stream-afterdiv                 same (grouping differs)
total                                 38 same, 0 differ; grouping differs in 1
```

- All 38 cases have the same outcome with both drivers.
- In one case the grouping differs: in `L1-V1-stream-afterdiv`, D was committed later than C in 3 of 5 runs of this
  note and in no run of ticket 15. Section 6 shows the cause. It is not caused by the driver.

The click reaches the page sooner with the new driver. Each cell holds `chromium-ticket15` /
`chromium-development`:

| Case                  | C last byte sent | `hydrateRoot` called | A committed | Click on A changed A | Runs where the click worked before C's last byte | C committed | D committed |
| --------------------- | ---------------- | -------------------- | ----------- | -------------------- | ------------------------------------------------ | ----------- | ----------- |
| `L1-V1-ppr-bootstrap` | 3826 / 3826      | 111 / 113            | 138 / 140   | 212 / 152            | 5 of 5 / 5 of 5                                  | 4104 / 4109 | 4104 / 4109 |
| `L1-V2-ppr-bootstrap` | 3988 / 3997      | 116 / 111            | 144 / 137   | 216 / 147            | 5 of 5 / 5 of 5                                  | 4298 / 4275 | 4299 / 4275 |
| `L3-V1-ppr-afterdiv`  | 3824 / 3830      | 112 / 110            | 145 / 143   | 206 / 152            | 5 of 5 / 5 of 5                                  | 3996 / 4009 | 4004 / 4015 |

"A committed" is equal within 7 ms. "Click on A changed A" is 54 to 69 ms earlier with the new driver.

## 3. Firefox [ran]

### Outcomes

In 36 of the 38 cases, every run in Firefox had an outcome that Chromium also had. Two cases differ.

```text
$ node compare.js details chromium-development firefox-development '^(L3-V2-ppr-afterdiv|P4-resume-output-missing)$'
=== L3-V2-ppr-afterdiv   ?layout=3&variant=2&mode=ppr&start=afterdiv
  chromium-development: commits grouped as (separate roots)
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
  firefox-development: commits grouped as (separate roots)
    runs 1,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    runs 2:
        commits in order: A B D C
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
=== P4-resume-output-missing   ?layout=1&variant=2&mode=ppr&start=bootstrap&drop=1
  chromium-development: commits grouped as A+B+C+D
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #419; React error #419
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
  firefox-development: commits grouped as C+D, A+B
    runs 1,2,3,4,5:
        commits in order: C D A B
        errors: React error #419; React error #419
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
```

**Difference 1: `P4-resume-output-missing`. Firefox committed C and D first, then A and B (5 of 5 runs).
Chromium committed all four together.** The errors and the final DOM are the same.

In this case the response ends right after the static shell. The content of C and D never arrives. React then
renders C and D in the browser and reports "The server could not finish this Suspense boundary" for each.

The cause is in how React treats a boundary whose content has not arrived [source]:

`packages/react-dom-bindings/src/client/ReactFiberConfigDOM.js:4326-4334`

```js
export function isSuspenseInstanceFallback(
  instance: SuspenseInstance,
): boolean {
  return (
    instance.data === SUSPENSE_FALLBACK_START_DATA ||
    (instance.data === SUSPENSE_PENDING_START_DATA &&
      instance.ownerDocument.readyState !== DOCUMENT_READY_STATE_LOADING)
  );
}
```

`packages/react-reconciler/src/ReactFiberBeginWork.js:2954-2969`

```js
// During the first pass, we'll bail out and not drill into the children.
// Instead, we'll leave the content in place and try to hydrate it later.
if (isSuspenseInstanceFallback(suspenseInstance)) {
  // ...
  // Schedule a normal pri update to render this content.
  workInProgress.lanes = laneToLanes(DefaultLane);
} else {
  // We'll continue hydrating the rest at offscreen priority since we'll already
  // be showing the right content coming from the server, it is no rush.
  workInProgress.lanes = laneToLanes(OffscreenLane);
}
```

- `SUSPENSE_PENDING_START_DATA` is the marker `<!--$?-->`: the server sent a fallback and the content is still to
  come.
- `readyState !== 'loading'`: the browser has finished parsing the document. Content that has not arrived by then
  will never arrive.
- When both hold, React gives the boundary the priority `DefaultLane`. Every other boundary gets `OffscreenLane`,
  which is the lowest priority. React works on `DefaultLane` first and commits it on its own.

So the order depends on one thing: has the document finished parsing when React first renders the root?
`probe-readystate.js` records what React reads at that moment [ran]:

```text
$ node probe-readystate.js 2
playwright 1.58.2, chromium 145.0.7632.6 (headless)
--- run 1: ms after the navigation started
    112  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
    136  React reads document.readyState = loading (in updateSuspenseComponent)
    137  React reads document.readyState = loading (in updateSuspenseComponent)
    140  DOMContentLoaded
    145  React reads document.readyState = complete (in updateDehydratedSuspenseComponent)
    281  React reads document.readyState = complete (in updateDehydratedSuspenseComponent)
    284  commit:A
    284  commit:B
    284  commit:C
    284  commit:D
    284  onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server render   (2 times)
--- run 2: ms after the navigation started
    110  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
    129  React reads document.readyState = loading (in updateSuspenseComponent)   (2 times)
    133  DOMContentLoaded
    137  React reads document.readyState = complete (in updateDehydratedSuspenseComponent)
    266  React reads document.readyState = complete (in updateDehydratedSuspenseComponent)
    269  commit:A
    269  commit:B
    269  commit:C
    269  commit:D
    269  onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server render   (2 times)

$ BROWSER=firefox node probe-readystate.js 2
playwright 1.58.2, firefox 146.0.1 (headless)
--- run 1: ms after the navigation started
    312  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
    324  React reads document.readyState = interactive (in updateSuspenseComponent)
    325  React reads document.readyState = interactive (in updateSuspenseComponent)
    326  DOMContentLoaded
    329  React reads document.readyState = complete (in updateDehydratedSuspenseComponent)
    436  React reads document.readyState = complete (in updateDehydratedSuspenseComponent)
    439  commit:C
    439  commit:D
    440  onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server render   (2 times)
    621  commit:A
    621  commit:B
--- run 2: ms after the navigation started
    101  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
    109  React reads document.readyState = interactive (in updateSuspenseComponent)   (2 times)
    114  DOMContentLoaded
    117  React reads document.readyState = complete (in updateDehydratedSuspenseComponent)
    219  React reads document.readyState = complete (in updateDehydratedSuspenseComponent)
    222  commit:C
    222  commit:D
    222  onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server render   (2 times)
    397  commit:A
    397  commit:B
```

- **Chromium:** React read `readyState = loading` for C and D, 3 to 4 ms before `DOMContentLoaded`. C and D got
  the low priority, like A and B. React read the state again in a later render, found `complete`, and rendered C
  and D in the same commit as A and B.
- **Firefox:** React read `readyState = interactive`. Firefox had finished parsing 1 to 5 ms before the
  `DOMContentLoaded` event. C and D got the higher priority. React rendered them first (commit at 222 ms in run 2)
  and hydrated A and B afterwards (commit at 397 ms).

Why a few milliseconds decide the order: in this case the server sends the whole response at once, about
5.5 kB at 0 ms. The client bundle is a blocking script in `<head>`. When it has run, the browser parses the rest of the
document within a few milliseconds. React's first render runs in the same few milliseconds. In the 5 runs of the
collection, `DOMContentLoaded` came 22 to 23 ms after the `hydrateRoot` call in Chromium, 9 to 14 ms after it in
Firefox and 3 to 4 ms after it in WebKit.

In the 37 other cases the whole response arrives. When the document has finished loading, the content of every
boundary has arrived, so this check cannot change the result.

**Difference 2: `L3-V2-ppr-afterdiv`. In 1 of 5 runs Firefox committed D before C.** Layout 3 has four separate
roots. C and D are two roots, and nothing in React orders two roots.

```text
firefox-development, L3-V2-ppr-afterdiv, run 1: ms after the request
   3993  parsed:C-last
   3994  $RC(c-B:0,c-S:0) called
   3994  parsed:D
   3995  $RC(d-B:0,d-S:0) called
   3996  DOMContentLoaded
   4000  load
   4005  $RV(c-B:0) called
   4188  $RV(d-B:0) called
   4312  commit:C
   4315  commit:D

firefox-development, L3-V2-ppr-afterdiv, run 2: ms after the request
   3990  parsed:C-last
   3991  $RC(c-B:0,c-S:0) called
   3991  parsed:D
   3992  $RC(d-B:0,d-S:0) called
   3993  DOMContentLoaded
   3994  load
   3995  $RV(c-B:0) called
   3998  $RV(d-B:0) called
   3999  commit:D
   4281  commit:C
```

- `$RV` is React's inline function that moves arrived content into its place. Each root has its own call.
- In run 1, Firefox ran `$RV` for C, then spent 183 ms on the 3400 rows that became visible, then ran `$RV` for D.
  C's root was committed first.
- In run 2, Firefox ran both `$RV` calls within 3 ms. D's root is small and was committed at once. C's root
  followed 282 ms later.
- The final DOM is the same in both runs.

### Which parts React committed together

This is not part of the outcome as the ticket defines it. It differs in some runs.

```text
$ node compare.js outcomes chromium-development firefox-development | grep -v '  same *$'
case                                  firefox-development              (compared with chromium-development)
L1-V1-ppr-afterdiv                    same (grouping differs)
L1-V1-stream-afterdiv                 same (grouping differs)
L3-V2-ppr-afterdiv                    DIFFERS
P3-inline-boundary-ppr-bootstrap      same (grouping differs)
P4-resume-output-missing              DIFFERS (grouping differs)
P5-early-click-A-ppr                  same (grouping differs)
P5-early-click-A-stream               same (grouping differs)
total                                 36 same, 2 differ; grouping differs in 6
```

Two kinds of difference are behind the words "grouping differs":

- **Firefox sometimes committed A and B before C and D.** In `L1-V1-ppr-afterdiv` and `L1-V1-stream-afterdiv`,
  `hydrateRoot` is called after C's last byte. Chromium committed A, B and C in one commit in all 10 runs. Firefox
  committed A and B alone first in 1 of 5 and in 4 of 5 runs, and C and D 360 to 390 ms later. The marks of such a
  run:

```text
firefox-development, L1-V1-ppr-afterdiv, run 4: ms after the request
   3814  parsed:C-last
   3814  $RC(B:1,S:1) called
   3815  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 D=0 fallback-D=1]
   3816  parsed:D
   3816  $RC(B:0,S:0) called
   3821  DOMContentLoaded
   3822  load
   3827  commit:A
   3827  commit:B
   3828  $RV(B:1,B:0) called
   3832  visible:C-last
   3832  visible:D
   4212  commit:C
   4212  commit:D
```

React committed A and B at 3827 ms. `$RV` moved C into its place 1 ms later. So when React hydrated A and B, C's
boundary still held its fallback, and React did not wait for C. Ticket 16 saw the same in the Pro test app
(point 6 of its answer). A and B were still committed after C's last byte. In the 5 runs of this kind, the click
on A changed A 270 to 292 ms after the commit of A and B, and 88 to 95 ms before the commit of C. The same early
commit happened to B in 2 of 5 runs of `P5-early-click-A-stream`.

- **Chromium sometimes committed D later than C.** Firefox committed D with C in every run of these cases. The
  cause is the moment when the browser parses D's content. Section 6 shows it.

### Medians of the section-1 cases, Chromium / Firefox

Each cell holds two numbers: `chromium-development` / `firefox-development`. Milliseconds after the request.

| Case                         | C last byte sent | `hydrateRoot` called | A committed | Click on A changed A | Runs where the click worked before C's last byte | C committed | D committed |
| ---------------------------- | ---------------- | -------------------- | ----------- | -------------------- | ------------------------------------------------ | ----------- | ----------- |
| `L1-V1-ppr-afterdiv`         | 3825 / 3824      | 3832 / 3828          | 4149 / 4132 | 4167 / 4164          | 0 of 5 / 0 of 5                                  | 4149 / 4147 | 4163 / 4147 |
| `L1-V1-ppr-bootstrap`        | 3826 / 3822      | 113 / 105            | 140 / 125   | 152 / 159            | 5 of 5 / 5 of 5                                  | 4109 / 4127 | 4109 / 4127 |
| `L1-V1-stream-afterdiv`      | 3890 / 3889      | 3895 / 3892          | 4210 / 3919 | 4224 / 4211          | 0 of 5 / 0 of 5                                  | 4210 / 4275 | 4230 / 4275 |
| `L1-V1-stream-bootstrap`     | 3899 / 3899      | 181 / 172            | 209 / 191   | 219 / 228            | 5 of 5 / 5 of 5                                  | 4188 / 4209 | 4188 / 4209 |
| `L1-V2-ppr-afterdiv`         | 4003 / 3995      | 113 / 147            | 139 / 165   | 149 / 196            | 5 of 5 / 5 of 5                                  | 4286 / 4297 | 4286 / 4297 |
| `L1-V2-ppr-bootstrap`        | 3997 / 3996      | 111 / 153            | 137 / 166   | 147 / 200            | 5 of 5 / 5 of 5                                  | 4275 / 4304 | 4275 / 4304 |
| `L1-V2-stream-afterdiv`      | 3994 / 3994      | 111 / 148            | 138 / 164   | 148 / 203            | 5 of 5 / 5 of 5                                  | 4269 / 4300 | 4269 / 4300 |
| `L1-V2-stream-bootstrap`     | 4003 / 3998      | 115 / 148            | 141 / 166   | 151 / 197            | 5 of 5 / 5 of 5                                  | 4280 / 4304 | 4280 / 4304 |
| `L2-V1-ppr-afterdiv`         | 3825 / 3820      | 3829 / 3822          | 4006 / 3952 | 4024 / 3996          | 0 of 5 / 0 of 5                                  | 4006 / 3953 | 4162 / 3968 |
| `L2-V1-ppr-bootstrap`        | 3824 / 3821      | 3828 / 3824          | 4006 / 3955 | 4024 / 3991          | 0 of 5 / 0 of 5                                  | 4006 / 3955 | 4163 / 3962 |
| `L2-V1-stream-afterdiv`      | 3885 / 3873      | 3891 / 3878          | 4072 / 4010 | 4090 / 4058          | 0 of 5 / 0 of 5                                  | 4072 / 4010 | 4221 / 4023 |
| `L2-V1-stream-bootstrap`     | 3881 / 3885      | 3885 / 3886          | 4059 / 4016 | 4077 / 4061          | 0 of 5 / 0 of 5                                  | 4059 / 4016 | 4214 / 4022 |
| `L2-V2-ppr-afterdiv`         | 3999 / 3992      | 110 / 150            | 259 / 263   | 407 / 475            | 5 of 5 / 5 of 5                                  | 259 / 263   | 259 / 263   |
| `L2-V2-ppr-bootstrap`        | 3992 / 3991      | 3996 / 3994          | 4168 / 4124 | 4349 / 4324          | 0 of 5 / 0 of 5                                  | 4168 / 4124 | 4168 / 4124 |
| `L2-V2-ppr-inside-afterdiv`  | 3905 / 3892      | 3911 / 3896          | 4090 / 4029 | 4108 / 4063          | 0 of 5 / 0 of 5                                  | 4090 / 4029 | 4236 / 4038 |
| `L2-V2-ppr-inside-bootstrap` | 3906 / 3894      | 3910 / 3898          | 4086 / 4026 | 4106 / 4065          | 0 of 5 / 0 of 5                                  | 4086 / 4026 | 4240 / 4037 |
| `L2-V2-stream-afterdiv`      | 3895 / 3898      | 3900 / 3903          | 4082 / 4032 | 4100 / 4076          | 0 of 5 / 0 of 5                                  | 4082 / 4032 | 4234 / 4044 |
| `L2-V2-stream-bootstrap`     | 3898 / 3899      | 3902 / 3903          | 4085 / 4032 | 4102 / 4073          | 0 of 5 / 0 of 5                                  | 4085 / 4032 | 4235 / 4048 |
| `L3-V1-ppr-afterdiv`         | 3830 / 3827      | 110 / 108            | 143 / 118   | 152 / 165            | 5 of 5 / 5 of 5                                  | 4009 / 3958 | 4015 / 3972 |
| `L3-V1-stream-afterdiv`      | 3890 / 3881      | 171 / 162            | 204 / 183   | 213 / 217            | 5 of 5 / 5 of 5                                  | 4069 / 3997 | 4076 / 4011 |
| `L3-V2-ppr-afterdiv`         | 3998 / 3995      | 114 / 148            | 138 / 159   | 149 / 194            | 5 of 5 / 5 of 5                                  | 4293 / 4312 | 4295 / 4315 |
| `L3-V2-stream-afterdiv`      | 3998 / 4003      | 112 / 151            | 136 / 165   | 147 / 200            | 5 of 5 / 5 of 5                                  | 4272 / 4318 | 4274 / 4322 |

- The column "Runs where the click worked before C's last byte" is equal in all 22 cases.
- Where `hydrateRoot` is called early, the two browsers differ by up to 42 ms, in both directions (172 ms against
  181 ms in `L1-V1-stream-bootstrap`, 153 ms against 111 ms in `L1-V2-ppr-bootstrap`). The call waits for the
  client bundle, which is a blocking script in `<head>`.
- In `L1-V1-stream-afterdiv` the median of "A committed" is 3919 ms in Firefox and 4210 ms in Chromium. This is
  the first kind of difference above: in 4 of 5 Firefox runs A and B were committed before C.
- In 8 of the 10 `L2` cases, D was committed about 190 to 200 ms earlier in Firefox (for example 4044 ms against
  4234 ms in `L2-V2-stream-afterdiv`). Section 6 shows the cause.

## 4. WebKit [ran]

### Outcomes

In 37 of the 38 cases, every run in WebKit had an outcome that Chromium also had. One case differs.

```text
$ node compare.js details chromium-development webkit-development '^P4-resume-output-missing$'
=== P4-resume-output-missing   ?layout=1&variant=2&mode=ppr&start=bootstrap&drop=1
  chromium-development: commits grouped as A+B+C+D
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #419; React error #419
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
  webkit-development: commits grouped as C+D, A+B
    runs 1,2,3,4,5:
        commits in order: C D A B
        errors: React error #419; React error #419
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
```

**Difference: `P4-resume-output-missing`. WebKit committed C and D first, then A and B (5 of 5 runs).** This is
the same difference as in Firefox, with the same cause (section 3). The probe in WebKit:

```text
$ BROWSER=webkit node probe-readystate.js 2
playwright 1.58.2, webkit 26.0 (headless)
--- run 1: ms after the navigation started
     73  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
     76  DOMContentLoaded
     98  React reads document.readyState = complete (in updateSuspenseComponent)   (2 times)
    105  React reads document.readyState = complete (in updateDehydratedSuspenseComponent)
    170  React reads document.readyState = complete (in updateDehydratedSuspenseComponent)
    176  commit:C
    176  commit:D
    176  onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server render   (2 times)
    597  commit:A
    597  commit:B
--- run 2: ms after the navigation started
     64  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
     67  DOMContentLoaded
     89  React reads document.readyState = complete (in updateSuspenseComponent)   (2 times)
     96  React reads document.readyState = complete (in updateDehydratedSuspenseComponent)
    160  React reads document.readyState = complete (in updateDehydratedSuspenseComponent)
    164  commit:C
    164  commit:D
    164  onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server render   (2 times)
    597  commit:A
    597  commit:B
```

- React read `readyState = complete` when it first rendered the root, 22 ms after `DOMContentLoaded`.
- React rendered C and D first (commit at 164 ms in run 2) and hydrated A and B afterwards (597 ms).

### Which parts React committed together

```text
$ node compare.js outcomes chromium-development webkit-development | grep -v '  same *$'
case                                  webkit-development               (compared with chromium-development)
L1-V1-ppr-afterdiv                    same (grouping differs)
L1-V1-stream-afterdiv                 same (grouping differs)
P3-inline-boundary-ppr-bootstrap      same (grouping differs)
P4-resume-output-missing              DIFFERS (grouping differs)
P5-early-click-A-ppr                  same (grouping differs)
P5-early-click-A-stream               same (grouping differs)
total                                 37 same, 1 differ; grouping differs in 6
```

Five of the six lines are the second kind of section 3: Chromium sometimes committed D later than C (section 6).
WebKit committed D with C in every run of these cases. The sixth line is `P4-resume-output-missing` (above). WebKit
never committed A and B before C in the cases where `hydrateRoot` is called after C's last byte.

### Medians of the section-1 cases, Chromium / WebKit

Each cell holds two numbers: `chromium-development` / `webkit-development`. Milliseconds after the request.

| Case                         | C last byte sent | `hydrateRoot` called | A committed | Click on A changed A | Runs where the click worked before C's last byte | C committed | D committed |
| ---------------------------- | ---------------- | -------------------- | ----------- | -------------------- | ------------------------------------------------ | ----------- | ----------- |
| `L1-V1-ppr-afterdiv`         | 3825 / 3824      | 3832 / 3829          | 4149 / 4408 | 4167 / 4426          | 0 of 5 / 0 of 5                                  | 4149 / 4408 | 4163 / 4408 |
| `L1-V1-ppr-bootstrap`        | 3826 / 3831      | 113 / 64             | 140 / 96    | 152 / 109            | 5 of 5 / 5 of 5                                  | 4109 / 4347 | 4109 / 4348 |
| `L1-V1-stream-afterdiv`      | 3890 / 3886      | 3895 / 3892          | 4210 / 4487 | 4224 / 4509          | 0 of 5 / 0 of 5                                  | 4210 / 4487 | 4230 / 4487 |
| `L1-V1-stream-bootstrap`     | 3899 / 3889      | 181 / 117            | 209 / 150   | 219 / 162            | 5 of 5 / 5 of 5                                  | 4188 / 4430 | 4188 / 4430 |
| `L1-V2-ppr-afterdiv`         | 4003 / 4011      | 113 / 63             | 139 / 98    | 149 / 110            | 5 of 5 / 5 of 5                                  | 4286 / 4553 | 4286 / 4553 |
| `L1-V2-ppr-bootstrap`        | 3997 / 3996      | 111 / 58             | 137 / 91    | 147 / 103            | 5 of 5 / 5 of 5                                  | 4275 / 4529 | 4275 / 4529 |
| `L1-V2-stream-afterdiv`      | 3994 / 4020      | 111 / 139            | 138 / 170   | 148 / 182            | 5 of 5 / 5 of 5                                  | 4269 / 4562 | 4269 / 4562 |
| `L1-V2-stream-bootstrap`     | 4003 / 4020      | 115 / 140            | 141 / 172   | 151 / 184            | 5 of 5 / 5 of 5                                  | 4280 / 4541 | 4280 / 4541 |
| `L2-V1-ppr-afterdiv`         | 3825 / 3822      | 3829 / 3827          | 4006 / 3959 | 4024 / 3974          | 0 of 5 / 0 of 5                                  | 4006 / 3959 | 4162 / 3966 |
| `L2-V1-ppr-bootstrap`        | 3824 / 3823      | 3828 / 3829          | 4006 / 3965 | 4024 / 3981          | 0 of 5 / 0 of 5                                  | 4006 / 3965 | 4163 / 3972 |
| `L2-V1-stream-afterdiv`      | 3885 / 3886      | 3891 / 3888          | 4072 / 4021 | 4090 / 4037          | 0 of 5 / 0 of 5                                  | 4072 / 4021 | 4221 / 4029 |
| `L2-V1-stream-bootstrap`     | 3881 / 3903      | 3885 / 3904          | 4059 / 4027 | 4077 / 4057          | 0 of 5 / 0 of 5                                  | 4059 / 4027 | 4214 / 4053 |
| `L2-V2-ppr-afterdiv`         | 3999 / 4013      | 110 / 135            | 259 / 263   | 407 / 726            | 5 of 5 / 5 of 5                                  | 259 / 263   | 259 / 263   |
| `L2-V2-ppr-bootstrap`        | 3992 / 3999      | 3996 / 4003          | 4168 / 4143 | 4349 / 4549          | 0 of 5 / 0 of 5                                  | 4168 / 4143 | 4168 / 4143 |
| `L2-V2-ppr-inside-afterdiv`  | 3905 / 3919      | 3911 / 3925          | 4090 / 4055 | 4108 / 4081          | 0 of 5 / 0 of 5                                  | 4090 / 4055 | 4236 / 4073 |
| `L2-V2-ppr-inside-bootstrap` | 3906 / 3900      | 3910 / 3903          | 4086 / 4034 | 4106 / 4050          | 0 of 5 / 0 of 5                                  | 4086 / 4034 | 4240 / 4040 |
| `L2-V2-stream-afterdiv`      | 3895 / 3903      | 3900 / 3906          | 4082 / 4042 | 4100 / 4057          | 0 of 5 / 0 of 5                                  | 4082 / 4042 | 4234 / 4048 |
| `L2-V2-stream-bootstrap`     | 3898 / 3898      | 3902 / 3903          | 4085 / 4028 | 4102 / 4043          | 0 of 5 / 0 of 5                                  | 4085 / 4028 | 4235 / 4034 |
| `L3-V1-ppr-afterdiv`         | 3830 / 3825      | 110 / 60             | 143 / 113   | 152 / 136            | 5 of 5 / 5 of 5                                  | 4009 / 3949 | 4015 / 3954 |
| `L3-V1-stream-afterdiv`      | 3890 / 3905      | 171 / 135            | 204 / 182   | 213 / 205            | 5 of 5 / 5 of 5                                  | 4069 / 4048 | 4076 / 4056 |
| `L3-V2-ppr-afterdiv`         | 3998 / 4008      | 114 / 122            | 138 / 151   | 149 / 164            | 5 of 5 / 5 of 5                                  | 4293 / 4548 | 4295 / 4551 |
| `L3-V2-stream-afterdiv`      | 3998 / 4017      | 112 / 141            | 136 / 169   | 147 / 182            | 5 of 5 / 5 of 5                                  | 4272 / 4547 | 4274 / 4549 |

- The column "Runs where the click worked before C's last byte" is equal in all 22 cases.
- **WebKit committed C later than Chromium when C sits in a boundary that React moved out** (layout 1, and
  layout 3 in variant 2). An example is `L1-V1-ppr-bootstrap`. The marks of run 1 in the three browsers:

```text
chromium-development, L1-V1-ppr-bootstrap, run 1: ms after the request
    113  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
    148  commit:A
    148  commit:B
   3832  parsed:C-last
   3835  $RV(B:1,B:0) called
   3837  visible:C-last
   3837  visible:D
   4110  commit:C
   4110  commit:D
firefox-development, L1-V1-ppr-bootstrap, run 1: ms after the request
    352  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
    375  commit:A
    375  commit:B
   3823  parsed:C-last
   3836  $RV(B:1,B:0) called
   3844  visible:C-last
   3844  visible:D
   4127  commit:C
   4127  commit:D
webkit-development, L1-V1-ppr-bootstrap, run 1: ms after the request
     51  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 D=0 fallback-D=1]
     83  commit:A
     83  commit:B
   3821  parsed:C-last
   3827  $RV(B:1,B:0) called
   3830  visible:C-last
   3830  visible:D
   4326  commit:C
   4326  commit:D
```

From `$RV` (C is moved into its place) to `commit:C`, Chromium needed about 270 ms, Firefox about 290 ms and
WebKit about 500 ms. When C is part of the root's markup (layout 2), WebKit was not slower: in
`L2-V1-ppr-afterdiv` it needed 132 ms from `hydrateRoot` to the commit. Which step takes the extra time in WebKit
was not determined.

- A similar extra time shows where React renders the 3400 rows of C in the browser. In
  `P4-resume-output-missing`, WebKit committed A and B 422 ms after C and D. Firefox needed 170 ms for the same
  step. In `L2-V2-ppr-afterdiv`, the click on A changed A 463 ms after the commit in WebKit and 148 ms after it in
  Chromium.
- Where `hydrateRoot` is called early, the two browsers differ by up to 64 ms, in both directions (117 ms against
  181 ms in `L1-V1-stream-bootstrap`, 141 ms against 112 ms in `L3-V2-stream-afterdiv`).
- WebKit committed D with C in every run of the cases where Chromium sometimes committed D later. Section 6 shows
  the cause.

## 5. React's production build [ran]

### Outcomes in Chromium

All 38 cases have the same outcome with the production build as with the development build.

```text
$ node compare.js outcomes chromium-development chromium-production | grep -v '  same *$'
case                                  chromium-production              (compared with chromium-development)
L2-V1-ppr-bootstrap                   same (grouping differs)
P3-inline-boundary-ppr-bootstrap      same (grouping differs)
P5-early-click-A-ppr                  same (grouping differs)
total                                 38 same, 0 differ; grouping differs in 3
```

The three lines with "grouping differs" are the second kind of section 3: in some runs D was committed later than
C. Section 6 shows the cause. It is not caused by the build.

### What the build changes: the text of an error

The order of the commits and the number of errors are equal. The text that `onRecoverableError` receives is not.

> **`onRecoverableError`**: an option of `hydrateRoot`. React calls it when hydration found a problem and React
> repaired it, for example by rendering a part again in the browser.

```text
$ for c in chromium-development chromium-production; do node marks.js $c P3-outside-ppr-early 1 | grep onRecoverableError; done
    565  onRecoverableError:root: Hydration failed because the server rendered text didn't match the client. As a result this tree will be regenerated on the c
    359  onRecoverableError:root: Minified React error #418; visit https://react.dev/errors/418?args[]=text&args[]= for the full message or use the non-minifie

$ for c in chromium-development chromium-production; do node marks.js $c P4-resume-output-missing 1 | grep onRecoverableError; done
    277  onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server rendering. Switched to client render
    277  onRecoverableError:root: The server could not finish this Suspense boundary, likely due to an error during server rendering. Switched to client render
    103  onRecoverableError:root: Minified React error #419; visit https://react.dev/errors/419 for the full message or use the non-minified dev environment fo
    103  onRecoverableError:root: Minified React error #419; visit https://react.dev/errors/419 for the full message or use the non-minified dev environment fo
```

- The development build passes the full sentence.
- The production build passes `Minified React error #418` or `#419` and a link to `react.dev/errors/…`.
- `compare.js` therefore compares errors by number. It finds the number of a development message in React's own
  table, `scripts/error-codes/codes.json`: 418 is "Hydration failed because the server rendered %s didn't match the
  client", 419 is "The server could not finish this Suspense boundary".
- Every case that reported an error with the development build reported the same error, the same number of times,
  with the production build.

### Medians of the section-1 cases, development / production

Each cell holds two numbers: `chromium-development` / `chromium-production`. Milliseconds after the request.

| Case                         | C last byte sent | `hydrateRoot` called | A committed | Click on A changed A | Runs where the click worked before C's last byte | C committed | D committed |
| ---------------------------- | ---------------- | -------------------- | ----------- | -------------------- | ------------------------------------------------ | ----------- | ----------- |
| `L1-V1-ppr-afterdiv`         | 3825 / 3826      | 3832 / 3831          | 4149 / 4008 | 4167 / 4015          | 0 of 5 / 0 of 5                                  | 4149 / 4008 | 4163 / 4017 |
| `L1-V1-ppr-bootstrap`        | 3826 / 3829      | 113 / 62             | 140 / 79    | 152 / 92             | 5 of 5 / 5 of 5                                  | 4109 / 4004 | 4109 / 4004 |
| `L1-V1-stream-afterdiv`      | 3890 / 3827      | 3895 / 3832          | 4210 / 4018 | 4224 / 4030          | 0 of 5 / 0 of 5                                  | 4210 / 4018 | 4230 / 4161 |
| `L1-V1-stream-bootstrap`     | 3899 / 3843      | 181 / 73             | 209 / 90    | 219 / 102            | 5 of 5 / 5 of 5                                  | 4188 / 4001 | 4188 / 4001 |
| `L1-V2-ppr-afterdiv`         | 4003 / 3955      | 113 / 63             | 139 / 81    | 149 / 93             | 5 of 5 / 5 of 5                                  | 4286 / 4109 | 4286 / 4109 |
| `L1-V2-ppr-bootstrap`        | 3997 / 3948      | 111 / 60             | 137 / 77    | 147 / 88             | 5 of 5 / 5 of 5                                  | 4275 / 4102 | 4275 / 4102 |
| `L1-V2-stream-afterdiv`      | 3994 / 3958      | 111 / 62             | 138 / 79    | 148 / 90             | 5 of 5 / 5 of 5                                  | 4269 / 4113 | 4269 / 4113 |
| `L1-V2-stream-bootstrap`     | 4003 / 3950      | 115 / 60             | 141 / 77    | 151 / 89             | 5 of 5 / 5 of 5                                  | 4280 / 4109 | 4280 / 4109 |
| `L2-V1-ppr-afterdiv`         | 3825 / 3823      | 3829 / 3828          | 4006 / 3890 | 4024 / 3900          | 0 of 5 / 0 of 5                                  | 4006 / 3890 | 4162 / 3895 |
| `L2-V1-ppr-bootstrap`        | 3824 / 3821      | 3828 / 3825          | 4006 / 3887 | 4024 / 3897          | 0 of 5 / 0 of 5                                  | 4006 / 3887 | 4163 / 3891 |
| `L2-V1-stream-afterdiv`      | 3885 / 3828      | 3891 / 3832          | 4072 / 3892 | 4090 / 3903          | 0 of 5 / 0 of 5                                  | 4072 / 3892 | 4221 / 3897 |
| `L2-V1-stream-bootstrap`     | 3881 / 3836      | 3885 / 3841          | 4059 / 3900 | 4077 / 3913          | 0 of 5 / 0 of 5                                  | 4059 / 3900 | 4214 / 3907 |
| `L2-V2-ppr-afterdiv`         | 3999 / 3952      | 110 / 61             | 259 / 110   | 407 / 244            | 5 of 5 / 5 of 5                                  | 259 / 110   | 259 / 110   |
| `L2-V2-ppr-bootstrap`        | 3992 / 3947      | 3996 / 3950          | 4168 / 4013 | 4349 / 4154          | 0 of 5 / 0 of 5                                  | 4168 / 4013 | 4168 / 4013 |
| `L2-V2-ppr-inside-afterdiv`  | 3905 / 3853      | 3911 / 3857          | 4090 / 3920 | 4108 / 3931          | 0 of 5 / 0 of 5                                  | 4090 / 3920 | 4236 / 3925 |
| `L2-V2-ppr-inside-bootstrap` | 3906 / 3852      | 3910 / 3856          | 4086 / 3918 | 4106 / 3929          | 0 of 5 / 0 of 5                                  | 4086 / 3918 | 4240 / 3923 |
| `L2-V2-stream-afterdiv`      | 3895 / 3853      | 3900 / 3857          | 4082 / 3919 | 4100 / 3931          | 0 of 5 / 0 of 5                                  | 4082 / 3919 | 4234 / 3926 |
| `L2-V2-stream-bootstrap`     | 3898 / 3851      | 3902 / 3859          | 4085 / 3915 | 4102 / 3926          | 0 of 5 / 0 of 5                                  | 4085 / 3915 | 4235 / 3920 |
| `L3-V1-ppr-afterdiv`         | 3830 / 3830      | 110 / 62             | 143 / 82    | 152 / 90             | 5 of 5 / 5 of 5                                  | 4009 / 3894 | 4015 / 3896 |
| `L3-V1-stream-afterdiv`      | 3890 / 3838      | 171 / 71             | 204 / 92    | 213 / 99             | 5 of 5 / 5 of 5                                  | 4069 / 3901 | 4076 / 3906 |
| `L3-V2-ppr-afterdiv`         | 3998 / 3951      | 114 / 60             | 138 / 77    | 149 / 85             | 5 of 5 / 5 of 5                                  | 4293 / 4113 | 4295 / 4114 |
| `L3-V2-stream-afterdiv`      | 3998 / 3950      | 112 / 62             | 136 / 78    | 147 / 85             | 5 of 5 / 5 of 5                                  | 4272 / 4116 | 4274 / 4117 |

- The column "Runs where the click worked before C's last byte" is equal in all 22 cases.
- **Every step of React is shorter with the production build.** Examples:

| Step                                                                                 | Case                   | Development | Production |
| ------------------------------------------------------------------------------------ | ---------------------- | ----------- | ---------- |
| Request to `hydrateRoot` (the browser loads and runs the bundle)                     | `L1-V1-ppr-bootstrap`  | 113 ms      | 62 ms      |
| `hydrateRoot` to "A committed" (React hydrates A and B)                              | `L1-V1-ppr-bootstrap`  | 27 ms       | 17 ms      |
| `hydrateRoot` to "C committed" (React hydrates A, B and C)                           | `L2-V1-ppr-afterdiv`   | 177 ms      | 62 ms      |
| `hydrateRoot` to "C committed" (React renders C in the browser)                      | `L2-V2-ppr-afterdiv`   | 149 ms      | 49 ms      |
| `hydrateRoot` to the commit (error 418, React renders the whole root in the browser) | `P3-outside-ppr-early` | 257 ms      | 67 ms      |
| "C last byte sent" to "C committed" (C is inside a boundary)                         | `L1-V1-ppr-bootstrap`  | 283 ms      | 175 ms     |

Ticket 15 gave two numbers for the development build: about 150 ms to hydrate C, and about 250 ms to render C in
the browser. The comparable steps in this table are the third row (177 ms, now 62 ms) and the fifth row (257 ms,
now 67 ms).

- The client bundle is 1251489 bytes with the development build and 714037 bytes with the production build
  (section 1). Neither is minified.
- **The server is faster too.** In the `stream` cases and in variant 2, the server renders C for each request.
  With the production build it sent C's first piece at 12 ms instead of 70 ms (`L1-V1-stream-bootstrap`), so "C
  last byte sent" is 36 to 63 ms earlier in those cases. In the `ppr` cases of variant 1, C is in the stored static
  shell and the times are equal within 3 ms.

### The other groups of cases

```text
$ for c in chromium-development chromium-production; do node compare.js cases $c '^(P3-outside-ppr-early|P5-ppr-click-D|P5-ppr-no-click)$' | grep -v 'final buttons\|rows of C\|click event\|commit B\|DCL\|C last byte'; done
playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3

=== P3-outside-ppr-early   ?layout=2&variant=1&mode=ppr&start=early   click=A   runs=5
    hydrateRoot          308   305   307   307   306  median 307
    commit A             564   564   566   566   564  median 564
    clicked A            701   703   706   706   702  median 703
    commit C             565   564   566   566   564  median 565
    commit D             565   564   566   566   564  median 565
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
    commits grouped as: A+B+C+D

=== P5-ppr-click-D   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    hydrateRoot          634   629   628   635   637  median 634
    commit A            2169  2161  2160  2168  2171  median 2168
    clicked D           1263  1255  1254  1262  1264  median 1262
    commit C            2169  2161  2160  2169  2171  median 2169
    commit D             959   951   950   958   960  median 958
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
    commits grouped as: D, A+B+C

=== P5-ppr-no-click   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    hydrateRoot          636   635   642   632   635  median 635
    commit A            1875  1862  1869  1858  1862  median 1862
    commit C            1875  1862  1869  1858  1862  median 1862
    commit D            1876  1862  1869  1858  1862  median 1862
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
    commits grouped as: A+B+C+D
playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3

=== P3-outside-ppr-early   ?layout=2&variant=1&mode=ppr&start=early   click=A   runs=5
    hydrateRoot          304   308   308   309   308  median 308
    commit A             358   374   375   379   376  median 375
    clicked A            493   508   506   516   507  median 507
    commit C             358   374   375   379   376  median 375
    commit D             358   374   375   379   376  median 375
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
    commits grouped as: A+B+C+D

=== P5-ppr-click-D   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    hydrateRoot          587   586   585   587   586  median 586
    commit A            2108  2106  2123  2128  2106  median 2108
    clicked D           1205  1203  1220  1224  1203  median 1205
    commit C            2108  2106  2123  2128  2106  median 2108
    commit D             902   900   917   921   900  median 902
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
    commits grouped as: D, A+B+C

=== P5-ppr-no-click   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    hydrateRoot          578   586   585   587   586  median 586
    commit A            1795  1801  1799  1816  1801  median 1801
    commit C            1795  1801  1799  1816  1801  median 1801
    commit D            1795  1801  1799  1816  1801  median 1801
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
    commits grouped as: A+B+C+D
```

- `P3-outside-ppr-early`: `hydrateRoot` is called when 300 of C's 3400 rows are parsed, and C is outside every
  Suspense boundary. Both builds report error 418 and render the root again in the browser. The production build
  commits at 375 ms, the development build at 564 ms.
- `P5-ppr-click-D`: every component's render in the browser blocks for 300 ms. The user clicks D while React
  hydrates. Both builds commit D first (`D A B C`). Without a click both builds commit all four together.

### The production build in Firefox and in WebKit

The ticket asks for the production build in Chromium only. The same 38 cases also ran in Firefox and in WebKit
with the production build. First each browser against itself with the development build, then the three browsers
with the production build against each other:

```text
$ node compare.js outcomes firefox-development firefox-production | grep -v '  same *$'
case                                  firefox-production               (compared with firefox-development)
L1-V1-ppr-afterdiv                    same (grouping differs)
L1-V1-stream-afterdiv                 same (grouping differs)
L2-V1-ppr-bootstrap                   same (grouping differs)
L2-V1-stream-bootstrap                same (grouping differs)
L2-V2-ppr-inside-afterdiv             same (grouping differs)
L2-V2-ppr-inside-bootstrap            same (grouping differs)
L2-V2-stream-bootstrap                same (grouping differs)
L3-V2-stream-afterdiv                 DIFFERS
P5-early-click-A-ppr                  same (grouping differs)
P5-early-click-A-stream               same (grouping differs)
total                                 37 same, 1 differ; grouping differs in 9

$ node compare.js outcomes webkit-development webkit-production | grep -v '  same *$'
case                                  webkit-production                (compared with webkit-development)
L2-V1-stream-afterdiv                 same (grouping differs)
L2-V2-stream-afterdiv                 same (grouping differs)
total                                 38 same, 0 differ; grouping differs in 2

$ node compare.js outcomes chromium-production firefox-production webkit-production | grep -v '  same  *same *$'
case                                  firefox-production            webkit-production                (compared with chromium-production)
L1-V1-ppr-afterdiv                    same (grouping differs)       same (grouping differs)
L1-V1-stream-afterdiv                 same (grouping differs)       same (grouping differs)
L2-V1-ppr-bootstrap                   same                          same (grouping differs)
L2-V1-stream-afterdiv                 same                          same (grouping differs)
L2-V1-stream-bootstrap                same (grouping differs)       same
L2-V2-ppr-inside-afterdiv             same (grouping differs)       same
L2-V2-ppr-inside-bootstrap            same (grouping differs)       same
L2-V2-stream-afterdiv                 same                          same (grouping differs)
L2-V2-stream-bootstrap                same (grouping differs)       same
L3-V2-ppr-afterdiv                    DIFFERS                       same
L3-V2-stream-afterdiv                 DIFFERS                       same
P4-resume-output-missing              DIFFERS (grouping differs)    DIFFERS (grouping differs)
P5-early-click-A-ppr                  same (grouping differs)       same (grouping differs)
P5-early-click-A-stream               same (grouping differs)       same (grouping differs)
total                                 35 same, 3 differ; grouping differs in 9  37 same, 1 differ; grouping differs in 8
```

- **WebKit: the build changed no outcome.** All 38 cases have the same outcome with both builds. Against Chromium
  with the production build, the one case that differs is `P4-resume-output-missing`, as with the development
  build: WebKit committed C and D at 123 ms and A and B at 540 ms, in 5 of 5 runs.
- **Firefox: the build changed no order that the development build did not already show, but two orders appeared
  more often.**
  - `L3-V2-stream-afterdiv` (C and D are separate roots): D was committed before C in 3 of 5 runs. With the
    development build it was 0 of 5 runs. In `L3-V2-ppr-afterdiv` it was 1 of 5 runs with both builds. Chromium
    and WebKit committed C first in every run with both builds.
  - `L1-V1-ppr-afterdiv` and `L1-V1-stream-afterdiv` (`hydrateRoot` is called after C's last byte): Firefox
    committed A and B before C in 10 of 10 runs. With the development build it was 5 of 10 runs. A and B were
    committed 6 to 22 ms after the `hydrateRoot` call and 1 to 2 ms before `$RV` moved C. C followed about 200 ms
    later. This does not change the outcome as the ticket defines it. The click on A changed A after C was
    committed (4063 ms against 4050 ms in `L1-V1-ppr-afterdiv`). The driver sends the click when it has read the
    mark `commit:A` from the page, and the click event reached the page 12 ms after C's commit. See "Not
    determined".
  - `P4-resume-output-missing`: C and D at 123 ms, A and B at 286 ms, in 5 of 5 runs, as with the development
    build.
- **The click column is equal again.** In each of the 22 section-1 cases, the number of runs where the click on A
  worked before C's last byte is the same in all six configurations.
- **Late parsing of D's content (section 6) did not happen** in Firefox or WebKit with the production build
  either: at most 15 ms after C's last element in 220 runs.
- **WebKit committed C later than Chromium when C is inside a boundary**, as with the development build: 4298 ms
  against 4004 ms in `L1-V1-ppr-bootstrap`.
- **The `L2` lines with "grouping differs" are not a different behaviour.** In layout 2, D has its own commit
  right after C. In these lines D was committed 2 to 26 ms after C in every run, with both builds. `compare.js`
  joins marks that are at most 3 ms apart, so a run with 3 ms and a run with 5 ms are printed differently.

Medians of the section-1 cases. Each cell holds `chromium-production` / `firefox-production`:

| Case                         | C last byte sent | `hydrateRoot` called | A committed | Click on A changed A | Runs where the click worked before C's last byte | C committed | D committed |
| ---------------------------- | ---------------- | -------------------- | ----------- | -------------------- | ------------------------------------------------ | ----------- | ----------- |
| `L1-V1-ppr-afterdiv`         | 3826 / 3822      | 3831 / 3829          | 4008 / 3849 | 4015 / 4063          | 0 of 5 / 0 of 5                                  | 4008 / 4050 | 4017 / 4050 |
| `L1-V1-ppr-bootstrap`        | 3829 / 3822      | 62 / 77              | 79 / 90     | 92 / 128             | 5 of 5 / 5 of 5                                  | 4004 / 4039 | 4004 / 4039 |
| `L1-V1-stream-afterdiv`      | 3827 / 3831      | 3832 / 3837          | 4018 / 3854 | 4030 / 4078          | 0 of 5 / 0 of 5                                  | 4018 / 4064 | 4161 / 4064 |
| `L1-V1-stream-bootstrap`     | 3843 / 3838      | 73 / 88              | 90 / 101    | 102 / 144            | 5 of 5 / 5 of 5                                  | 4001 / 4058 | 4001 / 4058 |
| `L1-V2-ppr-afterdiv`         | 3955 / 3948      | 63 / 82              | 81 / 89     | 93 / 125             | 5 of 5 / 5 of 5                                  | 4109 / 4170 | 4109 / 4170 |
| `L1-V2-ppr-bootstrap`        | 3948 / 3951      | 60 / 79              | 77 / 90     | 88 / 125             | 5 of 5 / 5 of 5                                  | 4102 / 4170 | 4102 / 4170 |
| `L1-V2-stream-afterdiv`      | 3958 / 3951      | 62 / 80              | 79 / 91     | 90 / 129             | 5 of 5 / 5 of 5                                  | 4113 / 4170 | 4113 / 4170 |
| `L1-V2-stream-bootstrap`     | 3950 / 3948      | 60 / 78              | 77 / 91     | 89 / 130             | 5 of 5 / 5 of 5                                  | 4109 / 4168 | 4109 / 4168 |
| `L2-V1-ppr-afterdiv`         | 3823 / 3824      | 3828 / 3827          | 3890 / 3871 | 3900 / 3909          | 0 of 5 / 0 of 5                                  | 3890 / 3871 | 3895 / 3877 |
| `L2-V1-ppr-bootstrap`        | 3821 / 3819      | 3825 / 3823          | 3887 / 3870 | 3897 / 3907          | 0 of 5 / 0 of 5                                  | 3887 / 3870 | 3891 / 3875 |
| `L2-V1-stream-afterdiv`      | 3828 / 3830      | 3832 / 3831          | 3892 / 3872 | 3903 / 3911          | 0 of 5 / 0 of 5                                  | 3892 / 3872 | 3897 / 3886 |
| `L2-V1-stream-bootstrap`     | 3836 / 3829      | 3841 / 3833          | 3900 / 3882 | 3913 / 3925          | 0 of 5 / 0 of 5                                  | 3900 / 3882 | 3907 / 3885 |
| `L2-V2-ppr-afterdiv`         | 3952 / 3947      | 61 / 79              | 110 / 121   | 244 / 323            | 5 of 5 / 5 of 5                                  | 110 / 121   | 110 / 121   |
| `L2-V2-ppr-bootstrap`        | 3947 / 3941      | 3950 / 3944          | 4013 / 3994 | 4154 / 4182          | 0 of 5 / 0 of 5                                  | 4013 / 3994 | 4013 / 3994 |
| `L2-V2-ppr-inside-afterdiv`  | 3853 / 3846      | 3857 / 3850          | 3920 / 3901 | 3931 / 3937          | 0 of 5 / 0 of 5                                  | 3920 / 3901 | 3925 / 3905 |
| `L2-V2-ppr-inside-bootstrap` | 3852 / 3850      | 3856 / 3853          | 3918 / 3900 | 3929 / 3941          | 0 of 5 / 0 of 5                                  | 3918 / 3900 | 3923 / 3909 |
| `L2-V2-stream-afterdiv`      | 3853 / 3851      | 3857 / 3855          | 3919 / 3895 | 3931 / 3940          | 0 of 5 / 0 of 5                                  | 3919 / 3895 | 3926 / 3905 |
| `L2-V2-stream-bootstrap`     | 3851 / 3852      | 3859 / 3855          | 3915 / 3899 | 3926 / 3936          | 0 of 5 / 0 of 5                                  | 3915 / 3899 | 3920 / 3902 |
| `L3-V1-ppr-afterdiv`         | 3830 / 3826      | 62 / 80              | 82 / 91     | 90 / 131             | 5 of 5 / 5 of 5                                  | 3894 / 3882 | 3896 / 3889 |
| `L3-V1-stream-afterdiv`      | 3838 / 3838      | 71 / 91              | 92 / 97     | 99 / 135             | 5 of 5 / 5 of 5                                  | 3901 / 3888 | 3906 / 3897 |
| `L3-V2-ppr-afterdiv`         | 3951 / 3946      | 60 / 79              | 77 / 89     | 85 / 122             | 5 of 5 / 5 of 5                                  | 4113 / 4175 | 4114 / 4176 |
| `L3-V2-stream-afterdiv`      | 3950 / 3949      | 62 / 81              | 78 / 91     | 85 / 124             | 5 of 5 / 5 of 5                                  | 4116 / 4151 | 4117 / 4113 |

Each cell holds `chromium-production` / `webkit-production`:

| Case                         | C last byte sent | `hydrateRoot` called | A committed | Click on A changed A | Runs where the click worked before C's last byte | C committed | D committed |
| ---------------------------- | ---------------- | -------------------- | ----------- | -------------------- | ------------------------------------------------ | ----------- | ----------- |
| `L1-V1-ppr-afterdiv`         | 3826 / 3826      | 3831 / 3832          | 4008 / 4324 | 4015 / 4337          | 0 of 5 / 0 of 5                                  | 4008 / 4324 | 4017 / 4324 |
| `L1-V1-ppr-bootstrap`        | 3829 / 3826      | 62 / 80              | 79 / 102    | 92 / 116             | 5 of 5 / 5 of 5                                  | 4004 / 4298 | 4004 / 4298 |
| `L1-V1-stream-afterdiv`      | 3827 / 3839      | 3832 / 3845          | 4018 / 4347 | 4030 / 4357          | 0 of 5 / 0 of 5                                  | 4018 / 4347 | 4161 / 4347 |
| `L1-V1-stream-bootstrap`     | 3843 / 3842      | 73 / 48              | 90 / 71     | 102 / 84             | 5 of 5 / 5 of 5                                  | 4001 / 4316 | 4001 / 4316 |
| `L1-V2-ppr-afterdiv`         | 3955 / 3958      | 63 / 61              | 81 / 84     | 93 / 98              | 5 of 5 / 5 of 5                                  | 4109 / 4412 | 4109 / 4412 |
| `L1-V2-ppr-bootstrap`        | 3948 / 3968      | 60 / 84              | 77 / 107    | 88 / 120             | 5 of 5 / 5 of 5                                  | 4102 / 4433 | 4102 / 4433 |
| `L1-V2-stream-afterdiv`      | 3958 / 3956      | 62 / 50              | 79 / 72     | 90 / 86              | 5 of 5 / 5 of 5                                  | 4113 / 4431 | 4113 / 4431 |
| `L1-V2-stream-bootstrap`     | 3950 / 3956      | 60 / 41              | 77 / 63     | 89 / 76              | 5 of 5 / 5 of 5                                  | 4109 / 4422 | 4109 / 4422 |
| `L2-V1-ppr-afterdiv`         | 3823 / 3822      | 3828 / 3828          | 3890 / 3894 | 3900 / 3910          | 0 of 5 / 0 of 5                                  | 3890 / 3894 | 3895 / 3904 |
| `L2-V1-ppr-bootstrap`        | 3821 / 3820      | 3825 / 3826          | 3887 / 3899 | 3897 / 3915          | 0 of 5 / 0 of 5                                  | 3887 / 3899 | 3891 / 3909 |
| `L2-V1-stream-afterdiv`      | 3828 / 3832      | 3832 / 3839          | 3892 / 3909 | 3903 / 3925          | 0 of 5 / 0 of 5                                  | 3892 / 3909 | 3897 / 3919 |
| `L2-V1-stream-bootstrap`     | 3836 / 3830      | 3841 / 3833          | 3900 / 3905 | 3913 / 3922          | 0 of 5 / 0 of 5                                  | 3900 / 3905 | 3907 / 3915 |
| `L2-V2-ppr-afterdiv`         | 3952 / 3948      | 61 / 40              | 110 / 102   | 244 / 569            | 5 of 5 / 5 of 5                                  | 110 / 102   | 110 / 102   |
| `L2-V2-ppr-bootstrap`        | 3947 / 3947      | 3950 / 3951          | 4013 / 4028 | 4154 / 4428          | 0 of 5 / 0 of 5                                  | 4013 / 4028 | 4013 / 4028 |
| `L2-V2-ppr-inside-afterdiv`  | 3853 / 3866      | 3857 / 3870          | 3920 / 3941 | 3931 / 3957          | 0 of 5 / 0 of 5                                  | 3920 / 3941 | 3925 / 3951 |
| `L2-V2-ppr-inside-bootstrap` | 3852 / 3872      | 3856 / 3877          | 3918 / 3947 | 3929 / 3962          | 0 of 5 / 0 of 5                                  | 3918 / 3947 | 3923 / 3956 |
| `L2-V2-stream-afterdiv`      | 3853 / 3855      | 3857 / 3862          | 3919 / 3935 | 3931 / 3951          | 0 of 5 / 0 of 5                                  | 3919 / 3935 | 3926 / 3944 |
| `L2-V2-stream-bootstrap`     | 3851 / 3865      | 3859 / 3867          | 3915 / 3930 | 3926 / 3947          | 0 of 5 / 0 of 5                                  | 3915 / 3930 | 3920 / 3940 |
| `L3-V1-ppr-afterdiv`         | 3830 / 3828      | 62 / 45              | 82 / 88     | 90 / 100             | 5 of 5 / 5 of 5                                  | 3894 / 3894 | 3896 / 3903 |
| `L3-V1-stream-afterdiv`      | 3838 / 3850      | 71 / 64              | 92 / 108    | 99 / 120             | 5 of 5 / 5 of 5                                  | 3901 / 3909 | 3906 / 3918 |
| `L3-V2-ppr-afterdiv`         | 3951 / 3959      | 60 / 93              | 77 / 113    | 85 / 124             | 5 of 5 / 5 of 5                                  | 4113 / 4420 | 4114 / 4421 |
| `L3-V2-stream-afterdiv`      | 3950 / 3964      | 62 / 81              | 78 / 101    | 85 / 111             | 5 of 5 / 5 of 5                                  | 4116 / 4429 | 4117 / 4432 |

## 6. Why the time of D's commit differs between runs [source] [ran]

D is the small request-dependent component. Its content is the last part of the response. The server writes it in
the same millisecond as C's last piece:

```text
$ node -e "const s=require('./results-chromium-development/L2-V1-ppr-afterdiv.json').results[0].server; for (const e of s.log.slice(-3)) console.log(Math.round(e.t-s.t0), e.kind, e.bytes, 'bytes')"
3825 C 5484 bytes
3825 other 1217 bytes
3825 end 0 bytes
```

The line `other` is D's content and the end of the document.

React does not show D's content when it is parsed. Its inline function `$RC` puts the boundary on a list and
schedules `$RV`, the function that moves the content into place [source]:

`packages/react-dom-bindings/src/server/fizz-instruction-set/ReactDOMFizzInstructionSetShared.js:438-458`

```js
if (window['$RB'].length === 2) {
  // This is the first time we've pushed to the batch. We need to schedule a callback
  // to flush the batch. This is delayed by the throttle heuristic.
  if (typeof window['$RT'] !== 'number') {
    // If we haven't had our rAF callback yet, schedule everything for the first paint.
    requestAnimationFrame(window['$RV'].bind(null, window['$RB']));
  } else {
    const currentTime = performance.now();
    const msUntilTimeout =
      // ...
      window['$RT'] + FALLBACK_THROTTLE_MS - currentTime;
    // ...
    setTimeout(window['$RV'].bind(null, window['$RB']), msUntilTimeout);
  }
}
```

`packages/react-dom-bindings/src/server/fizz-instruction-set/ReactDOMFizzInstructionSetInlineCodeStrings.js:4-5`

```js
export const markShellTime = 'requestAnimationFrame(function(){$RT=performance.now()});';
```

- `$RT` is a time. React writes the `markShellTime` script right after the root's markup
  (`writeShellTimeInstruction`, `packages/react-dom-bindings/src/server/ReactFizzConfigDOM.js:4563-4585`). It sets
  `$RT` in the first animation frame after the browser has parsed that markup. Every call of `$RV` sets `$RT`
  again (line 33 of the first file).
- `FALLBACK_THROTTLE_MS` is 300.
- So there are two paths. **`$RT` is not set yet:** `$RV` runs in the next animation frame. **`$RT` is set:** `$RV`
  runs 300 ms after `$RT`.

Which path D takes depends on a few milliseconds. Two runs of the same case, `L2-V1-ppr-afterdiv`. In this case C
is part of the root's markup, so the `markShellTime` script comes after C's 385 kB:

```text
chromium-production, L2-V1-ppr-afterdiv, run 1: ms after the request
   3825  parsed:C-last
   3826  visible:C-last
   3828  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=0 D=0 fallback-D=1]
   3834  parsed:D
   3834  $RC(B:0,S:0) called
   3843  $RV(B:0) called
   3844  visible:D
   3890  commit:A
   3890  commit:B
   3890  commit:C
   3890  DOMContentLoaded
   3890  load
   3895  commit:D
chromium-development, L2-V1-ppr-afterdiv, run 1: ms after the request
   3835  parsed:C-last
   3835  visible:C-last
   3837  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=0 D=0 fallback-D=1]
   4010  commit:A
   4010  commit:B
   4010  commit:C
   4010  parsed:D
   4010  $RC(B:0,S:0) called
   4011  DOMContentLoaded
   4011  load
   4147  $RV(B:0) called
   4148  visible:D
   4166  commit:D
```

- **First run (production build):** the browser parsed D's content 9 ms after C's last element, before the first
  animation frame. `$RV` ran in that frame. D was committed 5 ms after C.
- **Second run (development build):** the browser parsed D's content 175 ms after C's last element. In that time
  React hydrated A, B and C. `$RV` ran at 4147 ms. That is 300 ms after `$RT`, so the animation frame was at about
  3847 ms. D was committed 156 ms after C.

In layout 1 the same rule applies with one change: C is in a boundary too. When D's content is parsed before the
`$RV` call for C, one call moves both. When it is parsed after it, D waits 300 ms:

```text
chromium-development, L1-V1-ppr-afterdiv, run 2: ms after the request
   3830  parsed:C-last
   3831  $RC(B:1,S:1) called
   3833  hydrateRoot:root [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 D=0 fallback-D=1]
   3850  $RV(B:1) called
   3856  visible:C-last
   3878  parsed:D
   3879  $RC(B:0,S:0) called
   3879  DOMContentLoaded
   3897  load
   4155  commit:A
   4155  commit:B
   4155  commit:C
   4155  $RV(B:0) called
   4155  visible:D
   4163  commit:D
```

- `$RV(B:1)` moved C at 3850 ms. The browser parsed D's content at 3878 ms.
- `$RV(B:0)` moved D at 4155 ms, 305 ms after the first call. D was committed 8 ms after A, B and C.

How often the browser parsed D's content late, in the 22 section-1 cases (110 runs per configuration):

```text
$ node compare.js gaps '^L' chromium-ticket15 chromium-development firefox-development webkit-development chromium-production
chromium-ticket15       runs 110   gap 0 to 436 ms, median 4 ms   more than 30 ms in 21 runs
chromium-development    runs 110   gap 0 to 199 ms, median 6 ms   more than 30 ms in 50 runs
firefox-development     runs 110   gap 0 to 13 ms, median 3 ms   more than 30 ms in 0 runs
webkit-development      runs 110   gap 0 to 16 ms, median 5 ms   more than 30 ms in 0 runs
chromium-production     runs 110   gap 0 to 66 ms, median 5 ms   more than 30 ms in 9 runs
```

- Firefox and WebKit parsed D's content at most 16 ms after C's last element in every run.
- Chromium parsed it more than 30 ms later in 50 of 110 runs with the development build, in 9 of 110 with the
  production build, and in 21 of 110 in the collection of ticket 15.
- The bytes are the same and the server sends them at the same time. Why Chromium's parser waits in some runs was
  not determined.
- This changes when D is committed. It does not change the order of the commits, the errors or the final DOM.

## 7. Every difference in one list

"Changes the outcome" means: changes the order of the commits, the errors or the final DOM.

| #   | Difference                                                                                                                                     | Where                                                                                                                         | Changes the outcome | Cause                                                                                                                     |
| --- | ---------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------- | ------------------- | ------------------------------------------------------------------------------------------------------------------------- |
| 1   | `P4-resume-output-missing`: C and D are committed before A and B. Chromium commits all four together.                                          | Firefox and WebKit, 5 of 5 runs with each build                                                                               | Yes, the order      | React reads `document.readyState` in its first render. Chromium's document was still `loading`. Section 3. [source] [ran] |
| 2   | `L3-V2-ppr-afterdiv`: D is committed before C.                                                                                                 | Firefox: 1 of 5 runs with each build. Also `L3-V2-stream-afterdiv`: 3 of 5 runs with the production build                     | Yes, the order      | C and D are separate roots. Each root has its own `$RV` call. Nothing orders two roots. Section 3. [ran]                  |
| 3   | A and B are committed before C when `hydrateRoot` is called after C's last byte.                                                               | Firefox, `L1-V1-ppr-afterdiv` and `L1-V1-stream-afterdiv`: 5 of 10 runs (development build), 10 of 10 runs (production build) | No                  | React hydrated A and B before `$RV` moved C into its place. Section 3. [ran]                                              |
| 4   | D is committed later than C, by up to 165 ms (development build) or 276 ms (production build). In Firefox and WebKit D follows C within 26 ms. | Chromium only                                                                                                                 | No                  | Chromium parsed D's content late in some runs. React's inline code then waits 300 ms. Section 6. [source] [ran]           |
| 5   | C is committed about 230 ms later (development build) or 290 ms later (production build) when C is inside a boundary.                          | WebKit                                                                                                                        | No                  | Not determined. Section 4.                                                                                                |
| 6   | The text of an error is `Minified React error #418` in place of a sentence.                                                                    | Production build                                                                                                              | No                  | The production build does not hold the messages. Section 5. [ran]                                                         |
| 7   | Every step of React is shorter. The server sends C earlier where it renders C for each request.                                                | Production build                                                                                                              | No                  | The production build does less work. Section 5. [ran]                                                                     |
| 8   | Playwright's `page.click` waits until the page has loaded.                                                                                     | WebKit, test driver only                                                                                                      | Not a page result   | `locator.scrollIntoViewIfNeeded` waits in WebKit. The driver of this note sends raw mouse events. Section 1. [ran]        |

## Not determined

- **Safari.** The WebKit runs used the WebKit build that Playwright installs for Linux. Safari on macOS and on iOS
  was not run. A run of `run.js` against Safari through `safaridriver`, or a manual run with the same page, would
  show whether Safari behaves the same.
- **Other versions and platforms.** One version of each browser was run, headless, on Linux. Older versions,
  Chrome and Firefox on Windows, macOS, Android, and a browser with a window were not run.
- **A minified bundle.** The production configuration uses React's production build. The bundle itself is not
  minified, and the test components are the same code. A build with `minify: true` in `build.js` would show
  whether minified code changes a result. No reason was found why it should.
- **Why WebKit needs about 230 ms more than Chromium from `$RV` to the commit of C** (section 4). A timeline
  recording in WebKit's Web Inspector would show whether the time goes to layout, to painting or to React.
- **Why Firefox sometimes hydrates A and B before `$RV` moves C** (section 3). Both are queued tasks. A trace of
  the task order in Firefox would show it.
- **How early a click works when Firefox commits A and B before C.** In those runs the click of the driver
  changed A 270 to 292 ms after the commit of A and B with the development build. That is 88 to 95 ms before C's
  commit. With the production build it changed A about 215 ms after the commit of A and B. That is 12 ms after C's
  commit. The driver needs the page's main thread to read the mark and the position of the button, so its click
  can be late. A click that is sent at a fixed time, without reading the page first, would show when Firefox
  handles it.
- **Why Chromium sometimes parses D's content tens of milliseconds after C's last element** (section 6). The
  server sends both in the same write. A trace of Chromium's parser tasks (`chrome://tracing`, category
  `blink`) would show what runs in between.
- **How often the rare orders happen.** Every case ran 5 times. The order `A B D C` of two separate roots appeared
  in 1 of 5, 0 of 5, 1 of 5 and 3 of 5 Firefox runs (two cases, two builds). More runs would give a rate. They
  would not change the finding that the order of two separate roots is not fixed.
- **Everything that ticket 15 left open and that this ticket does not cover:** a response that passes through
  compression or a proxy that buffers, nested Suspense boundaries, stylesheets and images inside a Suspense
  boundary, a click on a fallback, and React Server Components. See the last section of
  `selective-hydration-with-ppr.md`.

## Appendix: the output of every case

One block per case. Each line of numbers holds the 5 runs and their median, in milliseconds after the request. Below
the numbers are the outcomes of the 5 runs, and which parts React committed together (marks at most 3 ms apart are
joined with `+`).

### `chromium-development`

```text
$ node compare.js cases chromium-development
playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3

=== L1-V1-ppr-afterdiv   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3827  3828  3824  3825  3818  median 3825
    hydrateRoot         3832  3833  3837  3830  3831  median 3832
    commit A            4162  4155  4148  4149  4141  median 4149
    commit B            4162  4155  4149  4149  4141  median 4149
    click event         4176  4166  4159  4165  4154  median 4165
    clicked A           4179  4169  4161  4167  4157  median 4167
    commit C            4162  4155  4149  4149  4141  median 4149
    commit D            4162  4163  4167  4157  4164  median 4163
    DCL                 3878  3879  3874  3877  3868  median 3877
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B+C, D

=== L1-V1-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3826  3826  3818  3825  3829  median 3826
    hydrateRoot          113   113   113   110   111  median 113
    commit A             148   141   140   137   139  median 140
    commit B             148   141   140   137   139  median 140
    click event          158   149   152   145   145  median 149
    clicked A            161   152   155   147   148  median 152
    commit C            4110  4108  4103  4112  4109  median 4109
    commit D            4110  4108  4103  4112  4109  median 4109
    DCL                 3833  3835  3828  3836  3839  median 3835
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V1-stream-afterdiv   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3890  3896  3880  3889  3899  median 3890
    hydrateRoot         3895  3898  3887  3894  3912  median 3895
    commit A            4211  4210  4194  4196  4222  median 4210
    commit B            4211  4210  4194  4196  4222  median 4210
    click event         4222  4222  4203  4212  4233  median 4222
    clicked A           4224  4224  4206  4215  4235  median 4224
    commit C            4211  4210  4194  4196  4222  median 4210
    commit D            4233  4210  4194  4230  4241  median 4230
    DCL                 3931  3929  3892  3932  3948  median 3931
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B+C, D

=== L1-V1-stream-bootstrap   ?layout=1&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3904  3903  3894  3897  3899  median 3899
    hydrateRoot          195   181   179   175   183  median 181
    commit A             221   209   207   202   210  median 209
    commit B             222   209   207   202   211  median 209
    click event          228   216   214   210   218  median 216
    clicked A            231   219   217   212   221  median 219
    commit C            4214  4188  4174  4175  4197  median 4188
    commit D            4214  4188  4174  4175  4197  median 4188
    DCL                 3917  3911  3902  3905  3907  median 3907
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-ppr-afterdiv   ?layout=1&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    4000  4015  4020  4003  3996  median 4003
    hydrateRoot          110   123   128   113   111  median 113
    commit A             136   149   154   139   137  median 139
    commit B             137   149   154   139   137  median 139
    click event          144   156   161   146   144  median 146
    clicked A            147   159   164   149   146  median 149
    commit C            4274  4286  4296  4303  4271  median 4286
    commit D            4274  4286  4296  4303  4271  median 4286
    DCL                 4006  4024  4030  4021  4006  median 4021
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-ppr-bootstrap   ?layout=1&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    4000  3996  4001  3997  3996  median 3997
    hydrateRoot          115   110   110   115   111  median 111
    commit A             141   136   137   141   137  median 137
    commit B             141   137   137   141   137  median 137
    click event          153   144   144   149   145  median 145
    clicked A            156   146   147   151   147  median 147
    commit C            4272  4273  4278  4275  4281  median 4275
    commit D            4272  4273  4278  4275  4281  median 4275
    DCL                 4010  4006  4010  4007  4004  median 4007
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-stream-afterdiv   ?layout=1&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    4000  3994  3991  3997  3993  median 3994
    hydrateRoot          111   111   111   113   109  median 111
    commit A             139   137   138   139   136  median 138
    commit B             139   137   138   139   136  median 138
    click event          146   144   146   148   143  median 146
    clicked A            149   146   148   150   146  median 148
    commit C            4306  4268  4269  4274  4267  median 4269
    commit D            4306  4268  4269  4274  4267  median 4269
    DCL                 4018  4003  3997  4003  4003  median 4003
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-stream-bootstrap   ?layout=1&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3993  4000  4016  4003  4012  median 4003
    hydrateRoot          112   114   128   115   117  median 115
    commit A             139   140   154   141   144  median 141
    commit B             139   141   154   141   144  median 141
    click event          146   147   161   148   151  median 148
    clicked A            149   150   164   151   154  median 151
    commit C            4272  4279  4323  4280  4289  median 4280
    commit D            4272  4279  4323  4280  4289  median 4280
    DCL                 4001  4009  4027  4013  4023  median 4013
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L2-V1-ppr-afterdiv   ?layout=2&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3825  3821  3827  3826  3821  median 3825
    hydrateRoot         3837  3825  3839  3829  3826  median 3829
    commit A            4010  4007  4006  4002  4005  median 4006
    commit B            4010  4007  4006  4002  4005  median 4006
    click event         4026  4023  4021  4018  4021  median 4021
    clicked A           4028  4025  4024  4021  4024  median 4024
    commit C            4010  4007  4006  4002  4005  median 4006
    commit D            4166  4159  4166  4162  4160  median 4162
    DCL                 4011  4008  4007  4003  4006  median 4007
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-ppr-bootstrap   ?layout=2&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3825  3828  3818  3815  3824  median 3824
    hydrateRoot         3829  3832  3822  3819  3828  median 3828
    commit A            4013  4013  4004  4005  4006  median 4006
    commit B            4014  4013  4004  4005  4006  median 4006
    click event         4029  4030  4020  4021  4021  median 4021
    clicked A           4032  4032  4022  4023  4024  median 4024
    commit C            4014  4013  4005  4005  4006  median 4006
    commit D            4163  4166  4157  4152  4163  median 4163
    DCL                 4015  4014  4006  4006  4007  median 4007
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-stream-afterdiv   ?layout=2&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3889  3885  3873  3879  3888  median 3885
    hydrateRoot         3893  3890  3877  3891  3893  median 3891
    commit A            4082  4073  4061  4071  4072  median 4072
    commit B            4082  4073  4061  4071  4072  median 4072
    click event         4099  4088  4076  4086  4088  median 4088
    clicked A           4101  4091  4079  4089  4090  median 4090
    commit C            4082  4073  4061  4071  4072  median 4072
    commit D            4228  4221  4212  4218  4227  median 4221
    DCL                 4083  4074  4062  4072  4073  median 4073
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-stream-bootstrap   ?layout=2&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3883  3875  3884  3875  3881  median 3881
    hydrateRoot         3895  3879  3885  3879  3887  median 3885
    commit A            4079  4057  4044  4059  4067  median 4059
    commit B            4079  4057  4044  4059  4067  median 4059
    click event         4095  4073  4056  4075  4082  median 4075
    clicked A           4098  4075  4058  4077  4085  median 4077
    commit C            4079  4057  4044  4059  4067  median 4059
    commit D            4221  4214  4052  4208  4221  median 4214
    DCL                 4080  4059  4045  4060  4068  median 4060
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-ppr-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3984  3999  4003  4000  3999  median 3999
    hydrateRoot          110   110   111   110   109  median 110
    commit A             259   259   264   259   254  median 259
    commit B             259   259   264   259   254  median 259
    click event          405   407   409   405   401  median 405
    clicked A            407   409   411   407   403  median 407
    commit C             259   259   264   259   255  median 259
    commit D             259   259   264   259   255  median 259
    DCL                 3988  4043  4047  4045  4012  median 4043
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 6800, not hidden 6800, #sec-C elements 2
    commits grouped as: A+B+C+D

=== L2-V2-ppr-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3993  3992  3990  4005  3990  median 3992
    hydrateRoot         4005  3996  3994  4008  3993  median 3996
    commit A            4168  4171  4167  4190  4167  median 4168
    commit B            4168  4172  4167  4190  4167  median 4168
    click event         4347  4349  4342  4368  4343  median 4347
    clicked A           4349  4351  4345  4370  4346  median 4349
    commit C            4168  4172  4167  4190  4167  median 4168
    commit D            4168  4172  4167  4190  4167  median 4168
    DCL                 4329  4331  4326  4348  4324  median 4329
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 6800, not hidden 6800, #sec-C elements 2
    commits grouped as: A+B+C+D

=== L2-V2-ppr-inside-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv&resumeFirst=inside   click=A   runs=5
    C last byte sent    3899  3905  3911  3901  3907  median 3905
    hydrateRoot         3904  3906  3915  3913  3911  median 3911
    commit A            4082  4069  4096  4090  4094  median 4090
    commit B            4082  4069  4096  4090  4094  median 4090
    click event         4098  4080  4112  4106  4109  median 4106
    clicked A           4100  4083  4114  4108  4112  median 4108
    commit C            4082  4069  4096  4090  4094  median 4090
    commit D            4236  4076  4249  4229  4244  median 4236
    DCL                 4083  4070  4097  4091  4095  median 4091
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-ppr-inside-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap&resumeFirst=inside   click=A   runs=5
    C last byte sent    3908  3910  3906  3896  3896  median 3906
    hydrateRoot         3913  3914  3910  3900  3901  median 3910
    commit A            4080  4095  4094  4082  4086  median 4086
    commit B            4080  4095  4094  4082  4086  median 4086
    click event         4096  4110  4110  4097  4103  median 4103
    clicked A           4099  4113  4112  4100  4106  median 4106
    commit C            4080  4095  4094  4082  4086  median 4086
    commit D            4245  4240  4243  4234  4234  median 4240
    DCL                 4081  4096  4095  4083  4087  median 4087
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-stream-afterdiv   ?layout=2&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3901  3889  3902  3891  3895  median 3895
    hydrateRoot         3905  3890  3906  3896  3900  median 3900
    commit A            4088  4052  4103  4079  4082  median 4082
    commit B            4088  4052  4103  4079  4082  median 4082
    click event         4104  4064  4119  4094  4098  median 4098
    clicked A           4106  4066  4121  4097  4100  median 4100
    commit C            4088  4052  4103  4079  4082  median 4082
    commit D            4238  4059  4241  4231  4234  median 4234
    DCL                 4089  4053  4104  4080  4083  median 4083
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-stream-bootstrap   ?layout=2&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3889  3906  3898  3891  3898  median 3898
    hydrateRoot         3893  3910  3902  3895  3903  median 3902
    commit A            4076  4092  4090  4078  4085  median 4085
    commit B            4076  4092  4090  4078  4085  median 4085
    click event         4092  4108  4106  4094  4100  median 4100
    clicked A           4094  4110  4109  4097  4102  median 4102
    commit C            4076  4092  4090  4078  4085  median 4085
    commit D            4226  4243  4235  4229  4236  median 4235
    DCL                 4077  4093  4091  4080  4086  median 4086
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L3-V1-ppr-afterdiv   ?layout=3&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3834  3832  3830  3828  3830  median 3830
    hydrateRoot          110   110   114   112   110  median 110
    commit A             142   143   146   144   143  median 143
    commit B             144   145   148   146   145  median 145
    click event          149   150   152   151   149  median 150
    clicked A            151   152   155   154   152  median 152
    commit C            4013  4014  4009  4005  4008  median 4009
    commit D            4019  4021  4015  4012  4015  median 4015
    DCL                 4013  4014  4009  4005  4008  median 4009
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V1-stream-afterdiv   ?layout=3&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3898  3890  3890  3896  3886  median 3890
    hydrateRoot          175   171   170   172   171  median 171
    commit A             207   203   202   204   204  median 204
    commit B             209   205   204   207   207  median 207
    click event          213   209   208   211   211  median 211
    clicked A            216   212   211   214   213  median 213
    commit C            4062  4069  4069  4077  4049  median 4069
    commit D            4066  4076  4076  4084  4056  median 4076
    DCL                 3914  4069  4070  4078  4049  median 4069
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V2-ppr-afterdiv   ?layout=3&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    4003  3998  3996  4019  3989  median 3998
    hydrateRoot          114   110   110   124   114  median 114
    commit A             139   133   133   147   138  median 138
    commit B             141   135   135   149   140  median 140
    click event          146   140   143   154   146  median 146
    clicked A            150   143   146   157   149  median 149
    commit C            4282  4303  4268  4326  4293  median 4293
    commit D            4284  4304  4270  4328  4295  median 4295
    DCL                 4013  4018  4000  4031  4007  median 4013
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V2-stream-afterdiv   ?layout=3&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    4000  4010  3995  3991  3998  median 3998
    hydrateRoot          109   113   114   112   109  median 112
    commit A             132   137   137   136   132  median 136
    commit B             134   139   140   139   134  median 139
    click event          139   144   144   146   139  median 144
    clicked A            142   147   147   149   142  median 147
    commit C            4287  4298  4272  4267  4272  median 4272
    commit D            4289  4300  4274  4269  4274  median 4274
    DCL                 4008  4020  4005  4001  4002  median 4005
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== P3-inline-boundary-last-ppr-early   ?layout=4&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3827  3818  3829  3826  3826  median 3826
    hydrateRoot          307   308   309   307   309  median 308
    commit A             597   585   584   579   594  median 585
    commit B             597   585   584   579   594  median 585
    click event          730   718   715   710   730  median 718
    clicked A            733   722   718   712   733  median 722
    commit C             597   585   584   579   594  median 585
    commit D            3852  3844  3854  3850  3852  median 3852
    DCL                 3834  3826  3851  3847  3834  median 3834
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== P3-inline-boundary-last-stream-early   ?layout=4&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3890  3886  3873  3882  3897  median 3886
    hydrateRoot          371   366   367   370   371  median 370
    commit A             643   642   648   662   649  median 648
    commit B             644   642   648   663   649  median 648
    click event          773   770   776   795   783  median 776
    clicked A            775   772   778   798   786  median 778
    commit C             644   642   648   663   649  median 648
    commit D            3913  3909  3898  3906  3921  median 3909
    DCL                 3910  3906  3894  3903  3918  median 3906
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== P3-inline-boundary-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap&pcs=1000000000   click=A   runs=5
    C last byte sent    3824  3824  3828  3822  3823  median 3824
    hydrateRoot         3825  3836  3840  3826  3827  median 3827
    commit A            4001  4036  4033  4026  4032  median 4032
    commit B            4001  4037  4034  4026  4032  median 4032
    click event         4007  4046  4039  4033  4038  median 4038
    clicked A           4010  4048  4042  4036  4041  median 4041
    commit C            4001  4037  4034  4026  4032  median 4032
    commit D            4001  4162  4167  4160  4160  median 4160
    DCL                 3855  3879  3883  3878  3879  median 3879
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B+C, D

=== P3-inline-boundary-ppr-early   ?layout=1&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3828  3823  3823  3834  3830  median 3828
    hydrateRoot          309   307   308   307   307  median 307
    commit A             481   468   484   477   482  median 481
    commit B             481   468   484   477   482  median 481
    click event          615   601   615   609   619  median 615
    clicked A            617   604   618   612   622  median 617
    commit C             481   468   484   477   482  median 481
    commit D             481   468   484   477   482  median 481
    DCL                 3841  3832  3837  3848  3834  median 3837
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-inline-boundary-stream-early   ?layout=1&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3891  3882  3885  3890  3894  median 3890
    hydrateRoot          367   369   367   368   372  median 368
    commit A             526   518   535   538   546  median 535
    commit B             526   518   535   538   546  median 535
    click event          657   650   669   669   680  median 669
    clicked A            660   653   672   672   682  median 672
    commit C             526   518   535   538   546  median 535
    commit D             526   518   535   538   546  median 535
    DCL                 3898  3896  3889  3902  3906  median 3898
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-outlined-ppr-early   ?layout=1&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3836  3832  3827  3830  3830  median 3830
    hydrateRoot          308   307   307   307   308  median 307
    commit A             346   351   353   353   355  median 353
    commit B             346   351   354   353   355  median 353
    click event          353   358   360   359   361  median 359
    clicked A            355   360   363   362   364  median 362
    commit C            4112  4116  4109  4112  4114  median 4112
    commit D            4112  4116  4109  4112  4114  median 4112
    DCL                 3846  3840  3837  3838  3841  median 3840
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== P3-outside-ppr-early   ?layout=2&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3818  3819  3825  3829  3825  median 3825
    hydrateRoot          308   305   307   307   306  median 307
    commit A             564   564   566   566   564  median 564
    commit B             564   564   566   566   564  median 564
    click event          698   700   703   703   700  median 700
    clicked A            701   703   706   706   702  median 703
    commit C             565   564   566   566   564  median 565
    commit D             565   564   566   566   564  median 565
    DCL                 3845  3828  3830  3837  3834  median 3834
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-outside-stream-early   ?layout=2&variant=1&mode=stream&start=early   click=A   runs=5
    C last byte sent    3884  3887  3888  3890  3884  median 3887
    hydrateRoot          370   363   365   368   368  median 368
    commit A             624   612   621   625   621  median 621
    commit B             624   612   621   625   621  median 621
    click event          760   746   754   759   753  median 754
    clicked A            763   748   756   761   755  median 756
    commit C             624   612   621   625   621  median 621
    commit D             624   613   621   625   621  median 621
    DCL                 3897  3899  3896  3902  3897  median 3897
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-root-C-early   ?layout=3&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3827  3825  3823  3833  3822  median 3825
    hydrateRoot          306   306   308   308   308  median 308
    commit A             328   353   354   355   352  median 353
    commit B             330   355   356   357   354  median 355
    click event          663   687   681   686   684  median 684
    clicked A            667   691   685   689   688  median 688
    commit C             542   564   561   563   562  median 562
    DCL                 3835  3834  3836  3847  3836  median 3836
    runs 1,2,3,4,5:
        commits in order: A B C
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== P4-resume-output-missing   ?layout=1&variant=2&mode=ppr&start=bootstrap&drop=1   click=A   runs=5
    hydrateRoot          117   108   108   108   107  median 108
    commit A             277   265   269   266   267  median 267
    commit B             277   265   269   267   267  median 267
    click event          410   398   404   402   399  median 402
    clicked A            412   400   406   404   401  median 404
    commit C             277   265   269   267   267  median 267
    commit D             277   265   269   267   267  median 267
    DCL                  140   130   130   131   130  median 130
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #419; React error #419
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P5-early-click-A-ppr   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A-early   runs=5
    C last byte sent    3829  3827  3826  3822  3824  median 3826
    hydrateRoot         3841  3840  3831  3827  3829  median 3831
    commit A            4004  3998  3991  3873  3995  median 3995
    commit B            4175  4156  4146  4160  4154  median 4156
    click event         4006  4000  3992  3874  3996  median 3996
    clicked A           4008  4002  3994  3877  3999  median 3999
    commit C            4175  4156  4146  4160  4154  median 4156
    commit D            4175  4164  4159  4183  4154  median 4164
    DCL                 4107  4098  4083  4097  4084  median 4097
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A, B+C+D  |  A, B+C, D

=== P5-early-click-A-stream   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A-early   runs=5
    C last byte sent    3884  3879  3884  3873  3884  median 3884
    hydrateRoot         3897  3892  3889  3885  3889  median 3889
    commit A            4053  4052  4040  4048  4062  median 4052
    commit B            4211  4210  4205  4203  4231  median 4210
    click event         4054  4053  4041  4049  4063  median 4053
    clicked A           4057  4055  4043  4051  4066  median 4055
    commit C            4211  4210  4205  4203  4231  median 4210
    commit D            4219  4217  4205  4203  4231  median 4217
    DCL                 4154  4149  4050  4145  4162  median 4149
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A, B+C+D  |  A, B+C, D

=== P5-ppr-click-D   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    C last byte sent      21    21    21    21    22  median 21
    hydrateRoot          634   629   628   635   637  median 634
    commit A            2169  2161  2160  2168  2171  median 2168
    commit B            2169  2161  2160  2169  2171  median 2169
    click event          960   953   951   960   962  median 960
    clicked D           1263  1255  1254  1262  1264  median 1262
    commit C            2169  2161  2160  2169  2171  median 2169
    commit D             959   951   950   958   960  median 958
    DCL                  121   123   119   119   122  median 121
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: D, A+B+C

=== P5-ppr-no-click   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    C last byte sent      21    21    20    21    21  median 21
    hydrateRoot          636   635   642   632   635  median 635
    commit A            1875  1862  1869  1858  1862  median 1862
    commit B            1875  1862  1869  1858  1862  median 1862
    commit C            1875  1862  1869  1858  1862  median 1862
    commit D            1876  1862  1869  1858  1862  median 1862
    DCL                  120   119   127   126   120  median 120
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P5-stream-click-D   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    C last byte sent      22    22    21    21    21  median 21
    hydrateRoot          632   635   635   634   638  median 635
    commit A            2166  2192  2169  2168  2192  median 2169
    commit B            2166  2192  2169  2168  2192  median 2169
    click event          957   983   960   959   983  median 960
    clicked D           1260  1286  1263  1262  1286  median 1263
    commit C            2166  2192  2169  2168  2192  median 2169
    commit D             956   982   959   958   982  median 959
    DCL                  120   119   119   120   123  median 120
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: D, A+B+C

=== P5-stream-no-click   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    C last byte sent      22    21    21    20    21  median 21
    hydrateRoot          637   637   635   627   631  median 635
    commit A            1885  1864  1861  1857  1855  median 1861
    commit B            1885  1864  1861  1857  1855  median 1861
    commit C            1885  1864  1861  1857  1856  median 1861
    commit D            1885  1864  1861  1857  1856  median 1861
    DCL                  121   122   119   121   119  median 121
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: A+B+C+D
```

### `firefox-development`

```text
$ node compare.js cases firefox-development
playwright 1.58.2, firefox 146.0.1 (headless), node v24.22.3

=== L1-V1-ppr-afterdiv   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3828  3818  3825  3813  3824  median 3824
    hydrateRoot         3836  3823  3830  3815  3828  median 3828
    commit A            4153  4132  4147  3827  4132  median 4132
    commit B            4153  4132  4147  3827  4132  median 4132
    click event         4191  4157  4184  4114  4162  median 4162
    clicked A           4194  4159  4187  4117  4164  median 4164
    commit C            4153  4132  4147  4212  4132  median 4147
    commit D            4153  4132  4147  4212  4132  median 4147
    DCL                 3856  3841  3848  3821  3847  median 3847
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B, C+D

=== L1-V1-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3822  3829  3824  3819  3813  median 3822
    hydrateRoot          352   102   105   102   105  median 105
    commit A             375   121   125   121   125  median 125
    commit B             375   122   125   121   125  median 125
    click event          420   154   157   148   161  median 157
    clicked A            424   156   159   150   163  median 159
    commit C            4127  4125  4141  4137  4127  median 4127
    commit D            4127  4126  4141  4137  4127  median 4127
    DCL                 3826  3831  3837  3832  3817  median 3831
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V1-stream-afterdiv   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3889  3885  3892  3906  3884  median 3889
    hydrateRoot         3892  3890  3895  3910  3891  median 3892
    commit A            4202  3919  3908  3943  3908  median 3919
    commit B            4202  3919  3908  3943  3908  median 3919
    click event         4233  4208  4175  4211  4184  median 4208
    clicked A           4234  4211  4178  4218  4187  median 4211
    commit C            4202  4306  4270  4313  4275  median 4275
    commit D            4202  4306  4270  4313  4275  median 4275
    DCL                 3910  3909  3902  3930  3902  median 3909
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B, C+D

=== L1-V1-stream-bootstrap   ?layout=1&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3899  3892  3883  3905  3915  median 3899
    hydrateRoot          172   165   158   181   177  median 172
    commit A             191   183   179   200   197  median 191
    commit B             191   183   179   200   197  median 191
    click event          225   220   213   236   228  median 225
    clicked A            228   222   216   239   230  median 228
    commit C            4199  4209  4198  4215  4235  median 4209
    commit D            4199  4209  4198  4215  4235  median 4209
    DCL                 3904  3898  3890  3910  3928  median 3904
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-ppr-afterdiv   ?layout=1&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3993  3998  3994  3997  3995  median 3995
    hydrateRoot          152   147   147   151   146  median 147
    commit A             166   165   165   168   163  median 165
    commit B             166   165   165   168   163  median 165
    click event          193   198   188   207   193  median 193
    clicked A            196   200   190   210   196  median 196
    commit C            4297  4291  4314  4284  4303  median 4297
    commit D            4297  4291  4314  4284  4303  median 4297
    DCL                 3998  4002  3999  3998  3999  median 3999
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-ppr-bootstrap   ?layout=1&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3997  3997  3996  3992  3994  median 3996
    hydrateRoot          159   153   153   151   154  median 153
    commit A             176   169   165   164   166  median 166
    commit B             176   169   165   164   166  median 166
    click event          210   206   197   193   196  median 197
    clicked A            213   208   200   196   198  median 200
    commit C            4289  4309  4311  4304  4295  median 4304
    commit D            4289  4309  4311  4304  4295  median 4304
    DCL                 3999  4001  4002  3998  4000  median 4000
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-stream-afterdiv   ?layout=1&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3994  3990  3995  3993  4003  median 3994
    hydrateRoot          160   148   146   146   153  median 148
    commit A             173   163   164   164   169  median 164
    commit B             173   163   164   164   169  median 164
    click event          201   192   202   186   202  median 201
    clicked A            203   196   205   189   204  median 203
    commit C            4271  4287  4300  4304  4305  median 4300
    commit D            4271  4287  4300  4304  4305  median 4300
    DCL                 3995  3994  3999  3997  4007  median 3997
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-stream-bootstrap   ?layout=1&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    4002  3998  3988  3996  4005  median 3998
    hydrateRoot          147   154   148   147   155  median 148
    commit A             159   166   160   166   173  median 166
    commit B             159   166   160   166   173  median 166
    click event          192   194   195   193   202  median 194
    clicked A            194   198   197   196   205  median 197
    commit C            4291  4308  4304  4291  4318  median 4304
    commit D            4291  4308  4304  4291  4318  median 4304
    DCL                 4004  4001  4000  4001  4010  median 4001
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L2-V1-ppr-afterdiv   ?layout=2&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3820  3815  3820  3813  3825  median 3820
    hydrateRoot         3822  3820  3824  3815  3828  median 3822
    commit A            3936  3952  3953  3938  3962  median 3952
    commit B            3936  3952  3953  3938  3962  median 3952
    click event         3984  3994  3999  3971  3995  median 3994
    clicked A           3986  3996  4001  3974  3998  median 3996
    commit C            3936  3953  3953  3938  3962  median 3953
    commit D            3951  3968  3969  3951  3971  median 3968
    DCL                 3942  3960  3960  3945  3962  median 3960
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-ppr-bootstrap   ?layout=2&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3815  3824  3820  3821  3823  median 3821
    hydrateRoot         3819  3828  3823  3824  3827  median 3824
    commit A            3952  3962  3958  3955  3945  median 3955
    commit B            3952  3962  3958  3955  3945  median 3955
    click event         3988  3993  3987  3992  3982  median 3988
    clicked A           3991  3994  3989  3995  3984  median 3991
    commit C            3952  3962  3958  3955  3946  median 3955
    commit D            3962  3968  3965  3962  3959  median 3962
    DCL                 3952  3962  3959  3956  3953  median 3956
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-stream-afterdiv   ?layout=2&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3871  3877  3884  3873  3872  median 3873
    hydrateRoot         3873  3881  3887  3878  3877  median 3878
    commit A            3987  4010  4020  4006  4012  median 4010
    commit B            3987  4010  4020  4006  4012  median 4010
    click event         4030  4055  4067  4056  4053  median 4055
    clicked A           4033  4058  4068  4058  4055  median 4058
    commit C            3987  4010  4020  4006  4012  median 4010
    commit D            4001  4023  4033  4020  4026  median 4023
    DCL                 3994  4017  4027  4014  4019  median 4017
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-stream-bootstrap   ?layout=2&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3890  3887  3885  3876  3876  median 3885
    hydrateRoot         3894  3889  3886  3878  3878  median 3886
    commit A            4029  4016  4026  4003  3988  median 4016
    commit B            4029  4016  4026  4003  3989  median 4016
    click event         4063  4057  4067  4058  4024  median 4058
    clicked A           4065  4058  4071  4061  4027  median 4061
    commit C            4029  4016  4026  4003  3989  median 4016
    commit D            4036  4022  4033  4019  4002  median 4022
    DCL                 4029  4016  4027  4012  3996  median 4016
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-ppr-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3993  3992  4005  3986  3991  median 3992
    hydrateRoot          144   150   163   145   151  median 150
    commit A             257   274   277   263   261  median 263
    commit B             257   274   277   263   261  median 263
    click event          468   479   496   460   473  median 473
    clicked A            471   481   499   462   475  median 475
    commit C             257   274   277   263   261  median 263
    commit D             257   274   277   263   261  median 263
    DCL                 3996  3996  4011  3989  4004  median 3996
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 6800, not hidden 6800, #sec-C elements 2
    commits grouped as: A+B+C+D

=== L2-V2-ppr-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3992  3982  3993  3991  3987  median 3991
    hydrateRoot         3995  3985  3995  3994  3991  median 3994
    commit A            4121  4124  4132  4126  4117  median 4124
    commit B            4122  4124  4132  4126  4117  median 4124
    click event         4322  4317  4325  4322  4314  median 4322
    clicked A           4324  4319  4327  4324  4317  median 4324
    commit C            4122  4124  4132  4126  4117  median 4124
    commit D            4122  4124  4132  4126  4117  median 4124
    DCL                 4281  4282  4289  4127  4273  median 4281
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 6800, not hidden 6800, #sec-C elements 2
    commits grouped as: A+B+C+D

=== L2-V2-ppr-inside-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv&resumeFirst=inside   click=A   runs=5
    C last byte sent    3895  3892  3890  3890  3902  median 3892
    hydrateRoot         3899  3896  3891  3894  3905  median 3896
    commit A            4023  4034  4001  4029  4032  median 4029
    commit B            4023  4034  4001  4029  4032  median 4029
    click event         4059  4061  4043  4060  4076  median 4060
    clicked A           4062  4064  4046  4063  4079  median 4063
    commit C            4023  4034  4001  4029  4032  median 4029
    commit D            4037  4047  4019  4038  4049  median 4038
    DCL                 4031  4035  4007  4029  4039  median 4031
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-ppr-inside-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap&resumeFirst=inside   click=A   runs=5
    C last byte sent    3894  3897  3891  3897  3890  median 3894
    hydrateRoot         3898  3900  3893  3899  3891  median 3898
    commit A            4026  4031  4014  4060  4025  median 4026
    commit B            4026  4031  4015  4060  4025  median 4026
    click event         4074  4063  4057  4099  4058  median 4063
    clicked A           4076  4065  4058  4101  4060  median 4065
    commit C            4026  4031  4015  4060  4025  median 4026
    commit D            4042  4037  4022  4067  4033  median 4037
    DCL                 4034  4032  4015  4061  4025  median 4032
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-stream-afterdiv   ?layout=2&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3898  3889  3903  3894  3901  median 3898
    hydrateRoot         3903  3892  3906  3899  3904  median 3903
    commit A            4030  4016  4032  4036  4045  median 4032
    commit B            4030  4017  4032  4036  4045  median 4032
    click event         4078  4044  4082  4069  4074  median 4074
    clicked A           4080  4047  4085  4071  4076  median 4076
    commit C            4030  4017  4032  4036  4045  median 4032
    commit D            4044  4024  4046  4043  4055  median 4044
    DCL                 4038  4017  4039  4036  4046  median 4038
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-stream-bootstrap   ?layout=2&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3903  3901  3898  3896  3899  median 3899
    hydrateRoot         3907  3905  3903  3896  3900  median 3903
    commit A            4048  4032  4043  4011  4022  median 4032
    commit B            4048  4032  4043  4011  4022  median 4032
    click event         4091  4078  4071  4042  4057  median 4071
    clicked A           4093  4081  4073  4044  4060  median 4073
    commit C            4048  4032  4043  4011  4022  median 4032
    commit D            4054  4048  4049  4018  4036  median 4048
    DCL                 4048  4039  4044  4012  4029  median 4039
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L3-V1-ppr-afterdiv   ?layout=3&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3829  3823  3829  3827  3824  median 3827
    hydrateRoot          109   108    97   110   106  median 108
    commit A             134   118   106   121   116  median 118
    commit B             139   138   110   124   135  median 135
    click event          162   164   154   172   163  median 163
    clicked A            164   167   158   173   165  median 165
    commit C            3952  3968  3958  3946  3970  median 3958
    commit D            3966  3975  3972  3960  3977  median 3972
    DCL                 3959  3969  3965  3953  3970  median 3965
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V1-stream-afterdiv   ?layout=3&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3879  3885  3881  3872  3888  median 3881
    hydrateRoot          155   162   168   168   159  median 162
    commit A             174   186   178   192   183  median 183
    commit B             179   190   198   196   186  median 190
    click event          215   210   227   218   208  median 215
    clicked A            217   213   228   221   210  median 217
    commit C            3997  4028  3995  3988  4031  median 3997
    commit D            4011  4037  4010  4001  4040  median 4011
    DCL                 4004  4029  4002  3995  4032  median 4004
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V2-ppr-afterdiv   ?layout=3&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3993  3989  4014  4014  3995  median 3995
    hydrateRoot          148   146   166   168   144  median 148
    commit A             159   158   176   183   154  median 159
    commit B             163   165   184   187   157  median 165
    click event          192   192   206   216   187  median 192
    clicked A            193   194   208   218   189  median 194
    commit C            4312  4281  4324  4344  4312  median 4312
    commit D            4315  3999  4328  4347  4315  median 4315
    DCL                 3996  3993  4018  4018  3999  median 3999
    runs 1,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    runs 2:
        commits in order: A B D C
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V2-stream-afterdiv   ?layout=3&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3996  3999  4005  4003  4003  median 4003
    hydrateRoot          149   151   157   161   150  median 151
    commit A             160   165   169   172   165  median 165
    commit B             168   168   176   176   167  median 168
    click event          191   201   198   206   198  median 198
    clicked A            193   203   200   208   200  median 200
    commit C            4303  4327  4319  4318  4295  median 4318
    commit D            4306  4330  4322  4322  4298  median 4322
    DCL                 4001  4004  4009  4008  4007  median 4007
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== P3-inline-boundary-last-ppr-early   ?layout=4&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3823  3821  3826  3822  3821  median 3822
    hydrateRoot          325   323   322   323   321  median 323
    commit A             522   531   532   520   502  median 522
    commit B             522   531   532   520   502  median 522
    click event          711   714   723   702   692  median 711
    clicked A            713   716   726   705   695  median 713
    commit C             522   531   532   520   502  median 522
    commit D            3850  3847  3861  3858  3846  median 3850
    DCL                 3828  3827  3827  3826  3825  median 3827
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== P3-inline-boundary-last-stream-early   ?layout=4&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3892  3890  3878  3890  3886  median 3890
    hydrateRoot          394   388   385   387   388  median 388
    commit A             594   587   592   586   606  median 592
    commit B             594   587   592   586   606  median 592
    click event          786   766   775   765   795  median 775
    clicked A            788   768   777   767   798  median 777
    commit C             594   587   592   586   607  median 592
    commit D            3927  3905  3916  3915  3918  median 3916
    DCL                 3897  3895  3882  3896  3890  median 3895
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== P3-inline-boundary-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap&pcs=1000000000   click=A   runs=5
    C last byte sent    3819  3824  3821  3819  3819  median 3819
    hydrateRoot         3823  3828  3823  3823  3823  median 3823
    commit A            3969  3987  3973  3980  3979  median 3979
    commit B            3969  3987  3973  3980  3979  median 3979
    click event         3996  4014  3995  4007  4010  median 4007
    clicked A           3998  4016  3996  4009  4012  median 4009
    commit C            3969  3987  3973  3980  3979  median 3979
    commit D            3969  3987  3973  3980  3979  median 3979
    DCL                 3846  3857  3842  3855  3849  median 3849
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-inline-boundary-ppr-early   ?layout=1&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3824  3817  3825  3828  3827  median 3825
    hydrateRoot          323   321   320   320   321  median 321
    commit A             449   437   435   432   435  median 435
    commit B             449   437   435   432   435  median 435
    click event          628   622   619   628   630  median 628
    clicked A            630   624   623   631   633  median 630
    commit C             449   437   435   432   435  median 435
    commit D             450   437   435   432   435  median 435
    DCL                 3824  3821  3830  3837  3832  median 3830
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-inline-boundary-stream-early   ?layout=1&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3889  3881  3880  3878  3887  median 3881
    hydrateRoot          390   387   383   386   388  median 387
    commit A             526   509   514   497   518  median 514
    commit B             526   509   514   497   518  median 514
    click event          719   695   711   689   699  median 699
    clicked A            722   698   715   693   702  median 702
    commit C             526   509   514   497   518  median 514
    commit D             526   509   514   497   518  median 514
    DCL                 3891  3885  3884  3882  3893  median 3885
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-outlined-ppr-early   ?layout=1&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3827  3831  3827  3822  3827  median 3827
    hydrateRoot          324   324   322   323   325  median 324
    commit A             350   349   348   351   351  median 350
    commit B             350   349   348   351   352  median 350
    click event          381   377   377   381   384  median 381
    clicked A            383   379   380   383   386  median 383
    commit C            4110  4151  4153  4117  4126  median 4126
    commit D            4110  4151  4153  4117  4126  median 4126
    DCL                 3829  3838  3834  3822  3831  median 3831
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== P3-outside-ppr-early   ?layout=2&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3821  3822  3824  3824  3821  median 3822
    hydrateRoot          324   322   324   324   326  median 324
    commit A             494   507   509   499   515  median 507
    commit B             494   507   509   499   515  median 507
    click event          684   699   698   685   716  median 698
    clicked A            686   702   700   687   718  median 700
    commit C             494   507   509   499   515  median 507
    commit D             494   507   509   499   515  median 507
    DCL                 3828  3825  3830  3827  3825  median 3827
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-outside-stream-early   ?layout=2&variant=1&mode=stream&start=early   click=A   runs=5
    C last byte sent    3883  3879  3884  3885  3882  median 3883
    hydrateRoot          389   383   382   384   382  median 383
    commit A             562   564   569   553   554  median 562
    commit B             562   564   569   553   554  median 562
    click event          749   750   751   752   740  median 750
    clicked A            751   752   754   754   742  median 752
    commit C             562   564   569   553   554  median 562
    commit D             562   564   569   553   554  median 562
    DCL                 3888  3881  3891  3889  3886  median 3888
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-root-C-early   ?layout=3&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3820  3822  3818  3812  3814  median 3818
    hydrateRoot          321   325   322   321   321  median 321
    commit A             326   358   339   326   326  median 326
    commit B             330   362   357   338   329  median 338
    click event          662   687   687   713   679  median 687
    clicked A            664   690   691   715   681  median 690
    commit C             491   514   515   515   483  median 514
    DCL                 3826  3828  3821  3815  3817  median 3821
    runs 1,2,3,4,5:
        commits in order: A B C
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== P4-resume-output-missing   ?layout=1&variant=2&mode=ppr&start=bootstrap&drop=1   click=A   runs=5
    hydrateRoot          103   105    99    99    97  median 99
    commit A             392   397   386   400   382  median 392
    commit B             392   398   386   400   383  median 392
    click event          423   428   421   425   416  median 423
    clicked A            425   430   423   427   417  median 425
    commit C             223   228   218   222   217  median 222
    commit D             223   228   218   223   217  median 223
    DCL                  116   115   108   108   111  median 111
    runs 1,2,3,4,5:
        commits in order: C D A B
        errors: React error #419; React error #419
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: C+D, A+B

=== P5-early-click-A-ppr   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A-early   runs=5
    C last byte sent    3825  3828  3827  3825  3824  median 3825
    hydrateRoot         3831  3831  3833  3833  3830  median 3831
    commit A            3863  4044  4023  3865  3858  median 3865
    commit B            4191  4203  4184  4186  4180  median 4186
    click event         4078  4101  4072  4074  4061  median 4074
    clicked A           4080  4104  4074  4078  4065  median 4078
    commit C            4191  4203  4185  4186  4180  median 4186
    commit D            4191  4203  4185  4186  4181  median 4186
    DCL                 3855  3839  3849  3859  3850  median 3850
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A, B+C+D

=== P5-early-click-A-stream   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A-early   runs=5
    C last byte sent    3889  3887  3881  3881  3889  median 3887
    hydrateRoot         3894  3892  3886  3886  3895  median 3892
    commit A            3924  4118  3916  3915  3924  median 3924
    commit B            4214  4277  3916  3932  4211  median 4211
    click event         4100  4163  4134  4120  4098  median 4120
    clicked A           4103  4166  4137  4122  4101  median 4122
    commit C            4214  4277  4248  4231  4211  median 4231
    commit D            4214  4277  4248  4231  4211  median 4231
    DCL                 3916  3908  3903  3906  3917  median 3908
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D  |  A, B+C+D  |  A, B, C+D

=== P5-ppr-click-D   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    C last byte sent      21    21    20    21    22  median 21
    hydrateRoot          633   629   636   630   629  median 630
    commit A            2779  2782  2788  2779  3064  median 2782
    commit B            2779  2782  2788  2779  3064  median 2782
    click event         1570  1570  1579  1569  1855  median 1570
    clicked D           1872  1873  1882  1872  2157  median 1873
    commit C            2779  2782  2788  2779  3064  median 2782
    commit D            1260  1258  1267  1257  1543  median 1260
    DCL                  110   104   110   105   114  median 110
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: D, A+B+C

=== P5-ppr-no-click   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    C last byte sent      21    22    21    21    21  median 21
    hydrateRoot          621   632   629   624   633  median 629
    commit A            1834  1859  1861  1853  1850  median 1853
    commit B            1834  1859  1862  1853  1851  median 1853
    commit C            1834  1859  1862  1853  1851  median 1853
    commit D            1834  1859  1862  1853  1851  median 1853
    DCL                  105   108   105   101   118  median 105
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P5-stream-click-D   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    C last byte sent      22    21    22    21    21  median 21
    hydrateRoot          633   623   631   627   617  median 627
    commit A            2781  3060  2779  3060  3049  median 3049
    commit B            2781  3060  2779  3060  3049  median 3049
    click event         1572  1848  1571  1850  1841  median 1841
    clicked D           1874  2150  1873  2154  2143  median 2143
    commit C            2781  3060  2779  3060  3049  median 3049
    commit D            1259  1535  1259  1537  1529  median 1529
    DCL                  108   101   108   109   103  median 108
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: D, A+B+C

=== P5-stream-no-click   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    C last byte sent      21    21    21    21    21  median 21
    hydrateRoot          627   643   631   618   641  median 631
    commit A            1844  1858  1857  1830  1861  median 1857
    commit B            1844  1858  1857  1830  1861  median 1857
    commit C            1844  1858  1857  1830  1861  median 1857
    commit D            1844  1859  1857  1830  1861  median 1857
    DCL                  104   130   104   101   114  median 104
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: A+B+C+D
```

### `webkit-development`

```text
$ node compare.js cases webkit-development
playwright 1.58.2, webkit 26.0 (headless), node v24.22.3

=== L1-V1-ppr-afterdiv   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3825  3813  3824  3811  3827  median 3824
    hydrateRoot         3831  3820  3831  3814  3829  median 3829
    commit A            4403  4438  4423  4383  4408  median 4408
    commit B            4404  4438  4423  4384  4408  median 4408
    click event         4417  4452  4438  4395  4422  median 4422
    clicked A           4420  4456  4442  4399  4426  median 4426
    commit C            4404  4438  4423  4384  4408  median 4408
    commit D            4404  4438  4423  4384  4408  median 4408
    DCL                 3843  3831  3842  3819  3832  median 3832
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== L1-V1-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3818  3831  3831  3831  3826  median 3831
    hydrateRoot           51    71    64   101    55  median 64
    commit A              83   103    96   134    87  median 96
    commit B              83   103    96   134    87  median 96
    click event           95   113   106   144    97  median 106
    clicked A             98   116   109   147   100  median 109
    commit C            4326  4389  4347  4461  4328  median 4347
    commit D            4326  4389  4348  4464  4328  median 4348
    DCL                 3824  3837  3835  3836  3827  median 3835
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V1-stream-afterdiv   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3882  3886  3900  3909  3870  median 3886
    hydrateRoot         3887  3892  3907  3915  3875  median 3892
    commit A            4451  4487  4499  4501  4440  median 4487
    commit B            4451  4487  4499  4502  4440  median 4487
    click event         4459  4505  4513  4517  4456  median 4505
    clicked A           4464  4509  4516  4521  4460  median 4509
    commit C            4451  4487  4499  4502  4440  median 4487
    commit D            4451  4487  4499  4502  4440  median 4487
    DCL                 3899  3900  3918  3927  3878  median 3900
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== L1-V1-stream-bootstrap   ?layout=1&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3889  3885  3896  3907  3877  median 3889
    hydrateRoot          117   116   114   135   118  median 117
    commit A             150   148   146   167   152  median 150
    commit B             150   148   146   167   152  median 150
    click event          159   158   155   176   161  median 159
    clicked A            162   161   158   180   164  median 162
    commit C            4412  4430  4475  4521  4425  median 4430
    commit D            4412  4430  4475  4524  4425  median 4430
    DCL                 3893  3888  3900  3911  3878  median 3893
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-ppr-afterdiv   ?layout=1&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    4011  4007  4011  3997  4016  median 4011
    hydrateRoot          136    63    63    56   141  median 63
    commit A             168    98    97    90   174  median 98
    commit B             168    98    97    90   174  median 98
    click event          177   106   106    99   183  median 106
    clicked A            180   109   110   102   186  median 110
    commit C            4572  4522  4569  4545  4553  median 4553
    commit D            4572  4522  4569  4545  4553  median 4553
    DCL                 4014  4010  4012  4000  4019  median 4012
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-ppr-bootstrap   ?layout=1&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    4020  3993  3996  4000  3991  median 3996
    hydrateRoot          140    58    57    66    53  median 58
    commit A             175    91    90   100    85  median 91
    commit B             175    91    90   100    85  median 91
    click event          183   100    98   109    94  median 100
    clicked A            186   103   102   112    97  median 103
    commit C            4574  4568  4502  4529  4526  median 4529
    commit D            4575  4569  4502  4529  4526  median 4529
    DCL                 4023  3996  3999  4004  3993  median 3999
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-stream-afterdiv   ?layout=1&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    4020  3992  4026  4028  4016  median 4020
    hydrateRoot          139    52   142   148    73  median 139
    commit A             170    84   175   181   105  median 170
    commit B             170    85   175   181   105  median 170
    click event          179    93   185   190   114  median 179
    clicked A            182    97   188   193   117  median 182
    commit C            4562  4556  4564  4575  4554  median 4562
    commit D            4562  4556  4564  4575  4554  median 4562
    DCL                 4023  3996  4030  4031  4017  median 4023
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-stream-bootstrap   ?layout=1&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3997  4020  4023  4015  4026  median 4020
    hydrateRoot           57   140   148   134   147  median 140
    commit A              90   172   181   165   179  median 172
    commit B              90   172   181   165   179  median 172
    click event           99   181   190   175   188  median 181
    clicked A            102   184   193   178   191  median 184
    commit C            4529  4541  4552  4563  4536  median 4541
    commit D            4529  4541  4552  4563  4536  median 4541
    DCL                 3999  4024  4026  4018  4029  median 4024
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L2-V1-ppr-afterdiv   ?layout=2&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3833  3820  3821  3823  3822  median 3822
    hydrateRoot         3837  3826  3827  3829  3827  median 3827
    commit A            3963  3959  3972  3958  3955  median 3959
    commit B            3963  3959  3972  3958  3955  median 3959
    click event         3989  3970  3997  3970  3966  median 3970
    clicked A           3992  3973  4000  3974  3969  median 3974
    commit C            3963  3959  3972  3958  3955  median 3959
    commit D            3988  3966  3996  3966  3962  median 3966
    DCL                 3847  3838  3839  3841  3839  median 3839
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-ppr-bootstrap   ?layout=2&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3823  3823  3823  3825  3831  median 3823
    hydrateRoot         3829  3830  3823  3826  3836  median 3829
    commit A            3975  3965  3935  3947  3970  median 3965
    commit B            3975  3965  3935  3947  3970  median 3965
    click event         3986  3977  3946  3958  3981  median 3977
    clicked A           3989  3981  3951  3963  3984  median 3981
    commit C            3975  3965  3935  3947  3970  median 3965
    commit D            3981  3972  3941  3954  3977  median 3972
    DCL                 3842  3843  3827  3833  3849  median 3842
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-stream-afterdiv   ?layout=2&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3882  3886  3886  3886  3881  median 3886
    hydrateRoot         3888  3888  3892  3891  3887  median 3888
    commit A            4022  4000  4048  4021  4017  median 4021
    commit B            4022  4000  4048  4021  4017  median 4021
    click event         4034  4012  4060  4047  4029  median 4034
    clicked A           4037  4015  4064  4050  4032  median 4037
    commit C            4022  4000  4048  4021  4017  median 4021
    commit D            4029  4008  4056  4047  4025  median 4029
    DCL                 3900  3893  3904  3904  3900  median 3900
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-stream-bootstrap   ?layout=2&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3903  3876  3928  3899  3916  median 3903
    hydrateRoot         3904  3883  3931  3901  3923  median 3904
    commit A            4013  4014  4064  4027  4058  median 4027
    commit B            4013  4014  4064  4027  4058  median 4027
    click event         4024  4025  4075  4054  4069  median 4054
    clicked A           4027  4028  4078  4057  4072  median 4057
    commit C            4013  4014  4064  4027  4058  median 4027
    commit D            4020  4021  4071  4053  4065  median 4053
    DCL                 3908  3895  3944  3909  3935  median 3909
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-ppr-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    4013  3991  4013  4017  4011  median 4013
    hydrateRoot          142   124    88   146   135  median 135
    commit A             275   236   186   280   263  median 263
    commit B             275   236   186   280   263  median 263
    click event          749   711   653   765   722  median 722
    clicked A            753   719   656   769   726  median 726
    commit C             275   236   186   280   263  median 263
    commit D             275   236   186   280   263  median 263
    DCL                 4016  3997  4015  4020  4012  median 4015
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 6800, not hidden 6800, #sec-C elements 2
    commits grouped as: A+B+C+D

=== L2-V2-ppr-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    4016  4022  3989  3999  3988  median 3999
    hydrateRoot         4020  4025  3992  4003  3992  median 4003
    commit A            4143  4154  4125  4159  4121  median 4143
    commit B            4143  4154  4125  4159  4121  median 4143
    click event         4546  4547  4539  4574  4514  median 4546
    clicked A           4549  4549  4543  4577  4517  median 4549
    commit C            4143  4154  4125  4159  4121  median 4143
    commit D            4143  4154  4125  4159  4121  median 4143
    DCL                 4033  4038  4005  4017  4005  median 4017
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 6800, not hidden 6800, #sec-C elements 2
    commits grouped as: A+B+C+D

=== L2-V2-ppr-inside-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv&resumeFirst=inside   click=A   runs=5
    C last byte sent    3922  3910  3919  3926  3898  median 3919
    hydrateRoot         3925  3917  3925  3931  3902  median 3925
    commit A            4055  4046  4069  4067  4034  median 4055
    commit B            4055  4046  4069  4067  4034  median 4055
    click event         4080  4057  4080  4078  4045  median 4078
    clicked A           4083  4060  4083  4081  4049  median 4081
    commit C            4055  4046  4069  4067  4034  median 4055
    commit D            4076  4052  4075  4073  4040  median 4073
    DCL                 3935  3929  3939  3940  3914  median 3935
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-ppr-inside-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap&resumeFirst=inside   click=A   runs=5
    C last byte sent    3902  3900  3893  3900  3917  median 3900
    hydrateRoot         3908  3903  3895  3901  3922  median 3903
    commit A            4037  4030  4034  4020  4072  median 4034
    commit B            4037  4030  4034  4020  4072  median 4034
    click event         4067  4041  4045  4033  4083  median 4045
    clicked A           4071  4045  4050  4037  4086  median 4050
    commit C            4037  4030  4034  4021  4072  median 4034
    commit D            4062  4035  4040  4026  4078  median 4040
    DCL                 3919  3912  3899  3906  3934  median 3912
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-stream-afterdiv   ?layout=2&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3903  3897  3925  3906  3891  median 3903
    hydrateRoot         3906  3903  3930  3913  3898  median 3906
    commit A            4026  4042  4054  4042  4028  median 4042
    commit B            4026  4042  4054  4042  4028  median 4042
    click event         4037  4057  4065  4053  4052  median 4053
    clicked A           4040  4060  4068  4057  4055  median 4057
    commit C            4026  4043  4054  4042  4028  median 4042
    commit D            4031  4053  4060  4048  4048  median 4048
    DCL                 3912  3915  3940  3925  3911  median 3915
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-stream-bootstrap   ?layout=2&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3895  3896  3901  3925  3898  median 3898
    hydrateRoot         3901  3903  3903  3932  3899  median 3903
    commit A            4028  4035  4017  4062  4015  median 4028
    commit B            4028  4035  4017  4062  4015  median 4028
    click event         4040  4046  4028  4073  4026  median 4040
    clicked A           4043  4049  4031  4077  4029  median 4043
    commit C            4028  4035  4017  4062  4015  median 4028
    commit D            4034  4040  4024  4068  4021  median 4034
    DCL                 3912  3915  3909  3944  3903  median 3912
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L3-V1-ppr-afterdiv   ?layout=3&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3825  3821  3827  3821  3826  median 3825
    hydrateRoot           60    51    81    57    61  median 60
    commit A             116    98   128   113   107  median 113
    commit B             129   101   140   130   120  median 129
    click event          132   116   144   134   124  median 132
    clicked A            136   119   147   137   127  median 136
    commit C            3943  3965  3950  3940  3949  median 3949
    commit D            3948  3972  3955  3945  3954  median 3954
    DCL                 3836  3831  3837  3832  3836  median 3836
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V1-stream-afterdiv   ?layout=3&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3895  3918  3920  3885  3905  median 3905
    hydrateRoot          128   139   141   118   135  median 135
    commit A             176   184   186   163   182  median 182
    commit B             197   187   189   166   185  median 187
    click event          202   202   205   181   200  median 202
    clicked A            207   205   208   184   204  median 205
    commit C            4025  4054  4060  4015  4048  median 4048
    commit D            4030  4061  4066  4021  4056  median 4056
    DCL                 3905  3929  3928  3896  3915  median 3915
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V2-ppr-afterdiv   ?layout=3&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    4021  3996  4001  4008  4024  median 4008
    hydrateRoot          139    51   122    67   140  median 122
    commit A             168    79   151    96   169  median 151
    commit B             170    82   153    99   171  median 153
    click event          178    90   161   107   179  median 161
    clicked A            182    93   164   110   182  median 164
    commit C            4598  4548  4526  4540  4555  median 4548
    commit D            4602  4551  4535  4542  4558  median 4551
    DCL                 4025  4000  4004  4013  4025  median 4013
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V2-stream-afterdiv   ?layout=3&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    4002  4029  4003  4017  4027  median 4017
    hydrateRoot          125   147    60   142   141  median 141
    commit A             154   175    90   171   169  median 169
    commit B             156   178    93   173   171  median 171
    click event          164   186   101   181   179  median 179
    clicked A            167   189   104   184   182  median 182
    commit C            4547  4564  4540  4527  4621  median 4547
    commit D            4549  4568  4543  4529  4623  median 4549
    DCL                 4006  4031  4007  4021  4031  median 4021
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== P3-inline-boundary-last-ppr-early   ?layout=4&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3823  3825  3827  3835  3826  median 3826
    hydrateRoot          310   337   306   340   311  median 311
    commit A             538   511   486   509   527  median 511
    commit B             538   511   486   509   527  median 511
    click event          947   916   895   920   944  median 920
    clicked A            949   920   898   923   948  median 923
    commit C             538   511   486   509   527  median 511
    commit D            3864  3868  3870  3877  3867  median 3868
    DCL                 3829  3832  3833  3842  3833  median 3833
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== P3-inline-boundary-last-stream-early   ?layout=4&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3892  3887  3907  3891  3893  median 3892
    hydrateRoot          381   376   390   373   371  median 376
    commit A             547   554   577   570   564  median 564
    commit B             547   555   577   570   564  median 564
    click event          953   973  1001   980   987  median 980
    clicked A            956   977  1004   983   991  median 983
    commit C             547   555   577   570   564  median 564
    commit D            3933  3928  3948  3932  3934  median 3933
    DCL                 3898  3894  3913  3897  3899  median 3898
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== P3-inline-boundary-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap&pcs=1000000000   click=A   runs=5
    C last byte sent    3822  3821  3817  3824  3822  median 3822
    hydrateRoot         3827  3828  3824  3830  3829  median 3828
    commit A            3971  3970  3982  3973  3971  median 3971
    commit B            3971  3970  3982  3973  3971  median 3971
    click event         3979  3979  3991  3981  3978  median 3979
    clicked A           3984  3984  3994  3984  3983  median 3984
    commit C            3971  3970  3982  3973  3971  median 3971
    commit D            3971  3970  3983  3973  3971  median 3971
    DCL                 3837  3841  3836  3843  3841  median 3841
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-inline-boundary-ppr-early   ?layout=1&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3825  3820  3829  3829  3824  median 3825
    hydrateRoot          305   305   309   319   316  median 309
    commit A             419   422   435   423   419  median 422
    commit B             419   422   435   423   419  median 422
    click event          834   832   858   844   841  median 841
    clicked A            837   835   861   847   845  median 845
    commit C             419   422   435   423   419  median 422
    commit D             419   422   435   423   419  median 422
    DCL                 3829  3829  3831  3833  3828  median 3829
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-inline-boundary-stream-early   ?layout=1&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3891  3887  3883  3886  3909  median 3887
    hydrateRoot          373   375   395   376   384  median 376
    commit A             503   472   498   483   509  median 498
    commit B             503   472   498   483   509  median 498
    click event          920   894   912   897   918  median 912
    clicked A            923   897   914   900   921  median 914
    commit C             503   472   498   483   509  median 498
    commit D             503   472   498   483   509  median 498
    DCL                 3897  3891  3886  3891  3913  median 3891
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-outlined-ppr-early   ?layout=1&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3835  3833  3828  3831  3832  median 3832
    hydrateRoot          310   309   310   308   311  median 310
    commit A             356   334   358   352   358  median 356
    commit B             356   335   358   353   358  median 356
    click event          365   343   366   361   367  median 365
    clicked A            368   347   370   364   370  median 368
    commit C            4336  4356  4368  4374  4383  median 4368
    commit D            4336  4356  4368  4374  4383  median 4368
    DCL                 3840  3838  3832  3835  3834  median 3835
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== P3-outside-ppr-early   ?layout=2&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3828  3829  3829  3835  3829  median 3829
    hydrateRoot          336   306   340   307   308  median 308
    commit A             458   435   469   446   483  median 458
    commit B             458   435   469   446   483  median 458
    click event          885   842   882   860   902  median 882
    clicked A            888   845   885   863   905  median 885
    commit C             458   435   469   446   483  median 458
    commit D             458   435   469   446   483  median 458
    DCL                 3831  3834  3833  3839  3833  median 3833
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-outside-stream-early   ?layout=2&variant=1&mode=stream&start=early   click=A   runs=5
    C last byte sent    3884  3903  3899  3883  3907  median 3899
    hydrateRoot          372   394   419   369   397  median 394
    commit A             520   541   541   527   521  median 527
    commit B             520   541   541   527   521  median 527
    click event          936   956   956   938   948  median 948
    clicked A            939   959   958   942   951  median 951
    commit C             520   541   541   527   521  median 527
    commit D             520   541   541   527   521  median 527
    DCL                 3889  3907  3904  3887  3911  median 3904
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-root-C-early   ?layout=3&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3824  3828  3830  3823  3828  median 3828
    hydrateRoot          335   306   317   331   337  median 331
    commit A             362   348   342   358   367  median 358
    commit B             364   350   345   361   369  median 361
    click event          864   855   859   885   895  median 864
    clicked A            868   858   862   889   898  median 868
    commit C             458   445   441   476   486  median 458
    DCL                 3828  3831  3832  3828  3830  median 3830
    runs 1,2,3,4,5:
        commits in order: A B C
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== P4-resume-output-missing   ?layout=1&variant=2&mode=ppr&start=bootstrap&drop=1   click=A   runs=5
    hydrateRoot           54    56   101    56    65  median 56
    commit A             575   594   625   584   590  median 590
    commit B             575   594   625   584   590  median 590
    click event          588   612   636   591   598  median 598
    clicked A            591   615   639   594   600  median 600
    commit C             155   177   204   167   168  median 168
    commit D             155   177   204   167   168  median 168
    DCL                   58    59   104    59    68  median 59
    runs 1,2,3,4,5:
        commits in order: C D A B
        errors: React error #419; React error #419
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: C+D, A+B

=== P5-early-click-A-ppr   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A-early   runs=5
    C last byte sent    3822  3821  3827  3825  3832  median 3825
    hydrateRoot         3827  3827  3833  3832  3838  median 3832
    commit A            4320  4326  4320  4329  4330  median 4326
    commit B            4422  4454  4415  4436  4435  median 4435
    click event         4321  4343  4323  4349  4332  median 4332
    clicked A           4325  4346  4326  4352  4337  median 4337
    commit C            4422  4454  4416  4436  4435  median 4435
    commit D            4422  4454  4416  4436  4435  median 4435
    DCL                 3839  3839  3844  3843  3850  median 3843
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A, B+C+D

=== P5-early-click-A-stream   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A-early   runs=5
    C last byte sent    3913  3886  3879  3889  3916  median 3889
    hydrateRoot         3919  3891  3885  3895  3923  median 3895
    commit A            4399  4388  4366  4375  4424  median 4388
    commit B            4492  4524  4464  4481  4544  median 4492
    click event         4401  4409  4368  4377  4426  median 4401
    clicked A           4405  4412  4371  4380  4431  median 4405
    commit C            4492  4524  4464  4481  4545  median 4492
    commit D            4492  4524  4464  4481  4545  median 4492
    DCL                 3930  3903  3897  3907  3934  median 3907
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A, B+C+D

=== P5-ppr-click-D   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    C last byte sent      23    23    21    24    22  median 23
    hydrateRoot          636   620   580   632   632  median 632
    commit A            2207  2184  2137  2199  2197  median 2197
    commit B            2207  2184  2137  2199  2197  median 2197
    click event          989   966   920   982   980  median 980
    clicked D           1293  1270  1223  1286  1284  median 1284
    commit C            2207  2184  2137  2199  2197  median 2197
    commit D             988   965   918   981   979  median 979
    DCL                  115    98    59   111   111  median 111
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: D, A+B+C

=== P5-ppr-no-click   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    C last byte sent      21    25    22    23    25  median 23
    hydrateRoot          580   624   593   601   632  median 601
    commit A            1816  1869  1849  1857  1880  median 1857
    commit B            1816  1869  1849  1857  1880  median 1857
    commit C            1816  1869  1849  1857  1880  median 1857
    commit D            1816  1869  1849  1857  1881  median 1857
    DCL                   60   102    71    78   112  median 78
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P5-stream-click-D   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    C last byte sent      22    21    21    24    21  median 21
    hydrateRoot          586   576   574   631   581  median 581
    commit A            2136  2423  2438  2204  2150  median 2204
    commit B            2136  2423  2438  2204  2150  median 2204
    click event          916  1210  1226   990   936  median 990
    clicked D           1220  1513  1529  1293  1239  median 1293
    commit C            2136  2423  2438  2204  2150  median 2204
    commit D             915   903   919   983   931  median 919
    DCL                   71    59    53   109    62  median 62
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: D, A+B+C

=== P5-stream-no-click   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    C last byte sent      20    21    21    22    21  median 21
    hydrateRoot          579   579   581   634   578  median 579
    commit A            1815  1823  1836  1883  1817  median 1823
    commit B            1815  1823  1836  1883  1817  median 1823
    commit C            1815  1823  1836  1883  1817  median 1823
    commit D            1815  1823  1836  1883  1817  median 1823
    DCL                   59    59    59   113    57  median 59
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: A+B+C+D
```

### `chromium-production`

```text
$ node compare.js cases chromium-production
playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3

=== L1-V1-ppr-afterdiv   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3818  3825  3827  3826  3832  median 3826
    hydrateRoot         3823  3830  3832  3831  3837  median 3831
    commit A            4008  3995  4017  4027  4003  median 4008
    commit B            4008  3995  4017  4027  4003  median 4008
    click event         4013  4000  4025  4033  4010  median 4013
    clicked A           4015  4002  4026  4035  4012  median 4015
    commit C            4008  3995  4017  4027  4003  median 4008
    commit D            4153  3995  4017  4028  4003  median 4017
    DCL                 3858  3844  3869  3868  3851  median 3858
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B+C, D

=== L1-V1-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3833  3836  3829  3828  3824  median 3829
    hydrateRoot           73    62    62    61    64  median 62
    commit A              84    79    79    78    81  median 79
    commit B              84    79    79    78    81  median 79
    click event          107    89    94    89    91  median 91
    clicked A            109    91    95    91    92  median 92
    commit C            4016  3996  3985  4010  4004  median 4004
    commit D            4016  3996  3985  4010  4004  median 4004
    DCL                 3845  3844  3835  3847  3843  median 3844
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V1-stream-afterdiv   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3830  3827  3822  3841  3826  median 3827
    hydrateRoot         3843  3832  3827  3846  3831  median 3832
    commit A            4020  4018  4011  4031  4015  median 4018
    commit B            4020  4018  4011  4031  4015  median 4018
    click event         4028  4027  4020  4040  4028  median 4028
    clicked A           4030  4029  4022  4041  4030  median 4030
    commit C            4020  4018  4011  4031  4015  median 4018
    commit D            4166  4018  4156  4172  4161  median 4161
    DCL                 3872  3867  3862  3882  3867  median 3867
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B+C, D

=== L1-V1-stream-bootstrap   ?layout=1&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3844  3844  3843  3841  3838  median 3843
    hydrateRoot           75    73    74    72    73  median 73
    commit A              92    90    91    89    90  median 90
    commit B              92    90    91    89    90  median 90
    click event          101   100   101    98   100  median 100
    clicked A            103   102   102   100   101  median 102
    commit C            4008  4002  4001  3999  3991  median 4001
    commit D            4008  4002  4001  3999  3991  median 4001
    DCL                 3854  3851  3848  3851  3842  median 3851
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-ppr-afterdiv   ?layout=1&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3946  3951  3961  3958  3955  median 3955
    hydrateRoot           63    60    66    68    63  median 63
    commit A              81    78    83    84    81  median 81
    commit B              81    78    83    84    81  median 81
    click event           90    87    92    94    91  median 91
    clicked A             91    89    94    95    93  median 93
    commit C            4107  4107  4122  4118  4109  median 4109
    commit D            4107  4107  4122  4118  4109  median 4109
    DCL                 3956  3961  3971  3968  3963  median 3963
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-ppr-bootstrap   ?layout=1&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3952  3952  3946  3942  3948  median 3948
    hydrateRoot           61    60    60    62    60  median 60
    commit A              78    77    77    79    77  median 77
    commit B              78    77    77    79    77  median 77
    click event           87    86    87    89    87  median 87
    clicked A             89    88    88    91    88  median 88
    commit C            4107  4105  4102  4100  4102  median 4102
    commit D            4107  4105  4102  4100  4102  median 4102
    DCL                 3962  3956  3955  3952  3958  median 3956
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-stream-afterdiv   ?layout=1&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3947  3958  3958  3950  3958  median 3958
    hydrateRoot           60    62    61    62    65  median 62
    commit A              77    80    78    79    82  median 79
    commit B              77    80    78    79    82  median 79
    click event           87    89    87    88    91  median 88
    clicked A             88    91    89    90    93  median 90
    commit C            4101  4113  4136  4112  4114  median 4113
    commit D            4101  4113  4136  4112  4114  median 4113
    DCL                 3954  3967  3975  3960  3968  median 3967
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-stream-bootstrap   ?layout=1&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3949  3955  3950  3952  3949  median 3950
    hydrateRoot           61    60    60    60    62  median 60
    commit A              78    77    77    77    79  median 77
    commit B              78    77    77    77    79  median 77
    click event           88    85    85    87    88  median 87
    clicked A             89    87    87    89    90  median 89
    commit C            4104  4114  4109  4109  4109  median 4109
    commit D            4104  4114  4109  4109  4109  median 4109
    DCL                 3957  3965  3956  3962  3959  median 3959
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L2-V1-ppr-afterdiv   ?layout=2&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3823  3831  3832  3820  3821  median 3823
    hydrateRoot         3828  3836  3836  3822  3825  median 3828
    commit A            3890  3893  3896  3883  3887  median 3890
    commit B            3890  3893  3896  3883  3887  median 3890
    click event         3899  3907  3905  3892  3896  median 3899
    clicked A           3900  3909  3906  3894  3897  median 3900
    commit C            3890  3893  3896  3883  3887  median 3890
    commit D            3895  4169  3901  3888  3892  median 3895
    DCL                 3890  3894  3897  3884  3887  median 3890
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-ppr-bootstrap   ?layout=2&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3824  3813  3826  3821  3819  median 3821
    hydrateRoot         3828  3817  3831  3825  3824  median 3825
    commit A            3889  3854  3892  3879  3887  median 3887
    commit B            3889  3854  3892  3879  3887  median 3887
    click event         3902  3860  3901  3888  3896  median 3896
    clicked A           3903  3862  3903  3889  3897  median 3897
    commit C            3889  3854  3892  3879  3887  median 3887
    commit D            3894  3856  3897  3884  3891  median 3891
    DCL                 3889  3820  3893  3879  3887  median 3887
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B+C, D

=== L2-V1-stream-afterdiv   ?layout=2&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3824  3836  3825  3830  3828  median 3828
    hydrateRoot         3828  3840  3830  3842  3832  median 3832
    commit A            3890  3901  3894  3892  3892  median 3892
    commit B            3890  3901  3894  3892  3892  median 3892
    click event         3899  3910  3903  3901  3901  median 3901
    clicked A           3901  3912  3904  3903  3903  median 3903
    commit C            3890  3901  3894  3892  3892  median 3892
    commit D            3895  3906  3898  3897  3897  median 3897
    DCL                 3891  3902  3894  3893  3893  median 3893
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-stream-bootstrap   ?layout=2&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3836  3836  3837  3830  3836  median 3836
    hydrateRoot         3840  3841  3841  3834  3841  median 3841
    commit A            3895  3900  3902  3894  3907  median 3900
    commit B            3895  3900  3902  3894  3907  median 3900
    click event         3904  3912  3911  3903  3915  median 3911
    clicked A           3906  3914  3913  3905  3917  median 3913
    commit C            3895  3900  3902  3894  3907  median 3900
    commit D            3900  4171  3907  3899  3911  median 3907
    DCL                 3895  3901  3903  3895  3907  median 3901
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-ppr-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3953  3949  3953  3952  3950  median 3952
    hydrateRoot           60    62    61    61    64  median 61
    commit A             107   110   111   109   112  median 110
    commit B             107   110   111   109   112  median 110
    click event          236   254   243   242   242  median 242
    clicked A            238   256   245   244   243  median 244
    commit C             107   110   111   109   112  median 110
    commit D             107   110   112   109   112  median 110
    DCL                 3998  3992  3995  3996  3970  median 3995
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 6800, not hidden 6800, #sec-C elements 2
    commits grouped as: A+B+C+D

=== L2-V2-ppr-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3945  3951  3949  3947  3947  median 3947
    hydrateRoot         3946  3955  3953  3950  3949  median 3950
    commit A            3990  4040  4016  3994  4013  median 4013
    commit B            3990  4040  4016  3994  4013  median 4013
    click event         4132  4183  4156  4135  4153  median 4153
    clicked A           4134  4185  4158  4136  4154  median 4154
    commit C            3990  4040  4016  3994  4013  median 4013
    commit D            3990  4040  4016  3994  4013  median 4013
    DCL                 3990  4041  4016  3994  4013  median 4013
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 6800, not hidden 6800, #sec-C elements 2
    commits grouped as: A+B+C+D

=== L2-V2-ppr-inside-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv&resumeFirst=inside   click=A   runs=5
    C last byte sent    3857  3853  3859  3849  3852  median 3853
    hydrateRoot         3862  3857  3860  3853  3857  median 3857
    commit A            3921  3923  3901  3913  3920  median 3920
    commit B            3921  3923  3901  3913  3920  median 3920
    click event         3930  3932  3910  3922  3932  median 3930
    clicked A           3931  3934  3911  3923  3934  median 3931
    commit C            3921  3923  3901  3913  3920  median 3920
    commit D            3925  3928  3905  3918  3925  median 3925
    DCL                 3921  3924  3901  3914  3921  median 3921
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-ppr-inside-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap&resumeFirst=inside   click=A   runs=5
    C last byte sent    3852  3853  3848  3853  3845  median 3852
    hydrateRoot         3856  3857  3853  3857  3850  median 3856
    commit A            3918  3918  3911  3919  3909  median 3918
    commit B            3918  3918  3911  3919  3909  median 3918
    click event         3927  3927  3920  3929  3917  median 3927
    clicked A           3929  3929  3922  3930  3919  median 3929
    commit C            3918  3918  3911  3919  3909  median 3918
    commit D            3923  3923  3916  3924  3913  median 3923
    DCL                 3919  3919  3912  3920  3909  median 3919
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-stream-afterdiv   ?layout=2&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3854  3863  3853  3848  3847  median 3853
    hydrateRoot         3858  3868  3857  3852  3852  median 3857
    commit A            3919  3931  3922  3914  3915  median 3919
    commit B            3919  3931  3922  3914  3915  median 3919
    click event         3928  3940  3931  3923  3929  median 3929
    clicked A           3930  3941  3933  3924  3931  median 3931
    commit C            3919  3931  3922  3914  3915  median 3919
    commit D            3924  3935  3926  3918  4182  median 3926
    DCL                 3920  3931  3922  3914  3916  median 3920
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-stream-bootstrap   ?layout=2&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3849  3857  3850  3851  3855  median 3851
    hydrateRoot         3853  3859  3862  3856  3859  median 3859
    commit A            3913  3900  3915  3925  3921  median 3915
    commit B            3913  3900  3915  3925  3921  median 3915
    click event         3922  3909  3924  3934  3933  median 3924
    clicked A           3924  3910  3926  3936  3934  median 3926
    commit C            3913  3900  3915  3925  3921  median 3915
    commit D            3918  3904  3920  3930  4181  median 3920
    DCL                 3914  3900  3916  3925  3922  median 3916
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L3-V1-ppr-afterdiv   ?layout=3&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3830  3828  3830  3824  3830  median 3830
    hydrateRoot           61    63    61    62    62  median 62
    commit A              82    83    82    82    83  median 82
    commit B              83    84    83    83    84  median 83
    click event           87    88    88    88    88  median 88
    clicked A             90    90    90    90    90  median 90
    commit C            3897  3894  3873  3888  3896  median 3894
    commit D            3902  3896  3875  3893  3901  median 3896
    DCL                 3897  3845  3836  3888  3896  median 3888
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V1-stream-afterdiv   ?layout=3&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3836  3837  3838  3844  3842  median 3838
    hydrateRoot           75    72    70    70    71  median 71
    commit A              95    92    91    91    92  median 92
    commit B              97    93    92    92    93  median 93
    click event          101    98    97    96    97  median 97
    clicked A            102   100    98    98    99  median 99
    commit C            3906  3901  3878  3901  3908  median 3901
    commit D            3911  3906  3880  3903  3910  median 3906
    DCL                 3907  3901  3844  3855  3860  median 3860
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V2-ppr-afterdiv   ?layout=3&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3956  3955  3951  3949  3951  median 3951
    hydrateRoot           60    60    62    62    59  median 60
    commit A              77    77    81    78    76  median 77
    commit B              78    78    82    79    77  median 78
    click event           83    83    88    84    83  median 83
    clicked A             85    85    89    86    84  median 85
    commit C            4113  4136  4136  4108  4109  median 4113
    commit D            4114  4137  4137  4109  4110  median 4114
    DCL                 3966  3974  3970  3959  3961  median 3966
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V2-stream-afterdiv   ?layout=3&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3949  3950  3947  3958  3956  median 3950
    hydrateRoot           60    62    64    62    60  median 62
    commit A              76    78    81    78    76  median 78
    commit B              77    79    82    79    77  median 79
    click event           83    84    87    84    83  median 84
    clicked A             84    85    88    86    85  median 85
    commit C            4106  4130  4105  4116  4116  median 4116
    commit D            4107  4131  4106  4117  4117  median 4117
    DCL                 3958  3968  3957  3969  3966  median 3966
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== P3-inline-boundary-last-ppr-early   ?layout=4&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3830  3828  3827  3826  3828  median 3828
    hydrateRoot          307   309   308   308   308  median 308
    commit A             377   375   372   376   378  median 376
    commit B             377   375   372   376   378  median 376
    click event          508   504   504   507   510  median 507
    clicked A            509   505   505   508   511  median 508
    commit C             377   375   372   376   378  median 376
    commit D            3881  3853  3852  3851  3853  median 3853
    DCL                 3874  3849  3847  3846  3848  median 3848
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== P3-inline-boundary-last-stream-early   ?layout=4&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3840  3834  3839  3835  3832  median 3835
    hydrateRoot          318   317   318   316   316  median 317
    commit A             393   385   386   387   386  median 386
    commit B             393   386   386   387   386  median 386
    click event          522   514   515   519   517  median 517
    clicked A            523   516   516   520   518  median 518
    commit C             393   386   386   387   386  median 386
    commit D            3866  3883  3867  3859  3858  median 3866
    DCL                 3861  3878  3848  3854  3853  median 3854
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== P3-inline-boundary-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap&pcs=1000000000   click=A   runs=5
    C last byte sent    3827  3824  3829  3828  3826  median 3827
    hydrateRoot         3831  3829  3833  3832  3830  median 3831
    commit A            3905  3890  3900  3897  3894  median 3897
    commit B            3905  3890  3900  3897  3894  median 3897
    click event         3911  3899  3908  3905  3902  median 3905
    clicked A           3913  3900  3913  3907  3904  median 3907
    commit C            3905  3890  3900  3897  3894  median 3897
    commit D            3905  3890  3900  3897  3894  median 3897
    DCL                 3878  3869  3879  3876  3873  median 3876
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-inline-boundary-ppr-early   ?layout=1&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3822  3827  3830  3833  3823  median 3827
    hydrateRoot          308   305   307   309   307  median 307
    commit A             369   350   374   378   354  median 369
    commit B             369   350   374   378   354  median 369
    click event          498   481   504   509   491  median 498
    clicked A            500   483   506   511   493  median 500
    commit C             369   350   374   378   354  median 369
    commit D             369   350   374   379   354  median 369
    DCL                 3830  3835  3845  3839  3836  median 3836
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-inline-boundary-stream-early   ?layout=1&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3837  3838  3840  3833  3842  median 3838
    hydrateRoot          316   316   318   316   316  median 316
    commit A             381   383   386   388   387  median 386
    commit B             381   383   386   388   387  median 386
    click event          514   515   516   516   520  median 516
    clicked A            515   517   518   517   521  median 517
    commit C             382   383   386   388   387  median 386
    commit D             382   383   386   388   387  median 386
    DCL                 3850  3851  3852  3846  3850  median 3850
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-outlined-ppr-early   ?layout=1&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3829  3830  3831  3831  3828  median 3830
    hydrateRoot          306   306   307   308   306  median 306
    commit A             339   340   341   339   339  median 339
    commit B             339   340   341   339   339  median 339
    click event          349   349   350   349   348  median 349
    clicked A            350   351   352   351   350  median 351
    commit C            4001  4019  3983  4010  3982  median 4001
    commit D            4001  4019  3983  4010  3982  median 4001
    DCL                 3836  3850  3836  3850  3836  median 3836
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== P3-outside-ppr-early   ?layout=2&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3826  3825  3826  3825  3830  median 3826
    hydrateRoot          304   308   308   309   308  median 308
    commit A             358   374   375   379   376  median 375
    commit B             358   374   375   379   376  median 375
    click event          491   506   504   514   506  median 506
    clicked A            493   508   506   516   507  median 507
    commit C             358   374   375   379   376  median 375
    commit D             358   374   375   379   376  median 375
    DCL                 3839  3833  3841  3838  3842  median 3839
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-outside-stream-early   ?layout=2&variant=1&mode=stream&start=early   click=A   runs=5
    C last byte sent    3833  3831  3836  3838  3835  median 3835
    hydrateRoot          317   315   318   314   317  median 317
    commit A             383   382   385   359   386  median 383
    commit B             383   382   385   359   386  median 383
    click event          513   510   515   492   516  median 513
    clicked A            515   512   516   494   518  median 515
    commit C             383   382   385   359   386  median 383
    commit D             383   382   385   359   386  median 383
    DCL                 3845  3844  3849  3847  3860  median 3847
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-root-C-early   ?layout=3&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3834  3830  3830  3826  3824  median 3830
    hydrateRoot          306   305   309   307   304  median 306
    commit A             343   319   345   322   318  median 322
    commit B             344   320   346   323   319  median 323
    click event          502   484   509   479   474  median 484
    clicked A            504   486   510   481   476  median 486
    commit C             374   352   379   355   349  median 355
    DCL                 3858  3844  3838  3838  3838  median 3838
    runs 1,2,3,4,5:
        commits in order: A B C
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== P4-resume-output-missing   ?layout=1&variant=2&mode=ppr&start=bootstrap&drop=1   click=A   runs=5
    hydrateRoot           60    62    61    61    60  median 61
    commit A             102   106   106   105   103  median 105
    commit B             102   106   106   105   103  median 105
    click event          236   241   236   242   237  median 237
    clicked A            238   242   238   243   238  median 238
    commit C             103   106   106   105   103  median 105
    commit D             103   106   106   105   103  median 105
    DCL                   75    77    75    76    75  median 75
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #419; React error #419
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P5-early-click-A-ppr   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A-early   runs=5
    C last byte sent    3831  3829  3826  3820  3818  median 3826
    hydrateRoot         3837  3843  3831  3825  3832  median 3832
    commit A            3997  3995  3996  3994  3987  median 3995
    commit B            4031  4027  4035  4023  4022  median 4027
    click event         3998  3997  3997  3995  3988  median 3997
    clicked A           4000  3998  3999  3997  3990  median 3998
    commit C            4031  4027  4035  4023  4022  median 4027
    commit D            4170  4166  4162  4157  4150  median 4162
    DCL                 4017  4014  4025  4014  4013  median 4014
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A, B+C, D

=== P5-early-click-A-stream   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A-early   runs=5
    C last byte sent    3834  3835  3825  3836  3829  median 3834
    hydrateRoot         3839  3840  3831  3841  3834  median 3839
    commit A            4002  3999  3986  4006  3997  median 3999
    commit B            4037  4028  4029  4042  4028  median 4029
    click event         4004  4000  3987  4007  3998  median 4000
    clicked A           4005  4002  3989  4009  4000  median 4002
    commit C            4037  4028  4029  4042  4028  median 4029
    commit D            4037  4028  4161  4042  4028  median 4037
    DCL                 4011  4008  4007  4015  4006  median 4008
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A, B+C+D  |  A, B+C, D

=== P5-ppr-click-D   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    C last byte sent      20    20    20    21    20  median 20
    hydrateRoot          587   586   585   587   586  median 586
    commit A            2108  2106  2123  2128  2106  median 2108
    commit B            2108  2106  2123  2128  2106  median 2108
    click event          903   901   918   922   901  median 903
    clicked D           1205  1203  1220  1224  1203  median 1205
    commit C            2108  2106  2123  2128  2106  median 2108
    commit D             902   900   917   921   900  median 902
    DCL                   72    70    70    71    71  median 71
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: D, A+B+C

=== P5-ppr-no-click   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    C last byte sent      21    20    21    20    20  median 20
    hydrateRoot          578   586   585   587   586  median 586
    commit A            1795  1801  1799  1816  1801  median 1801
    commit B            1795  1801  1799  1816  1801  median 1801
    commit C            1795  1801  1799  1816  1801  median 1801
    commit D            1795  1801  1799  1816  1801  median 1801
    DCL                   71    71    69    73    71  median 71
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P5-stream-click-D   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    C last byte sent      20    20    20    20    21  median 20
    hydrateRoot          588   587   587   588   586  median 587
    commit A            2129  2108  2107  2108  2125  median 2108
    commit B            2129  2108  2107  2108  2125  median 2108
    click event          924   903   902   903   920  median 903
    clicked D           1226  1205  1204  1205  1222  median 1205
    commit C            2129  2108  2107  2108  2125  median 2108
    commit D             923   902   901   902   919  median 902
    DCL                   70    72    71    73    70  median 71
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: D, A+B+C

=== P5-stream-no-click   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    C last byte sent      21    20    21    20    20  median 20
    hydrateRoot          587   576   585   588   587  median 587
    commit A            1816  1790  1800  1821  1800  median 1800
    commit B            1816  1791  1800  1821  1800  median 1800
    commit C            1816  1791  1800  1821  1800  median 1800
    commit D            1816  1791  1800  1821  1800  median 1800
    DCL                   72    70    70    73    71  median 71
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: A+B+C+D
```

### `firefox-production`

```text
$ node compare.js cases firefox-production
playwright 1.58.2, firefox 146.0.1 (headless), node v24.22.3

=== L1-V1-ppr-afterdiv   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3815  3823  3822  3827  3819  median 3822
    hydrateRoot         3820  3829  3829  3832  3824  median 3829
    commit A            3838  3849  3851  3849  3842  median 3849
    commit B            3838  3849  3851  3849  3842  median 3849
    click event         4052  4064  4078  4062  4055  median 4062
    clicked A           4052  4065  4079  4063  4056  median 4063
    commit C            4040  4051  4062  4050  4043  median 4050
    commit D            4040  4051  4062  4050  4043  median 4050
    DCL                 3831  3840  3843  3842  3833  median 3840
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V1-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3819  3823  3818  3831  3822  median 3822
    hydrateRoot          271    77    79    76    75  median 77
    commit A             283    85    91    90    86  median 90
    commit B             283    85    91    90    86  median 90
    click event          340   119   126   134   107  median 126
    clicked A            341   120   128   135   108  median 128
    commit C            4039  4060  4034  4061  4029  median 4039
    commit D            4039  4060  4034  4061  4029  median 4039
    DCL                 3823  3830  3824  3837  3827  median 3827
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V1-stream-afterdiv   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3836  3831  3827  3839  3831  median 3831
    hydrateRoot         3841  3837  3831  3845  3834  median 3837
    commit A            3862  3854  3850  3863  3840  median 3854
    commit B            3862  3854  3850  3863  3840  median 3854
    click event         4080  4082  4067  4077  4048  median 4077
    clicked A           4081  4083  4068  4078  4048  median 4078
    commit C            4064  4067  4053  4064  4036  median 4064
    commit D            4064  4067  4053  4064  4036  median 4064
    DCL                 3852  3846  3841  3856  3837  median 3846
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V1-stream-bootstrap   ?layout=1&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3831  3842  3838  3836  3840  median 3838
    hydrateRoot           88    86    89    85    98  median 88
    commit A             101    97   102    98   110  median 101
    commit B             101    97   102    98   110  median 101
    click event          142   136   157   138   143  median 142
    clicked A            144   137   158   139   145  median 144
    commit C            4073  4040  4058  4050  4062  median 4058
    commit D            4073  4040  4058  4050  4062  median 4058
    DCL                 3835  3843  3844  3842  3847  median 3843
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-ppr-afterdiv   ?layout=1&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3947  3953  3946  3948  3951  median 3948
    hydrateRoot           82    82    79    83    80  median 82
    commit A              89    88    91    90    87  median 89
    commit B              89    88    91    90    87  median 89
    click event          121   123   129   129   118  median 123
    clicked A            122   125   129   130   120  median 125
    commit C            4178  4170  4168  4169  4174  median 4170
    commit D            4178  4170  4168  4169  4174  median 4170
    DCL                 3952  3957  3949  3953  3957  median 3953
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-ppr-bootstrap   ?layout=1&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3949  3951  3951  3955  3950  median 3951
    hydrateRoot           79    78    78    81    84  median 79
    commit A              86    89    90    93    90  median 90
    commit B              86    89    90    93    91  median 90
    click event          124   115   130   120   127  median 124
    clicked A            125   116   132   120   128  median 125
    commit C            4170  4170  4154  4162  4172  median 4170
    commit D            4170  4170  4155  4162  4172  median 4170
    DCL                 3953  3955  3955  3959  3955  median 3955
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-stream-afterdiv   ?layout=1&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3948  3947  3951  3952  3951  median 3951
    hydrateRoot           79    79    84    80    81  median 80
    commit A              87    85    91    92    93  median 91
    commit B              87    85    91    92    93  median 91
    click event          123   124   128   133   131  median 128
    clicked A            124   126   129   133   132  median 129
    commit C            4182  4169  4172  4158  4170  median 4170
    commit D            4183  4169  4172  4159  4170  median 4170
    DCL                 3952  3950  3956  3955  3955  median 3955
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-stream-bootstrap   ?layout=1&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3948  3943  3945  3954  3953  median 3948
    hydrateRoot           76    95    77    78    81  median 78
    commit A              82   102    84    91    95  median 91
    commit B              82   102    84    91    95  median 91
    click event          117   142   116   128   133  median 128
    clicked A            118   143   117   130   134  median 130
    commit C            4180  4145  4145  4183  4168  median 4168
    commit D            4180  4145  4145  4183  4168  median 4168
    DCL                 3954  3948  3947  3957  3959  median 3954
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L2-V1-ppr-afterdiv   ?layout=2&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3824  3815  3824  3825  3820  median 3824
    hydrateRoot         3827  3817  3827  3829  3822  median 3827
    commit A            3871  3850  3880  3872  3853  median 3871
    commit B            3871  3850  3880  3872  3853  median 3871
    click event         3908  3886  3912  3910  3898  median 3908
    clicked A           3909  3888  3913  3911  3899  median 3909
    commit C            3871  3850  3880  3872  3853  median 3871
    commit D            3877  3859  3888  3881  3862  median 3877
    DCL                 3871  3857  3881  3878  3860  median 3871
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-ppr-bootstrap   ?layout=2&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3818  3820  3817  3819  3821  median 3819
    hydrateRoot         3819  3822  3823  3824  3824  median 3823
    commit A            3846  3860  3870  3884  3876  median 3870
    commit B            3846  3860  3870  3884  3876  median 3870
    click event         3880  3900  3906  3922  3907  median 3906
    clicked A           3881  3901  3907  3923  3909  median 3907
    commit C            3846  3860  3870  3884  3876  median 3870
    commit D            3855  3869  3875  3887  3879  median 3875
    DCL                 3853  3867  3871  3884  3876  median 3871
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B+C, D

=== L2-V1-stream-afterdiv   ?layout=2&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3828  3830  3826  3839  3830  median 3830
    hydrateRoot         3831  3833  3830  3843  3830  median 3831
    commit A            3857  3872  3876  3883  3856  median 3872
    commit B            3857  3872  3876  3883  3856  median 3872
    click event         3903  3910  3913  3932  3901  median 3910
    clicked A           3904  3911  3914  3933  3902  median 3911
    commit C            3857  3872  3876  3883  3856  median 3872
    commit D            3867  3886  3886  3893  3865  median 3886
    DCL                 3865  3883  3877  3890  3863  median 3877
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-stream-bootstrap   ?layout=2&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3832  3829  3829  3827  3830  median 3829
    hydrateRoot         3836  3830  3833  3832  3833  median 3833
    commit A            3885  3853  3883  3882  3880  median 3882
    commit B            3885  3853  3883  3882  3880  median 3882
    click event         3924  3939  3914  3925  3923  median 3924
    clicked A           3925  3940  3915  3926  3924  median 3925
    commit C            3885  3853  3883  3882  3880  median 3882
    commit D            3890  3864  3885  3891  3883  median 3885
    DCL                 3885  3861  3883  3888  3880  median 3883
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B+C, D

=== L2-V2-ppr-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3952  3944  3944  3954  3947  median 3947
    hydrateRoot           79    79    79    84    79  median 79
    commit A             120   121   121   130   128  median 121
    commit B             120   121   121   130   129  median 121
    click event          321   319   322   332   333  median 322
    clicked A            321   320   323   333   333  median 323
    commit C             120   121   121   130   129  median 121
    commit D             120   121   121   130   129  median 121
    DCL                 3966  3949  3946  3960  3962  median 3960
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 6800, not hidden 6800, #sec-C elements 2
    commits grouped as: A+B+C+D

=== L2-V2-ppr-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3944  3940  3941  3939  3945  median 3941
    hydrateRoot         3946  3942  3944  3943  3947  median 3944
    commit A            3994  3985  3999  4004  3982  median 3994
    commit B            3994  3985  3999  4004  3982  median 3994
    click event         4180  4177  4187  4195  4172  median 4180
    clicked A           4182  4178  4188  4196  4172  median 4182
    commit C            3994  3985  3999  4004  3982  median 3994
    commit D            3994  3985  3999  4004  3982  median 3994
    DCL                 4149  4138  4157  4158  4140  median 4149
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 6800, not hidden 6800, #sec-C elements 2
    commits grouped as: A+B+C+D

=== L2-V2-ppr-inside-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv&resumeFirst=inside   click=A   runs=5
    C last byte sent    3851  3845  3846  3845  3847  median 3846
    hydrateRoot         3855  3850  3851  3847  3850  median 3850
    commit A            3905  3902  3896  3867  3901  median 3901
    commit B            3905  3902  3896  3867  3901  median 3901
    click event         3937  3928  3936  3906  3937  median 3936
    clicked A           3938  3929  3937  3906  3938  median 3937
    commit C            3905  3902  3896  3867  3901  median 3901
    commit D            3908  3905  3906  3882  3904  median 3905
    DCL                 3905  3903  3896  3875  3902  median 3902
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B+C, D

=== L2-V2-ppr-inside-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap&resumeFirst=inside   click=A   runs=5
    C last byte sent    3849  3860  3850  3842  3850  median 3850
    hydrateRoot         3855  3865  3853  3849  3852  median 3853
    commit A            3900  3914  3906  3897  3877  median 3900
    commit B            3900  3914  3906  3897  3877  median 3900
    click event         3943  3956  3940  3937  3922  median 3940
    clicked A           3944  3957  3941  3939  3923  median 3941
    commit C            3900  3914  3906  3897  3877  median 3900
    commit D            3909  3916  3909  3900  3886  median 3909
    DCL                 3908  3914  3907  3897  3885  median 3907
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B+C, D

=== L2-V2-stream-afterdiv   ?layout=2&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3850  3851  3851  3851  3850  median 3851
    hydrateRoot         3855  3855  3856  3856  3853  median 3855
    commit A            3895  3902  3902  3894  3886  median 3895
    commit B            3895  3902  3902  3894  3886  median 3895
    click event         3933  3948  3947  3938  3932  median 3938
    clicked A           3934  3950  3948  3940  3933  median 3940
    commit C            3895  3902  3902  3894  3886  median 3895
    commit D            3905  3912  3912  3903  3895  median 3905
    DCL                 3902  3909  3909  3901  3892  median 3902
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-stream-bootstrap   ?layout=2&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3852  3853  3850  3849  3854  median 3852
    hydrateRoot         3855  3856  3855  3853  3857  median 3855
    commit A            3899  3893  3907  3889  3911  median 3899
    commit B            3899  3893  3907  3889  3911  median 3899
    click event         3922  3926  3935  3937  3939  median 3935
    clicked A           3923  3927  3936  3939  3939  median 3936
    commit C            3899  3893  3907  3889  3911  median 3899
    commit D            3901  3902  3911  3899  3918  median 3902
    DCL                 3899  3900  3908  3896  3911  median 3900
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B+C, D

=== L3-V1-ppr-afterdiv   ?layout=3&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3823  3826  3826  3829  3828  median 3826
    hydrateRoot           80    84    78    81    75  median 80
    commit A              87    90    95    98    91  median 91
    commit B              88    91    96   100    93  median 93
    click event          129   130   130   140   130  median 130
    clicked A            130   131   131   141   131  median 131
    commit C            3885  3866  3852  3888  3882  median 3882
    commit D            3889  3876  3863  3892  3892  median 3889
    DCL                 3886  3873  3859  3888  3889  median 3886
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V1-stream-afterdiv   ?layout=3&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3838  3837  3838  3839  3835  median 3838
    hydrateRoot           92    91    86    86    91  median 91
    commit A              99    97    93    93   107  median 97
    commit B              99    97    94   104   109  median 99
    click event          134   136   128   123   135  median 134
    clicked A            135   137   128   124   136  median 135
    commit C            3885  3887  3897  3898  3888  median 3888
    commit D            3894  3897  3900  3901  3896  median 3897
    DCL                 3892  3894  3898  3898  3894  median 3894
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V2-ppr-afterdiv   ?layout=3&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3946  3957  3947  3943  3942  median 3946
    hydrateRoot           79    81    80    77    75  median 79
    commit A              89    95    89    86    85  median 89
    commit B              90    97    90    87    85  median 90
    click event          123   133   121   120   117  median 121
    clicked A            124   134   122   121   118  median 122
    commit C            4146  4179  4175  4177  4164  median 4175
    commit D            3955  4180  4176  4178  4166  median 4176
    DCL                 3949  3962  3951  3947  3947  median 3949
    runs 1:
        commits in order: A B D C
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    runs 2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V2-stream-afterdiv   ?layout=3&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3949  3944  3951  3946  3951  median 3949
    hydrateRoot           80    78    83    82    81  median 81
    commit A              90    88    98    91    91  median 91
    commit B              91    94    99    92    91  median 92
    click event          123   119   136   125   124  median 124
    clicked A            123   119   137   126   124  median 124
    commit C            4150  4139  4171  4151  4178  median 4151
    commit D            3964  4113  4173  3955  4179  median 4113
    DCL                 3953  3949  3958  3950  3955  median 3953
    runs 1,2,4:
        commits in order: A B D C
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    runs 3,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== P3-inline-boundary-last-ppr-early   ?layout=4&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3826  3824  3826  3834  3823  median 3826
    hydrateRoot          322   324   323   324   323  median 323
    commit A             397   398   396   399   396  median 397
    commit B             397   398   396   399   396  median 397
    click event          593   583   576   590   581  median 583
    clicked A            594   584   577   591   583  median 584
    commit C             397   398   396   399   396  median 397
    commit D            3864  3853  3834  3851  3852  median 3852
    DCL                 3830  3828  3833  3839  3828  median 3830
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== P3-inline-boundary-last-stream-early   ?layout=4&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3828  3828  3830  3830  3830  median 3830
    hydrateRoot          332   330   333   332   334  median 332
    commit A             405   393   411   408   412  median 408
    commit B             405   393   411   408   412  median 408
    click event          590   568   594   581   596  median 590
    clicked A            592   569   595   582   597  median 592
    commit C             405   393   411   408   412  median 408
    commit D            3861  3856  3865  3839  3864  median 3861
    DCL                 3833  3832  3836  3837  3835  median 3835
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== P3-inline-boundary-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap&pcs=1000000000   click=A   runs=5
    C last byte sent    3824  3816  3824  3815  3816  median 3816
    hydrateRoot         3830  3820  3827  3820  3821  median 3821
    commit A            3890  3875  3883  3882  3880  median 3882
    commit B            3890  3875  3883  3882  3880  median 3882
    click event         3914  3911  3914  3904  3905  median 3911
    clicked A           3915  3912  3915  3905  3906  median 3912
    commit C            3890  3875  3883  3883  3880  median 3883
    commit D            3890  3875  3883  3883  3880  median 3883
    DCL                 3855  3826  3834  3848  3846  median 3846
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-inline-boundary-ppr-early   ?layout=1&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3821  3822  3826  3820  3825  median 3822
    hydrateRoot          324   324   322   323   323  median 323
    commit A             375   388   381   397   383  median 383
    commit B             375   388   381   397   383  median 383
    click event          563   577   558   577   567  median 567
    clicked A            564   578   559   578   568  median 568
    commit C             375   388   382   397   383  median 383
    commit D             375   388   382   397   383  median 383
    DCL                 3826  3827  3831  3825  3828  median 3827
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-inline-boundary-stream-early   ?layout=1&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3829  3839  3845  3828  3825  median 3829
    hydrateRoot          331   333   332   332   332  median 332
    commit A             369   396   392   400   398  median 396
    commit B             369   396   392   400   398  median 396
    click event          551   594   580   582   581  median 581
    clicked A            552   595   581   582   582  median 582
    commit C             369   396   392   400   398  median 396
    commit D             369   396   392   400   398  median 396
    DCL                 3834  3843  3853  3831  3826  median 3834
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-outlined-ppr-early   ?layout=1&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3822  3821  3832  3822  3822  median 3822
    hydrateRoot          323   324   326   325   323  median 324
    commit A             334   329   336   336   335  median 335
    commit B             334   329   336   336   335  median 335
    click event          388   364   399   392   375  median 388
    clicked A            390   365   401   394   376  median 390
    commit C            4031  4053  4050  4059  4039  median 4050
    commit D            4032  4053  4050  4059  4039  median 4050
    DCL                 3825  3828  3837  3827  3826  median 3827
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== P3-outside-ppr-early   ?layout=2&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3832  3829  3824  3828  3821  median 3828
    hydrateRoot          324   321   322   322   326  median 322
    commit A             401   366   389   377   393  median 389
    commit B             401   366   390   377   393  median 390
    click event          580   558   577   557   582  median 577
    clicked A            581   559   578   558   583  median 578
    commit C             401   366   390   377   393  median 390
    commit D             401   366   390   377   393  median 390
    DCL                 3835  3833  3827  3833  3825  median 3833
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-outside-stream-early   ?layout=2&variant=1&mode=stream&start=early   click=A   runs=5
    C last byte sent    3836  3832  3837  3834  3831  median 3834
    hydrateRoot          328   334   335   335   330  median 334
    commit A             388   404   406   400   396  median 400
    commit B             388   404   406   400   396  median 400
    click event          585   594   588   577   579  median 585
    clicked A            586   595   589   577   580  median 586
    commit C             388   404   406   400   397  median 400
    commit D             388   404   406   400   397  median 400
    DCL                 3843  3837  3846  3838  3837  median 3838
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-root-C-early   ?layout=3&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3827  3825  3819  3826  3826  median 3826
    hydrateRoot          322   323   323   323   325  median 323
    commit A             327   328   339   349   335  median 335
    commit B             328   329   340   350   338  median 338
    click event          560   561   574   578   585  median 574
    clicked A            561   562   575   579   586  median 575
    commit C             384   382   386   397   401  median 386
    DCL                 3829  3829  3825  3829  3831  median 3829
    runs 1,2,3,4,5:
        commits in order: A B C
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== P4-resume-output-missing   ?layout=1&variant=2&mode=ppr&start=bootstrap&drop=1   click=A   runs=5
    hydrateRoot           75    77    75    74    74  median 75
    commit A             286   299   286   286   294  median 286
    commit B             286   299   286   286   294  median 286
    click event          325   329   312   317   326  median 325
    clicked A            326   330   313   318   328  median 326
    commit C             123   131   122   123   127  median 123
    commit D             123   131   122   123   127  median 123
    DCL                   86    84    81    81    81  median 81
    runs 1,2,3,4,5:
        commits in order: C D A B
        errors: React error #419; React error #419
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: C+D, A+B

=== P5-early-click-A-ppr   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A-early   runs=5
    C last byte sent    3824  3827  3824  3823  3827  median 3824
    hydrateRoot         3830  3833  3829  3827  3831  median 3830
    commit A            3848  3850  3847  3845  3849  median 3848
    commit B            3848  3850  3847  3845  4100  median 3848
    click event         4067  4046  4038  4062  4078  median 4062
    clicked A           4068  4047  4039  4064  4079  median 4064
    commit C            4085  4069  4060  4084  4100  median 4084
    commit D            4085  4069  4060  4084  4100  median 4084
    DCL                 3841  3841  3840  3838  3839  median 3840
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D  |  A, B+C+D

=== P5-early-click-A-stream   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A-early   runs=5
    C last byte sent    3825  3840  3830  3832  3829  median 3830
    hydrateRoot         3830  3844  3835  3838  3833  median 3835
    commit A            3848  3862  3855  3855  3843  median 3855
    commit B            3848  3862  4087  3855  3843  median 3855
    click event         4030  4063  4063  4044  4079  median 4063
    clicked A           4032  4064  4064  4045  4081  median 4064
    commit C            4058  4082  4087  4072  4101  median 4082
    commit D            4058  4082  4087  4072  4101  median 4082
    DCL                 3841  3856  3845  3849  3839  median 3845
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D  |  A, B+C+D

=== P5-ppr-click-D   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    C last byte sent      21    21    21    21    20  median 21
    hydrateRoot          600   610   616   599   604  median 604
    commit A            3024  3033  3042  3018  3023  median 3024
    commit B            3024  3033  3043  3018  3023  median 3024
    click event         1820  1831  1839  1814  1821  median 1821
    clicked D           2121  2131  2139  2115  2121  median 2121
    commit C            3024  3033  3043  3018  3023  median 3024
    commit D            1511  1519  1527  1504  1509  median 1511
    DCL                   78    86    94    82    86  median 86
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: D, A+B+C

=== P5-ppr-no-click   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    C last byte sent      21    21    21    21    20  median 21
    hydrateRoot          598   605   608   601   600  median 601
    commit A            1802  1810  1819  1808  1807  median 1808
    commit B            1802  1810  1819  1808  1807  median 1808
    commit C            1802  1810  1819  1808  1807  median 1808
    commit D            1802  1810  1819  1808  1807  median 1808
    DCL                   81    87    83    82    92  median 83
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P5-stream-click-D   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    C last byte sent      20    21    21    20    21  median 21
    hydrateRoot          605   606   614   600   610  median 606
    commit A            3025  3031  3037  3024  3030  median 3030
    commit B            3025  3031  3037  3024  3030  median 3030
    click event         1822  1828  1835  1821  1827  median 1827
    clicked D           2123  2128  2135  2122  2128  median 2128
    commit C            3025  3031  3037  3024  3030  median 3030
    commit D            1510  1516  1524  1510  1516  median 1516
    DCL                   91    83    88    77    96  median 88
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: D, A+B+C

=== P5-stream-no-click   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    C last byte sent      21    21    20    20    21  median 21
    hydrateRoot          607   591   603   617   605  median 605
    commit A            1818  1796  1807  1826  1817  median 1817
    commit B            1818  1796  1807  1826  1817  median 1817
    commit C            1818  1797  1807  1827  1817  median 1817
    commit D            1818  1797  1807  1827  1817  median 1817
    DCL                   83    77    87    91    82  median 83
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: A+B+C+D
```

### `webkit-production`

```text
$ node compare.js cases webkit-production
playwright 1.58.2, webkit 26.0 (headless), node v24.22.3

=== L1-V1-ppr-afterdiv   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3830  3819  3824  3826  3830  median 3826
    hydrateRoot         3837  3825  3830  3833  3832  median 3832
    commit A            4324  4321  4329  4324  4324  median 4324
    commit B            4324  4321  4329  4324  4324  median 4324
    click event         4335  4332  4341  4336  4333  median 4335
    clicked A           4337  4334  4343  4339  4336  median 4337
    commit C            4324  4321  4329  4324  4324  median 4324
    commit D            4324  4321  4329  4324  4324  median 4324
    DCL                 3846  3834  3839  3842  3835  median 3839
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== L1-V1-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3825  3824  3831  3827  3826  median 3826
    hydrateRoot           35    82    81    38    80  median 80
    commit A              57   105   103    61   102  median 102
    commit B              57   105   103    61   102  median 102
    click event           71   117   114    72   114  median 114
    clicked A             73   119   116    74   117  median 116
    commit C            4284  4302  4280  4298  4316  median 4298
    commit D            4284  4302  4280  4298  4316  median 4298
    DCL                 3830  3828  3836  3832  3831  median 3831
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V1-stream-afterdiv   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3843  3839  3838  3849  3838  median 3839
    hydrateRoot         3850  3845  3844  3855  3843  median 3845
    commit A            4347  4335  4350  4347  4333  median 4347
    commit B            4347  4335  4350  4347  4333  median 4347
    click event         4355  4345  4359  4358  4344  median 4355
    clicked A           4357  4347  4362  4360  4346  median 4357
    commit C            4347  4335  4350  4347  4334  median 4347
    commit D            4347  4335  4350  4347  4334  median 4347
    DCL                 3858  3854  3853  3864  3853  median 3854
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== L1-V1-stream-bootstrap   ?layout=1&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3842  3841  3843  3837  3855  median 3842
    hydrateRoot           48    49    46    46    59  median 48
    commit A              71    71    68    68    81  median 71
    commit B              71    71    68    69    81  median 71
    click event           83    82    79    80    92  median 82
    clicked A             85    84    81    82    94  median 84
    commit C            4321  4291  4316  4313  4317  median 4316
    commit D            4321  4291  4316  4313  4317  median 4316
    DCL                 3844  3846  3848  3839  3860  median 3846
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-ppr-afterdiv   ?layout=1&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3957  3956  3958  3965  3969  median 3958
    hydrateRoot           55    41    61    64    90  median 61
    commit A              79    63    84    87   111  median 84
    commit B              79    63    84    87   111  median 84
    click event           89    74    95    98   123  median 95
    clicked A             91    76    98   100   125  median 98
    commit C            4425  4412  4401  4426  4410  median 4412
    commit D            4425  4412  4401  4427  4410  median 4412
    DCL                 3962  3957  3963  3968  3970  median 3963
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-ppr-bootstrap   ?layout=1&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3968  3955  3962  3971  3972  median 3968
    hydrateRoot           94    38    84    93    83  median 84
    commit A             116    60   106   115   107  median 107
    commit B             116    60   106   115   107  median 107
    click event          127    72   118   126   118  median 118
    clicked A            129    74   120   128   120  median 120
    commit C            4413  4425  4434  4433  4471  median 4433
    commit D            4413  4425  4434  4433  4471  median 4433
    DCL                 3971  3958  3966  3974  3975  median 3971
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-stream-afterdiv   ?layout=1&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3956  3957  3958  3946  3949  median 3956
    hydrateRoot           50    90    72    37    41  median 50
    commit A              72   112    94    59    63  median 72
    commit B              72   112    94    59    63  median 72
    click event           84   123   106    71    74  median 84
    clicked A             86   126   108    73    76  median 86
    commit C            4405  4432  4402  4431  4436  median 4431
    commit D            4405  4432  4402  4431  4436  median 4431
    DCL                 3958  3959  3961  3948  3953  median 3958
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L1-V2-stream-bootstrap   ?layout=1&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3970  3956  3955  3961  3954  median 3956
    hydrateRoot           93    34    41    75    37  median 41
    commit A             116    56    63    98    59  median 63
    commit B             116    56    63    98    60  median 63
    click event          128    68    74   110    72  median 74
    clicked A            130    70    76   112    74  median 76
    commit C            4454  4399  4423  4422  4417  median 4422
    commit D            4454  4399  4423  4422  4417  median 4422
    DCL                 3973  3958  3958  3963  3957  median 3958
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== L2-V1-ppr-afterdiv   ?layout=2&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3822  3822  3823  3825  3817  median 3822
    hydrateRoot         3828  3828  3828  3828  3819  median 3828
    commit A            3903  3898  3894  3888  3883  median 3894
    commit B            3903  3898  3894  3888  3883  median 3894
    click event         3916  3912  3908  3901  3897  median 3908
    clicked A           3918  3914  3910  3903  3900  median 3910
    commit C            3903  3898  3894  3888  3883  median 3894
    commit D            3912  3908  3904  3897  3893  median 3904
    DCL                 3838  3838  3835  3834  3825  median 3835
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-ppr-bootstrap   ?layout=2&variant=1&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3820  3815  3823  3818  3824  median 3820
    hydrateRoot         3826  3822  3828  3824  3831  median 3826
    commit A            3905  3894  3888  3899  3903  median 3899
    commit B            3905  3894  3888  3899  3903  median 3899
    click event         3918  3909  3902  3913  3916  median 3913
    clicked A           3920  3913  3905  3915  3918  median 3915
    commit C            3905  3894  3888  3899  3903  median 3899
    commit D            3914  3905  3898  3909  3912  median 3909
    DCL                 3835  3832  3834  3833  3841  median 3834
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V1-stream-afterdiv   ?layout=2&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3832  3844  3830  3833  3832  median 3832
    hydrateRoot         3839  3851  3837  3842  3839  median 3839
    commit A            3913  3919  3907  3909  3909  median 3909
    commit B            3913  3919  3907  3909  3909  median 3909
    click event         3926  3932  3922  3923  3918  median 3923
    clicked A           3928  3934  3924  3925  3920  median 3925
    commit C            3913  3919  3907  3909  3909  median 3909
    commit D            3922  3928  3918  3919  3912  median 3919
    DCL                 3849  3861  3846  3852  3849  median 3849
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B+C, D

=== L2-V1-stream-bootstrap   ?layout=2&variant=1&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3826  3825  3848  3830  3831  median 3830
    hydrateRoot         3833  3832  3855  3832  3837  median 3833
    commit A            3905  3905  3932  3889  3907  median 3905
    commit B            3905  3905  3932  3889  3907  median 3905
    click event         3919  3918  3945  3903  3921  median 3919
    clicked A           3922  3921  3947  3905  3923  median 3922
    commit C            3905  3905  3932  3889  3907  median 3905
    commit D            3915  3914  3941  3899  3917  median 3915
    DCL                 3843  3843  3865  3835  3847  median 3843
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-ppr-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3957  3950  3945  3944  3948  median 3948
    hydrateRoot           71    40    45    39    40  median 40
    commit A             149   102   106    99   101  median 102
    commit B             149   102   106    99   101  median 102
    click event          609   563   560   557   579  median 563
    clicked A            612   569   562   560   583  median 569
    commit C             149   102   106    99   101  median 102
    commit D             149   102   106    99   101  median 102
    DCL                 3960  3953  3952  3949  3950  median 3952
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 6800, not hidden 6800, #sec-C elements 2
    commits grouped as: A+B+C+D

=== L2-V2-ppr-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap   click=A   runs=5
    C last byte sent    3947  3958  3942  3957  3943  median 3947
    hydrateRoot         3951  3963  3944  3961  3945  median 3951
    commit A            4028  4040  4014  4041  4021  median 4028
    commit B            4028  4041  4015  4041  4021  median 4028
    click event         4425  4437  4408  4436  4420  median 4425
    clicked A           4428  4439  4410  4439  4423  median 4428
    commit C            4028  4041  4015  4041  4021  median 4028
    commit D            4028  4041  4015  4041  4021  median 4028
    DCL                 3961  3975  3950  3970  3952  median 3961
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 6800, not hidden 6800, #sec-C elements 2
    commits grouped as: A+B+C+D

=== L2-V2-ppr-inside-afterdiv   ?layout=2&variant=2&mode=ppr&start=afterdiv&resumeFirst=inside   click=A   runs=5
    C last byte sent    3866  3854  3856  3871  3869  median 3866
    hydrateRoot         3870  3860  3860  3876  3874  median 3870
    commit A            3944  3931  3927  3950  3941  median 3941
    commit B            3944  3931  3927  3950  3941  median 3941
    click event         3957  3945  3941  3966  3955  median 3955
    clicked A           3959  3947  3943  3968  3957  median 3957
    commit C            3944  3931  3927  3950  3941  median 3941
    commit D            3953  3941  3937  3962  3951  median 3951
    DCL                 3877  3870  3867  3887  3883  median 3877
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-ppr-inside-bootstrap   ?layout=2&variant=2&mode=ppr&start=bootstrap&resumeFirst=inside   click=A   runs=5
    C last byte sent    3860  3876  3873  3870  3872  median 3872
    hydrateRoot         3866  3882  3875  3877  3879  median 3877
    commit A            3931  3957  3926  3955  3947  median 3947
    commit B            3931  3957  3926  3955  3947  median 3947
    click event         3945  3970  3941  3968  3960  median 3960
    clicked A           3947  3972  3944  3970  3962  median 3962
    commit C            3931  3957  3926  3955  3947  median 3947
    commit D            3941  3966  3937  3964  3956  median 3956
    DCL                 3874  3892  3878  3887  3890  median 3887
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L2-V2-stream-afterdiv   ?layout=2&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3842  3855  3854  3869  3876  median 3855
    hydrateRoot         3846  3862  3857  3877  3879  median 3862
    commit A            3912  3935  3929  3946  3943  median 3935
    commit B            3912  3935  3929  3946  3943  median 3935
    click event         3921  3948  3941  3960  3957  median 3948
    clicked A           3923  3951  3944  3962  3959  median 3951
    commit C            3912  3935  3929  3946  3943  median 3935
    commit D            3915  3944  3937  3956  3953  median 3944
    DCL                 3853  3872  3865  3886  3886  median 3872
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D  |  A+B+C, D

=== L2-V2-stream-bootstrap   ?layout=2&variant=2&mode=stream&start=bootstrap   click=A   runs=5
    C last byte sent    3844  3870  3865  3859  3869  median 3865
    hydrateRoot         3851  3875  3867  3862  3875  median 3867
    commit A            3922  3939  3930  3920  3946  median 3930
    commit B            3922  3939  3930  3920  3946  median 3930
    click event         3936  3953  3944  3935  3960  median 3944
    clicked A           3939  3955  3947  3937  3962  median 3947
    commit C            3922  3939  3930  3920  3946  median 3930
    commit D            3932  3949  3940  3930  3956  median 3940
    DCL                 3860  3882  3870  3867  3885  median 3870
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== L3-V1-ppr-afterdiv   ?layout=3&variant=1&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3830  3831  3825  3828  3825  median 3828
    hydrateRoot           36    45    66    43    81  median 45
    commit A              74    82   104    88   120  median 88
    commit B              76    84   105    90   132  median 90
    click event           82    89   122    98   136  median 98
    clicked A             84    92   124   100   138  median 100
    commit C            3891  3899  3900  3894  3892  median 3894
    commit D            3901  3908  3910  3903  3901  median 3903
    DCL                 3834  3841  3836  3837  3835  median 3836
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V1-stream-afterdiv   ?layout=3&variant=1&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3850  3838  3862  3837  3861  median 3850
    hydrateRoot           64    48    72    50    78  median 64
    commit A             108    86   117    90   115  median 108
    commit B             110    87   119    91   116  median 110
    click event          118    93   127    97   122  median 118
    clicked A            120    95   130   100   124  median 120
    commit C            3902  3909  3938  3908  3936  median 3909
    commit D            3911  3918  3949  3917  3946  median 3918
    DCL                 3853  3848  3872  3848  3872  median 3853
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V2-ppr-afterdiv   ?layout=3&variant=2&mode=ppr&start=afterdiv   click=A   runs=5
    C last byte sent    3951  3966  3965  3959  3958  median 3959
    hydrateRoot           37    94    97    93    85  median 93
    commit A              58   115   118   113   104  median 113
    commit B              60   116   119   114   106  median 114
    click event           67   124   126   122   113  median 122
    clicked A             70   126   128   124   115  median 124
    commit C            4404  4420  4440  4436  4406  median 4420
    commit D            4406  4421  4442  4438  4408  median 4421
    DCL                 3954  3969  3968  3962  3959  median 3962
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== L3-V2-stream-afterdiv   ?layout=3&variant=2&mode=stream&start=afterdiv   click=A   runs=5
    C last byte sent    3969  3968  3964  3949  3946  median 3964
    hydrateRoot           83    85    81    38    39  median 81
    commit A             103   105   101    59    59  median 101
    commit B             105   106   102    60    61  median 102
    click event          112   113   109    68    68  median 109
    clicked A            114   116   111    70    70  median 111
    commit C            4439  4413  4429  4398  4454  median 4429
    commit D            4442  4415  4432  4401  4455  median 4432
    DCL                 3973  3972  3969  3953  3951  median 3969
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== P3-inline-boundary-last-ppr-early   ?layout=4&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3827  3824  3819  3822  3826  median 3824
    hydrateRoot          312   335   316   340   312  median 316
    commit A             400   405   377   406   399  median 400
    commit B             401   405   377   406   399  median 401
    click event          810   814   786   820   811  median 811
    clicked A            812   817   789   823   814  median 814
    commit C             401   405   377   407   399  median 401
    commit D            3866  3864  3859  3861  3868  median 3864
    DCL                 3833  3829  3825  3827  3832  median 3829
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== P3-inline-boundary-last-stream-early   ?layout=4&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3840  3839  3836  3863  3854  median 3840
    hydrateRoot          342   336   312   367   342  median 342
    commit A             396   396   377   424   395  median 396
    commit B             396   396   377   424   395  median 396
    click event          804   819   792   838   802  median 804
    clicked A            807   821   795   841   804  median 807
    commit C             396   396   377   424   395  median 396
    commit D            3876  3879  3878  3900  3895  median 3879
    DCL                 3842  3845  3843  3866  3861  median 3845
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C, D

=== P3-inline-boundary-ppr-bootstrap   ?layout=1&variant=1&mode=ppr&start=bootstrap&pcs=1000000000   click=A   runs=5
    C last byte sent    3824  3823  3823  3830  3823  median 3823
    hydrateRoot         3831  3828  3831  3837  3829  median 3831
    commit A            3909  3906  3909  3924  3909  median 3909
    commit B            3909  3906  3909  3924  3909  median 3909
    click event         3919  3917  3917  3932  3919  median 3919
    clicked A           3921  3920  3920  3935  3921  median 3921
    commit C            3909  3906  3909  3924  3909  median 3909
    commit D            3909  3906  3909  3924  3909  median 3909
    DCL                 3841  3838  3840  3847  3839  median 3840
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-inline-boundary-ppr-early   ?layout=1&variant=1&mode=ppr&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3822  3831  3827  3834  3829  median 3829
    hydrateRoot          316   311   311   340   310  median 311
    commit A             371   385   386   386   387  median 386
    commit B             371   385   386   386   387  median 386
    click event          787   794   794   807   792  median 794
    clicked A            790   797   797   810   794  median 797
    commit C             371   385   386   386   387  median 386
    commit D             371   385   386   386   387  median 386
    DCL                 3827  3835  3831  3838  3833  median 3833
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-inline-boundary-stream-early   ?layout=1&variant=1&mode=stream&start=early&pcs=1000000000   click=A   runs=5
    C last byte sent    3834  3841  3860  3841  3834  median 3841
    hydrateRoot          328   320   341   320   319  median 320
    commit A             371   394   424   395   394  median 394
    commit B             371   394   424   395   394  median 394
    click event          790   796   835   804   806  median 804
    clicked A            793   798   838   808   808  median 808
    commit C             372   394   424   395   394  median 394
    commit D             372   394   424   395   394  median 394
    DCL                 3839  3846  3864  3844  3839  median 3844
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-outlined-ppr-early   ?layout=1&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3840  3831  3833  3826  3821  median 3831
    hydrateRoot          311   309   310   310   306  median 310
    commit A             346   346   350   348   343  median 346
    commit B             346   346   350   348   343  median 346
    click event          357   357   360   359   354  median 357
    clicked A            359   359   363   361   357  median 359
    commit C            4295  4282  4299  4289  4269  median 4289
    commit D            4295  4282  4299  4289  4269  median 4289
    DCL                 3844  3836  3837  3830  3825  median 3836
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B, C+D

=== P3-outside-ppr-early   ?layout=2&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3827  3829  3821  3824  3831  median 3827
    hydrateRoot          306   307   307   338   310  median 307
    commit A             364   365   375   397   393  median 375
    commit B             364   365   375   397   393  median 375
    click event          777   770   793   809   817  median 793
    clicked A            780   773   796   811   820  median 796
    commit C             364   365   375   397   393  median 375
    commit D             364   365   375   397   393  median 375
    DCL                 3831  3834  3825  3828  3835  median 3831
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-outside-stream-early   ?layout=2&variant=1&mode=stream&start=early   click=A   runs=5
    C last byte sent    3826  3832  3835  3841  3857  median 3835
    hydrateRoot          314   320   316   319   367  median 319
    commit A             384   399   400   398   431  median 399
    commit B             385   399   400   398   431  median 399
    click event          799   812   825   808   842  median 812
    clicked A            802   815   827   811   845  median 815
    commit C             385   399   400   398   431  median 399
    commit D             385   399   400   398   431  median 399
    DCL                 3831  3836  3837  3845  3858  median 3837
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P3-root-C-early   ?layout=3&variant=1&mode=ppr&start=early   click=A   runs=5
    C last byte sent    3828  3828  3825  3821  3834  median 3828
    hydrateRoot          308   337   341   304   312  median 312
    commit A             360   357   360   329   357  median 357
    commit B             362   358   361   330   358  median 358
    click event          795   797   812   774   799  median 797
    clicked A            798   800   815   778   802  median 800
    commit C             394   391   395   371   391  median 391
    DCL                 3833  3832  3830  3821  3838  median 3832
    runs 1,2,3,4,5:
        commits in order: A B C
        errors: React error #418
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: (separate roots)

=== P4-resume-output-missing   ?layout=1&variant=2&mode=ppr&start=bootstrap&drop=1   click=A   runs=5
    hydrateRoot           34    75    74    76    73  median 74
    commit A             499   541   540   538   546  median 540
    commit B             499   541   540   538   546  median 540
    click event          509   550   550   548   556  median 550
    clicked A            511   552   552   550   558  median 552
    commit C              83   124   123   125   123  median 123
    commit D              83   124   123   125   123  median 123
    DCL                   36    77    76    79    76  median 76
    runs 1,2,3,4,5:
        commits in order: C D A B
        errors: React error #419; React error #419
        final buttons: A clicks=1 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: C+D, A+B

=== P5-early-click-A-ppr   ?layout=1&variant=1&mode=ppr&start=afterdiv   click=A-early   runs=5
    C last byte sent    3834  3832  3824  3828  3820  median 3828
    hydrateRoot         3839  3839  3830  3834  3827  median 3834
    commit A            4309  4332  4329  4302  4310  median 4310
    commit B            4341  4362  4361  4327  4333  median 4341
    click event         4315  4339  4331  4311  4312  median 4315
    clicked A           4317  4343  4335  4313  4315  median 4317
    commit C            4341  4362  4361  4327  4333  median 4341
    commit D            4341  4362  4361  4327  4333  median 4341
    DCL                 3848  3848  3839  3843  3837  median 3843
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A, B+C+D

=== P5-early-click-A-stream   ?layout=1&variant=1&mode=stream&start=afterdiv   click=A-early   runs=5
    C last byte sent    3833  3840  3840  3857  3825  median 3840
    hydrateRoot         3839  3846  3846  3864  3829  median 3846
    commit A            4317  4319  4327  4343  4319  median 4319
    commit B            4346  4345  4348  4365  4341  median 4346
    click event         4319  4328  4328  4346  4321  median 4328
    clicked A           4323  4330  4331  4348  4324  median 4330
    commit C            4346  4345  4348  4365  4341  median 4346
    commit D            4346  4345  4348  4365  4341  median 4346
    DCL                 3847  3854  3855  3873  3836  median 3854
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0 | D (user-42) clicks=0
        rows of C in document 3400, not hidden 3400, #sec-C elements 1
    commits grouped as: A, B+C+D

=== P5-ppr-click-D   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    C last byte sent      22    21    21    21    20  median 21
    hydrateRoot          569   604   563   556   568  median 568
    commit A            2420  2458  2413  2410  2414  median 2414
    commit B            2420  2458  2413  2410  2414  median 2414
    click event         1210  1247  1200  1200  1203  median 1203
    clicked D           1512  1549  1502  1502  1505  median 1505
    commit C            2420  2458  2413  2410  2414  median 2414
    commit D             908   945   898   898   901  median 901
    DCL                   49    83    42    42    48  median 48
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: D, A+B+C

=== P5-ppr-no-click   ?layout=1&variant=2&mode=ppr&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    C last byte sent      21    21    21    21    21  median 21
    hydrateRoot          557   558   596   555   563  median 558
    commit A            1786  1799  1818  1774  1809  median 1799
    commit B            1786  1799  1818  1774  1809  median 1799
    commit C            1786  1799  1818  1774  1809  median 1799
    commit D            1786  1799  1818  1774  1809  median 1799
    DCL                   42    43    83    42    42  median 42
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: A+B+C+D

=== P5-stream-click-D   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-D   runs=5
    C last byte sent      21    20    20    20    20  median 20
    hydrateRoot          562   565   560   563   573  median 563
    commit A            2413  2395  2409  2412  2426  median 2412
    commit B            2413  2395  2409  2412  2426  median 2412
    click event         1202  1183  1197  1200  1215  median 1200
    clicked D           1504  1486  1499  1502  1517  median 1502
    commit C            2413  2395  2409  2412  2426  median 2412
    commit D             900   881   895   898   913  median 898
    DCL                   41    53    45    42    52  median 45
    runs 1,2,3,4,5:
        commits in order: D A B C
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=1
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: D, A+B+C

=== P5-stream-no-click   ?layout=1&variant=2&mode=stream&start=manual&rows=30&delay=0&slow=300   click=manual-none   runs=5
    C last byte sent      20    21    21    21    20  median 21
    hydrateRoot          554   567   601   567   564  median 567
    commit A            1779  1810  1842  1808  1804  median 1808
    commit B            1779  1810  1842  1808  1804  median 1808
    commit C            1779  1810  1842  1808  1804  median 1808
    commit D            1779  1810  1842  1808  1804  median 1808
    DCL                   43    46    80    44    43  median 44
    runs 1,2,3,4,5:
        commits in order: A B C D
        errors: none
        final buttons: A clicks=0 | B clicks=0 | C (user-7) clicks=0 | D (user-42) clicks=0
        rows of C in document 30, not hidden 30, #sec-C elements 1
    commits grouped as: A+B+C+D
```
