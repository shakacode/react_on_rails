# 02 What does React offer for prerendering an RSC payload, and what does a resume need on the RSC side?

Type: research
Status: resolved
Blocked by: none

## Question

What does React 19.3.1 provide for producing a React Server Components (Flight) payload ahead of the request, and what
does the RSC side need when an HTML render is resumed at request time?

## Answer

The full findings are in [research/rsc-prerender-and-resume.md](../research/rsc-prerender-and-resume.md). Every claim
there is labelled as run, read from source, or read from the docs, and the scripts are pasted in full. All scripts were
run again after the research and reproduced the recorded output apart from timings.

The experiments used server components and host elements only, with an empty client manifest. Client components,
server functions, CSS and the React on Rails bundles were not exercised.

- **API.** `react-server-dom-webpack@19.3.1` exports `prerender` and `prerenderToNodeStream` from `./static`, without
  an `unstable_` prefix. Both return only `{ prelude }` (Flight bytes). There is no postponed state on the RSC side and
  no flag saying whether the payload is complete.
- **An aborted Flight prerender.** Each unfinished part is written as a reference to a row that is never emitted.
- **Reading such a payload.** By default the missing references reject with `Connection closed.` when the stream ends.
  With the Flight client option `unstable_allowPartialStream: true` (new in 19.3.0), or with a stream that is never
  ended, they never settle.
- **Combined with the first HTML render.** When the missing references never settle and the HTML `prerender` is then
  aborted, each Suspense boundary waiting on one goes into the postponed state. When they reject instead, the boundary
  is rendered on the client and the postponed state is `null`.
- **No Flight resume.** React has no way to continue an earlier Flight render. At request time the RSC tree is rendered
  again by a new, complete Flight render.
- **What must match.** `resume` succeeded with a new Flight render whose element types and child positions were the
  same from the root down to the postponed boundary. A different element on that path made React report an error and
  render the boundary on the client. Changed content outside the postponed boundary was not detected by `resume`.
- **Hydration.** The browser needs a Flight payload whose root resolves to the whole tree and whose parts outside the
  postponed boundaries render the same as the static shell. Different static text caused a hydration error and the
  tree was rebuilt on the client.
- **Two Flight renders cannot be joined.** Each render numbers its rows from 0, so rows from a stored payload and rows
  from a request-time render cannot be mixed.
- **`useId` in server components** is a per-render counter in render order, so the same component got different ids in
  an aborted prerender and in a full render.
- **`cacheSignal()`** returns the Flight render's `AbortSignal`. It is `null` outside rendering and during an HTML
  render.
- **Gap in `react-on-rails-rsc` 19.3.2.** It re-exports neither `prerender` nor `prerenderToNodeStream`, and its
  `createFromNodeStream` wrapper accepts no options, so `unstable_allowPartialStream` cannot be passed through it.
