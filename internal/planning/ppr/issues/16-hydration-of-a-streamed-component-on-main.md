# 16 On `main`, when does a streamed component with a large finished Suspense boundary become interactive?

Type: research
Status: resolved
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

## Answer

The full findings are in
[research/hydration-of-a-streamed-component-on-main.md](../research/hydration-of-a-streamed-component-on-main.md).
A real page of the Pro test app behaves as the reading in ticket 15 says. The page was served by Rails 7.2.3 and the
Node renderer, with `react_on_rails_pro` 17.0.0.rc.6 from this branch (`main` at `6898d6cdf` plus planning files) and
React 19.3.1 (development build). A proxy in front of Rails changed no byte. It sent the 385 kB of the large part C
in pieces over about 3.8 seconds. Every case ran 5 times in Chromium 145, Firefox 146 and WebKit 26, driven by
Playwright. Times are medians in Chromium, in milliseconds after the request, unless a line names another browser.
A and B are the small parts.

1. **The bytes that Rails writes.** When all three parts are finished at the first chunk, Rails sends the whole
   page (398971 bytes) as one HTTP chunk. The order of the bytes is: the Rails context tag, the wrapper `<div>`,
   the root's markup with A, B and the fallback of C (309 bytes), a hidden `<div>` with all of C (385542 bytes),
   React's `$RC` script, the closing `</div>` of the wrapper, the JSON props tag, the inline script. So the JSON
   props tag and the inline script sit after the hidden `<div>` of the large part, at byte 398261 of 398971.
2. **When a small part becomes interactive.** After the last byte of C, in 5 of 5 runs. C's last byte was sent at
   3933 ms. The inline script ran at 3934 ms, `hydrateRoot` was called at 3940 ms, React committed A, B and C
   together at 4302 ms, and a real mouse click on A changed A at 4328 ms. From 135 ms on the user saw A's button,
   and a click did nothing.
3. **The order of client bundle and first chunk does not change that.** The proxy produced three more orders:
   the client bundle ran before `<body>` was parsed, while C was arriving, and after the whole page. The click on A
   changed A 395 ms to 754 ms after C's last byte, and before it in 0 of 20 runs. When the client bundle ran after
   the whole page, the inline script had already run and had done nothing, and the client bundle started hydration
   itself.
4. **Comparison: C in a later chunk.** When C waits 40 ms on the server, React writes it in a second chunk. Rails
   writes that chunk after `</html>`, and the JSON props tag and the inline script are in front of C (byte 11808
   of 398990). The click on A changed A at 315 ms, 845 ms and 2145 ms in the three orders where the client bundle
   ran before or while C was arriving. That is 1.8 to 3.7 seconds before C's last byte, in 5 of 5 runs each. When
   the client bundle ran after the whole page, A waited for the client bundle (4675 ms).
5. **The rule that fits all cases.** Three places in the client code can start hydration: the inline script after
   the component, the start-up of the client bundle, and a sweep when the page has loaded. All three end in one
   function that runs once per component. Hydration starts at the later of two moments: the browser has parsed the
   JSON props tag, and the client bundle is running. `hydrateRoot` was called 6 to 34 ms after that moment in
   every case. The sweep started hydration in no run.
6. **Firefox** gave the same answer in all nine cases. In the cases with C in the first chunk it committed A and B
   15 to 32 ms after `hydrateRoot` and C 319 to 374 ms after them, where Chromium committed all three together. A
   was still committed after C's last byte.
7. **WebKit** gave the same answer in seven of nine cases. In the two cases where the files of the client bundle
   had loaded before the first byte of `<body>` arrived, WebKit ran the client bundle only after the whole page was
   parsed. With C in a later chunk, the click then changed A at 4906 ms, after C's last byte (4288 ms). WebKit's
   source has a rule that holds an `async` script while the document is being parsed and nothing has been painted.
   On `main` Rails sends `<head>` and the start of `<body>` in one HTTP chunk, and only the proxy produced this
   condition. On a second visit, with the client bundle from WebKit's cache, the client bundle ran 4 ms after the
   first paint, and A was committed at 180 ms.
8. **Differences from the Node.js test server of ticket 15.** The outcome is the same in both variations. The
   differences and their causes:
   - Rails writes its first byte about 110 ms after the request and does not send `<head>` earlier. The Node.js
     test server sent `<head>` after 1 ms. Cause: Rails renders the view and waits for the first chunk of the
     Node renderer before it writes.
   - The inline script can run before the client bundle and then does nothing. Cause: the client bundle of the
     test app is 11 `async` files. The Node.js test server used one blocking script in `<head>`.
   - When the client bundle runs before `<body>` is parsed, its start-up finds no Rails context tag and starts
     nothing. The inline script starts hydration later. No effect on the times was measured.
   - The time from `hydrateRoot` to the commit was 362 ms against 309 ms. The test app wraps the component in
     `<React.StrictMode>` and its page is larger. The two were not separated.
   - React's element ids carry the DOM id of the component (`ppr-ticket16-rootB:0`). Cause: React on Rails Pro
     passes the DOM id as `identifierPrefix`.
9. **Not determined.** Safari itself. What makes WebKit run held `async` files right after the first paint in one
   condition and only after parsing in the other. Which real pages put WebKit into the second condition. The share
   of StrictMode in the commit time. A production build of the test app. A connection that is slow as a whole.
   Compression and a proxy that buffers. Pages with several streamed components, Redux stores or React Server
   Components. The loading strategy `defer`. A navigation with Turbo. The research note says what would determine
   each one.

The test page was throwaway code in the Pro test app. It is deleted. Section 1 of the research note describes it.
