# 06 What rule ends the partial prerender, and so decides which parts are left for the resume?

Type: grilling
Status: resolved
Blocked by: 01, 03

## Question

React has no function that marks a part as request-dependent. React leaves a part for the resume in one way only: the
part is still pending when the `signal` given to `prerender` aborts. React on Rails must therefore decide when to
abort the `signal`. What is the rule?

## Known facts

From [ticket 01](01-react-prerender-and-resume-apis.md):

- A Suspense boundary that is still pending at the abort appears in the static shell as its fallback.
- If a pending part is outside every Suspense boundary, the static shell is empty. The resume then renders the whole
  component.
- `React.unstable_postpone` was removed from React in November 2025.
- React 19.3.1 has one defect that touches the abort: an abort that happens synchronously inside a retried render
  drops markup on resume (React issue 37709).

From [ticket 13](13-prerender-and-resume-inside-a-rails-page.md):

- If a pending Suspense boundary is the top element of the component, the static shell is empty. One HTML element
  such as `<div>` around the Suspense boundary gives a normal static shell.

[Ticket 03](03-how-nextjs-implements-ppr.md) records the rule that Next.js uses.

## The answer must say

- The event or the time that makes React on Rails abort the `signal`.
- What a developer does so that a part waits for the request.
- What happens when a part that should be in the static shell is still pending at the abort, for example because a
  query was slow.
- What happens when a part that should wait for the request finishes before the abort.
- How the rule behaves on the reference page from [ticket 04](04-reference-page.md).

## Answer

Abanoub decided every point below between 2026-12-04 and 2026-12-08. The measurements are in
[research/abort-rule-experiments.md](../research/abort-rule-experiments.md), sections E02 to E09.

### Short answer

- **What aborts the `signal`.** The partial prerender has two renders, as in Next.js. Render 1 ends when every
  `unstable_cache` read has finished, or at a time limit. React on Rails aborts render 2 one macrotask after its start.
- **How a part waits for the request.** In one of two ways. The part calls a function that React on Rails provides, or
  the part reads an async prop that the Rails view declares as request-dependent.
- **A part that should be in the static shell and is pending at the abort.** The speed of a query does not decide
  this. Inside `unstable_cache`, render 1 waits for the query. Outside `unstable_cache`, an async prop never gives its
  value during the partial prerender. The part is then left for the resume, and React on Rails writes a report that
  names the prop.
- **A part that should wait for the request and finishes before the abort.** This happens only when request data
  reaches the part as a normal prop or through `railsContext`. The part is then in the static shell. The rule does not
  detect it, and the developer is responsible.
- **The reference page.** PPR covers `PprReferencePostPage`. It does not cover the menu and the cards as they are
  written, because the Rails view renders these client components directly. See the section "How the rule behaves on
  the reference page".

### How a part waits for the request

Abanoub decided this on 2026-12-04.

A part waits for the request in one of two ways.

- **An explicit read in React code.** React on Rails provides a function that reads request data. During the partial
  prerender, the read never finishes, so the part is still pending at the abort. During the resume, the read returns
  the data of the current request.
- **A request-dependent async prop.** The Rails view declares that an async prop depends on the request. During the
  partial prerender, Rails does not send the value. The promise that `getReactOnRailsAsyncProp` returns stays pending,
  so the part is still pending at the abort. The component code is the same as on `main`.

Abanoub added on 2026-12-07: the function of the first way also works as a mark. A component calls it, the call never
finishes during the partial prerender, and so the component is left for the resume. He compared it to a function of
Next.js. The Next.js function that matches is `connection()`: it returns a promise that never resolves during the
partial prerender (`research/nextjs-ppr.md`, section 3). Next.js 16.5.0 has no function named `request()`.

Left to other tickets:

- The name of the function and the form of the declaration in the Rails view:
  [ticket 11](11-what-the-rails-developer-writes.md). Abanoub gave `emit("user", REQUEST)` as one possible form.
- The data that the function returns, and the path of the data to the resume:
  [ticket 07](07-data-in-partial-prerender-and-resume.md).

