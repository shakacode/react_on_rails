# PPR map

## Destination

A written spec for Partial Prerendering (PPR) in React on Rails, built on `main`. Abanoub makes every design decision
in these sessions, and each decision is backed by a fact read from the code or by a throwaway prototype. The spec ends
with an ordered list of implementation slices. No production code is written as part of this effort; implementation is
a separate effort afterwards.

## Notes

- **Domain:** React on Rails server rendering: the Rails view helpers, the Node renderer, and React 19 streaming and
  React Server Components.
- **Workspace:** this directory. `README.md` documents the layout and the ticket file format. Work is committed on
  the branch `claude/ppr-fresh-start-f5b5ce`.
- **Local notes:** git ignores the directory `local/`. When the file `local/NOTES.md` exists, read it at the start of
  a session. It holds instructions for one person or one machine. Do not copy its content into a tracked file.
- **Old PPR material is not read.** That covers plans, analysis documents, experiments, issues, pull requests and
  branches, in this repository and in every other ShakaCode repository.
- **Writing:** plain technical terms, no metaphors and no invented names. Use the terms in `GLOSSARY.md`.
- **Placeholders in the research notes.** `/path/to/react_on_rails` is the root of the repository. `/tmp/scratchpad`
  is the scratch directory in which the scripts of a research ticket ran.
- **Agreed constraint (2026-12-03): explicit opt-in.** PPR is enabled for a component only when the developer asks
  for it explicitly. This fixes no helper name and no option; those are decided in a later ticket.
- **Agreed constraint (2026-12-04): Pro only.** PPR is designed for React on Rails Pro, the commercial package in
  `react_on_rails_pro/` and `packages/react-on-rails-pro*/`. Streaming exists only in Pro, and PPR uses the same
  streaming code.
- **Agreed constraint (2026-12-04): two repositories.** The spec covers this repository and
  `shakacode/react_on_rails_rsc`, the repository of the `react-on-rails-rsc` package. Ticket 02 found that the package
  does not export what PPR needs for React Server Components.
- **Agreed constraint (2026-12-04): no deadline.** No date limits the spec.
- **Agreed term (2026-12-04): partial prerender.** The render that runs ahead of the request is named "partial
  prerender". See `GLOSSARY.md`.
- **Fact: React 19.2 or newer.** React versions before 19.2 do not export `resume`, so PPR cannot work on them. See
  `research/main-rendering-survey.md`, section 6.
- **Experiment code is not committed (2026-12-08).** That covers a throwaway page in a test app, a test server and a
  test driver. The ticket or the research note says what the code did and gives the results. The files stay in the
  git-ignored directory `local/`.

## Decisions so far

