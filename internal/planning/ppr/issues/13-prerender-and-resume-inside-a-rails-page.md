# 13 How do `prerender` and `resume` behave for a component rendered into a `<div>` inside a larger page?

Type: research
Status: resolved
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

## Answer

The full findings are in
[research/react-prerender-resume-inside-a-page.md](../research/react-prerender-resume-inside-a-page.md). All runs used
React 19.3.1 and every DOM check ran in jsdom, not in a real browser. Two scripts (E01 and E07) were run again after
the research and reproduced the recorded output.

- **Static shell for a `<div>` root.** It is the component's markup plus one small inline `<script>`, with no closing
  `</body></html>`. Static shell plus resume output was byte-equal to `renderToPipeableStream` output, with nothing
  trimmed.
- **When the static shell is empty.** If a pending Suspense boundary has no host element above it (it is the
  component's top element, or sits in a top-level fragment or array), the whole root is postponed and the static shell
  is empty. `renderToPipeableStream` follows the same rule.
- **Bootstrap scripts.** They are emitted in the static shell after the markup, or in the resume output when the root
  was postponed. Their `<link rel="preload">` hints come before the markup, so they land inside the component's
  `<div>`.
- **Placement.** Every inline script finds its target with `document.getElementById`. Resume output placed after the
  page's `</html>`, or before `</body>` with other HTML in between, gave the same DOM. Resume output placed before the
  static shell revealed nothing and threw a script error.
- **Two roots with default options.** Both use the same ids (`B:0`, `S:0`, `P:1`, and `useId` value `_R_1_`).
  Depending on order and timing, the second root stayed on its fallback, or its request-time content appeared inside
  the first root, or both worked. Hydration then rendered the stuck boundary on the client and reported a recoverable
  error.
- **`identifierPrefix`.** A distinct prefix per root, given to `prerender`, removed every id collision. The prefix is
  stored in the postponed state (`resumableState.idPrefix`) and in the bytes of the static shell. It therefore does not
  help when one stored static shell is used for two copies of a component on the same page: the second copy failed in
  the same way.
- **Inline runtime functions** (`$RC`, `$RS` and the others) are page globals without a prefix. One render redefining
  what another render defined was harmless in the four orders tested.
- **`hydrateRoot` on the `<div>`.** Results were identical to `renderToPipeableStream` output placed the same way, with
  no errors.

Not determined: behavior in a real browser (which decides whether the timing-dependent collision happens), hydration
that starts before the resume output arrives, and stylesheet handling with two roots.
