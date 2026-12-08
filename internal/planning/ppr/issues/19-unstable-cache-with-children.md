# 19 How can an `unstable_cache` function take `children` without rendering them into its cache entry?

Type: research
Status: open
Blocked by: none

## Question

Abanoub decided on 2026-12-08 that a cached component must be able to wrap a request-dependent component. The parent
passes the request-dependent component to the `unstable_cache` function as `children`. The cached output is then in
the static shell, and the request-dependent component is left for the resume. On `main`, a cached function that gets
`children` throws. How does Next.js do this for `use cache`, what does React 19.3.1 offer for it, and what must change
in `unstable_cache`?

`unstable_cache` is a function of React on Rails Pro, added in the last two years. It wraps a function that returns a
React tree. On the first call it renders the tree to an RSC payload and stores the bytes under a key. On a later call
with the same key it replays the stored bytes and does not run the function. It works only in the RSC bundle. The docs
are in `docs/pro/react-server-components/unstable-cache.md`.

## Known facts

From the ticket
[What rule ends the partial prerender, and so decides which parts are left for the resume?](06-rule-that-ends-the-partial-prerender.md)
and from section E08 of [research/abort-rule-experiments.md](../research/abort-rule-experiments.md):

- In Next.js 16.5.0, a `use cache` component that gets a request-dependent component as `children` builds without an
  error. The stored static shell holds the cached output and the fallback of the child. Each request got its own
  content for the child, and the cached output was the same in both requests.
- In Next.js 16.5.0, a `use cache` component that renders the request-dependent component in its own JSX fails
  `next build`: "`cookies()` can't be read inside `"use cache"`".
- The Next.js docs say that a cached function may accept a value that cannot be serialized, as long as it does not read
  the value, and that `children` do not affect the cache entry
  (`docs/01-app/03-api-reference/01-directives/use-cache.mdx:199-215` and `:472-476` at the tag `v16.5.0`).
- On `main`, `unstable_cache` builds the cache key from every argument
  (`packages/react-on-rails-pro/src/cache/unstable_cache.ts:65`). `buildCacheKey` throws for a React element:
  `Type "symbol" is not supported as a cache key argument.` E08 ran `buildCacheKey` alone, not a full render.
- On `main`, the cache entry is the RSC payload bytes of the tree that the function returns (`unstable_cache.ts:101-142`).
  A hit replays the bytes with `createFromNodeStream` (`unstable_cache.ts:68-73`).
- The rule decided in the ticket named above: the partial prerender has two renders. Render 1 fills the cache entries.
  Render 2 reads them from memory. An `unstable_cache` function that reads request data is an error in development and
  is not cached in production.

## The answer must say

- How Next.js keeps `children` out of the cache key and out of the stored entry, and how it puts the current `children`
  into the output of a cache hit. Each point with `path:line` in the Next.js source.
- Which function of React 19.3.1 carries a value through an RSC render without serializing it, and whether
  `react-on-rails-rsc` exports it.
- Which values pass through in Next.js besides `children`, and what happens when the cached function reads such a
  value.
- What must change in `unstable_cache.ts` and in `buildCacheKey.ts`.
- A script, run and pasted with its output, in which a cached function takes `children`. The second call is a cache
  hit, gets other `children`, and shows the other `children`.
- Whether the same works with the decided rule. In the partial prerender, the cached output is in the static shell and
  the `children` are left for the resume. In the resume, the cached output comes from the cache entry.
- Everything that could not be determined, and what would determine it.
