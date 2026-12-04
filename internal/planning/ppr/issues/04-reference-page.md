# 04 Which concrete page is the reference that every decision is checked against?

Type: prototype
Status: resolved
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

## Answer

Abanoub chose the reference page on 2026-12-04. It is a blog post page in the Pro test app. Its code is throwaway
prototype code, and it is not committed.

Before he chose, he compared four running pages: the existing page `/rsc_forms` and three new candidates named A, B
and C. He chose candidate C. The section "What Abanoub compared" lists the four pages.

### The route and the view

- **Route:** `GET /ppr_reference_pages/:id`. `:id` is the id of a row in the `posts` table.
- **Controller:** `react_on_rails_pro/spec/dummy/app/controllers/ppr_reference_pages_controller.rb`, action `show`.
  The action streams the view with `stream_view_containing_react_components`.
- **View:** `react_on_rails_pro/spec/dummy/app/views/ppr_reference_pages/show.html.erb`.

`react_on_rails_pro/spec/dummy/app/views/ppr_reference_pages/show.html.erb:18-46`

```erb
<header style="...">
  <h2>Reference blog</h2>
  <%= stream_react_component(
        "PprReferenceCurrentUserMenu",
        props: { currentUser: @menu_current_user },
        id: "PprReferenceCurrentUserMenu-react-component-0"
      ) %>
</header>

<%= stream_react_component_with_async_props(
      "PprReferencePostPage",
      props: { post: post_json },
      id: "PprReferencePostPage-react-component-0"
    ) do |emit|
  emit.call("comments", comments_json)                          # part 2
  emit.call("currentUser", current_user_json)                   # part 3
  emit.call("currentUserComments", current_user_comments_json)  # part 4
end %>

<h2 style="margin-top: 24px;">Related posts</h2>
<div style="display: flex; gap: 12px;">
  <% @post_cards.each do |card| %>
    <%= stream_react_component(
          "PprReferencePostCard",
          props: card,
          id: "post-card-#{card[:post][:id]}"
        ) %>
  <% end %>
</div>
```

- `props:` holds the normal props. Rails has them before React starts.
- Each `emit.call` sends one async prop. Rails sends it while React is already rendering.
- The view also renders the partial `_prototype_bar.html.erb` at the top. The bar switches the current user. It is
  not part of the reference page.

### The components

The page holds more than one component. It holds three different components and five copies in total.

| Component                     | Copies | DOM id of the copy                              | Helper                                    | React Server Components |
| ----------------------------- | ------ | ----------------------------------------------- | ----------------------------------------- | ----------------------- |
| `PprReferenceCurrentUserMenu` | 1      | `PprReferenceCurrentUserMenu-react-component-0` | `stream_react_component`                  | no                      |
| `PprReferencePostPage`        | 1      | `PprReferencePostPage-react-component-0`        | `stream_react_component_with_async_props` | yes                     |
| `PprReferencePostCard`        | 3      | `post-card-<post id>`                           | `stream_react_component`                  | no                      |

- The component files are in
  `react_on_rails_pro/spec/dummy/client/app/ppr-reference-prototype/ror-auto-load-components/`.
- **The page uses React Server Components for one component.** `PprReferencePostPage.jsx` has no `'use client'` line,
  so React on Rails renders it with React Server Components. The two other files start with `'use client'`.
- The view passes an explicit `id:` to every helper call, because the test app sets `config.random_dom_id = false`
  (`react_on_rails_pro/spec/dummy/config/initializers/react_on_rails.rb:76`).
- `PprReferencePostCard` calls `useId`. In the browser the three copies got the ids `_post-card-2R_0_`,
  `_post-card-3R_0_` and `_post-card-4R_0_`. No id was repeated on the page.

### The parts of each component

"Current user" means the user whose id is in the cookie `ppr_reference_user_id`. The page has no real sign-in.

**`PprReferencePostPage`** (the middle of the page)

| Part | On the screen                  | Kind                | Data and where it comes from                                               | Reaches React as                 |
| ---- | ------------------------------ | ------------------- | -------------------------------------------------------------------------- | -------------------------------- |
| 1    | Post title, author and body    | request-independent | One `posts` row and its `users` row, found by `:id`                        | normal prop `post`               |
| 2    | The list under "Comments"      | request-independent | The `comments` rows of the post, with the author names                     | async prop `comments`            |
| 3    | "Signed in as User 2"          | request-dependent   | The cookie, then one `users` row with that id                              | async prop `currentUser`         |
| 4    | The list under "Your comments" | request-dependent   | The cookie, then the `comments` rows with that `user_id` and the post's id | async prop `currentUserComments` |

- Parts 2, 3 and 4 each sit inside their own `<Suspense>` boundary with a fallback text.
- Part 1 depends on `:id`. Every request to the same URL gets the same part 1.
- Part 2 changes when a user adds a comment. It still does not depend on the request.
- The controller methods are `post_json` (line 47), `comments_json` (line 53), `current_user_json` (line 60) and
  `current_user_comments_json` (line 69).

**`PprReferenceCurrentUserMenu`** (top right, in the page header)

| Part            | On the screen                | Kind              | Data and where it comes from                  | Reaches React as          |
| --------------- | ---------------------------- | ----------------- | --------------------------------------------- | ------------------------- |
| The button text | "User 2", or "Not signed in" | request-dependent | The cookie, then one `users` row with that id | normal prop `currentUser` |

- The component has no request-independent part and no `<Suspense>` boundary.
- A click on the button shows one more line. The component keeps that in `useState`.

**`PprReferencePostCard`** (three copies under "Related posts")

