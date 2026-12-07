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
- **The position on `main`.** React on Rails Pro passes no bootstrap option. Rails writes the wrapper `<div>` with
  the first chunk in it, then a JSON tag with the props, then an inline script that calls
  `ReactOnRails.reactOnRailsComponentLoaded('DOM_ID')`. The script therefore runs after the whole first chunk. The
  JSON tag with the props is parsed after the closing `</div>` too. A script that runs earlier cannot read it. This
  was read in the code for ticket 15 and measured in the Pro test app for ticket 16 (below).
- **The measured difference.** A, B, C and D were each in their own Suspense boundary. C was large and finished
  (385 kB, in the static shell). With React's bootstrap script, A was hydrated at 138 ms. With a script after the
  closing `</div>`, A was hydrated at 4152 ms, after C's last byte (3824 ms). When C came from the resume instead,
  both positions hydrated A at about 145 ms.
- **`progressiveChunkSize`** is an option of `prerender` and of `renderToPipeableStream`. Its default is 12800
  bytes. A finished boundary is moved out of the root's markup when the bytes written in place would pass that
  number. With a very large value, C stayed inside the root's markup. React's bootstrap script then came after C,
  and an earlier call of `hydrateRoot` ended in a hydration error. The resume reads the value from the postponed
  state.
- **A static shell plus resume output and `renderToPipeableStream` output** gave the same hydration results. The
  browser part of React has no separate code for either.

From the ticket
[On `main`, when does a streamed component with a large finished Suspense boundary become interactive?](16-hydration-of-a-streamed-component-on-main.md).
Measured in the Pro test app with Rails and the Node renderer, React 19.3.1 (development build), in Chromium,
Firefox and WebKit. Times are Chromium medians in milliseconds after the request.

- **The bytes on `main`.** A streamed component had two small parts and one large part (385 kB), each in its own
  Suspense boundary, all finished at the first chunk. Rails sent the page as one HTTP chunk of 398971 bytes. The
  JSON tag with the props started at byte 398261, after the hidden `<div>` of the large part. A click on a small
  part changed it at 4328 ms. The last byte of the large part was sent at 3933 ms. The result was the same in
  Firefox and WebKit, and in four orders of client bundle and HTML.
- **What starts hydration on `main`.** Three places in the client code can start it: the inline script after the
  component, the start-up of the client bundle, and a sweep when the page has loaded. All three end in one function
  that runs once per component. Hydration started at the later of two moments: the browser has parsed the JSON tag
  with the props, and the client bundle is running. `hydrateRoot` was called 6 to 34 ms after that moment.
- **The inline script before the client bundle.** The Pro test app loads the client bundle as 11 `async` files.
  When the inline script ran first, it did nothing, and the client bundle started hydration when it ran. When the
  client bundle ran after the whole page, the small parts waited for it. The click worked at 4673 ms, and at
  4675 ms when the large part came in a later chunk.
- **The client bundle before `<body>`.** The start-up of the client bundle reads the Rails context tag, a JSON tag
  that Rails writes before the first component of the page. When the client bundle ran before that tag was parsed,
  its start-up started nothing, and the inline script started hydration later.
- **The large part in a later chunk.** Rails wrote that chunk after `</html>`, and the JSON tag with the props was
  in front of it. A click on a small part changed it at 315 ms, 3.6 seconds before the last byte of the large part.
- **When Rails writes the first byte.** Rails wrote the first byte of the page about 110 ms after the request, after
  the first chunk from the Node renderer had arrived. It did not send `<head>` earlier. The browser cannot start to
  download the client bundle before that byte.
- **WebKit holds `async` scripts in one condition.** When the files of the client bundle had loaded before the
  first byte of `<body>` arrived, WebKit ran them only after the whole page was parsed. With the large part in a
  later chunk, the click on a small part then worked at 4906 ms, after the last byte of the large part (4288 ms).
  Chromium and Firefox ran the client bundle at once in the same case. On `main` Rails sends `<head>` and the start
  of `<body>` in one HTTP chunk, and only the test proxy produced this condition. With the client bundle from
  WebKit's cache on a second visit, the files ran 4 ms after the first paint.

From the ticket
[Do the hydration results for a static shell hold in Firefox and WebKit, and with React's production build?](17-hydration-results-in-other-browsers-and-production-build.md).
Measured on the Node.js test server of ticket 15 with React 19.3.1, in Chromium, Firefox and WebKit, with React's
development build and with its production build. Times are medians in milliseconds after the request.

- **The two conditions hold in all three browsers and with both builds.** In each of the 22 cases of ticket 15, a
  click on a small component worked before the last byte of the large component in the same number of runs in all
  six configurations. With React's bootstrap script, A was hydrated at 140 ms in Chromium, 125 ms in Firefox and
  96 ms in WebKit with the development build, and at 79 ms, 90 ms and 102 ms with the production build.
- **A script after the closing `</div>`, with a large finished boundary.** Chromium and WebKit hydrated the small
  components in one commit with the large one (at 4149 ms and 4408 ms with the development build). Firefox
  committed the small components before the large one in 5 of 10 runs with the development build and in 10 of 10
  runs with the production build. They were still committed after the last byte of the large component.
- **The production build is faster.** Chromium called `hydrateRoot` at 62 ms where the development build needed
  113 ms. React hydrated A, B and the large C in 62 ms where the development build needed 177 ms.
- **Two separate roots have no fixed order.** When the content of two roots arrived together at the end of the
  response, Firefox committed the small root before the large one in 0 to 3 of 5 runs, depending on the case and
  the build. Chromium and WebKit committed the large root first in every run.
- **A resume output that never arrives.** React renders the missing boundaries in the browser and reports error
  419 for each. Chromium committed them together with the hydrated components. Firefox and WebKit committed them
  first and the hydrated components 163 ms to 422 ms later.
- **A test that clicks in WebKit.** Playwright's `page.click` waits in WebKit until the page has loaded. A test
  that clicks while the page is still arriving must send raw mouse events with `page.mouse`.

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