### The rule that ends the partial prerender

Abanoub decided this on 2026-12-07.

The rule follows Next.js ([ticket 03](03-how-nextjs-implements-ppr.md)). `unstable_cache` takes the place of
`use cache`.

1. The partial prerender has two renders.
2. Render 1 ends when every `unstable_cache` read has finished, or at a time limit. A cached function that reads
   request data does not count. React on Rails keeps the cache entries and drops the output of render 1.
3. Render 2 reads the entries from memory. React on Rails aborts render 2 one macrotask after its start.
4. A part is in the static shell when it finishes in render 2 before the abort. Such a part renders from normal props
   or from an `unstable_cache` hit, and every parent component above it finished.
5. PPR covers only a component that React on Rails renders with React Server Components. This point replaces an
   earlier one, which said that a component without React Server Components gets render 2 only.

A developer who wants a part that waits for data in the static shell wraps the part in `unstable_cache`.

Measured (E02 to E05): with an abort one macrotask after the start, the static shell holds the sync parts, the parts
that finish in microtasks, and the cache hits from memory. A cache hit from a store that answers after 5 ms is not in
it. The result was the same when an RSC render fed an HTML render.

### An async prop gives its value only inside `unstable_cache`

Abanoub decided this on 2026-12-07 and 2026-12-08.

During the partial prerender, a call `getReactOnRailsAsyncProp('name')` behaves as follows:

| Where the call happens              | Render 1                                                                              | Render 2                                                        |
| ----------------------------------- | ------------------------------------------------------------------------------------- | --------------------------------------------------------------- |
| Inside an `unstable_cache` function | Finishes with the value from Rails. Render 1 needs the value to fill the cache entry. | The function does not run. Render 2 gets the entry from memory. |
| Outside `unstable_cache`            | Never finishes.                                                                       | Never finishes, also when Rails sent the value during render 1. |

- The static shell depends on the code only, not on the speed of a query.
- A request-independent async prop reaches the static shell only through an `unstable_cache` entry, also when its query
  is fast.
- Next.js does the same with an uncached `fetch`: it sends no request during `next build`
  (`research/nextjs-ppr.md`, section 3).

Left to [ticket 07](07-data-in-partial-prerender-and-resume.md): how React on Rails keeps the promise pending, and
whether the Node renderer sends the name of such a prop to Rails. The report of the next section needs to know whether
the view declared the prop.

### An async prop that the view did not declare and that a part reads outside `unstable_cache`

Abanoub decided this on 2026-12-07.

The case: a component asks for an async prop during the partial prerender. The Rails view sends the prop as a normal
async prop (`emit.call(name, value)`). The call is outside `unstable_cache`, so the value is not there at the abort.

- The part that reads the prop is left for the resume.
- React on Rails writes a report that names the async prop. The report gives the two fixes: wrap the part in
  `unstable_cache`, or declare the prop as request-dependent in the view.

React on Rails writes the report only when all three conditions hold:

1. A component asked for the prop during the partial prerender. "Asked" means that React ran the line
   `getReactOnRailsAsyncProp('name')`.
2. The value was not there at the abort. By the section above, this holds for every call outside `unstable_cache`.
3. The Rails view did not declare the prop as request-dependent.

Cases without a report:

- The view declares the prop as request-dependent.
- No component asks for the prop during the partial prerender. Example: the component that asks is below an async
  component that is still pending (E06, case 1).
- Rails sends a prop that no component asked for. In pull mode this cannot happen.
- The resume. The resume has no abort.
- The view rejects the prop or never sends it. This is an error on `main`
  (`packages/react-on-rails-pro/src/AsyncPropsManager.ts:147`), and PPR does not change it.

One case gives a report that shows a wasted query: a component that finishes asks for the prop and passes the promise to
a component below a pending component (E06, case 2). In pull mode, Rails runs the query and no component reads the
value. The fixes: move the call into the component that reads the value, or declare the prop.

### Development, a build command, and production

Abanoub decided this on 2026-12-07. It holds for the three cases in the next three sections.

