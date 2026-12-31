# From a stored shell to an interactive page

A browser can display HTML while the corresponding component still ignores clicks. Keep three events separate
when evaluating PPR. The parser reaches a control, React commits the component that owns it, and a real user
action has the intended effect. The third event is the useful one to a reader.

## 13 A React root in a Rails layout

The React 19.3.1 fragment experiment used a page owned by Rails with a React container inside it.
With a nonempty shell, React's completion output could arrive after the container had closed. The instructions
found the placeholders already in the document. Sending the completion before the matching placeholder breaks
that assumption.

Keep a host element such as `<article>` above the pending Suspense boundary. Postponing the entire root
can leave an empty prelude, in which case the resumed markup would have to go **inside** the container.
Reject that case. Preserve React's comments, templates, hidden segments and inline instructions as a unit.
An HTML filter that removes an apparently empty template can strand the fallback.

To test the fragment contract, surround the article with a Rails header and footer. Pause the account data,
send the shell, close the article container and flush the footer. Then finish the account read and check that
the fallback inside the article changes, the footer stays put and a hydrated account control works.

## 14 Which root owns an ID?

React uses identifiers for more than form fields. The inline instructions completing a Suspense boundary
find their targets by ID in the document. Two roots can therefore interfere even when their Rails containers
have different IDs.

The [Rails helper](../../../react_on_rails/lib/react_on_rails/pro_helper.rb) already puts the streaming
root's DOM ID in `data-ssr-identifier-prefix` on the **component specification script**.
The [HTML renderer](../../../packages/react-on-rails-pro/src/streamServerRenderedReactComponent.ts)
uses `domNodeId` as React's `identifierPrefix`. The
[wrapped RSC client](../../../packages/react-on-rails-pro/src/wrapServerComponentRenderer/client.tsx)
passes `domNodeId` directly to `hydrateRoot`. Changing the attribute alone would leave that path using
the new container ID even when the stored bytes carry the old prefix.

Keep the prefix chosen at prerender time through resume and hydration. Either give the root a stable,
page-unique DOM ID across visits or pass the stored prefix explicitly through the wrapped client while
using the current DOM ID to find its container. Try a warm hit with a changed container ID. Require matching
server and client IDs, correct label associations and no hydration recovery. Reject reuse if those guarantees
cannot be met.

The [related cards](reference-page.md) test multiple instances of a component. A harder case is two copies of
the **same stored result**. The copies necessarily start with the same IDs. Two options remain open.

- Assign stable slots such as main article and preview, and include the slot in the result identity. Count
  the extra entries this creates for repeated cards or reorderable lists.
- Limit a result to one use per document. Choose a fresh prefix and render any additional copy separately.

Exercise reversed completion order, two roots with identical content and a list that changes order. Check for
duplicate IDs, click each label and verify its input receives focus. Also verify that each completion replaces
its own fallback. Avoid rewriting React's opaque state or doing text replacement on arbitrary user HTML.

## 15 Selective hydration

Use two small controls, a large section delivered slowly and a fourth section waiting on request data.
Vary only the boundary placement and the point at which the browser may start hydration. Deliver the same
bytes for the large section in every case.

| Layout and startup                                            | Behavior seen with React DOM 19.3.1 in the isolated page                |
| ------------------------------------------------------------- | ----------------------------------------------------------------------- |
| Large section inside its own Suspense boundary, early startup | A small control could respond before the last byte of the large section |
| Large section in a separate root, small root started early    | The small root could become interactive independently                   |
| Large section outside Suspense in the same root               | Hydration waited for the large section                                  |
| Startup script placed after all the large bytes               | No earlier interaction, even with a separate boundary                   |

This experiment isolates HTML delivery. A server component also needs a usable Flight model. The earliest
possible interaction on that page depends on when the model and client modules become available.

## 16 Where ordinary streaming waits

In the ordinary streaming path under study, Rails appends the props and startup script after the first
piece of HTML it receives. A large, already finished boundary can put its hidden content in that first piece.
A browser receiving those bytes slowly reaches the script late. If the large content arrives in a later
piece instead, the script can run while the remaining bytes are in transit.

Trace both the renderer's writes and the response as seen by the browser. A proxy or buffer can combine
writes. A downloaded bundle can also wait for execution. In a WebKit case the bundle had loaded before
the body arrived but ran only after the page had been parsed.

## 17 Browser and build differences

