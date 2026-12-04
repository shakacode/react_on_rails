# 04 Which concrete page is the reference that every decision is checked against?

Type: prototype
Status: claimed
Blocked by: none

## Question

The design tickets need one real example page. Each ticket from 05 to 14 checks its decision against that page. Which
page is it?

## Known facts

- React on Rails renders each component into its own `<div>` inside a page that Rails renders. One page can hold
  several components. See [ticket 13](13-prerender-and-resume-inside-a-rails-page.md).
- The Pro test app is in `react_on_rails_pro/spec/dummy`. It has three webpack bundles: one for the browser, one for
  server rendering, and one for React Server Components. See `research/main-rendering-survey.md`, section 1.
- Two components on one page use the same ids unless each component has its own `identifierPrefix`. See
  [ticket 13](13-prerender-and-resume-inside-a-rails-page.md).

## The answer must say

- The Rails view and the route of the page.
- Each component on the page.
- For each component: the parts that are the same for every request, and the parts that depend on the request.
- For each request-dependent part: the data that the part reads, and where the data comes from (for example a cookie
  or a database query).
- Whether the page uses React Server Components.
- Whether the page holds more than one component.
- Where the throwaway code of the page is kept, so that tickets 05 and 11 can run it.
