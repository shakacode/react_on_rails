# 18 Where does the script that starts hydration sit for a component rendered with PPR?

Type: grilling
Status: open
Blocked by: 16, 17

## Question

A component rendered with PPR reaches the browser as a stored static shell, followed by the resume output. The
browser can hydrate the request-independent parts before the rest has arrived only when `hydrateRoot` is called
early enough. Where in the HTML does React on Rails put the script that calls `hydrateRoot` for such a component?

## Known facts

From the ticket
[Can the components in a static shell be hydrated selectively while a large component is still downloading?](15-selective-hydration-with-a-static-shell.md).
Measured with React 19.3.1 in Chromium, unless a line says "read in the code".

- **Two conditions for the call of `hydrateRoot`.** The browser must have parsed all of the root's own markup. That
  is everything outside the Suspense boundaries, plus every boundary that React wrote in place. A call before that
  point ended in a hydration error and a client render. And the call must happen before the bytes of the large part
  arrive, or the small parts wait for the large part.
- **React's own position.** React has the options `bootstrapScriptContent`, `bootstrapScripts` and
  `bootstrapModules`. They belong to `prerender` and to `renderToPipeableStream`. React writes the script tag right
  after the root's markup and before the hidden `<div>` elements that hold the HTML of moved-out boundaries. When the
  root's markup is finished during the partial prerender, the script tag is part of the stored static shell.
- **The position on `main` (read in the code).** React on Rails Pro passes no bootstrap option. Rails writes the
  wrapper `<div>` with the first chunk in it, then a JSON tag with the props, then an inline script that calls
  `ReactOnRails.reactOnRailsComponentLoaded('DOM_ID')`. The script therefore runs after the whole first chunk. The
  JSON tag with the props is parsed after the closing `</div>` too. A script that runs earlier cannot read it.
- **The measured difference.** A, B, C and D were each in their own Suspense boundary. C was large and finished
  (385 kB, in the static shell). With React's bootstrap script, A was hydrated at 138 ms. With a script after the
  closing `</div>`, A was hydrated at 4152 ms, after C's last byte (3824 ms). When C came from the resume instead,
  both positions hydrated A at about 145 ms.
- **`progressiveChunkSize`** is an option of `prerender` and of `renderToPipeableStream`. Its default is 12800
  bytes. A finished boundary is moved out of the root's markup when the bytes written in place would pass that
  number. With a very large value, C stayed inside the root's markup. React's bootstrap script then came after C,
  and an earlier call of `hydrateRoot` ended in a hydration error. The resume reads the value from the postponed
  state.
- **The client bundle.** In the experiment the client bundle had always run before `<body>` was parsed. The Pro test
  app loads it with `async: true`. The inline script on `main` does nothing when the bundle has not run yet. In that
  case the bundle starts hydration when it runs (read in the code).
- **A static shell plus resume output and `renderToPipeableStream` output** gave the same hydration results. The
  browser part of React has no separate code for either.

The two tickets that this ticket waits for check these facts in a real page of the Pro test app, in Firefox and
WebKit, and with React's production build.

## The answer must say

- The position of the script for a component rendered with PPR, and which process writes it: React during the
  partial prerender, so that it is part of the stored static shell, or Rails for each request.
- What the script calls, and how that call gets the props and the `identifierPrefix` of the component.
- What happens when the script runs before the client bundle has run.
- Whether `stream_react_component` without PPR gets the same position. The map says that PPR uses the same streaming
  code.
- Whether PPR passes `progressiveChunkSize` to `prerender`, and with which value.
- The effect of the decision on the ticket
  [How do the stored static shell and the resume output move between Rails and the Node renderer?](12-transport-between-rails-and-node-renderer.md).
