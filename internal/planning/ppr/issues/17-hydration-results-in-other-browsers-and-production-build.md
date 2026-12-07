# 17 Do the hydration results for a static shell hold in Firefox and WebKit, and with React's production build?

Type: research
Status: resolved
Blocked by: none

## Question

The ticket
[Can the components in a static shell be hydrated selectively while a large component is still downloading?](15-selective-hydration-with-a-static-shell.md)
ran every case in one browser, Chromium 145, and with React's development build only. Do the same cases have the
same outcome in Firefox and in WebKit? Do they have the same outcome with React's production build?

## Known facts

- The results depend on how a browser hands partly received HTML to scripts: when an inline script runs, what the
  DOM holds at that moment, and when animation frames run. These rules are implemented by each browser on its own.
- The programs of the experiment are the programs of ticket 15. They are not committed. The driver `run.js` reads the
  browser from the environment variable `BROWSER` and passes the name to Playwright (`chromium`, `firefox` or
  `webkit`). The two diagnostic programs `trace.js` and `events.js` use Chromium only.
- The Firefox and WebKit builds for Playwright 1.58.2 were not installed on the machine on 2026-12-04.
- The browser bundle is built with `process.env.NODE_ENV` set to `"development"` in `build.js`, and the server runs
  with `NODE_ENV=development`.
- With the development build, React needed about 150 ms to hydrate the large component (3400 rows) and about 250 ms
  to render it on the client. Both numbers are expected to be smaller with the production build. This was not
  measured.

## The answer must say

- For each browser: for every case of that ticket, whether the outcome is the same as in Chromium. The outcome is
  the order of the commits, the errors, and the final DOM.
- For each browser: the medians of the cases in section 1 of the research note, next to the Chromium medians.
- For the production build in Chromium: the same two points.
- Each difference, with its cause when the cause can be found.
- Everything that could not be determined, and what would determine it.

## Answer

The full findings are in
[research/selective-hydration-other-browsers-and-production-build.md](../research/selective-hydration-other-browsers-and-production-build.md).
The 38 cases of ticket 15 ran again on the Node.js test server of that ticket, 5 times each, with React 19.3.1 and
Playwright 1.58.2. They ran in Chromium 145, Firefox 146 and WebKit 26, each with React's development build and
with React's production build. The base of every comparison is Chromium with the development build. Times are
medians in milliseconds after the request. A and B are the small components. C is the large one (385 kB, sent over
about 3.8 seconds). D is the small request-dependent one.

1. **The result of ticket 15 holds in every configuration.** Ticket 15 asked for 22 cases whether a real click on A
   works before C's last byte. In each of the 22 cases, every configuration gave the same count as Chromium: 5 of 5
   runs or 0 of 5 runs. With React's bootstrap script and C in its own Suspense boundary, A was committed at
   140 ms in Chromium, 125 ms in Firefox and 96 ms in WebKit. With the script after the closing `</div>`, A was
   committed after C's last byte in all three (4149 ms, 4132 ms, 4408 ms).
2. **Firefox, development build: 36 of 38 cases have the same outcome as Chromium.** The outcome is the order of the
   commits, the errors and the final DOM. The two cases that differ are in points 4 and 5.
3. **WebKit, development build: 37 of 38 cases have the same outcome.** The case that differs is in point 4.
4. **Difference in Firefox and WebKit: the resume output never arrives (`P4-resume-output-missing`).** Chromium
   committed A, B, C and D in one commit. Firefox and WebKit committed C and D first and A and B 170 ms (Firefox)
   or 422 ms (WebKit) later, in 5 of 5 runs. The errors (React error 419, two times) and the final DOM are equal.
   Cause, read in React's source and confirmed with a probe: React gives a boundary whose content has not arrived a
   higher priority when `document.readyState` is no longer `loading`. In this case the whole response arrives
   before the client bundle runs. The document finishes loading a few milliseconds after the `hydrateRoot` call.
   In Chromium React's first render read `loading`. In Firefox it read `interactive`, in WebKit `complete`.
5. **Difference in Firefox: two separate roots have no fixed order (`L3-V2-ppr-afterdiv`).** C and D are separate
   React roots, and both arrive at the end of the response. Chromium and WebKit committed C first in every run.
   Firefox committed D first in 1 of 5 runs with the development build. Each root has its own call of React's
   inline function `$RV`, and nothing in React orders two roots. The final DOM is equal. With the production build
   Firefox did the same in 1 of 5 runs, and in 3 of 5 runs of `L3-V2-stream-afterdiv`.
6. **Production build in Chromium: 38 of 38 cases have the same outcome as the development build.** The text of
   an error differs: `Minified React error #418` or `#419` in place of a sentence. The number of errors is equal in
   every case. Every step of React is shorter. `hydrateRoot` was called at 62 ms (development build: 113 ms). React
   hydrated A, B and C in 62 ms (177 ms). React rendered the whole root in the browser after error 418 in 67 ms
   (257 ms). The server sent C's first piece at 12 ms (70 ms) where it renders C for each request.
7. **Production build in Firefox and WebKit, run in addition to what the ticket asks.** WebKit: all 38 cases have
   the same outcome with both builds. Firefox: 37 of 38 cases have the same outcome with both builds. The case
   that differs is `L3-V2-stream-afterdiv` of point 5. The difference of point 4 appeared with the production
   build too, in 5 of 5 runs in both browsers.
8. **Timing differences that do not change the outcome.**
   - Firefox sometimes committed A and B before C when `hydrateRoot` is called after C's last byte and C is in its
     own boundary: in 5 of 10 runs with the development build and in 10 of 10 runs with the production build.
     Chromium and WebKit committed them with C in every run. A and B were still committed after C's last byte.
   - Chromium sometimes committed D later than C, by up to 165 ms (development build) or 276 ms (production
     build). In Firefox and WebKit D followed C within 26 ms. With the development build, Chromium parsed D's
     content more than 30 ms after C's last element in 50 of 110 runs, although the server sends both in one
     write. React's inline code then waits 300 ms before it shows D (`FALLBACK_THROTTLE_MS`).
   - WebKit committed C about 230 ms later than Chromium when C is inside a Suspense boundary (4347 ms against
     4109 ms), and about 290 ms later with the production build. The cause was not determined.
9. **The test driver changed.** In WebKit, Playwright's `page.click` waits in `locator.scrollIntoViewIfNeeded`
   until the page has loaded (4114 ms in a probe). The driver of this ticket reads the position of the button with
   one script call and sends raw mouse events with `page.mouse`. With the new driver, all 38 Chromium cases have
   the same outcome as in ticket 15.
10. **Not determined.** Safari itself. Other versions and platforms of the three browsers. A minified bundle. Why
    WebKit needs more time to commit C inside a boundary. Why Firefox sometimes hydrates A and B before `$RV`
    moves C, and how early a click works in those runs. Why Chromium sometimes parses D's content late. How often
    the rare orders happen (every case ran 5 times). The research note says what would determine each one.