For the 22 cases that asked whether a small control worked before the large section finished downloading,
Chromium, Firefox and WebKit agreed across development and production React builds in the isolated fixture.
This says nothing about equal timings. Two ordering differences matter for a regression test.

- If completion bytes never arrive, React can recover by rendering content in the browser. The order in
  which it recovers boundaries and hydrates other components can depend on document readiness.
- When two independent roots become ready together, either may commit first.

Assert final content, successful interactions and recoverable errors for each boundary. Avoid asserting a
global commit order or matching only the development wording of an error.

## 18 Where PPR would start hydration

Initialize the embedded Flight payload arrays for this request **before the component HTML**, following
the order in the [payload injector](../../../packages/react-on-rails-pro/src/injectRSCPayload.ts).
The [browser lookup](../../../packages/react-on-rails-pro/src/getReactServerComponent.client.ts) checks
for the array synchronously. If it is absent the client can start a second fetch or fail when the application
has no payload endpoint. Creating just the top-level store is insufficient.

For each server-rendered route, derive the embedded key from its component name, matching props and the
current container ID. The ID used for this lookup can differ from the stored React identifier prefix.
Create the array once, then deliver this request's chunks into the same array. Never store these arrays
or their initialization scripts in the reusable shell. Keep browser-only routes on their normal fetch path.
If the required keys cannot be established safely before the first write, use ordinary streaming for that
root. Measure the cost of discovering the keys on a warm hit.

Write the complete stored shell inside its container. Generate the props tag, page context tag and hydration
script for the current response, outside the stored value. Keep existing page-level deduplication and escape
rules. A page context tag for other roots does not grant a PPR component an ambient context argument.

Start with the script after the intact shell. Splitting the shell to move the script earlier adds a new
failure mode while the browser still has to wait for fresh Flight data. Leave `progressiveChunkSize` at
React's default. Verify whether the HTML and Flight streams actually overlap on the reference page.

### Stylesheets and initialization across two renders

Decision D6 in the [plan of record](../ppr-plan.md) remains a release blocker. Preparation and resume
can run in separate processes. Each [payload injector](../../../packages/react-on-rails-pro/src/injectRSCPayload.ts)
can start with no knowledge of the stylesheets and initialization scripts the other has emitted.
Repeating initialization can attach a second handler. Removing a link blindly can leave a newly revealed
section unstyled.

Try saving a manifest of the assets already declared in the shell. Restore that knowledge for the resume,
allow new dependencies and keep stylesheet discovery ahead of the HTML that uses those styles. Test a
shared stylesheet and a second one used only by the account boundary. Delay the second stylesheet and
inspect computed styles at the first visible frame of each section. Require no flash of unstyled content,
no duplicate initialization and correct behavior after a deploy. Earlier link placement alone does not
prove that the browser has applied the styles in time.

Check the markup under a strict Content Security Policy. React itself may emit inline scripts in the prelude.
Never replay another response's nonce. Until a safe delivery mechanism is established, decline reuse on a
page that requires a fresh nonce in those bytes.

## 20 Ordinary streaming is a separate change

For ordinary streamed roots, investigate React's bootstrap position for the initialization script. Compare
the same large boundary in the first write and in a later write. Preserve the ordering of the props and
context tags, console replay, error reporting and startup for pages with multiple roots. The PPR proposal
can be evaluated independently of a change to that path. Repeat the performance comparison if it changes.

## 21 IDs allocated by server components

A second problem exists even with a single root. In the tested Flight renderer, `useId` advances a counter
in render order. Suppose the public comments create a label after an account section in the tree. During
preparation the account suspends. If an immediate account read allocates an ID first on the next render,
the label in the fresh model can disagree with the already visible HTML.

The same problem arises when Rails pushes a value early or when a sibling renders after a cache hit.
IDs embedded in a replayed entry can stay stable while IDs allocated around it move. Separate route renders
have independent counters and can also produce the same ID without distinct prefixes.

Test two measures together.

1. Hold private reads and already available private async props until the initial public microtasks have
   drained. Try `setImmediate` at resume and compare it with an immediately resolved promise. Next.js uses
   staged request access for a related purpose. The right point across renderer contexts remains to be tested.
2. Assign stable, distinct prefixes to independently produced Flight trees and cache entries. Test ID
   allocation inside cached children, after cache hits and across multiple routes.

Compare the original HTML with the fresh model and the hydrated DOM. Require correct label associations
and no hydration warnings even when the session lookup is instantaneous. If scheduling cannot ensure this,
restrict the supported tree shapes before offering reuse.
