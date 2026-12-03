# 01 How do React's `prerender` and `resume` APIs behave in React 19.3.1?

Type: research
Status: resolved
Blocked by: none

## Question

How do React DOM's `prerender` and `resume` API families behave in React 19.3.1? This covers the API surface, what
ends up in the static shell, what the postponed state is, what a resume needs and emits, whether a postponed state can
be reused, which components run again on resume, how a part is marked as request-time, error behavior, what the
browser sees, and the constraints React documents.

## Answer

The full findings are in [research/react-prerender-resume.md](../research/react-prerender-resume.md). Every claim there
is labelled as run, read from source, or read from the docs, and the scripts are pasted in full. One script (E09) was
run again after the research and reproduced its recorded output.

- **API status.** `prerender`, `prerenderToNodeStream`, `resumeAndPrerender`, `resumeAndPrerenderToNodeStream`,
  `resume` and `resumeToPipeableStream` are all stable exports in 19.3.1. The Node-stream and web-stream variants give
  byte-identical results and can be mixed.
- **Marking a part as request-time.** There is no API for it. `React.unstable_postpone` was removed from React in
  November 2025. A part is left for resume in exactly one way: it is still pending when the `signal` passed to
  `prerender` aborts.
- **Static shell.** A Suspense boundary still pending at abort appears as its fallback plus a `<template>` marker. If
  something pending is not inside any Suspense boundary, the static shell is empty and the resume renders the whole
  page.
- **Postponed state.** It is plain JSON and survives `JSON.stringify` / `JSON.parse`. It holds component and element
  names, keys and child positions on the path to each postponed boundary, and holds no props. It is `null` when nothing
  is left to resume. It was about 100 bytes per postponed boundary in the test.
- **When it is final.** The postponed state is final only after the static shell has been read to the end. Serializing
  it earlier can produce ids that collide with ids already used in the static shell.
- **Reuse.** A resume mutates the postponed state object it is given, so resuming the same object twice produces
  nothing the second time. A fresh `JSON.parse` copy per resume works, including concurrent resumes with different
  request data.
- **Resume output.** It contains only what completes the postponed boundaries and must follow the static shell. Static
  shell plus resume output was byte-equal to `renderToPipeableStream` output for the same page, and `hydrateRoot`
  behaved the same on both (checked in jsdom, not in a real browser).
- **What runs again.** On resume React walks the tree from the root. Every ancestor of a postponed boundary runs again
  with the props passed to `resume`; finished parts are skipped. Request-time data reached the resumed parts through
  root props, through context from an ancestor, and through `AsyncLocalStorage`.
- **Tree matching.** The tree is matched by component name and key or index. A mismatch makes that boundary render on
  the client instead.
- **Options.** Bootstrap scripts, `identifierPrefix`, `importMap` and `onHeaders` belong to `prerender` only. `nonce`
  belongs to resume only.
- **Errors.** An error during a resume, or aborting a resume, does not fail the response: the affected boundaries are
  rendered on the client. `prerender` rejects on an error outside every Suspense boundary.
- **Defects in 19.3.1.** `resumeAndPrerender` throws when a boundary postponed by the previous pass is still pending at
  its abort (fixed on React `main` after 19.3.1). Aborting a prerender synchronously from inside a retried render drops
  markup on resume (React issue 37709, not fixed in 19.3.1).

## Gap found

Every experiment rendered a full `<html>` document. React on Rails renders each component into a `<div>` inside a page
produced by a Rails layout, and a page can hold several components. That case is ticket 13.
