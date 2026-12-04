# 17 Do the hydration results for a static shell hold in Firefox and WebKit, and with React's production build?

Type: research
Status: open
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