| Where the partial prerender or the resume runs    | What React on Rails does                                              |
| ------------------------------------------------- | --------------------------------------------------------------------- |
| Development                                       | Throws an error.                                                      |
| A build command, if React on Rails gets one later | Throws the same error.                                                |
| Production                                        | Throws no error. It logs a message and continues as the section says. |

Abanoub accepts warnings and errors in the production log.

Left to [ticket 11](11-what-the-rails-developer-writes.md): the setting that tells development from production, and
what the test environment does. `main` has one setting of this kind: `config.raise_on_prerender_error`, with the default
`Rails.env.development?` (`react_on_rails/lib/react_on_rails/configuration.rb:44`).

### Request data inside an `unstable_cache` function

Abanoub decided this on 2026-12-07. He first chose an error in every environment, and changed it to the rule below on
the same day.

The mistake: an `unstable_cache` function reads request data. This covers both ways in which a part waits for the
request: the explicit read and the request-dependent async prop. It covers the partial prerender and the resume.

- **Development, and a build command:** the read throws an error. The message names the prop and the `id` of the cached
  function. Nothing is stored. `main` already stores no entry when the render had an error
  (`packages/react-on-rails-pro/src/cache/unstable_cache.ts:135`).
- **Production:** React on Rails treats the function as not cached, and logs a message that names the prop and the `id`.
  - Render 1 does not wait for this function.
  - The part is left for the resume.
  - The function runs in every resume, and React on Rails stores no entry.

Two reasons why this is a mistake:

- A cached function that waits for request data never finishes during the partial prerender, because Rails does not send
  the value. Render 1 would never end.
- The cache key holds the build id, the `id` and the arguments (`unstable_cache.ts:65`). It does not hold the request
  data that the function read. A second user would get the entry of the first user.

A developer who wants a cached part per user reads the request data outside the cached function and passes the value as
an argument. The argument is then part of the key. Next.js throws an error for `cookies()` and `headers()` inside
`use cache`, also when a component that the cached component renders reads them (E08).

Left to [ticket 07](07-data-in-partial-prerender-and-resume.md): how React on Rails learns inside the cached function
that a prop is request-dependent, and how it stops the storing of the entry.

### A static shell that is empty

Abanoub decided this on 2026-12-07.

The mistake has two forms. In both, React gives an empty static shell for the component, and the resume renders the
whole component.

- A part is pending at the abort, and no Suspense boundary is above it (ticket 01).
- A pending Suspense boundary has no HTML element above it (ticket 13).

What React on Rails does:

- **Development, and a build command:** React on Rails throws an error. The message names the component and the pending
  part. It gives the fixes: add a Suspense boundary, wrap the part in `unstable_cache`, or put one HTML element such as
  `<div>` around the Suspense boundary.
- **Production:** the component has an empty static shell. Each request renders the whole component. React on Rails
  logs a message with the same content as the error.

Facts behind the decision:

- React names the pending part in `onError` (E02).
- React on Rails can detect both forms in the same way: the static shell is empty.
- The other components on the page keep their static shells, because each component is a separate React root
  (ticket 13).
- Next.js throws the error in `next build`. It also throws it when the partial prerender runs during a request: the
  request gets status 500 (E07).

Left to [ticket 09](09-when-the-partial-prerender-runs.md) and
[ticket 12](12-transport-between-rails-and-node-renderer.md): whether React on Rails stores the empty static shell and
resumes it, or renders such a component as `main` does. The resume output of an empty static shell must go inside the
`<div>` of the component (ticket 15).

### A time limit for render 1

Abanoub decided this on 2026-12-08.

Render 1 has a time limit. The case: an `unstable_cache` function reads no request data and still does not finish, for
example because a service answers late or never.

- **Development, and a build command:** React on Rails throws an error at the limit. The message names the `id` of each
  cached function that did not finish.
- **Production:** render 1 ends at the limit, and render 2 starts. A cached function that did not finish has no entry,
  so its part is left for the resume. React on Rails logs a message with the `id`. The stored static shell lacks that
  part until React on Rails makes the static shell again.

