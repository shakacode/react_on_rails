# Partial Prerendering for React on Rails Pro

**Draft for design review.** The [existing PPR plan of record](../ppr-plan.md) and
[delivery tracker](https://github.com/shakacode/react_on_rails/issues/3571) remain in place.
This proposal explores a narrower first implementation. It introduces no supported helper or configuration.

Imagine two readers opening the same article. Both should see the title, body and public comments as soon as Rails
can send them. Each should see only their own account name and their own comment history. A slow account lookup
should leave a small placeholder in the article rather than delaying the whole page.

Today a streamed render can fill those placeholders as data arrives. Caching that entire stream also caches the
personalized answers. Partial Prerendering (PPR) would let Rails reuse **one public HTML shell** while React
finishes the personalized sections for each visit.

## Read the proposal

1. Walk through [two visits to the same post](reference-page.md). The example also has a menu and three other
   React roots that keep their existing behavior.
2. Follow [one render from Rails to the browser](rendering.md). React can resume the HTML. Producing a fresh
   React Server Components (RSC) payload still costs work on every request.
3. Review [what the server may store](storage.md). An old shell and a fresh payload can disagree even when both
   renders succeed.
4. Compare the [Rails and Node integration options](integration.md), including which roots qualify.
5. Check [root identity and hydration](hydration.md) and the [router experiment](router.md). Both can invalidate
   a design that works in a single Node process.
6. Review the [implementation sequence and release criteria](implementation.md) and
   [performance comparison](measurement.md) before committing to a public API.

The [question index](map.md) links each decision to its reasoning. The [glossary](GLOSSARY.md) defines the terms
that have different meanings in Rails and React.

## The proposed boundary

PPR would be an explicit choice for a Pro root that streams with RSC. Existing rendering modes keep their
current semantics. Start with an RSC post inside a Rails layout. A router using the same wrapper is a candidate
once the real renderer demonstrates that its routes work together.

| What Rails would send                                              | When it becomes available                             | Who may reuse it                                            |
| ------------------------------------------------------------------ | ----------------------------------------------------- | ----------------------------------------------------------- |
| Public HTML with Suspense fallbacks                                | Once the shell has been built and fully drained       | Requests with matching public inputs and a compatible build |
| Embedded Flight array initialization                               | Before component HTML, using the current container ID | This response only                                          |
| Props tag, Rails context tag and hydration script                  | When Rails writes this response                       | This response only                                          |
| HTML that completes the boundaries and the complete Flight payload | While the request renders                             | This request only                                           |

The stored React state stays on the server. A shell hit saves HTML work but still needs the request's Flight
render. Whether it improves time to interaction enough to justify the extra machinery is an open question.

## Decisions to make before adopting this design

- **Cache identity.** Can a single application key invalidate all public inputs safely? How does the server
  find the exact version of a result after an update, eviction or deploy?
- **Root identity.** Can two copies of the same component appear on one page without sharing React IDs?
- **Renderer behavior.** Can a real router keep cached content in the shell when route rendering crosses
  bundle boundaries?
- **Benefit.** On the reference page, how much time and server work do cold visits, warm visits and cache
  refreshes cost compared with the existing helpers?

The proposal keeps CDN delivery, a new cache backend, build-time generation and a general-purpose React
prerender API out of the initial implementation.
