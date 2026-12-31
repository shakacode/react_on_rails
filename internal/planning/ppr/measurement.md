# How to decide whether PPR is worthwhile

## 05 What should get faster?

A reader wants to see and use the post quickly. The server pays to create a reusable shell and still
renders Flight on every visit. A faster first byte alone can hide a later interactive page or a more
expensive request. The [plan of record](../ppr-plan.md) gives the warm-hit target on the
same route in the M1 comparison. Time to first byte must be at most 10% of streaming SSR's time, and
largest contentful paint must be no worse than streaming SSR's. Retain both targets for this comparison.

Decide how much extra cold-request cost is acceptable and what interaction latency or server load would
rule out adoption. Choose these additional limits before measuring the proposed two-pass design.

## Compare the same article

Build the [reference page](reference-page.md) once. Keep the Rails layout, input records, query delays,
client JavaScript, compression and interactions constant. Change how the article is delivered.

| Case                                                                                     | What it establishes                                                                      |
| ---------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------- |
| `stream_react_component` with per-request data                                           | Cost of ordinary server rendering on every visit                                         |
| Existing async-prop streaming helper                                                     | Effect of sending the same slow inputs as they become available                          |
| `cached_stream_react_component` for public content, private sections rendered separately | Benefit already available when the application can split the page into independent roots |
| PPR with an empty store                                                                  | Price of two preparation passes, storage and the first resume                            |
| PPR with a valid result                                                                  | Potential gain from reusing HTML and public cache entries while rendering fresh Flight   |
| PPR after a public update or fill timeout                                                | Cost and frequency of rebuilding under ordinary changes                                  |

A whole cached personalized stream would serve one reader's data to another. Exclude it. For the public-only
comparison, document the extra roots and how their requests affect perceived speed. Check the final page and
the private-data isolation assertions for each variant before comparing its timing.

## Procedure

1. Use a production build. Fix the database snapshot, browser cache state, Rails and renderer worker counts
   and network profile. Warm the processes independently of the result store. Measure process startup separately.
2. Alternate the cases across repeated visits. Remove only the target entry for a cold run. For a warm run,
   build it as Ada and visit as Lin. Check the cache decision and the number of actual queries.
3. Collect server spans for cache lookup, both preparation passes, storage, Flight, HTML resume and the first
   write of article bytes. Record CPU, memory, bytes between Rails and Node, response bytes and stored size.
4. Use two otherwise identical browser visits per case. Reset the result store and browser cache to the
   chosen starting state before each visit. On the passive visit, avoid input and scrolling. Measure time
   to the heading, largest contentful paint (LCP), layout shifts, account content and the last response byte.
   [User input ends LCP reporting](https://web.dev/articles/lcp). Verify the passive run observes a deliberately
   delayed larger element in the viewport. On the other visit, measure the first real click that produces
   the expected DOM change. Exclude that visit from LCP comparisons. Record errors on both visits.
5. Repeat at increasing concurrency. Include simultaneous cold visits to one post, a stream of unrelated
   articles, a public edit during a fill and a reader who disconnects. Track queues, timeouts and failures.
6. Compare distributions, including the median and tail, for each case. Keep cold and warm visits separate.
   Repeat with a different network profile and a fresh build before attributing differences to reuse.

## Adoption criteria

Estimate the hit rate needed to recover the extra server work. For a fixed request mix, a first approximation
of mean cost per visit is `hit fraction × warm cost + miss fraction × cold cost`. Include failed fills and
refreshes when estimating the miss cost. Concurrent fills can make it higher than a single cold request.
Compare tail latency directly from individual visits. Averaging percentiles gives a misleading result.

Decide which trade-offs are acceptable for applications with frequent updates, low reuse or expensive cache
lookups. Decline to ship a faster shell that causes stale data, hydration recovery, private content disclosure
or unacceptable cold-request latency. If existing streaming and public fragment caching meet the same target
at lower cost, keep those helpers as the recommended approach.

A CDN-served shell with a separate authenticated completion request is a later comparison. It changes the
number of round trips, invalidation, request authorization and failure recovery. Measure it independently
of origin streaming. This proposal makes no performance claim for either delivery model.
