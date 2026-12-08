# 11 What does the Rails developer write: the view helper, its options, and any marking in React code?

Type: prototype
Status: open
Blocked by: 06, 07, 08

## Question

A developer wants PPR for one component. What does the developer write in the Rails view, and what does the developer
write in the React component?

## Known facts

- **Agreed constraint.** PPR is enabled for a component only when the developer asks for it explicitly. See `map.md`.
- **The word "prerender" is taken.** In React on Rails, the option `prerender: true` means "render on the server".
  The helper `stream_react_component` sets it for every call
  (`react_on_rails_pro/app/helpers/react_on_rails_pro_helper.rb:187` on `main` at commit `6898d6cdf`).
- **Streaming helpers on `main`** (see `research/main-rendering-survey.md`, sections 2b, 4 and 5):
  `stream_react_component`, `buffered_stream_react_component`, `cached_stream_react_component` and
  `stream_react_component_with_async_props`.
- **A rule for the component code.** A pending Suspense boundary needs one HTML element such as `<div>` around it
  inside the component. Without the element, the static shell is empty. See
  [ticket 13](13-prerender-and-resume-inside-a-rails-page.md).
- **No marking function in React.** React has no function that marks a part as request-dependent. See
  [ticket 01](01-react-prerender-and-resume-apis.md). [Ticket 06](06-rule-that-ends-the-partial-prerender.md) decides
  the rule, and the rule decides whether the component code needs a marking.
- **The form of an async prop on `main`.** `emit.call(prop_name, prop_value)` takes a value
  (`react_on_rails_pro/lib/react_on_rails_pro/async_props_emitter.rb:94`). Ruby computes the value before `call` runs.
  So in push mode Rails runs the query of every async prop, also when no component reads the prop.
- **Abanoub's proposal (2026-12-08).** The view gives an async prop as a block, not as a value. Rails then calls the
  block only when the value is needed, for example only in the partial prerender, also in push mode. On 2026-12-04 he
  gave `emit("user", REQUEST)` as one possible form for a request-dependent async prop.

## The answer must say

- The view code for the reference page from [ticket 04](04-reference-page.md): the helper name and each option.
- The component code for the reference page, including any marking of request-dependent parts.
- The form of an async prop in the view: a value as on `main`, or a block. If a block: when Rails calls it in the
  partial prerender and in the resume, in push mode and in pull mode.
- What the developer sees when the code breaks a rule, for example a Suspense boundary as the top element.
- The candidates that were compared, and the reason for the choice.
