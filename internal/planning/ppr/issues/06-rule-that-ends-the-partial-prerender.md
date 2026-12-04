# 06 What rule ends the partial prerender, and so decides which parts are left for the resume?

Type: grilling
Status: open
Blocked by: 01, 03

## Question

React has no function that marks a part as request-dependent. React leaves a part for the resume in one way only: the
part is still pending when the `signal` given to `prerender` aborts. React on Rails must therefore decide when to
abort the `signal`. What is the rule?

## Known facts

From [ticket 01](01-react-prerender-and-resume-apis.md):

- A Suspense boundary that is still pending at the abort appears in the static shell as its fallback.
- If a pending part is outside every Suspense boundary, the static shell is empty. The resume then renders the whole
  component.
- `React.unstable_postpone` was removed from React in November 2025.
- React 19.3.1 has one defect that touches the abort: an abort that happens synchronously inside a retried render
  drops markup on resume (React issue 37709).

From [ticket 13](13-prerender-and-resume-inside-a-rails-page.md):

- If a pending Suspense boundary is the top element of the component, the static shell is empty. One HTML element
  such as `<div>` around the Suspense boundary gives a normal static shell.

[Ticket 03](03-how-nextjs-implements-ppr.md) records the rule that Next.js uses.

## The answer must say

- The event or the time that makes React on Rails abort the `signal`.
- What a developer does so that a part waits for the request.
- What happens when a part that should be in the static shell is still pending at the abort, for example because a
  query was slow.
- What happens when a part that should wait for the request finishes before the abort.
- How the rule behaves on the reference page from [ticket 04](04-reference-page.md).
