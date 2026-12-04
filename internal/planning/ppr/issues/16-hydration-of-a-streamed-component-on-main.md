# 16 On `main`, when does a streamed component with a large finished Suspense boundary become interactive?

Type: research
Status: open
Blocked by: none

## Question

The ticket
[Can the components in a static shell be hydrated selectively while a large component is still downloading?](15-selective-hydration-with-a-static-shell.md)
measured hydration with a small Node.js test server. It did not run Rails. It read in the code where React on Rails
Pro puts the script that starts hydration. Does a real page of the Pro test app behave as that reading says?

The page to test has one streamed component with two small parts and one large part, each in its own Suspense
boundary. All three parts are finished when React writes the first chunk. No PPR code is needed: the question is
about `stream_react_component` as it is on `main`.

## Known facts

All from the ticket named above. The first four were read in the code and not run.

- **Streaming.** The view helper `stream_react_component` asks the Node renderer to render the component with React's
  `renderToPipeableStream`. The Node renderer is the separate Node.js process that React on Rails Pro uses for
  server rendering. React on Rails Pro passes no bootstrap script option to React.
- **Chunks.** One chunk is everything that React writes until it calls `flush()`. Rails puts the first chunk into
  the wrapper `<div>` of the component and writes the later chunks after the page's `</html>`.
- **Immediate hydration.** After the closing `</div>` of the component, Rails writes a JSON tag with the props, and
  then an inline script that calls `ReactOnRails.reactOnRailsComponentLoaded('DOM_ID')`. That call starts
  `hydrateRoot` for this one component. The script does nothing when the client bundle has not run yet. In that
  case the bundle starts hydration when it runs.
- **The client bundle** of the Pro test app is loaded with `async: true`
  (`react_on_rails_pro/spec/dummy/app/views/layouts/application.html.erb:64`). An `async` script runs as soon as it
  has downloaded, while the HTML is still arriving.
- **What the first chunk holds (run in Node.js).** React moves a finished Suspense boundary out of the root's markup
  when the bytes written in place would pass 12800 with it. The boundary's HTML then sits in a hidden `<div>` after
  the root's markup, and it is still part of the first chunk. For the test page of that ticket, the first chunk held
  386826 of 386964 bytes.
- **The measured effect (Node.js test server, Chromium, `renderToPipeableStream` output).** With the script after
  the closing `</div>`, the small parts were hydrated at 4189 ms, after the last byte of the large part (3878 ms).
  With React's own bootstrap script they were hydrated at 237 ms. In that experiment the client bundle had always
  run before `<body>` was parsed.

## The answer must say

- The bytes that Rails writes for the component: what the first chunk holds, and where the JSON tag and the inline
  script sit relative to the hidden `<div>` of the large part.
- The measured time at which a small part becomes interactive (a real mouse click changes its state), and the time
  at which the last byte of the large part arrives. Measured in a real browser, with the large part sent slowly.
- The same two times when the client bundle runs before the first chunk has been parsed, and when it runs after.
- Each difference from the result of the Node.js test server, with its cause.
- Everything that could not be determined, and what would determine it.

The test page is throwaway code in the Pro test app. It is not committed.
