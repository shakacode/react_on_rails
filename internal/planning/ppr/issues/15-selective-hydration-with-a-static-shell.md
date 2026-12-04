# 15 Can the components in a static shell be hydrated selectively while a large component is still downloading?

Type: research
Status: resolved
Blocked by: none

## Question

Abanoub's words, lightly edited:

> A user uses PPR. A static HTML file was generated, and the resume runs on each request. The static HTML has the
> components A, B and C, which are request-independent. The resume renders the components C and D. Can A, B and C use
> the selective hydration feature? Assume that the HTML of the C component is huge and takes some time to download. Can
> we hydrate A and B while C is still downloading its HTML?

"Selective hydration" is the React feature (React 18 and newer) where React hydrates each Suspense boundary
separately: hydration can start before all HTML has arrived, and React hydrates first the boundary that the user
interacts with.

The text puts C both in the static HTML and in the resume. Both readings are covered:

- **Variant 1:** C is request-independent. Its huge HTML is in the stored static shell. The resume renders D.
- **Variant 2:** C is request-dependent. The static shell has A and B and a fallback for C. The resume renders C (huge)
  and D.

React on Rails renders each view-helper call as its own React root inside its own `<div>`, so three page layouts are
covered:

- **Layout 1:** one React root; A, B, C and D are children, each inside its own Suspense boundary.
- **Layout 2:** one React root; A, B and C are not inside any Suspense boundary; only D is.
- **Layout 3:** separate React roots on one page (A, B and C each in its own `<div>` with its own `hydrateRoot`).

The answer must say:

1. For each variant and layout: do A and B become interactive (a click on a button in A changes its state) before the
   last byte of C's HTML has arrived? With measured times.
2. What React writes for a huge finished Suspense boundary in the static shell: inline HTML, or a fallback plus a
   hidden segment that a `$RC` script moves into place. The postponed state contains `"progressiveChunkSize":12800`.
   Does that size limit change the output of `prerender` and of `renderToPipeableStream`, and what does it mean for
   where C's bytes sit in the response?
3. What must have arrived in the browser before `hydrateRoot` can run without a hydration error? What happens when
   `hydrateRoot` runs while the browser has parsed A and B but only a part of C (with C inside a Suspense boundary, and
   with C outside every Suspense boundary)?
4. Are A and B hydrated and interactive while the resume output is still arriving, and what does React do with a
   boundary whose content has not arrived?
5. Does React hydrate first the boundary that the user clicks, in the static shell plus resume case, in the same way
   as with `renderToPipeableStream` output?
6. Where must the script that starts hydration sit in the HTML so that hydration starts before C has downloaded? How
   does React on Rails Pro start hydration during streaming on `main`, and where do its tags sit relative to the
   component's HTML?
7. A comparison run with `renderToPipeableStream` for the same page, which is how streaming works on `main`.
8. Everything that could not be determined, and what would determine it.

This is a research ticket. It finds facts with experiments in a real browser. It makes no design decision for React on
Rails.

## Answer

The full findings are in [research/selective-hydration-with-ppr.md](../research/selective-hydration-with-ppr.md). All
runs used React 19.3.1 (development build) in a real browser: Chromium 145, headless, driven by Playwright. A Node.js
server sent the stored static shell and then the resume output in one response. C had 385 kB of HTML, and the server
sent it in pieces over about 3.9 seconds. Every case ran 5 times. The 5 runs of a case always had the same outcome.
Times below are medians, in milliseconds after the request. No Rails app was run.

1. **Do A and B become interactive before C's last byte?** It depends on the layout and on where the script that
   starts hydration sits.

   | Layout                                | Variant 1 (C in the static shell)                                                                                                                            | Variant 2 (C from the resume)                       |
   | ------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ | --------------------------------------------------- |
   | 1: each component in its own boundary | Yes with React's bootstrap script (A hydrated at 138 ms, C's last byte at 3826 ms). No with a script after the container's `</div>` (A hydrated at 4152 ms). | Yes with both script positions (144 ms and 147 ms). |
   | 2: A, B and C outside every boundary  | No. `hydrateRoot` runs after C's last byte (3825 ms).                                                                                                        | No. The static shell is empty.                      |
   | 3: separate roots                     | Yes (A hydrated at 145 ms).                                                                                                                                  | Yes (146 ms).                                       |

   "Hydrated" means that React committed the component. In every "yes" case a real mouse click on A's button changed
   A's state before C's last byte left the server, in 5 of 5 runs.

