# 14 How does each component's static shell get ids that are unique on the page?

Type: grilling
Status: open
Blocked by: 10, 11, 13

## Question

React writes ids into the static shell. The ids are fixed in the stored bytes. Two components on one page must not
share an id. How does React on Rails give each component on a page its own ids, when Rails sends one stored static
shell for many requests?

## Known facts

From [ticket 13](13-prerender-and-resume-inside-a-rails-page.md):

- Two components rendered with React's default options use the same ids, for example `B:0`, `S:0` and the `useId`
  value `_R_1_`. On one page, the second component stayed on its fallback, or its content appeared inside the first
  component.
- `identifierPrefix` is an option of React's render functions. React puts the string at the start of every id that
  React generates. A different prefix for each component removed every collision.
- React writes the prefix into the bytes of the static shell and into the postponed state
  (`resumableState.idPrefix`). The resume reads the prefix from the postponed state.
- One stored static shell used for two copies of a component on one page failed like the default case, because both
  copies have the same ids.

How streaming avoids the problem on `main` (read in the code at commit `6898d6cdf`):

- React on Rails gives React the DOM id of the wrapper `<div>` as the prefix
  (`packages/react-on-rails-pro/src/streamServerRenderedReactComponent.ts:286`):

  ```ts
  identifierPrefix: domNodeId,
  ```

- By default, Rails creates a new random DOM id for each request
  (`react_on_rails/lib/react_on_rails/react_component/render_options.rb:206-212`, with the default
  `random_dom_id: true` at `react_on_rails/lib/react_on_rails/configuration.rb:54`):

  ```ruby
  def base_dom_id
    "#{react_component_name}-react-component"
  end

  def generate_unique_dom_id
    "#{base_dom_id}-#{SecureRandom.uuid}"
  end
  ```

- Rails tells the browser the prefix with the attribute `data-ssr-identifier-prefix`
  (`react_on_rails/lib/react_on_rails/pro_helper.rb:20-21`). The browser code reads the attribute and gives the prefix
  to `hydrateRoot` (`packages/react-on-rails-pro/src/ClientSideRenderer.ts:227-228` and `:404-408`).
- The prerender cache on `main` stores streamed chunks and rewrites the DOM id in the stored chunks for each request.
  See `research/main-rendering-survey.md`, section 4. The code of the rewrite was not read for this ticket.

Rails sends one stored static shell for many requests. A random DOM id that Rails creates for one request can
therefore not be the prefix in the stored bytes, unless Rails rewrites the stored bytes for each request.

## The answer must say

- The prefix that React on Rails gives to `prerender`.
- What happens when one page holds two different components with PPR.
- What happens when one page holds the same component twice with PPR.
- Whether Rails rewrites ids in the stored bytes for each request.
- How the browser learns the prefix for `hydrateRoot`.
