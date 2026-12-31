# PPR design questions

Start with the [proposal](README.md) and [example page](reference-page.md). Use this index to review one
decision at a time. **Observed** describes behavior in a specific fixture or version. **Proposed** describes
a design choice to review. **Open** means that a decision or an experiment is still needed. Numbering
identifies questions across topics and is independent of the [implementation order](implementation.md).

| Question                                                                                                | Standing | Implication                                                                         |
| ------------------------------------------------------------------------------------------------------- | -------- | ----------------------------------------------------------------------------------- |
| [01 What can React DOM reuse?](rendering.md#01-what-react-dom-can-save)                                 | Observed | Drain the prelude before saving state. Parse it anew on every visit.                |
| [02 Can Flight resume like HTML?](rendering.md#02-what-flight-can-save)                                 | Observed | Render a complete request payload. A truncated public model needs special handling. |
| [03 What carries over from Next.js?](rendering.md#03-lessons-from-nextjs)                               | Observed | Separate filling caches from choosing what appears in the shell.                    |
| [04 Which page should guide the design?](reference-page.md#04-reference-page)                           | Proposed | One article, two readers, five roots and three boundaries.                          |
| [05 What benefit justifies PPR?](measurement.md#05-what-should-get-faster)                              | Open     | Keep the warm target and set limits for cold visits and interaction.                |
| [06 What ends the partial prerender?](rendering.md#06-when-to-end-the-partial-prerender)                | Proposed | Bound cache preparation, then interrupt a second render outside React's stack.      |
| [07 Which inputs can be reused?](storage.md#07-which-inputs-cross-a-request-boundary)                   | Proposed | Keep public versions together and reserve private reads for the request.            |
| [08 Which roots qualify?](integration.md#08-which-renders-qualify)                                      | Proposed | Require explicit opt-in and a wrapped, streamed RSC root.                           |
| [09 When is a result built?](storage.md#09-which-visit-creates-the-result)                              | Proposed | A miss starts preparation. A failed render never populates the store.               |
| [10 How do we find and invalidate results?](storage.md#10-which-result-should-rails-load)               | Open     | Compare an application key with explicit dependency versions.                       |
| [11 What does the view declare?](integration.md#11-what-should-a-rails-developer-write)                 | Open     | Compare helpers, lazy reads and diagnostics.                                        |
| [12 How do Rails and Node communicate?](integration.md#12-how-should-rails-and-node-exchange-a-result)  | Open     | Decide where state lives and how the two processes cancel work.                     |
| [13 Can React resume inside a Rails layout?](hydration.md#13-a-react-root-in-a-rails-layout)            | Observed | A nonempty shell can receive completion bytes after its container.                  |
| [14 Can one result appear twice?](hydration.md#14-which-root-owns-an-id)                                | Open     | Choose stable slots or limit reuse within a page.                                   |
| [15 Can a small control work early?](hydration.md#15-selective-hydration)                               | Observed | Isolate the slow section and allow hydration to start early.                        |
| [16 What delays ordinary streaming?](hydration.md#16-where-ordinary-streaming-waits)                    | Observed | The first write can put substantial HTML ahead of startup.                          |
| [17 Do browsers and builds agree?](hydration.md#17-browser-and-build-differences)                       | Observed | Test working interactions without assuming an order across roots.                   |
| [18 Where should initialization go?](hydration.md#18-where-ppr-would-start-hydration)                   | Proposed | Keep the shell intact and generate initialization tags per response.                |
| [19 How can cached layouts accept children?](integration.md#19-cached-components-that-receive-children) | Observed | Use paired temporary references and verify the decoder used for replay.             |
| [20 Can ordinary streams start earlier?](hydration.md#20-ordinary-streaming-is-a-separate-change)       | Separate | Investigate bootstrap placement independently of PPR.                               |
| [21 Can server IDs move?](hydration.md#21-ids-allocated-by-server-components)                           | Observed | Test immediate private reads, cache hits and independent Flight prefixes.           |
| [22 Does a router finish in time?](router.md#22-will-a-cached-route-make-the-cutoff)                    | Open     | Try two routes with real bundles, an immediate session and a new worker.            |

## Review dependencies

- Resolve the measurement method in 05 before drawing performance conclusions from 06 or 09.
- Use the router and ID experiments in 14, 21 and 22 to constrain the storage key and root contract in 10.
- Use 07, 08 and 10 to compare the public interfaces in 11. Keep the distinction between public and
  request-only inputs visible at the call site.
- Decide the transport in 12 once both sides agree on ownership of immutable results, private reads and
  cancellation. Verify it with failures as well as successful responses.