Facts:

- The Next.js docs say that filling a cache during the build times out after 50 seconds (`research/nextjs-ppr.md`,
  section 12). The research did not run this case.
- `main` has `config.ssr_timeout`, with the default 5 seconds
  (`react_on_rails_pro/lib/react_on_rails_pro/configuration.rb:80`). It is the read timeout of the HTTP request from
  Rails to the Node renderer (`react_on_rails_pro/lib/react_on_rails_pro/request.rb:685`).

Left to [ticket 11](11-what-the-rails-developer-writes.md): the number of seconds and the name of the setting. Left to
[ticket 12](12-transport-between-rails-and-node-renderer.md): whether `config.ssr_timeout` also covers render 1.

### Request data that Rails passes as a normal prop

Abanoub decided this on 2026-12-07 and 2026-12-08.

- The right way is not to pass request data as a normal prop. React on Rails recommends a request-dependent async prop.
- A part that reads only normal props finishes before the abort, so it is always in the static shell. The rule of this
  ticket does not detect request data in a normal prop, because a normal prop is plain JSON.
- A developer who has to pass request data as a normal prop is responsible for the component that reads it. That
  component must call the function that React on Rails provides, inside a Suspense boundary. The component is then
  left for the resume, and it renders with the props of the current request.
- A mark on the normal prop in the Rails view does not solve the case. A sync component cannot wait for a value. It
  renders without the value and still finishes before the abort.

This answers the point "a part that should wait for the request finishes before the abort". With the two decided ways,
such a part never finishes during the partial prerender. The case happens only when request data reaches the part by
another path. Two such paths are known: a normal prop and `railsContext`.

### PPR does not cover a client component that the Rails view renders directly

Abanoub decided this on 2026-12-08.

- PPR covers a component that React on Rails renders with React Server Components. It does not cover a client component
  that the Rails view renders directly.
- A developer who wants PPR for a client component puts a server component above it. The server component awaits a
  request-dependent async prop and passes the value to the client component as a normal prop. The client component
  stays sync. Abanoub called this the right way.

Facts:

- Abanoub compared this with the streaming helpers on `main`. The helper with the same requirement is
  `stream_react_component_with_async_props`: it raises an error when `enable_rsc_support` is off
  (`react_on_rails_pro/app/helpers/react_on_rails_pro_helper.rb:239`). Only the RSC render gives a component the
  function `getReactOnRailsAsyncProp` (`packages/react-on-rails-pro/src/capabilities/proRSC.ts:210`). The helper
  `stream_react_component` renders a component without React Server Components (`docs/pro/streaming-ssr.md:76-80`).
- In Next.js, a client component gets request data from the server component above it, as a value or as a promise. A
  client component that reads request data with a hook is rendered in the browser, not on the server (E09).

Left to [ticket 08](08-rendering-modes-covered.md): what React on Rails does when a developer asks for PPR for a
component without React Server Components, and whether the function works in a client component below a server
component.

### How the rule behaves on the reference page

The two tables follow from the decisions above. No code implements the rule yet, so nothing was run on the reference
page ([ticket 04](04-reference-page.md)).

**The page as it is written today.** The view declares nothing, and no part is wrapped in `unstable_cache`.

| Component                        | Part                                                | During the partial prerender | In the static shell | Message                                       |
| -------------------------------- | --------------------------------------------------- | ---------------------------- | ------------------- | --------------------------------------------- |
| `PprReferencePostPage`           | 1: title, author, body (normal prop `post`)         | Finishes in render 2         | Content             | None                                          |
|                                  | 2: comments (async prop `comments`)                 | Never finishes               | Fallback            | Report: `comments` is not declared            |
|                                  | 3: current user line (async prop `currentUser`)     | Never finishes               | Fallback            | Report: `currentUser` is not declared         |
|                                  | 4: your comments (async prop `currentUserComments`) | Never finishes               | Fallback            | Report: `currentUserComments` is not declared |
| `PprReferenceCurrentUserMenu`    | The whole component                                 | No partial prerender         | No static shell     | Left to ticket 08                             |
| `PprReferencePostCard`, 3 copies | The whole component                                 | No partial prerender         | No static shell     | Left to ticket 08                             |

