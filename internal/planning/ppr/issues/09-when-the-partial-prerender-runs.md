# 09 When does the partial prerender run, and what does a request get when nothing is stored?

Type: grilling
Status: open
Blocked by: 07

## Question

The partial prerender must run before a request can use its result. Which event starts the partial prerender? What
does Rails send for a request that arrives when no static shell is stored?

## Known facts

- The caches on `main` fill during a request. The helper `cached_stream_react_component` renders on the first request
  with a new cache key, sends the response, and stores the chunks after the response is complete. See
  `research/main-rendering-survey.md`, section 4.
- The postponed state is final only after the static shell has been read to the end. See
  [ticket 01](01-react-prerender-and-resume-apis.md).
- [Ticket 07](07-data-in-partial-prerender-and-resume.md) decides which data the partial prerender may read. The
  decision limits where the partial prerender can run.

## The answer must say

- The event that starts the partial prerender, for example the first request, a deploy step or a background job.
- What Rails sends for a request that finds no stored static shell.
- What prevents many requests from starting the same partial prerender at the same time.
- What happens when the partial prerender fails.