2. **What React writes for a huge finished boundary.** React moves it out of the root's markup. The root's markup
   holds C's fallback with the marker `<!--$?-->`. C's HTML follows after the root's markup in
   `<div hidden id="S:1">`, with a `$RC` script that moves it into place. `prerender` and `renderToPipeableStream`
   use the same rule: a finished boundary is moved out when the running total of bytes written in place would pass
   `progressiveChunkSize` (12800 bytes by default). The resume reads the limit from the postponed state. In
   variant 1, C's bytes are therefore in the static shell, after React's bootstrap script (byte 429) and before the
   end of the static shell. With `progressiveChunkSize: 1000000000`, C stays in the root's markup and the bootstrap
   script comes after it.
3. **What must have arrived before `hydrateRoot`.** All of the root's own markup: everything outside the Suspense
   boundaries, and all of every boundary that React wrote in place. The content of a boundary whose place holds a
   fallback need not have arrived. When `hydrateRoot` ran with A, B and 359 of C's 3400 rows parsed:
   - C outside every boundary: React reported "Hydration failed because the server rendered text didn't match the
     client" through `onRecoverableError` and rendered the whole root again on the client.
   - C in a boundary written in place, with D's boundary after it: React reported the same error for HTML instead of
     text, and rendered the whole root again on the client.
   - C in a boundary written in place, as the last child: React reported the error and rendered only C's boundary
     again.
   - C in a boundary that React moved out (the default for this size): no error. A and B were hydrated 46 ms later.
4. **While the resume output is arriving,** A and B are hydrated and interactive. A boundary whose content has not
   arrived keeps the server's fallback and is not hydrated. React hydrates it after its content has arrived and
   `$RC` has moved it into place. When the document finishes loading and the content never arrived, React renders
   the boundary on the client and reports "The server could not finish this Suspense boundary". One more fact:
   React hydrates all boundaries that are ready at the same moment in one render and commits them together. When
   C's HTML was already complete at the moment `hydrateRoot` ran, A and B were committed together with C, about
   300 ms after the call.
5. **Click priority.** React hydrates first the boundary that the user clicks. With a click on D right after
   `hydrateRoot`, the order of commits was `D A B C` in 5 of 5 runs, and `A B C D` without the click. The results for
   the static shell plus resume output and for `renderToPipeableStream` output were the same, with medians within
   8 ms. The `pointerdown` event of the click starts the hydration, and the click is not lost.
6. **Where the script must sit.** It must run after the root's own markup has been parsed and before C's bytes
   arrive. React's bootstrap script (`bootstrapScriptContent`, `bootstrapScripts`, `bootstrapModules`) sits there:
   right after the root's markup and before the hidden segments. React on Rails Pro on `main` passes no bootstrap
   option. It writes an inline script after the component's closing `</div>` that calls
   `ReactOnRails.reactOnRailsComponentLoaded('DOM_ID')`. That script runs after the browser has parsed the whole
   first chunk. The first chunk of `renderToPipeableStream` includes the hidden segment of every boundary that was
   finished when the shell was written (386826 of 386964 bytes for the test page). This part is read from the code
   only.
7. **Comparison with `renderToPipeableStream`.** Every pair of cases had the same outcome, with one exception. When
   the static shell is empty (layout 2, variant 2), the resume output is the root's markup. Placed after `</html>`,
   it left the container empty, and React rendered the root on the client with an error (5 of 5 runs). With the
   first chunk of the resume output inside the container, the results equalled those of `renderToPipeableStream`.
   Two smaller differences: the stored static shell is sent at 1 ms and the first byte of `renderToPipeableStream`
   at about 63 ms, and the boundary ids `B:0` and `B:1` change places when a finished boundary is moved out.
8. **Not determined.** Other browsers than Chromium. React's production build. A real React on Rails Pro page with
   Rails and the Node renderer, including its `async` client bundle. A real network with compression and a proxy
   that buffers. A click on a fallback. Nested boundaries. Stylesheets and images inside a boundary. React Server
   Components. The research note says what would determine each one.
