# A sequence of small implementation decisions

The [plan of record](../ppr-plan.md) starts with component-level HTML reuse, a documented timeout and a
fresh Flight render per request. It leaves compiler support for `"use cache"` to a later version. This draft
keeps the component boundary and the fresh Flight render. It explores a **different cutoff** for wrapped RSC
roots, using two passes and the existing `unstable_cache` concept without a compiler transform.

This brings a question from the plan's later phase into the experiment. Compare tracking eligible reads in
`unstable_cache` with the proposed `cacheRead()` and `connection()` design in the plan of record. Neither
approach requires exposing a new API just to test when work settles.

A second proposed change concerns the input to HTML preparation. Compare the live Flight stream in the
plan of record with [an interrupted Flight prerender](rendering.md). Keep that comparison independent
of the cache cutoff so that a change in decoder behavior is visible.

The second pass adds work on the first visit. It could also make public content more predictable than a timeout
alone. Test both policies on the same page before changing the plan of record. The steps below are proposed
experiments and review boundaries. They set no release date or package requirement.

## 1. Reuse a single embedded React DOM shell

Start outside the renderer with an article and a pending account name. Save the prelude and serialized
postponed state using [React DOM's ordering rules](rendering.md). Resume twice, including concurrently.
Use the React version already installed in the Pro workspace. Keep the prototype outside package exports.

Require a public shell, correct completion targets and two different private responses. Include a fully
static root, a completely postponed root, a render error inside Suspense and a large nested boundary.
Check both development and production builds. A passing result answers the HTML question only.

## 2. Establish the control page and measurement method

Render the [article fixture](reference-page.md) with current helpers. Give each query a predictable cost.
Record which Ruby blocks actually run and which user action proves that hydration succeeded. Agree on
[the comparison and acceptance criteria](measurement.md) while there is still only a control page.

Verify that the control can surface the bugs being tested. Deliberately repeat an identifier prefix in a
test-only case and confirm the duplicate-ID assertion fails. Use a distinct synthetic private marker per
request and check that the isolation test catches reuse of a personalized stream.

## 3. Exercise Flight independently

Probe the [companion package](integration.md) with the actual Node export conditions. Demonstrate an
interrupted public model, pending references, a complete fresh payload and cache replay with new children.
Keep partial-stream behavior confined to preparation. Verify request-time truncation still reports failure.

Compare the fixed timeout with the [two passes](rendering.md) for fast public data, real I/O, nested cache
calls and an already available session. If a request value can complete during preparation or if a missing
reference silently becomes a client render, stop and fix the boundary.

## 4. Prove the integration in one worker, then two

Start with a direct server component. Add [the two-route fixture](router.md) only after the control works.
Use the same manifests as the application. Check [browser behavior](hydration.md) with multiple roots,
reordered completions, immediate request data and a throttled response.

Move the resume to another worker and then restart it between visits. Reject a result that requires a
previous process's live references. A failure limited to routers can narrow the initial supported scope.
A failure to preserve public values, authorization or root identity blocks reuse.

## 5. Choose the contract and store

Use the observations above to answer the questions about [keys and retention](storage.md), the
[Rails interface and renderer messages](integration.md) and page-wide identity. Write down the behavior
for each combination of missing, incompatible and partial state before wiring a persistent cache into the
application. Choose one owner for each timeout and cancellation signal.

Exercise writes that fail halfway, concurrent misses, rolling deploys, a revoked permission and an old
browser holding a previous shell. Assert that no reader gets a mixed version. Test errors before and after
the first bytes leave Rails. A response already in progress cannot switch to a second complete page.

## 6. Evaluate an opt-in integration

Treat the [stylesheet and initialization checks](hydration.md) as a release requirement. Verify them
on cold and warm visits, including when preparation and resume use different renderer workers.

Keep PPR disabled by default. Require the necessary React DOM, Flight and renderer capabilities only when
the application requests it. Exercise the oldest supported ordinary rendering stack with PPR unused.
Check error replay, script nonces, escaping, cache clearing, console output and client disconnects under
the same settings applications use today.

Repeat the agreed performance comparison. If it succeeds, document eligibility, how an application author
classifies data and how to turn the feature off. Verify that disabling the option stops both new writes and
lookups and that existing helpers still work with the store unavailable. Revisit the plan of record before
adopting an API or scheduling delivery.

## What can proceed independently?

The standalone HTML case and measurement control do not require a Rails API decision. Flight adapter probes
can proceed alongside them. The public helper depends on safe reuse, stable identity and a demonstrated
benefit. The separate ordinary-streaming startup change can proceed without PPR. A CDN, compiler transform,
shared cache service and background regeneration each need their own justification.