| Part              | On the screen                                                        | Kind                | Data and where it comes from                                                         | Reaches React as                   |
| ----------------- | -------------------------------------------------------------------- | ------------------- | ------------------------------------------------------------------------------------ | ---------------------------------- |
| Title and excerpt | The title of a related post, and its first 120 characters            | request-independent | The first three `posts` rows that are not the page's post                            | normal prop `post`                 |
| Commented line    | "You commented on this post." or "You did not comment on this post." | request-dependent   | The cookie, then the `comments` rows with that `user_id` for the three related posts | normal prop `currentUserCommented` |

- The commented line sits inside a `<Suspense>` boundary. Nothing inside the boundary waits.
- Each copy has a checkbox. Its id comes from `useId`, and its state is kept in `useState`.
- Rails loads the normal props of the menu and of the cards in `load_normal_props` (controller line 97), before the
  view starts.

### What the page leaves out

Abanoub accepted that the page does not have these cases:

- A component that fetches its own data.
- A part that reads `railsContext`.
- A part that waits without React Server Components. Without React Server Components, every Rails value is a normal
  prop, and Rails loads it before React starts (`docs/pro/streaming-ssr.md:184-186`).

The page also has no tests.

### Where the code is kept, and how to run it

- The code of the page is throwaway prototype code. It is not committed. `map.md` says this in its Notes.
- **Files:** the controller and the view named above, the partial `_prototype_bar.html.erb`, the three component
  files, and one route in `config/routes.rb`. Each file says "THROWAWAY PROTOTYPE" at the top.
- **Paths and line numbers** in this ticket say where a file sits in the Pro test app `react_on_rails_pro/spec/dummy`
  when the page is installed there.
- **Where the files are:** in the git-ignored directory `internal/planning/ppr/local/reference-page/`, on the machine
  that built the page. The file `local/NOTES.md` says how to put the files into the test app and how to take them out.
- The code of candidates A and B is deleted.

Run these commands from `react_on_rails_pro/spec/dummy`.

```bash
# Once: create and seed the test database. The seed data is not random.
RAILS_ENV=test bundle exec rails db:setup

# After every change to a component file: stop both servers first, then build.
pnpm run build:test

# Start the Node renderer and Rails, each in its own terminal.
RENDERER_PORT=3810 node renderer/node-renderer.js
RAILS_ENV=test REACT_RENDERER_URL=http://localhost:3810 bundle exec rails server -b <address> -p 3010
```

- `<address>` is the address that Rails listens on, for example `127.0.0.1`.
- The measurements used the ports 3010 and 3810.
- Rails runs in the `test` environment, which caches classes and views. Restart Rails after a change to the
  controller, the route or a view.
- **URL:** `http://<address>:3010/ppr_reference_pages/1`.
- **`sign_in_as=2`** stores user 2 in the cookie and redirects. `sign_in_as=none` deletes the cookie. In the seed
  data, user 2 commented on post 1 and on post 4. User 3 did not comment on post 1.
- **`delay_ms=1000`** sets the wait before each slow query, from 0 to 5000. The default is 1000. The wait comes from
  the existing scope `ApplicationRecord.with_delay`.

### What was measured

All times are for user 2 and a wait of 1000 ms. They say when the bytes reached `curl -sN` on the same machine.

| Page               | First piece                         | Part 2 | Part 3 | Part 4 |
| ------------------ | ----------------------------------- | ------ | ------ | ------ |
| The reference page | 2.10 s                              | 3.23 s | 4.23 s | 5.03 s |
| Candidate A        | 0.23 to 0.28 s                      | 1.20 s | 2.20 s | 3.01 s |
| Candidate B        | 3.03 s, and it holds the whole page |        |        |        |

- The first piece of the reference page holds the header, the menu, part 1, the three fallback texts and the three
  cards. It arrives after 2.10 s because `load_normal_props` runs two slow queries before the view starts.
- With `delay_ms=0` the whole reference page arrives after 0.11 s.
- After a restart of both servers, about the first seven requests each took about 0.85 s longer. Measure only after
  the times stop changing.
- A headless Chromium browser opened the page as user 2 and signed out. Every part showed its final text, and the
  menu click and the checkbox click worked. The console showed one React error about `eval()`. The existing page
  `/rsc_forms` shows the same error.

Not determined:

- Why the first requests after a restart are slower.
- Why the first piece of a page with async props takes about 0.23 s, when other streamed pages take about 0.05 s.
- Why part 4 arrives about 0.8 s after part 3, when the wait is 1000 ms.

### What Abanoub compared

|                                         | `/rsc_forms` | A      | B   | C (chosen)                  |
| --------------------------------------- | ------------ | ------ | --- | --------------------------- |
| Uses React Server Components            | yes          | yes    | no  | one component of three      |
| More than one component                 | no           | no     | no  | yes: 3 components, 5 copies |
| A part that waits                       | no           | yes: 3 | no  | yes: 3                      |
| Request-dependent data as a normal prop | yes          | no     | yes | yes                         |
| Request-dependent data as an async prop | no           | yes    | no  | yes                         |
| `useId` on the page                     | no           | no     | no  | yes                         |
| Already has tests                       | yes          | no     | no  | no                          |

- `/rsc_forms` is an existing page of the test app with one component. Its request-dependent part reads the Rails
  session.
- Candidate A was `PprReferencePostPage` alone. Candidate B showed the same four parts in one component without React
  Server Components, with normal props only.
- Claude recommended candidate C for two reasons, and Abanoub chose it.
  - It is the only page with more than one component. The ticket
    [How does each component's static shell get ids that are unique on the page?](14-page-unique-ids-in-stored-static-shells.md)
    needs such a page.
  - It is the only page with both kinds of component. The ticket
    [Which rendering modes does PPR cover, and in which order?](08-rendering-modes-covered.md) needs such a page.
