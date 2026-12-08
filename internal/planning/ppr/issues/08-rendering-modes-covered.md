# 08 Which rendering modes does PPR cover, and in which order?

Type: grilling
Status: open
Blocked by: 02, 06, 07

## Question

React on Rails Pro streams a component in two modes on `main`. Does PPR cover streaming without React Server
Components, streaming with React Server Components, or both? If PPR covers both, which mode comes first?

## Known facts

The two modes on `main` (see `research/main-rendering-survey.md`, sections 2b and 2c):

- **Streaming without React Server Components.** One server bundle renders the component with
  `renderToPipeableStream`.
- **Streaming with React Server Components (RSC).** Two bundles take part. The RSC bundle renders the server
  components into an RSC payload. An RSC payload is the serialized result of rendering server components. The server
  bundle reads the RSC payload and renders HTML from it. React on Rails also writes the RSC payload into the page as
  `<script>` tags, so that the browser can hydrate without a second request.

What React offers for the RSC mode (from [ticket 02](02-rsc-prerender-and-resume.md)):

- React can produce an RSC payload ahead of the request.
- React cannot resume an RSC payload. For each request, the RSC bundle must render the whole server-component tree
  again.
- The browser needs one complete RSC payload that matches the static shell.
- Rows from two RSC renders cannot be mixed.
- The `react-on-rails-rsc` package, version 19.3.2, does not export the two functions that this needs.

From the ticket
[What rule ends the partial prerender, and so decides which parts are left for the resume?](06-rule-that-ends-the-partial-prerender.md):

- **Abanoub's decision (2026-12-08).** PPR does not cover a client component that the Rails view renders directly. A
  developer who wants PPR for a client component puts a server component above it. The server component awaits a
  request-dependent async prop and passes the value to the client component as a normal prop.
- On `main`, async props have the same requirement. The helper `stream_react_component_with_async_props` raises an
  error when `enable_rsc_support` is off (`react_on_rails_pro/app/helpers/react_on_rails_pro_helper.rb:239`).
- In Next.js, a client component gets request data from the server component above it, as a value or as a promise
  (`research/abort-rule-experiments.md`, section E09).
- Not decided: what React on Rails does when a developer asks for PPR for a component without React Server Components,
  and whether the function that makes a part wait for the request works in a client component below a server
  component.

## The answer must say

- Which of the two modes the spec covers.
- The order of the two modes, if the spec covers both.
- For the RSC mode: whether the cost of rendering the whole server-component tree for each request is accepted.
- Which changes the `react-on-rails-rsc` package needs.