- `PprReferencePostPage` has `<article>` as its top element, so its static shell is not empty.
- The menu and the cards are client components that the view renders with `stream_react_component`. PPR does not cover
  them. Each request renders them as on `main`.

**The page after the developer follows the rule.** The developer makes four changes:

1. In the view: declare `currentUser` and `currentUserComments` of `PprReferencePostPage` as request-dependent.
2. In `PprReferencePostPage.jsx`: wrap part 2 in `unstable_cache`. The cached function reads `comments`.
3. For the menu: put a server component above the button. The view gives it `currentUser` as a request-dependent async
   prop. The server component awaits the prop inside a Suspense boundary and passes the name to a client component that
   holds the button and its `useState`. `<nav>` stays above the Suspense boundary.
4. For each card: put a server component above the card. The view gives it `currentUserCommented` as a
   request-dependent async prop. The line that shows it awaits the prop inside the Suspense boundary. The checkbox, with
   `useId` and `useState`, is a client component.

| Component              | Part                   | During the partial prerender                                                                    | In the static shell      | At each request       |
| ---------------------- | ---------------------- | ----------------------------------------------------------------------------------------------- | ------------------------ | --------------------- |
| `PprReferencePostPage` | 1: title, author, body | Finishes in render 2                                                                            | Content                  | Nothing to do         |
|                        | 2: comments            | Render 1 waits for the comments query (1000 ms by default). Render 2 gets the entry from memory | Content                  | Nothing to do         |
|                        | 3: current user line   | Never finishes                                                                                  | Fallback                 | The resume renders it |
|                        | 4: your comments       | Never finishes                                                                                  | Fallback                 | The resume renders it |
| The menu               | Button text            | Never finishes                                                                                  | `<nav>` and the fallback | The resume renders it |
| A card, 3 copies       | Title and checkbox     | Finishes in render 2                                                                            | Content                  | Nothing to do         |
|                        | Commented line         | Never finishes                                                                                  | Fallback                 | The resume renders it |

- No message appears in this state.
- "Nothing to do" for part 2 needs the cache entry at the resume. See the notes for
  [ticket 07](07-data-in-partial-prerender-and-resume.md) and [ticket 10](10-storage-key-and-invalidation.md) below.
- The files of the reference page were not changed. [Ticket 11](11-what-the-rails-developer-writes.md) writes the code
  of the four changes.

### What the rule needs and `main` does not have

- A count of the `unstable_cache` reads that have not finished. `unstable_cache.ts` has no such count. Next.js has one
  (`CacheSignal`, see `research/nextjs-ppr.md`, section 2).
- Entries that render 2 reads from memory. A hit from a store that answers after 5 ms did not finish before the abort
  (E04).
- A way for `getReactOnRailsAsyncProp` and for the function to know that the call is inside an `unstable_cache`
  function. Next.js knows this through Node's `AsyncLocalStorage`. This is not measured for React on Rails.
- The function that makes a part wait for the request.
- The declaration of a request-dependent async prop in the Rails view.
- `unstable_cache` with `children` ([ticket 19](19-unstable-cache-with-children.md)).

### Not decided in this ticket

- The wording of each report, error and logged message, and the place where React on Rails writes it:
  [ticket 11](11-what-the-rails-developer-writes.md).
- What React on Rails does with the component when a part throws during the partial prerender. `map.md` lists failure
  handling under "Not yet specified".
- No term was added to `GLOSSARY.md`.

### Notes for other tickets

- **For [ticket 07](07-data-in-partial-prerender-and-resume.md) and
  [ticket 11](11-what-the-rails-developer-writes.md): pull mode is the usual way.** Abanoub said on 2026-12-07 that
  the right way to use PPR is usually async props in pull mode.
