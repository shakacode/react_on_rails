# Boundaries between Rails, the renderer and Flight

## 08 Which renders qualify?

Start with an explicitly opted-in component streamed through the Pro RSC path.
The [server wrapper](../../../packages/react-on-rails-pro/src/wrapServerComponentRenderer/server.tsx)
is the relevant integration point. The presence of JSX or a Suspense boundary by itself does not identify that path.

| Root supplied by the view                                   | Proposed behavior                                       |
| ----------------------------------------------------------- | ------------------------------------------------------- |
| A server component rendered through the wrapper             | Initial target                                          |
| A wrapped client router with `RSCRoute` elements            | Candidate pending the [router experiment](router.md)    |
| A directly registered ordinary client component             | Keep ordinary streaming. Reject an explicit PPR request |
| A render function or a non-streaming `react_component` call | Outside the design                                      |
| RSC disabled or a missing renderer capability               | Reject opt-in before writing response bytes             |

Keep all checks behind explicit opt-in. Loading the package on an older supported React version must not
resolve React DOM's static APIs eagerly. Do not change the existing React peer ranges to run a prototype.

### Changes to evaluate in react-on-rails-rsc

The wrapper surveyed was version 19.3.2, with React 19.3.1. These are proposed capabilities for the
[companion package](https://github.com/shakacode/react_on_rails_rsc). Verify the installed version and its
bundled and unbundled exports before changing either repository.

The [earlier spike](../../analysis/ppr-spike-findings.md) describes a `./static.node` entry in the
companion package. The installed `react-on-rails-rsc` 19.3.2 export map has no such entry. The upstream
React package used in the [Flight experiment](rendering.md) and the adapter installed by the application
have different exports. The live-stream control does not require a static Flight entry.

| Consumer                                    | Capability to verify or add                                                                                       | Reason                                                   |
| ------------------------------------------- | ----------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------- |
| Flight producer in Node                     | Expose upstream `static.node` functions `prerender` and `prerenderToNodeStream` through the adapter               | Produce an interruptible public model                    |
| Flight decoder in Node                      | Forward `unstable_allowPartialStream` through the client adapter                                                  | Preserve unresolved references during the HTML pass      |
| Cache replay on the client side of Flight   | Support `encodeReply`, `createTemporaryReferenceSet` and `createFromReadableStream` with temporary references     | Reconnect cached wrappers to the current children        |
| Cache producer on the server side of Flight | Support reference sets, `decodeReply`, `decodeReplyFromAsyncIterable` and render options for temporary references | Pair each placeholder with the live argument             |
| Unbundled server entry                      | Exercise the reply decoders in plain Node                                                                         | Detect stubs and differences hidden by the webpack build |

Check feature availability with the same export conditions the renderer uses. A successful import from the
upstream React package alone does not verify the adapter. Preserve the existing RSC payload route for
ordinary navigation. A request-time route fetch must not return a truncated prerender payload.

## 11 What should a Rails developer write?

The public helper and option names remain open. Compare extending
[`stream_react_component_with_async_props`](../../../react_on_rails_pro/app/helpers/react_on_rails_pro_helper.rb)
with a dedicated helper. Prototype both against the [same view](reference-page.md) before choosing.

An application author should be able to express the following without constructing a cache protocol.

1. Identify the public post and the versions that cover its title, author and visible comments.
2. Declare `comments` as public and versioned. Declare `currentUser` and `currentUserComments` as private.
3. Supply lazy computations so a cache hit can avoid a query. Specify what happens when the application
   pushes a value before React has asked for it.
4. Mark request-only work in a server component even when it uses no async prop. A read from a client component
   should produce an actionable diagnostic. Never pass a callable context reader through Flight as a client prop.
5. Provide a root identity that both the HTML renderer and browser understand.

Decide whether pull-based props should be the default for PPR. For each candidate API, count which Ruby
blocks run on a miss, a hit and a named resume. Verify that request-only blocks cannot run during preparation
and that unused public inputs do not force a query. Keep any existing push-based helper operational.

Errors should identify the root, phase and prop or cache function involved. A message about a fully postponed
root should explain where to put a host element and Suspense boundary. Keep prop values and private context
out of diagnostics. Choose test-environment behavior and timeout defaults before publishing the interface.

## 12 How should Rails and Node exchange a result?

Today Rails builds the [render request](../../../react_on_rails_pro/lib/react_on_rails_pro/server_rendering_js_code.rb)
and the [stream reader](../../../react_on_rails_pro/lib/react_on_rails_pro/stream_request.rb) consumes framed
renderer output. The [async prop emitter](../../../react_on_rails_pro/lib/react_on_rails_pro/async_props_emitter.rb)
can send data while rendering is in progress. The design needs separate lifetimes for the public result and
the response to one visitor.

| Step              | Rails                                                             | Node renderer                                                          |
| ----------------- | ----------------------------------------------------------------- | ---------------------------------------------------------------------- |
| Select            | Authorize the request, check variants and compatibility           | Advertise supported operations before accepting new commands           |
| Prepare on a miss | Supply public props and service eligible reads                    | Fill the local cache, render the shell, drain it, then serialize state |
| Publish           | Commit a complete result or keep it for this request only         | Report any real error and whether the fill budget expired              |
| Initialize Flight | Emit per-request payload initialization before the component HTML | Restore fresh state and establish embedded keys for this root          |
| Start response    | Write the wrapper, intact shell and request-specific tags         | Preserve the initialized arrays as streaming begins                    |
| Resume            | Supply authorized private reads and forward output                | Render complete Flight data and append the HTML completion stream      |
| Finish            | Close writers and release request-local tasks                     | Release request references on success, error or cancellation           |

Follow the [startup order](hydration.md) on both hits and misses. Establishing the embedded keys may
require starting the request's Flight render early. It must not require a second independent render.

This table describes responsibilities, not a frame format. Compare two requests to the renderer with a
single duplex exchange. Two requests simplify retry boundaries but require portable state. One exchange
can keep a cold result in memory but must release blocked writers when the client disappears. A warm
resume must work on another renderer process in either case.

### Protocol questions

- Should Rails hold the opaque state or should Node retrieve it by a trusted result ID? Measure transfer size,
  memory use, worker restarts and the behavior when a cache read fails.
- Which compatibility fields must match before sending the shell? Define behavior for mixed renderer versions,
  changed manifests and expired records both before and after the response starts.
- How will the protocol distinguish public entries, request-specific Flight bytes, console output, errors and
  completion? An interrupted preparation must never look like a complete record.
- What cancels a request-time prop producer when a consumer fails? A reader waiting for the last response
  frame and a renderer waiting for the request body to close must not deadlock.

## 19 Cached components that receive children

Consider a public article layout that wraps a personalized account menu. Caching the rendered menu with the
layout leaks the first visitor's content. Including the entire React element in a normal argument key also
breaks the intended reuse of the wrapper.

The proposed experiment uses React temporary references to preserve the position of `children`. Encode the
arguments and decode them with paired reference sets. Render the cached part with placeholders. Rebind each
placeholder to the current call's values when replaying the entry. A cached result must contain no live
reference to a visitor's component tree.

In the Node tests with React 19.3.1, replay through `createFromNodeStream` ignored the temporary references.
The readable-stream decoder accepted them. Test a cache hit with different children and a nested wrapper
before changing the [cache implementation](../../../packages/react-on-rails-pro/src/cache/unstable_cache.ts).
Repeat with client components, real manifests and browser hydration. Reject an unsupported argument shape
rather than silently caching private output.
