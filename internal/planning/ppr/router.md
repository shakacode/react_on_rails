# Router experiment in the Pro renderer

## 22 Will a cached route make the cutoff?

**Open question.** The isolated Node experiment lets a cache hit complete before the second render is
interrupted. A wrapped router takes another path. This experiment determines whether that distinction changes
the proposed [cutoff rule](rendering.md) or the set of [eligible roots](integration.md).

## Why a router is a harder case

A client router rendered on the server can mount an
[`RSCRoute`](../../../packages/react-on-rails-pro/src/RSCRoute.tsx) for each server component it needs.
The [generated rendering request](../../../react_on_rails_pro/lib/react_on_rails_pro/server_rendering_js_code.rb)
supplies `generateRSCPayload`. The [renderer VM](../../../packages/react-on-rails-pro-node-renderer/src/worker/vm.ts)
uses `runOnOtherBundle` to enter the RSC bundle. The result then passes through the decoder before the
server bundle can finish its HTML.

The [server wrapper](../../../packages/react-on-rails-pro/src/wrapServerComponentRenderer/server.tsx) also
supplies an outer Suspense boundary with an empty fallback. When the inner tree is slow, React can postpone
the entire router. A nonzero byte count alone would miss a shell made entirely of placeholders and scripts.
Require the public heading and cached section to be present before any request data arrives.

## Fixture

Use the Pro dummy application's real server, RSC and client bundles with matching manifests. Begin with
one server component on the [reference page](reference-page.md) as a control. Then use a wrapped client
router and pass its public location explicitly. Keep session values out of that location.

- Route A includes the heading, public comments in `unstable_cache` and a client button that reveals a
  comment. Make the initial data read slow enough to distinguish a filled entry from a second database read.
- Route B awaits the request-dependent account prop inside its own Suspense boundary. Its client button
  reveals the current reader's private list. Withhold the value even when the application can supply it
  synchronously.
- Put a client component both inside the cached output and in `children` passed through the cached wrapper.
  Change the children across visits. Verify the second visit sees its own children and compatible client
  references.

## Run one change at a time

| Variation                               | What to inspect                                                                            |
| --------------------------------------- | ------------------------------------------------------------------------------------------ |
| Ordinary rendering with both routes     | Establish correct content, event handlers, module lookup and request count                 |
| Route A alone with two passes           | Check when the public cache hit becomes visible to HTML relative to the scheduled cutoff   |
| Both routes with a delayed account      | Find A's real content and B's fallback in the prelude, then finish only B's HTML           |
| Two users and an immediate account read | Verify personal content, stable public IDs, fresh Flight and independent resume state      |
| Route B with `ssr={false}`              | Check its own fallback and the browser's normal payload fetch, including its authorization |
| A new renderer worker on the same build | Check that the shell depends on no VM-local object from preparation                        |
| Different bundle hashes or manifests    | Refuse incompatible state before sending a shell                                           |

For the browser-only case, preserve the [existing route behavior](../../../docs/pro/react-server-components/inside-client-components.md).
On a warm hit, preload the client bundle, change the container ID and hold the first Flight chunks until
after startup. Require zero extra browser payload requests for server-rendered routes. Verify that the
existing arrays receive the right chunks and that hydration succeeds without recovery. Count the expected
browser-only fetch separately. Watch for missing assets, duplicate IDs and incorrect event handlers. Check the initial visit and a client navigation back to the article.

## Decision

Trace the public cache read, cross-bundle call, Flight decode, HTML cutoff and first meaningful markup in
order. If the cache hit misses the cutoff, identify the exact asynchronous step. Experiment with a completion
signal for eligible work before increasing a timer. An arbitrary delay can make the result depend on load.

If the router cannot consistently put public content in the shell, limit the first integration to the
direct server-component case. If even the control cannot preserve identity and hydration, revisit the
two-pass design before designing the public helper.
