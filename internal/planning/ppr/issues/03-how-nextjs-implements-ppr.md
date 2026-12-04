# 03 How does Next.js implement Partial Prerendering?

Type: research
Status: claimed
Blocked by: none

## Question

Next.js is a React framework made by Vercel. Next.js has a feature that it calls Partial Prerendering. The feature is
built on the same React functions that ticket 01 studied: `prerender` and `resume`.

How does the latest stable version of Next.js implement Partial Prerendering? The answer must cover these points:

1. **Enabling.** What does a developer write to enable the feature, for the whole app and for one route?
2. **The rule that ends the partial prerender.** Ticket 01 found that React leaves a part for the resume in one way
   only: the part is still pending when the `signal` given to `prerender` aborts. When does Next.js abort, and how does
   Next.js know that every part that can finish has finished?
3. **Data during the partial prerender.** Which data may a component read during the partial prerender? What happens
   when a component reads request data (cookies, headers, URL parameters) inside a Suspense boundary, and outside every
   Suspense boundary?
4. **Data during the resume.** How does request data reach the resumed parts?
5. **React Server Components.** Ticket 02 found that React cannot resume an RSC payload, and that rows from two RSC
   renders cannot be mixed. How does Next.js produce the RSC payload for the partial prerender and for the resume? How
   does the browser get one RSC payload that matches the static shell?
6. **What is stored.** Which files or records does Next.js store for one route, in which format, and under which key?
7. **Nothing stored.** What does a request get when no static shell is stored for its route?
8. **Invalidation.** What makes Next.js render the static shell again?
9. **The response.** How does Next.js join the stored static shell and the resume output into one HTTP response?
10. **Failures.** What happens when the resume fails, and when the postponed state comes from an older build?
11. **React version.** Which React build does Next.js use for these functions, and does Next.js depend on any React
    API that the stable React 19.3.1 package does not export?
12. **Limits.** Which limits does the Next.js documentation state?

The findings go in `research/nextjs-ppr.md`.
