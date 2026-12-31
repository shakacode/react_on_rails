# Two visits to an article

## 04 Reference page

Use a blog post at `GET /ppr_reference_pages/:id` as a proposed fixture in the Pro dummy app. The route and
component names below describe the fixture to build. They are not endpoints or components installed by this PR.

The Rails layout owns the header and related-post list. The body contains five independent roots and three
Suspense boundaries inside the post. This is enough to exercise both a personalized section and an ordinary
client component on the same page.

| Root or section             | Source                            | Proposed handling                             |
| --------------------------- | --------------------------------- | --------------------------------------------- |
| Account menu                | Current reader                    | Existing streamed client root, outside PPR    |
| Post title, author and body | Post and author records           | Public ordinary props of the RSC post         |
| Public comments             | Comments and visible author names | Async prop consumed inside `unstable_cache`   |
| Signed-in reader            | Request session and user record   | Request-only async prop inside Suspense       |
| Your comments               | Current reader and post ID        | Separate request-only boundary                |
| Three related-post cards    | Three public post records         | Three ordinary client roots with distinct IDs |

The post uses the shape of `stream_react_component_with_async_props`. Give each section a visible fallback
and an interaction with an observable result. Give the cards labels that reference inputs through `useId`.
Keep their IDs distinct even when the same component appears more than once.

### Cold visit

1. Ada requests post 42. Rails checks the public version of post 42, its author and the public comment list.
   There is no matching result.
2. React renders the public content. The account and personal comment reads stay pending even if the session
   is already loaded. A successful shell contains the article and the two fallbacks.
3. Rails stores the result. It initializes Ada's embedded Flight arrays, sends the shell and then writes
   the props, context and hydration tags.
4. Ada's request completes the two boundaries. The menu and related cards render through the existing helpers.

### Warm visit

Lin requests post 42 with identical public inputs. After initializing Lin's own Flight arrays,
Rails can send the same shell. React must render Lin's
request-dependent sections and produce Lin's own Flight payload. Lin must be able to interact with the public
post without ever seeing Ada's menu, account data or personal comments.

Inspect raw HTML, Flight responses, script contents and cache entries as well as the final DOM. A later update
can hide a leak that was visible in the initial response. Use a private test value distinct from every public
author name so that a string match is meaningful.

### Change one input at a time

| Change between visits                                   | Expected outcome                                              |
| ------------------------------------------------------- | ------------------------------------------------------------- |
| Sign out or switch readers                              | Reuse the public result and render the new request's sections |
| Add a public comment or edit the author's display name  | Invalidate any result whose public content changed            |
| Change host or locale so a different article is visible | Partition results or decline reuse                            |
| Remove the reader's permission to view the post         | Refuse access before sending any stored bytes                 |
| Deploy an incompatible renderer bundle                  | Reject the incompatible state before resume                   |
| Render the post twice in one layout                     | Establish independent IDs or decline the second reuse         |

The last case is deliberately unresolved. The [identity tests](hydration.md) explain why a different Rails
container ID alone is insufficient.
