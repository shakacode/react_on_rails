# 07 What data may a component read during the partial prerender, and how does request data reach the resumed parts?

Type: grilling
Status: open
Blocked by: 01, 02, 03

## Question

The partial prerender runs before any request exists. The resume runs for one request. Which data does a component
get in each of the two renders, and by which path?

## Known facts

How a component gets data on `main` (see `research/main-rendering-survey.md`, sections 2 and 5):

- **Props.** The Rails view passes props to the view helper. Rails sends the props to the Node renderer inside the
  render request.
- **`railsContext`.** `railsContext` is an object that Rails builds for each request and sends with every render. It
  holds request data, for example the URL, the locale and the CSP nonce.
- **Async props.** The helper `stream_react_component_with_async_props` lets Rails send a prop after React has started
  to render. The component waits for the prop inside a Suspense boundary. The helper needs React Server Components.

What React does on resume (from [ticket 01](01-react-prerender-and-resume-apis.md)):

- The postponed state holds no props.
- React runs every ancestor of a postponed Suspense boundary again, with the props given to `resume`.
- Request data reached the resumed parts in three ways in the experiments: through the props of the top component,
  through React context from an ancestor, and through Node's `AsyncLocalStorage`.
- React skips the parts that the partial prerender finished. The HTML of those parts is already in the stored static
  shell, so new props at the resume do not change it.

What happens when content differs (from [ticket 02](02-rsc-prerender-and-resume.md)):

- `resume` did not detect changed content outside the postponed Suspense boundary.
- Hydration needs the same content that the static shell shows. Different static text caused a hydration error, and
  React built the tree again in the browser.

[Ticket 03](03-how-nextjs-implements-ppr.md) records what Next.js allows and how Next.js passes request data.

From the ticket
[What rule ends the partial prerender, and so decides which parts are left for the resume?](06-rule-that-ends-the-partial-prerender.md):

- During the partial prerender, an async prop gives its value only inside an `unstable_cache` function. Outside, the
  promise never finishes. The section "Notes for other tickets" of that ticket lists more points for this ticket.
- **Abanoub's statement (2026-12-08).** An async prop that Rails provided during the partial prerender should not be
  computed again in the resume. It should be saved with the postponed state.
- Next.js stores the `use cache` results inside the postponed state, and the resume reads them from there
  (`research/nextjs-ppr.md`, section 5, "The cache record that carries static parts to the resume").

## The answer must say

- Which props the component gets in the partial prerender.
- Which `railsContext` the component gets in the partial prerender, given that no request exists.
- Which data sources a component may read in the partial prerender, and which data sources are not allowed.
- Which props and which `railsContext` the component gets in the resume, and by which path.
- What happens when a prop that the static shell used has another value at the resume.
- Whether async props can feed the resumed parts.
- Whether an async prop that the partial prerender used is computed again in the resume. If it is not: what is saved
  with the postponed state, the value of the prop or the `unstable_cache` entry made from it.
