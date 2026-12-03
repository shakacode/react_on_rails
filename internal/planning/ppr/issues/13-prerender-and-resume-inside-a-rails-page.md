# 13 How do `prerender` and `resume` behave for a component rendered into a `<div>` inside a larger page?

Type: research
Status: claimed
Blocked by: none

## Question

Ticket 01 tested React's `prerender` and `resume` APIs only on a tree whose root is a full `<html>` document. React on
Rails renders each component into a `<div>` inside a page produced by a Rails layout, and one page can hold several
components. For that case:

1. What does the static shell contain and how does it end when the root is not an `<html>` element? Is static shell
   plus resume output still byte-equal to `renderToPipeableStream` output for the same tree?
2. Where are bootstrap scripts emitted?
3. Does the resume output still complete the postponed boundaries when it is not adjacent to the static shell, for
   example when other HTML sits between them or when it arrives after the page's closing `</body></html>`?
4. Can two independently prerendered and resumed roots share one page? Which ids and inline script definitions can
   collide, and does `identifierPrefix` prevent that?
5. Does `hydrateRoot` on the `<div>` behave the same as for `renderToPipeableStream` output?
