# 03 How does Next.js implement Partial Prerendering?

Type: research
Status: resolved
Blocked by: none

## Question

Next.js is a React framework made by Vercel. Next.js has a feature that it calls Partial Prerendering. The feature is
built on the same React functions that ticket 01 studied: `prerender` and `resume`.

How does the latest stable version of Next.js implement Partial Prerendering? The answer must cover these points:

1. **Enabling.** What does a developer write to enable the feature, for the whole app and for one route?
2. **The rule that ends the partial prerender.** Ticket 01 found that React leaves a part for the resume in one way
   only: the part is still pending when the `signal` given to `prerender` aborts. When does Next.js abort, and how does
   Next.js know that every part that can finish has finished?
3. **Data during the partial prerender.** Which data may a component read during the partial prerender? What happens
   when a component reads request data (cookies, headers, URL parameters) inside a Suspense boundary, and outside every
   Suspense boundary?
4. **Data during the resume.** How does request data reach the resumed parts?
5. **React Server Components.** Ticket 02 found that React cannot resume an RSC payload, and that rows from two RSC
   renders cannot be mixed. How does Next.js produce the RSC payload for the partial prerender and for the resume? How
   does the browser get one RSC payload that matches the static shell?
6. **What is stored.** Which files or records does Next.js store for one route, in which format, and under which key?
7. **Nothing stored.** What does a request get when no static shell is stored for its route?
8. **Invalidation.** What makes Next.js render the static shell again?
9. **The response.** How does Next.js join the stored static shell and the resume output into one HTTP response?
10. **Failures.** What happens when the resume fails, and when the postponed state comes from an older build?
11. **React version.** Which React build does Next.js use for these functions, and does Next.js depend on any React
    API that the stable React 19.3.1 package does not export?
12. **Limits.** Which limits does the Next.js documentation state?

The findings go in `research/nextjs-ppr.md`.

## Answer

The full findings are in [research/nextjs-ppr.md](../research/nextjs-ppr.md). Every claim there is labelled as run,
read from source, or read from the docs.

- **Version studied:** Next.js 16.5.0 (tag `v16.5.0`, commit `62f94d4a9`), the npm `latest` version on 2026-12-04.
- **Checked again after the research:** seven source citations matched the cloned source. The test app was built
  again, and one response was captured again. The stored files, the first chunk of the response, the unsent `fetch`
  and the zero-delay timer result were the same as in the note.
- **Not checked in a browser.** Every result comes from the source, the stored files, or the raw HTTP response.

Two Next.js names are used below:

- **`use cache`**: a directive that the developer writes at the top of a function or a component. Next.js stores the
  result of the function and reuses it.
- **Request functions**: `cookies()`, `headers()`, `searchParams` and `connection()`. A component calls one of them to
  read data of the current request.

The findings:

- **Enabling.** The developer sets `cacheComponents: true` in `next.config`. Every page of the App Router then gets a
  partial prerender. Next.js 16 has no switch for one route. The older option `experimental.ppr` was removed.
- **Two renders.** Next.js renders the page twice for one partial prerender. The first render only fills caches:
  Next.js waits until every `use cache` read has finished, aborts the render, and keeps the cache entries. The second
  render reads the cache entries and produces the output that Next.js stores.
- **The rule that ends the second render.** Next.js schedules five timer callbacks and makes Node run all five in one
  turn of the event loop. The fifth callback aborts the render. Between the start and the abort, only microtasks,
  `process.nextTick` callbacks and immediates run. A component that waits for a new timer or for real I/O is still
  pending at the abort. In the test, a component that waited for one `setTimeout(..., 0)` was left for the resume.
- **What goes into the static shell.** Results of `use cache` functions, and work that finishes in microtasks.
- **How request data stays pending.** During the partial prerender, a request function returns a promise that never
  resolves. An uncached `fetch` also returns such a promise, and Next.js does not send the HTTP request. A Suspense
  boundary around the component becomes a fallback in the static shell.
- **Request data outside every Suspense boundary.** `next build` fails. The route can set `instant = false`; the route
  then gets an empty static shell.
- **Other I/O.** Next.js recognizes request data only in its own functions. Next.js does not recognize other I/O, for
  example a database client or a timer. Such a part is left for the resume only because it is still pending at the
  abort.
- **The resume.** The resume is a new render of the whole page with the real request. Request functions resolve with
  the real data. `use cache` functions return the results from the partial prerender, so the static parts render the
  same values as in the static shell. Next.js names this record the resume data cache. Next.js stores the record
  inside the same string as the postponed state.
- **React Server Components.** Next.js never resumes an RSC render. For each request, Next.js renders the complete RSC
  payload again. The HTML resume reads the new RSC payload. Next.js sends the same RSC payload to the browser inline,
  after the static shell. The static shell holds no RSC rows. The browser therefore gets one RSC payload from one
  render. RSC rows from the build go only to separate files that client navigation uses.
- **What is stored.** For the route `/ppr`, `next build` wrote `ppr.html` (the static shell, without
  `</body></html>`), `ppr.meta` (JSON with the status, headers, cache tags and the postponed state) and
  `ppr.segments/*.segment.rsc`. The postponed state is one string: a length, React's postponed state as JSON, and a
  compressed copy of the `use cache` results. The key is the route path.
- **Nothing stored.** The request waits while Next.js runs a partial prerender. The request then gets the new static
  shell and the resume output. In the test, the first byte arrived after 546 ms instead of about 65 ms.
- **Invalidation.** `revalidatePath`, `revalidateTag` and `updateTag` mark cache tags. The stored entry lists its
  tags. After `revalidatePath`, the next request waited for a new partial prerender (run). A passed `revalidate` time
  sends the old static shell and makes a new one in the background (read in the source only).
- **The response.** Next.js sends the stored static shell unchanged as the first chunk. Next.js then writes the resume
  output into the same response: the finished Suspense boundaries, the inline RSC payload, and `</body></html>`. The
  response has the header `cache-control: private, no-cache, no-store`.
- **Failures.** An error inside a resumed Suspense boundary makes the browser render that boundary. The HTTP status
  stays 200. With a postponed state from an older build, React reported a tree mismatch and left every postponed
  boundary to the browser. Next.js did not reuse the stored `use cache` results in that case.
- **React version.** Next.js renders with a React canary build, `19.3.0-canary-89d7b2b4-20261123`, that is part of the
  `next` package. Every export name that could be compared also exists in the stable React 19.3.1 packages. The
  behavior of the canary build was not compared with 19.3.1.
- **What the design depends on.** Next.js owns the whole HTML document, the router, the build step and the request
  functions. One Node process handles the HTTP response, the RSC render and the HTML resume. One page has one RSC
  payload.

Not determined: behavior in a browser, regeneration after a passed time, the exact limit of the abort rule (each case
ran one time in the research and one time in the check), and the other items in the note's "Not determined" section.