- **For [ticket 07](07-data-in-partial-prerender-and-resume.md): push mode and pull mode.** In push mode, the Rails
  block sends every async prop in render 1, in render 2 and in every resume, also when the component gets a cache hit
  and never reads the prop. In pull mode (`push_props:` and `emit.pull_requests`, `docs/pro/streaming-ssr.md:230-250`),
  Rails gets a prop name only when a component calls `getReactOnRailsAsyncProp`. A cache hit does not call it.
- **For [ticket 07](07-data-in-partial-prerender-and-resume.md) and
  [ticket 10](10-storage-key-and-invalidation.md): the resume needs the same cache entries.** The static shell holds
  the output of the entries that render 2 read. The resume renders the whole RSC tree again (ticket 02). If the resume
  gets another entry, the request-independent parts can differ from the static shell. Next.js stores the `use cache`
  results in the same string as the postponed state.
- **For [ticket 07](07-data-in-partial-prerender-and-resume.md) and
  [ticket 10](10-storage-key-and-invalidation.md): no second computation in the resume.** Abanoub said on 2026-12-08
  that an async prop that Rails provided during the partial prerender should not be computed again in the resume, and
  that it should be saved with the postponed state. Two things can be saved: the value of the prop, or the
  `unstable_cache` entry made from it. Both tickets got one more point for their answer.
- **For [ticket 11](11-what-the-rails-developer-writes.md): an async prop as a block.** On `main`,
  `emit.call(prop_name, prop_value)` takes a value, and Ruby computes the value before `call` runs
  (`react_on_rails_pro/lib/react_on_rails_pro/async_props_emitter.rb:94`). Abanoub proposed on 2026-12-08 that the view
  gives an async prop as a block, so that Rails can skip the computation also in push mode. One fact for that ticket: a
  part that is left for the resume and reads a prop that is not declared needs the value in the resume, so Rails cannot
  skip every block that is not declared. That ticket got one more point for its answer.
- **For [ticket 07](07-data-in-partial-prerender-and-resume.md) and
  [ticket 10](10-storage-key-and-invalidation.md): request data in a normal prop or in `railsContext`.** A part that
  reads it without the function is in the static shell with the data of the partial prerender. If another request gets
  this static shell, the name of one user can be sent to another user. Ticket 07 decides which normal props and which
  `railsContext` the partial prerender gets. Ticket 10 decides whether the key covers the normal props. React on Rails
  could also compare the props of the request with the props of the partial prerender and log a difference.
- **For [ticket 19](19-unstable-cache-with-children.md): a cached component that wraps a request-dependent
  component.** In Next.js, a `use cache` component can take a request-dependent component as `children`. The cached
  output is in the static shell and the child is left for the resume. On `main`, an `unstable_cache` function that gets
  `children` throws, because the cache key builder does not accept a React element (E08). Abanoub decided on 2026-12-08
  that `unstable_cache` must support this arrangement. Until it does, the request-dependent part must be a sibling or a
  parent of the cached part.
- **For [ticket 11](11-what-the-rails-developer-writes.md): the cache key.** A cache key cannot hold a function or a
  promise (`packages/react-on-rails-pro/src/cache/buildCacheKey.ts`). A cached function therefore cannot take
  `getReactOnRailsAsyncProp` as an argument.
- **For [ticket 08](08-rendering-modes-covered.md): client components.** Abanoub decided on 2026-12-08 that PPR does
  not cover a client component that the Rails view renders directly. See the section above. That ticket got the
  decision and the two open points under its known facts.
- **For [ticket 11](11-what-the-rails-developer-writes.md): the name of the declaration.** This is an observation, not
  a decision. In effect the declaration says: Rails sends this value only in the resume. A developer may want that also
  for data that is request-independent but must be new in each response. The name of the declaration should not exclude
  that case.
- **For [ticket 07](07-data-in-partial-prerender-and-resume.md): a promise passed to a client component.** In Next.js, a
  server component can pass a promise to a client component, and the client component reads it with `use` (E09). The
  same with the promise from `getReactOnRailsAsyncProp` is not measured on `main`.
