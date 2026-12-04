# 05 What measurable benefit must PPR show over the existing streaming helpers, and how is it measured?

Type: grilling
Status: open
Blocked by: 04

## Question

PPR must be better than what React on Rails Pro already has on `main`. Which number must PPR improve on the reference
page from [ticket 04](04-reference-page.md), compared with `stream_react_component` and with
`cached_stream_react_component`? How is the number measured?

## Known facts

These two view helpers exist on `main` in React on Rails Pro. See `research/main-rendering-survey.md`, sections 2b
and 4.

- **`stream_react_component`**: for each request, Rails asks the Node renderer to render the component. React renders
  with `renderToPipeableStream`. The browser gets the first chunk when React has finished every part that is outside a
  Suspense boundary. The browser gets each remaining chunk when its Suspense boundary finishes. Nothing is stored.
- **`cached_stream_react_component`**: on the first request, Rails renders like `stream_react_component` and stores
  every chunk of the response in `Rails.cache`. On each request with the same cache key, Rails sends the stored chunks
  again, and React does not render. Every request with the same cache key gets the same content, including the parts
  inside Suspense boundaries.

PPR sits between the two helpers: Rails stores the static shell, and React renders only the request-dependent parts
for each request.

## The answer must say

- The measure, for example the time until the browser receives the first byte of the component.
- The value of the measure for `stream_react_component` on the reference page.
- The value of the measure for `cached_stream_react_component` on the reference page.
- The tool and the steps that produce the values.
- The result that PPR must reach. If PPR does not reach the result, the spec is not worth implementing.
