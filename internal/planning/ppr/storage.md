# Storage, reuse and invalidation

The central requirement is that the HTML, postponed state, public props and replayed cache entries describe
**one render of the same version of the page**. Loading the most recent value of each field independently
can produce a result that never existed.

## 07 Which inputs cross a request boundary?

The application declares whether an async prop is public and versioned or belongs to a single request.
The proposal gives a PPR root no ambient `railsContext` argument, even during resume. Pass a public path
or locale as an explicit prop and vary the result accordingly. A server component can access authorized request values later through a dedicated asynchronous read.

| Input                                     | While building the result                                                 | When resuming                                                                     |
| ----------------------------------------- | ------------------------------------------------------------------------- | --------------------------------------------------------------------------------- |
| Ordinary props                            | Compute once and save with the result                                     | Restore the stored values, including in the props tag                             |
| Public async prop inside `unstable_cache` | Resolve during pass one and save the entry used by pass two               | Replay the entry. Rails may need its version key, but should not repeat the query |
| Public async prop outside the cache       | Leave pending and identify the read in diagnostics                        | Compute only if the resumed part asks for it                                      |
| Request-dependent async prop              | Withhold its value and avoid sending a request for it                     | Compute for this request after authorization                                      |
| Explicit request-data read                | Suspend until cutoff                                                      | Resolve for this visitor in the server component                                  |
| Clock, randomness or external data        | Exclude from a finished part unless its value is stable and accounted for | Avoid changing any value that contributed to finished HTML                        |

A normal prop containing a session value is already private data by the time React sees it. The cutoff cannot
detect that mistake. The Rails API needs an obvious public-input boundary. If a caller cannot prove that
every ordinary prop is safe to share, the caller should use the existing request-time stream.

### Cache scope

Use a private cache for this partial prerender. The first pass deliberately bypasses the shared
[`unstable_cache` store](../../../packages/react-on-rails-pro/src/cache/unstable_cache.ts).
A hit from another request could otherwise hide the input that determines when this shell becomes stale.

A cached function that reaches a private read cannot produce a public entry. Diagnose the prop and function
in development. In production the proposal would leave the affected part for the request and log the mistake
without its values. Apply that rule to nested reads too. The outer function must never cache an inner
function's personalized result.

A cache call encountered only during resume can follow ordinary cache semantics when its dependencies make
that safe. Look up saved entries first. Do not insert the request's new values back into the stored result.

## 09 Which visit creates the result?

Start on demand. An authorized request can warm a page. This is sufficient for the experiment. For delivery,
keep the documented warm-up job or Rake task from decision D5 in the [plan of record](../ppr-plan.md).
It can visit configured routes through this same path. Build-time generation remains separate.

| What Rails finds                              | What Rails does                                                                                                                |
| --------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| Matching current result                       | Send the shell and resume it                                                                                                   |
| Missing result or changed public input        | Run both passes, publish a complete result, then resume from freshly parsed state                                              |
| Incomplete cache fill within its retry window | Reuse the marked result and resolve the missing work on the request                                                            |
| Marked result past its retry window           | Try both passes again                                                                                                          |
| Failed store write                            | Report the failure and finish the current visit from memory                                                                    |
| Two concurrent misses                         | Each may build a result. Each request uses its own matching state. The last successful publication updates the current pointer |

Concurrent fills trade duplicate work for a simpler first implementation. Time the cold path with realistic
concurrency before introducing locks. A reader must never observe a pointer to a partially written result.
Even after a race, compare the public input versions before treating a result as current.

### Timeout, cancellation and errors

A slow cache fill and a broken render have different consequences.

- **Fill budget exhausted.** In development, report which cached functions failed to finish. In production,
  use completed entries, postpone the rest and mark the result with its creation time. A retry window prevents
  a short outage from degrading a long-lived shell indefinitely. The budget and retry window still need defaults.
- **Empty shell.** Reject it in every environment. Postponing a root with no usable HTML pays for preparation
  without making any of the page reusable.
- **Real rendering error.** Never persist the result. A shell failure follows ordinary rendering error handling.
  A boundary error may leave usable HTML for this one request, including React's client-render fallback.
  Decide whether to finish that response in memory or restart ordinary streaming before any bytes are sent.
- **Intentional cutoff.** React can call `onError` once per pending boundary with the abort reason. Suppress
  only that reason. A real error in a different boundary must still prevent publication.
- **Client disconnect.** Preparation of public data may finish within its budget for the next visitor.
  Cancel the disconnected visitor's resume, private queries and response writes. Verify cleanup across both
  Rails and Node before implementing this policy.

## 10 Which result should Rails load?

There are two lookup problems. A normal visit asks for the current public version. A later request may name
a particular result because the browser already has its shell. That second lookup must return the exact
compatible result or fail safely. Substituting newer data risks completing a different set of boundaries.

Consider post 42 at version A. The author edits it, Rails stores version B, and another reader still has
the HTML of A. A normal visit should receive B. A resume for A must never receive B's state. Authorization
and revocation still apply to the reader holding A. Knowing a result identifier is insufficient.

### Options under review

| Choice                                                 | Benefit                                                     | Failure to test                                                                 |
| ------------------------------------------------------ | ----------------------------------------------------------- | ------------------------------------------------------------------------------- |
| One application key covering all public data           | Easy lookup when the app already versions the whole article | A comment or author change fails to update the key                              |
| Component key plus versions of referenced async inputs | Makes individual dependencies visible                       | Reading the versions costs as much as loading the data, or misses a nested read |
| One stored value per result                            | The shell and state can be fetched together                 | Large values exceed store limits or waste bandwidth                             |
| Separate values with an immutable manifest             | Rails and Node can fetch only what they need                | A missing part, stale pointer or partial write creates a mixed result           |

The application-key choice is open. Independently of that choice, partition results by the component,
public variants and compatible deployment. Bind an immutable result to the root's ID policy. Never put a
reader identifier into the public key as a substitute for isolating private data.

Use the compatibility checks in decision D4 of the [plan of record](../ppr-plan.md). Version the result by React version, bundle digest and PPR schema. Evict corrupt or incompatible
state. Before the first write, fall back to ordinary streaming. After that write, end the broken stream
without appending a second document.

Follow decision D8 on tag invalidation. Keep the first experiment's entries within the result so that
invalidating the Rails record also invalidates its replay data. If any entries instead come from a shared JavaScript cache, define how a Rails tag
invalidation reaches them before permitting reuse. The stores do not acquire that behavior automatically.

Before choosing a store, specify who reads each part, the size limit, retention of old versions, handling of
cache tags and invalidation on deploy. Exercise eviction between reads and a revoked result. When the shell
has already been delivered, specify how the client obtains a fresh page without mixing versions or retrying
forever. CDN distribution is a separate project.
