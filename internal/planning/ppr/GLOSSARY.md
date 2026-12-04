# Partial Prerendering (PPR)

The language used while designing Partial Prerendering for React on Rails. It exists so that the map, the tickets and
the spec use one word for each concept.

## Language

**Partial Prerendering (PPR)**:
Rendering the request-independent part of a page once, ahead of the request, and storing it; then, for each request,
sending that stored part first and rendering only the request-dependent parts.
_Avoid_: partial pre-rendering, static generation, component caching

**Partial prerender**:
The render that runs once, ahead of the request. It produces the static shell and the postponed state.
_Avoid_: prerender (React on Rails already uses the option `prerender: true` for any render on the server; write
`prerender` only to name React's function), first render, shell render, PPR (PPR names the whole feature)

**Static shell**:
The HTML of everything that did not wait on request-time data when the page was rendered ahead of the request, with
Suspense fallbacks standing in for the parts that did.
_Avoid_: prelude (use it only to name the field in React's API), skeleton, cached HTML

**Postponed state**:
The serializable record, produced together with the static shell, of where rendering stopped and what is left to
render.
_Avoid_: resume data, checkpoint

**Resume**:
Continuing a render from a postponed state at request time, producing only the parts that the static shell left as
fallbacks.
_Avoid_: rehydrate, second pass, continue
