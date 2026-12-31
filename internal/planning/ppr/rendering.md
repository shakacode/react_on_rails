# How rendering would work

This design separates three operations. A partial prerender prepares HTML for reuse. A Flight render describes
the current server component tree. An HTML resume finishes the boundaries left pending in an earlier shell.
Only the first operation produces a new reusable result.

## 01 What React DOM can save

In the React 19.3.1 experiments, `prerender` and `prerenderToNodeStream` returned a readable prelude and
postponed state. A boundary still waiting when the abort signal fired contributed its fallback to the shell.
A boundary that finished earlier contributed its real content. Making a private read fast enough to finish
before the cutoff would therefore be a correctness bug.

Three details affect how the renderer would hand a result to Rails.

- **Drain before saving.** While flushing a large completed boundary React can still allocate segment IDs.
  Serializing the state before reading the prelude to completion produced duplicate IDs when a later resume
  emitted another large nested boundary.
- **Save a serialized value.** Two resumes of the same object did not produce two independent results.
  Parsing fresh state from the same serialized value for each resume worked, including concurrent visits.
  Keep the state opaque. No code should inspect or patch React's private fields to implement cache policy.
- **Preserve the path to a hole.** React can revisit ancestors and match them by component identity, keys
  and position. Reordering siblings or changing a component on this path can force a client render.
  A null state means no HTML work remains. The client may still need Flight data.

To reproduce the reuse case, render an article with one pending reader name under Suspense. Abort outside
the React render stack, drain, serialize, then resume twice with distinct names. The first response must
contain only the first name, and the second only the second name. Neither should repeat the article.

Two behaviors observed in 19.3.1 deserve compatibility tests before widening support. Aborting synchronously
inside a retried render could drop output. A further `resumeAndPrerender` pass could also fail if a boundary
remained pending at the next cutoff. The proposal uses independent renders followed by a single resume per visit.

## 02 What Flight can save

The [plan of record](../ppr-plan.md) feeds HTML rendering from a live Flight `renderToPipeableStream`.
The [earlier spike](../../analysis/ppr-spike-findings.md) explains the choice in section 5.5. Waiting for
a **complete** Flight prerender would delay the HTML pass until even the slowest component finished.

This draft proposes a comparison with an **interrupted** Flight prerender during preparation. Abort the
Flight work first, decode the resulting partial model with missing references left pending, then interrupt
the HTML render separately. This avoids waiting for every component to finish. It adds a dependency on
decoder behavior and can delay the start of HTML rendering relative to a live stream. Keep the live
stream as the control. Compare both with delayed data and real client manifests before choosing one.

The tested `react-server-dom-webpack/static.node` APIs produced Flight bytes without an equivalent HTML
postponed state. An interrupted render could end with references whose rows were never written. The decoder's
behavior at end of stream determined whether HTML rendering could postpone the corresponding boundary.

| Input to the HTML renderer                        | Observed result in the isolated experiment                                                             |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| Complete Flight model                             | React can render the resolved parts                                                                    |
| Aborted Flight stream with the default decoder    | Missing references reject when the stream closes. The affected boundary can switch to client rendering |
| Aborted stream with `unstable_allowPartialStream` | Missing values remain pending. A subsequent HTML cutoff can postpone the boundary                      |

The last option belongs only on the partial prerender path. An interrupted request-time payload is a real failure.
Allowing it to stay pending indefinitely would hide a broken connection.

At request time, render the **whole** Flight tree again. Replay the saved public cache entries while producing it.
Feed the new model to the HTML resume and deliver the complete request-specific Flight data to the browser.
A fresh Flight model must still describe the same tree down to each postponed boundary.

These observations used a small server-component tree. Real manifests, client references, a router and browser
hydration require the [separate renderer experiment](router.md). The initial design does not splice two Flight
streams, infer cache keys from row IDs or depend on a particular wire encoding.

## 03 Lessons from Next.js

The Next.js 16.5.0 design separates cache preparation from the render that determines the shell.
Request APIs such as `cookies()` can leave work pending during prerendering. The subsequent request produces a
new Flight render with cached values available. This is a useful model for selecting work by its data dependencies.

Rails supplies a layout, multiple independent roots, a separate Node renderer and application-defined cache
semantics. Its equivalent of a cached computation is a candidate use of `unstable_cache`. A route-level
framework's build workflow, invalidation rules and assumptions about ownership of the document do not transfer
automatically.

## 06 When to end the partial prerender

A single time budget for the entire render makes the public/private boundary depend on machine load. A private
read might finish early. A slow public read might never make it into the shell. Declare which reads are
eligible first, then use a time limit to bound how long eligible work may hold up the request.

### Pass one prepares public values

Run the tree with a result-local cache. Start publicly keyed computations on demand. Track unfinished cache
reads, including reads discovered while other entries finish. Discard the HTML from this pass. A request-only
read must stay pending without asking Rails for the private value.

End the pass when eligible reads have settled or the budget expires. A transient count of zero before React
starts, or between nested reads, cannot establish completion. A prototype must test nested discovery and
make sure postponed work cannot keep the counter alive. The budget and the exact completion signal remain
implementation choices.

### Pass two chooses the shell

Render again with the completed entries available in memory. Schedule the cutoff outside the React render
stack, one event-loop turn after the render starts. Abort outstanding work, consume the full prelude and retain
only the entries this render used. Save nothing if the shell is empty or a real render error occurred.

| Work during the second pass                           | Observation in a small Node fixture                               |
| ----------------------------------------------------- | ----------------------------------------------------------------- |
| Synchronous content or work settling in microtasks    | Finished in the shell                                             |
| In-memory hit, including a simple Flight-to-HTML path | Finished in the shell                                             |
| Store read completing after a 5 ms delay              | Still pending at the cutoff                                       |
| Request-only read                                     | Must stay pending regardless of how quickly Rails could supply it |

The 5 ms delay is a test input, not a threshold for production. Run the same cases across the renderer VM
boundary before depending on the observed order. In particular, the cost of switching bundles might move a
cache hit past the cutoff.

### A request completes the result

On a warm visit skip both preparation passes. Restore the public props and entries from the matching result.
Permit request-dependent reads for this visit and keep them out of every shared store. The new Flight render
can revisit finished server components. Preserve the values they saw, even when the HTML resume skips them.

See [storage and invalidation](storage.md) for timeouts and error handling, and
[page identity](hydration.md) for an additional ordering problem involving `useId`.