- [01 How do React's `prerender` and `resume` APIs behave in React 19.3.1?](issues/01-react-prerender-and-resume-apis.md):
  all six functions are stable. A part is left for resume only if it is still pending when the render is aborted;
  there is no API to mark it. The postponed state is plain JSON without props, and each resume needs its own parsed
  copy of it.
- [02 What does React offer for prerendering an RSC payload, and what does a resume need on the RSC side?](issues/02-rsc-prerender-and-resume.md):
  React can prerender an RSC payload but cannot resume one, so the RSC tree is rendered again in full on each request.
  `react-on-rails-rsc` 19.3.2 does not expose what this needs.
- [03 How does Next.js implement Partial Prerendering?](issues/03-how-nextjs-implements-ppr.md): Next.js 16.5.0
  renders twice. The first render fills caches. Next.js aborts the second render after one turn of the Node event
  loop, so only cached results and work that finishes in microtasks go into the static shell. Request functions such
  as `cookies()` return a promise that never resolves. For each request, Next.js renders the whole RSC payload again
  and reuses the cached results that it stored with the postponed state.
- [04 Which concrete page is the reference that every decision is checked against?](issues/04-reference-page.md):
  Abanoub chose a blog post page in the Pro test app, at `GET /ppr_reference_pages/:id`. It holds three components and
  five copies. One component uses React Server Components and async props. The two others use normal props only. The
  request-dependent parts read the current user from a cookie. The code is throwaway and is not committed.
- [06 What rule ends the partial prerender, and so decides which parts are left for the resume?](issues/06-rule-that-ends-the-partial-prerender.md):
  the partial prerender has two renders, as in Next.js, and `unstable_cache` takes the place of `use cache`. Render 1
  fills the `unstable_cache` entries and has a time limit. React on Rails aborts render 2 one macrotask after its
  start. A part waits for the request through a function that React on Rails provides, or through an async prop that
  the Rails view declares as request-dependent. During the partial prerender, an async prop gives its value only
  inside `unstable_cache`. A mistake throws an error in development and is logged in production. PPR does not cover a
  client component that the Rails view renders directly.
- [13 How do `prerender` and `resume` behave for a component rendered into a `<div>` inside a larger page?](issues/13-prerender-and-resume-inside-a-rails-page.md):
  it works the same as for a full document, and the resume output can arrive anywhere after the static shell. Two
  components on one page collide on ids unless each gets its own `identifierPrefix`, and that prefix is fixed in the
  stored static shell.
- [15 Can the components in a static shell be hydrated selectively while a large component is still downloading?](issues/15-selective-hydration-with-a-static-shell.md):
  yes, when the large component is in its own Suspense boundary or its own root, and the script that starts hydration
  runs before its bytes arrive. No, when it is outside every Suspense boundary. A static shell plus resume output
  behaved like `renderToPipeableStream` output in Chromium, except that the resume output of an empty static shell
  must go inside the root's container.
- [16 On `main`, when does a streamed component with a large finished Suspense boundary become interactive?](issues/16-hydration-of-a-streamed-component-on-main.md):
  after the last byte of the large part, in Chromium, Firefox and WebKit. Rails writes the JSON props tag and the
  inline script that starts hydration after the hidden `<div>` of the large part. Hydration starts at the later of
  two moments: that tag is parsed, and the client bundle is running. When the large part comes in a later chunk, the
  small parts are interactive while it arrives. One exception was measured in WebKit: client bundle files that had
  loaded before the first byte of `<body>` arrived ran only after the whole page was parsed.
- [17 Do the hydration results for a static shell hold in Firefox and WebKit, and with React's production build?](issues/17-hydration-results-in-other-browsers-and-production-build.md):
  yes for the question of ticket 15. In all 22 cases the small components became interactive before or after the
  last byte of the large component as in Chromium, in Firefox and WebKit and with both builds of React. The
  production build changed no outcome, only the text of errors and the times. Two orders of commits depend on the
  browser: when the resume output never arrives, Firefox and WebKit commit the boundaries that React renders in the
  browser before the hydrated ones, and two separate roots whose content arrives together have no fixed order.

## Not yet specified

- Interactions with existing features: CSP nonces, console replay, RSC payload embedding, client disconnect, the
  `cached_*` helpers, async props. (DOM ids are ticket 14.)
- Failure handling: a failed first render, a failed resume, and a postponed state that no longer matches the deployed
  bundle.
- Testing approach, and what the Pro test app needs.
- Which React versions the spec targets, given the two React 19.3.1 defects found in ticket 01, and how older React
  versions are detected.
- Whether the feature ships marked experimental.
- Cases that the reference page does not have: a component that fetches its own data, a part that reads
  `railsContext`, and a part that waits without React Server Components. No ticket checks these cases yet. See
  [04 Which concrete page is the reference that every decision is checked against?](issues/04-reference-page.md).
- Hydration cases that no ticket has run or planned: a response that passes through compression or a proxy that
  buffers, nested Suspense boundaries, stylesheets and images inside a Suspense boundary, and a click on a fallback.
  See the last section of `research/selective-hydration-with-ppr.md`.
- Assembling the spec and cutting it into ordered implementation slices.

## Out of scope

- Cleaning up the old PPR material: the old branches, pull requests and issues, and the PPR files that are still on
  `main`. They were deleted on this branch only. Removing them elsewhere is Abanoub's call and not part of this effort.
- Writing production code.
- The open-source package (`react_on_rails/` and `packages/react-on-rails/`). PPR is designed for Pro only.
- Demo apps and customer apps. The spec covers this repository and `shakacode/react_on_rails_rsc` only.
