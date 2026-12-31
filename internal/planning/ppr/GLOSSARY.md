# Terms used in the PPR proposal

**Root** is a single React tree mounted in a container supplied by Rails. A page can contain several roots.
A **boundary** is a Suspense boundary within a root. It has a fallback that can appear while its content waits.

**Public input** is a value the application permits all readers of a particular shell to share. The article
title is public in the example. An account name is private even if a hundred requests happen to have the same
name. A query string, locale, host or tenant can change what a path means. Path equality alone does not establish
that sharing is safe.

**Request-dependent input** is a value resolved for the current request. It may come from an authenticated
session, an authorization check or a request header. Its availability in memory does not make it public.

**Partial prerender** is the operation that creates a reusable result. It may run during the first visit.
The existing Rails option `prerender: true` selects server rendering and does not opt a component into PPR.

**Static shell** is the HTML that can be sent again, including the fallbacks of the postponed boundaries.
React calls the readable stream that carries these bytes the `prelude`.

**Postponed state** is the opaque value React DOM produces for unfinished HTML work. A fully rendered root
can have a null state. The stored representation is serialized after reading the prelude. Each resume receives a
freshly parsed object.

**Result** is one immutable combination of shell, serialized state, public inputs and the entries needed to
replay the render. It also needs enough identity information to reject incompatible requests or code.

**Resume** is the request-time operation that completes postponed HTML. React can revisit ancestors of a
postponed boundary. The **resume output** is the HTML and instructions to append after the shell.

**Flight** is the protocol React uses to carry a server component tree to a consumer. An HTML resume and a
Flight render are different operations. The design produces a fresh complete Flight payload on each visit.

**Hydration** attaches React to server-rendered markup in the browser. A visible fallback, a completed HTML
boundary, a call to `hydrateRoot` and a working click handler are four distinct events.

**Current result** means the result selected by validating today's public inputs. A **named result** means the
specific immutable version paired with a shell already served. [Storage and invalidation](storage.md) explains
why a lookup for one cannot silently return the other.
