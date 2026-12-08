# 10 Where are the static shell and the postponed state stored, under which key, and what invalidates them?

Type: grilling
Status: open
Blocked by: 01, 09

## Question

The partial prerender produces two things: the static shell and the postponed state. Where does React on Rails store
them? Which key finds them for a request? Which event makes them invalid?

## Known facts

About the two stored things (from [ticket 01](01-react-prerender-and-resume-apis.md)):

- The static shell is HTML bytes.
- The postponed state is plain JSON. It was about 100 bytes for each postponed Suspense boundary in the test.
- The postponed state is `null` when nothing is left for the resume.
- Each resume needs its own parsed copy of the postponed state, because a resume changes the object.
- React matches the postponed state to the component tree by component name and by key or child position. A
  postponed state from another version of the component code does not match.

About the caches on `main` (see `research/main-rendering-survey.md`, section 4):

- The `cached_*` view helpers store rendered HTML in `Rails.cache`.
- The cache key of the `cached_*` helpers holds the gem versions, the hash of the server bundle, the hash of the RSC
  bundle, a digest of dependency files, a segment for the CSP nonce, the component name, and the `cache_key` that the
  developer passes.
- **Cache tags.** A cache tag is a label that the developer puts on a cache entry with the option `cache_tags:`. The
  call `ReactOnRailsPro.revalidate_tag` removes every cache entry that has the label.

[Ticket 09](09-when-the-partial-prerender-runs.md) decides which process runs the partial prerender. The decision
limits where the results can be stored.

## The answer must say

- The store, and whether Rails or the Node renderer reads it.
- The parts of the key.
- Whether the static shell and the postponed state are stored as one entry or as two entries.
- Whether the data that the resume reuses from the partial prerender is stored in the same entry as the postponed
  state. [Ticket 07](07-data-in-partial-prerender-and-resume.md) decides which data that is. Abanoub said on 2026-12-08
  that it should be saved with the postponed state. Next.js stores its `use cache` results in the same string as the
  postponed state (`research/nextjs-ppr.md`, section 6, "Format of the postponed state").
- The events that make an entry invalid, including a deploy that changes the bundle.
- What a request gets when the entry is invalid.
- Whether the existing cache tags apply to the entry.
