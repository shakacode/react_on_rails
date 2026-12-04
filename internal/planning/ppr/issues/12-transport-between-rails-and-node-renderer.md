# 12 How do the stored static shell and the resume output move between Rails and the Node renderer?

Type: grilling
Status: open
Blocked by: 08, 10

## Question

Two processes take part in a render: Rails and the Node renderer. Which requests does Rails send to the Node renderer
for the partial prerender and for the resume? How do the static shell, the postponed state and the resume output
travel between the two processes, and how does Rails write them into the HTTP response?

## Known facts

How streaming works on `main` (see `research/main-rendering-survey.md`, section 2):

- **The Node renderer** is a separate Node process that renders React components for Rails. It is part of React on
  Rails Pro.
- **The render request.** Rails sends JavaScript source text to the Node renderer with
  `POST /bundles/:bundleHash/render/:requestId`. The Node renderer runs the text inside the bundle. The props and
  `railsContext` are part of the text.
- **The streamed response.** The Node renderer sends each React chunk as one frame with a length prefix.
- **What Rails does with the frames.** Rails puts the first chunk into the wrapper `<div>` of the component. Rails
  writes the whole page first and writes every remaining chunk after the page
  (`react_on_rails_pro/lib/react_on_rails_pro/concerns/stream.rb:282-286` on `main` at commit `6898d6cdf`).

What React needs (from [ticket 01](01-react-prerender-and-resume-apis.md) and
[ticket 13](13-prerender-and-resume-inside-a-rails-page.md)):

- The static shell plus the resume output is byte-equal to the output of `renderToPipeableStream`.
- The browser must read the static shell before the resume output. The resume output can be anywhere after the static
  shell, including after the closing `</html>`.
- The options for bootstrap scripts and `identifierPrefix` belong to `prerender` only. The option `nonce` belongs to
  `resume` only.
- The postponed state is final only after the static shell has been read to the end.

## The answer must say

- The request that starts the partial prerender, and what the Node renderer sends back.
- The request that starts the resume, and how the postponed state reaches the Node renderer.
- Which process holds the stored static shell during a request.
- How Rails writes the static shell into the wrapper `<div>`, and where Rails writes the resume output.
- What happens when the browser closes the connection during the resume.
- Whether the protocol between Rails and the Node renderer needs a new version.
