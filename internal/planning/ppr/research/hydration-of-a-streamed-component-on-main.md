# Hydration of a streamed component on `main`, measured in the Pro test app (React 19.3.1; Chromium, Firefox, WebKit)

- **Ticket:** 16 (research). Written 2026-12-07. Builds on `selective-hydration-with-ppr.md` (ticket 15). That note
  measured hydration with a small Node.js test server and read the Rails code without running it. This note runs
  the real Rails code.
- **Code under test:** this branch, which is `main` at commit `6898d6cdf` (2026-12-01) plus planning files and
  throwaway test pages. `main` was at `a296e6b6a` on 2026-12-07. The four commits in between do not touch the files
  that this note quotes. No PPR code exists in the tested code.
- **The app:** the Pro test app in `react_on_rails_pro/spec/dummy`. Rails 7.2.3 on Puma 6.5.0, Ruby 4.0.9,
  `RAILS_ENV=test`. `react_on_rails` and `react_on_rails_pro` 17.0.0.rc.6 from this working tree. Node renderer
  from `packages/react-on-rails-pro-node-renderer`, Node 24.22.3. Bundles built with `pnpm run build:test` (webpack 5,
  Shakapacker 10.3.2).
- **React:** `react` and `react-dom` 19.3.1, development build, on the server and in the browser. The test app wraps
  every component in `<React.StrictMode>` when the build is not a production build.
- **Browser:** Chromium 145.0.7632.6, headless, driven by Playwright 1.58.2 from the repository's root
  `node_modules`. Section 7 repeats the cases in Firefox 146.0.1 and WebKit 26.0.
- **Evidence labels:** **[ran]** (a program was run; its real output is pasted), **[source]** (read in this
  repository; path and line given), **[source: WebKit]** (read in WebKit's public source; commit, path and line
  given).
- **Programs** lived in the session scratchpad directory below. It is temporary. The programs are not committed.
  The test page was throwaway code in the Pro test app. It was deleted after the measurements. Section 1
  describes it.

```text
/tmp/scratchpad/research-16/
```

## Question

Ticket 15 found, by reading the code, that React on Rails Pro puts the script that starts hydration after the whole
first chunk of a streamed component. It measured the effect of that position with a Node.js test server, not with
Rails. This note answers: does a real page of the Pro test app behave as that reading says?

The page has one streamed component with two small parts (A and B) and one large part (C). Each part is in its own
Suspense boundary. The question for each run is: can the user click A while the HTML of C is still downloading?

## Terms used in this note

Each term is defined once here.

- **Hydration**: the browser already shows HTML that the server rendered. React then attaches its event handlers
  to that HTML. Before hydration, a click on a button does nothing.
- **`hydrateRoot`**: the React function that starts hydration for one container element.
- **Committed**: React has finished hydrating a component and has run its layout effects. From then on a click
  works. The test component records this moment in a `useLayoutEffect`.
- **Suspense boundary**: a `<Suspense>` element. React can hydrate each boundary separately. On the server, React
  can send the content of a boundary later than the rest.
- **Streaming**: the Pro view helper `stream_react_component` sends a component's HTML to the browser in several
  pieces while React is still rendering.
- **Node renderer**: a separate Node.js process that renders React components for Rails. It is part of React on
  Rails Pro. Rails sends it a render request over HTTP and reads the HTML back.
- **Chunk**: one piece of a streamed component's HTML. One chunk is everything that React writes until it calls
  `flush()`. The **first chunk** holds everything that was finished when React started writing.
- **HTTP chunk**: one piece of an HTTP response that is sent with `Transfer-Encoding: chunked`. One call of
  `response.stream.write` in Rails produces one HTTP chunk.
- **Wrapper `<div>`**: the element `<div id="DOM_ID">` that Rails writes around the first chunk. It is the container
  that `hydrateRoot` gets.
- **JSON props tag**: the tag `<script type="application/json" class="js-react-on-rails-component">` that Rails
  writes after the wrapper `<div>`. It holds the props of the component. The client reads the props from it.
- **Inline script**: the `<script>` that Rails writes after the JSON props tag. It calls
  `ReactOnRails.reactOnRailsComponentLoaded('DOM_ID')`, which starts hydration of that one component.
- **Rails context tag**: the tag `<script type="application/json" id="js-react-on-rails-context">`. It holds values
  about the request, for example the locale and the URL. Rails writes it once per page, before the first component.
- **Client bundle**: the JavaScript files that hold React, React on Rails and the app's components for the browser.
  In the test app these are 11 files. Each has the attribute `async`. The browser downloads an `async` script while
  it parses the HTML and runs it as soon as the download has finished.
- **Moved-out boundary**: React writes a finished Suspense boundary in place only while the bytes written in place
  stay under 12800. A larger boundary is moved out: its place holds the fallback, and its HTML follows later in a
  hidden `<div>` with a small script (`$RC`) that moves it into place. Ticket 15 measured this rule.

## Short answer

Yes. A real page of the Pro test app behaves as ticket 15 read from the code. All numbers are medians of 5 runs in
Chromium, in milliseconds after the request, unless a line names another browser.

1. **The bytes that Rails writes.** For a component whose parts are all finished at the first chunk, Rails sends
   the whole page as one HTTP chunk. Inside the wrapper `<div>` are the root's markup (A, B and the fallback of C,
   309 bytes) and then a hidden `<div>` with all of C (385 kB). The JSON props tag and the inline script come after
   the closing `</div>` of the wrapper, so after the hidden `<div>` of C. The Rails context tag comes before the
   wrapper `<div>`. (Section 3.)
2. **When A becomes interactive, with C in the first chunk.** After C's last byte, in every run. C's last byte was
   sent at 3933 ms. The inline script ran at 3934 ms, `hydrateRoot` was called at 3940 ms, React committed A, B and
   C together at 4302 ms, and a mouse click on A changed A at 4328 ms. Until then the user sees A's button and a
   click does nothing. (Section 4.)
3. **The order of client bundle and HTML does not change that.** With the client bundle running before `<body>` was
   parsed, while C was arriving, or after the whole page, the click on A worked 395 ms to 754 ms after C's last
   byte, and never before it. When the client bundle ran last, the inline script had already run and had done
   nothing, and the client bundle started hydration itself. (Sections 4 and 6.)
4. **The comparison: C in a later chunk.** Rails then writes C after `</html>`, and the JSON props tag and the
   inline script are in front of C. The click on A worked 1.8 to 3.7 seconds before C's last byte in 5 of 5 runs,
   when the client bundle ran before or while C was arriving. When the client bundle ran after the whole page, A
   waited for it. (Section 5.)
5. **The rule that fits all nine cases.** Hydration of a streamed component starts at the later of two moments:
   the browser has parsed the JSON props tag, and the client bundle is running. `hydrateRoot` was called 6 to 34 ms
   after that moment in every case. (Section 6.)
6. **Firefox and WebKit.** Firefox gave the same answer in all nine cases. WebKit gave the same answer in seven.
   In the two cases where the files of the client bundle had loaded before the first byte of `<body>` arrived,
   WebKit ran the client bundle only after the whole page was parsed. With C in a later chunk, A then became
   interactive at 4906 ms, after C's last byte (4288 ms), where Chromium needed 845 ms. WebKit's source has a rule
   that holds `async` scripts while the document is being parsed and nothing has been painted. On a second visit,
   with the client bundle from WebKit's cache, the client bundle ran 4 ms after the first paint and A was
   committed at 180 ms. (Section 7.)
7. **Differences from the Node.js test server of ticket 15.** The outcome is the same. Rails writes its first byte
   about 110 ms after the request and does not send `<head>` earlier. The inline script can run before the client
   bundle and then does nothing. The time from `hydrateRoot` to the commit was 362 ms against 309 ms. (Section 8.)
8. **Not determined:** the share of StrictMode in that time, a production build of the test app, a connection that
   is slow as a whole, compression, pages with several components or stores, Safari itself, and what makes WebKit
   run held files at the first paint. (Last section.)

## 1. The test page

The page was throwaway code in the Pro test app. Its files are not committed. The page had four parts:

- one component file, `PprTicket16StreamedPage.jsx`, in `client/app/ror-auto-load-components/`,
- one controller, `ppr_ticket16_pages_controller.rb`,
- one view, `ppr_ticket16_pages/show.html.erb`,
- one route, `GET /ppr_ticket16_pages`.

**The component.** `PprTicket16StreamedPage` renders one `<div id="app">` with three parts: A, B and C. Each part is
inside its own `<Suspense>` boundary with a fallback text.

- `Small` is A and B: one button with a click counter. The user sees two buttons at the top of the page, "A
  clicks=0" and "B clicks=0".
- `Big` is C: a button and 3400 list rows below it. Its HTML is 385 kB.
- Each part calls `window.__mark` in `useLayoutEffect` and in `useEffect`. `window.__mark` does not exist in the app.
  The test driver defines it in the browser. It records a name and a time. `commit:A` is recorded when React has
  committed A.
- `Big` calls the function `waitOnServer` before it renders. The second variation of the page uses it (`cDelayMs` is
  40). It makes C wait on the server, so that C is not finished when React writes the first chunk. In the browser C
  never waits.
- The file starts with `'use client'`. The test app has React Server Components enabled. Without that line the
  test app would register the file as a server component.

**The controller.** It includes `ReactOnRailsPro::Stream`. That module gives the controller the method
`stream_view_containing_react_components`. The method renders the view and keeps the HTTP response open for the
later chunks. The action reads two URL parameters: `rows` (default 3400) and `c`. With `c=late`, `cDelayMs` is 40.
Without it, `cDelayMs` is 0.

**The view.** It has one `<h1>`, then one call of `stream_react_component` for `PprTicket16StreamedPage`, then one
`<p id="after-component">`. The call passes the props `rows`, `requestId` and `cDelayMs`, and
`id: "ppr-ticket16-root"`. `stream_react_component` is the Pro view helper that streams one component. `id:` is the
DOM id of the wrapper `<div>`.

The page has two variations:

| URL                          | What C does on the server                          |
| ---------------------------- | -------------------------------------------------- |
| `/ppr_ticket16_pages`        | C does not wait. C is finished at the first chunk. |
| `/ppr_ticket16_pages?c=late` | C waits 40 ms. React writes C in a later chunk.    |

The first variation is the page that the ticket asks about. The second variation is the comparison: it shows what
changes when the large part is not in the first chunk.

## 2. How the experiment works

Four processes run on one machine.

```text
Chromium            proxy.js              Rails (Puma)         Node renderer
(Playwright)        port 3618             port 3616            port 3617
    |                   |                      |                    |
    |  GET /ppr_ticket16_pages                 |                    |
    |------------------>|  the same request    |                    |
    |                   |--------------------->|  render request    |
    |                   |                      |------------------->|
    |                   |                      |  chunks of HTML    |
    |                   |  the page            |<-------------------|
    |                   |<---------------------|
    |  bytes before C: at once                 |
    |  bytes of C: 10000 bytes per 100 ms      |
    |  bytes after C: at once                  |
    |<------------------|
    |  GET /webpack/test/js/*.js  (11 files)   |
    |------------------>|  forwarded at once, or held first (depends on the case)
```

**Rails and the Node renderer** are the real ones. Rails ran with
`RAILS_ENV=test REACT_RENDERER_URL=http://localhost:3617 bundle exec rails server -p 3616`. The Node renderer ran
with the options of the test app's own start script `renderer/node-renderer.js`, without its Sentry and Honeybadger
integrations, so that the experiment sent nothing to an outside service.

**The proxy** (`proxy.js`) changes no byte. It only decides when bytes go to the browser, and it logs every write
with its time. On this machine Rails sends the whole page in about 2 ms, so without the proxy no part is "still
downloading". The proxy sends the bytes of C slowly: 10000 bytes every 100 ms, which is 39 pieces over about
3.8 seconds. These are the numbers of the Node.js test server of ticket 15. C is found in the response by its first
tag `<section id="sec-C">` and its last tag `<i id="c-end"></i></section>`.

**The cases.** The order in which two things reach the browser decides the result: the HTML of the component, and
the client bundle. The proxy can hold either one.

| Case           | Page                         | What the proxy does                                                                                        |
| -------------- | ---------------------------- | ---------------------------------------------------------------------------------------------------------- |
| `fast`         | `/ppr_ticket16_pages`        | Nothing. C is not slowed.                                                                                  |
| `natural`      | `/ppr_ticket16_pages`        | Sends C slowly. Holds nothing else. The client bundle runs about 100 ms after the first bytes of the page. |
| `bundle-first` | `/ppr_ticket16_pages`        | Sends C slowly. Holds the page after `</head>` until all JavaScript files are sent and 300 ms have passed. |
| `bundle-mid`   | `/ppr_ticket16_pages`        | Sends C slowly. Holds the JavaScript files until 19 of the 39 pieces of C are sent.                        |
| `bundle-last`  | `/ppr_ticket16_pages`        | Sends C slowly. Holds the JavaScript files until the last byte of the page is sent and 300 ms have passed. |
| `late-…`       | `/ppr_ticket16_pages?c=late` | The same four as above (`late-natural`, `late-bundle-first`, `late-bundle-mid`, `late-bundle-last`).       |

`bundle-first` stands for a browser that has the client bundle in its cache. `bundle-last` stands for a client
bundle that downloads more slowly than the page.

**The driver** (`run.js`) opens the page in a new browser context with an empty cache, 5 times per case. When React
has committed A, it clicks A's button with real mouse events (`page.mouse`). It then waits for the page to finish and
saves every recorded time.

**The marks.** The driver adds one script to the page with Playwright's `addInitScript` (`init.js`). The browser
runs it before any script of the page. Rails does not write it, so the bytes of the page stay as they are. It records
these moments:

| Mark                                    | Meaning                                                                                                                   |
| --------------------------------------- | ------------------------------------------------------------------------------------------------------------------------- |
| `parsed:A`, `parsed:C-last`, …          | The element exists in the document. `C-last` is the last element of C. `props-tag` is the JSON props tag.                 |
| `parsed:inline-script (…)`              | The browser has inserted the inline script and is about to run it. The text says whether `ReactOnRails` existed then.     |
| `ReactOnRails defined`                  | The client bundle assigned the global `ReactOnRails`. This is the moment the client bundle starts to run.                 |
| `reactOnRailsComponentLoaded(…) called` | The inline script called the function. The mark is missing when the inline script ran before the client bundle.           |
| `hydrateRoot:`                          | React added its event listeners to the wrapper `<div>`. `hydrateRoot` does that before it returns.                        |
| `commit:A`, `commit:B`, `commit:C`      | React committed that part (recorded by the component in `useLayoutEffect`).                                               |
| `click event on #btn-A`                 | The browser dispatched the mouse click of the driver.                                                                     |
| `clicked:A`                             | The text of A's button changed to "A clicks=1". The click worked.                                                         |
| `$RC(…) called`, `$RV(…) called`        | React's inline functions ran: `$RC` when the HTML of a moved-out boundary has arrived, `$RV` when it is moved into place. |

All times are milliseconds after the proxy received the page request. The proxy and the browser use the same clock.

**Three things differ from a real visit.** They do not change what Rails writes.

- The layout of the test app loads four scripts and one stylesheet of a syntax highlighter from a CDN. The driver
  answers these requests itself with an empty body. No request left the machine.
- The test app wraps every component in `<React.StrictMode>` in a development build. In StrictMode React runs the
  effects of a new component twice. Every `commit:` mark therefore appears twice, a few milliseconds apart. The
  tables use the first one.
- The page request asks Rails for an uncompressed body, so that the proxy can find C in it.

## 3. The bytes that Rails writes [ran]

`bytes.js` requests the page from Rails over a plain socket, without the proxy and without a browser. It prints
every HTTP chunk. `structure.py` prints the byte offset of each part in the saved response.

### C finished at the first chunk: one HTTP chunk

```text
$ node bytes.js /ppr_ticket16_pages out-response.html
HTTP/1.1 200 OK
content-type: text/html; charset=utf-8
content-security-policy: default-src 'self' https:; font-src 'self' https: data:; img-src 'self' https: data:; object-src 'none'; style-src 'self' https: 'unsaf
Transfer-Encoding: chunked

body: 398971 bytes in 1 HTTP chunks, saved to out-response.html
chunk 1: bytes 0 to 398970 (398971 bytes), complete at 114 ms
    starts: <!DOCTYPE html> <html> <head> <!-- TODO: should we import this as a part of ROR app -->
    ends:   ps for client side hydration --> </div> </div> </div> </body> </html>

$ python3 structure.py out-response.html
398971 bytes
      23  <head>
    2046  client bundle <script> tag
    2967  component pack <script> tag
    3913  </head>
    3921  <body
   11307  wrapper <div id="ppr-ticket16-root">
   11335  <div id="app"> (root markup starts)
   11399  button A
   11498  button B
   11606  fallback "loading C"
   11751  hidden <div> with C
   11878  first row of C
  397262  end of C (<i id="c-end">)
  398163  $RC call for C
  398261  JSON props tag
  398628  inline script reactOnRailsComponentLoaded
  398712  text after the component
  398955  </body>
  398963  </html>
```

Rails sends the whole page, from `<!DOCTYPE html>` to `</html>`, in one HTTP chunk. It does not send `<head>`
earlier than the rest.

This is the component's part of that response. The 3398 middle rows of C are cut out, and the value of each `nonce`
attribute is replaced by `NONCE`. Line breaks are added between the tags of the first chunk for reading.

```html
<!-- Powered by React on Rails Pro (c) ShakaCode | UNLICENSED -->
<script type="application/json" id="js-react-on-rails-context">
  {
    "componentRegistryTimeout": 5000,
    "railsEnv": "test",
    "inMailer": false,
    "i18nLocale": "en",
    "i18nDefaultLocale": "en",
    "rorVersion": "17.0.0.rc.6",
    "rorPro": true,
    "rorProVersion": "17.0.0.rc.6",
    "rscPayloadGenerationUrlPath": "rsc_payload/",
    "href": "http://127.0.0.1:3616/ppr_ticket16_pages",
    "location": "/ppr_ticket16_pages",
    "scheme": "http",
    "host": "127.0.0.1",
    "port": 3616,
    "pathname": "/ppr_ticket16_pages",
    "search": null,
    "httpAcceptLanguage": null,
    "somethingUseful": null,
    "serverSide": false,
    "cspNonce": "NONCE"
  }
</script>
<div id="ppr-ticket16-root">
  <div id="app">
    <!--$-->
    <section id="sec-A"><button type="button" id="btn-A">A clicks=0</button></section>
    <!--/$-->
    <!--$-->
    <section id="sec-B"><button type="button" id="btn-B">B clicks=0</button></section>
    <!--/$-->
    <!--$?--><template id="ppr-ticket16-rootB:0"></template>
    <p id="fb-C">loading C</p>
    <!--/$-->
  </div>
  <script nonce="NONCE">
    requestAnimationFrame(function () {
      $RT = performance.now();
    });
  </script>
  <div hidden id="ppr-ticket16-rootS:0">
    <section id="sec-C">
      <button type="button" id="btn-C">C (static) clicks=0</button>
      <ul>
        <li id="c-row-0">
          row 0 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
        </li>
        [... rows 1 to 3398 of C ...]
        <li id="c-row-3399">
          row 3399 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
        </li>
      </ul>
      <i id="c-end"></i>
    </section>
  </div>
  <script nonce="NONCE">
    $RB=[];$RV=function(a){…};$RC=function(a,b){…};$RC("ppr-ticket16-rootB:0","ppr-ticket16-rootS:0")
  </script>
</div>
<script
  type="application/json"
  class="js-react-on-rails-component"
  id="js-react-on-rails-component-ppr-ticket16-root"
  data-component-name="PprTicket16StreamedPage"
  data-dom-id="ppr-ticket16-root"
  data-ssr-identifier-prefix="ppr-ticket16-root"
>
  { "rows": 3400, "requestId": "REQUEST_ID", "cDelayMs": 0 }
</script>
<script nonce="NONCE">
  typeof ReactOnRails === 'object' && ReactOnRails.reactOnRailsComponentLoaded('ppr-ticket16-root');
</script>
```

Read from top to bottom, this is the order in which the browser gets the bytes:

1. The Rails context tag.
2. `<div id="ppr-ticket16-root">`, the wrapper `<div>`.
3. The root's markup: `<div id="app">` with A, B and the fallback "loading C". The comment `<!--$?-->` marks C's
   boundary as "content not here yet".
4. A small script of React (`requestAnimationFrame(…$RT…)`).
5. `<div hidden id="ppr-ticket16-rootS:0">` with all of C. This is 385 kB. It is still inside the wrapper `<div>`.
6. React's script with the functions `$RV` and `$RC`, and the call `$RC("ppr-ticket16-rootB:0","ppr-ticket16-rootS:0")`
   that moves C into its place.
7. `</div>`, the end of the wrapper `<div>`.
8. The JSON props tag.
9. The inline script that calls `ReactOnRails.reactOnRailsComponentLoaded('ppr-ticket16-root')`.

So the JSON props tag and the inline script sit **after** the hidden `<div>` of the large part. The browser reaches
them only when all of C has arrived. This is what ticket 15 read in the code.

The code that fixes this order:

`react_on_rails/lib/react_on_rails/helper.rb:794-797`

```ruby
      added_html = "#{component_specification_tag}\n#{console_script}".strip
      added_html = added_html.present? ? "\n#{added_html}" : ""

      "#{rendered_output}#{added_html}".html_safe
```

- `rendered_output` is the wrapper `<div>` with the first chunk in it.
- `component_specification_tag` is the JSON props tag followed by the inline script. Both are built in
  `generate_component_script` (`react_on_rails/lib/react_on_rails/pro_helper.rb:7-42`).

### C in a later chunk: two HTTP chunks

```text
$ node bytes.js '/ppr_ticket16_pages?c=late' out-response-late.html
HTTP/1.1 200 OK
content-type: text/html; charset=utf-8
content-security-policy: default-src 'self' https:; font-src 'self' https: data:; img-src 'self' https: data:; object-src 'none'; style-src 'self' https: 'unsaf
Transfer-Encoding: chunked

body: 398990 bytes in 2 HTTP chunks, saved to out-response-late.html
chunk 1: bytes 0 to 12518 (12519 bytes), complete at 121 ms
    starts: <!DOCTYPE html> <html> <head> <!-- TODO: should we import this as a part of ROR app -->
    ends:   ps for client side hydration --> </div> </div> </div> </body> </html>
chunk 2: bytes 12519 to 398989 (386471 bytes), complete at 123 ms
    starts: <div hidden id="ppr-ticket16-rootS:0"><section id="sec-C"><button type="button" id="btn-C"
    ends:   ):b.parentNode.removeChild(b)};$RC("ppr-ticket16-rootB:0","ppr-ticket16-rootS:0")</script>

$ python3 structure.py out-response-late.html
398990 bytes
      23  <head>
    2046  client bundle <script> tag
    2967  component pack <script> tag
    3913  </head>
    3921  <body
   11325  wrapper <div id="ppr-ticket16-root">
   11353  <div id="app"> (root markup starts)
   11417  button A
   11516  button B
   11624  fallback "loading C"
   11808  JSON props tag
   12176  inline script reactOnRailsComponentLoaded
   12260  text after the component
   12503  </body>
   12511  </html>
   12519  hidden <div> with C
   12646  first row of C
  398030  end of C (<i id="c-end">)
  398931  $RC call for C
```

- HTTP chunk 1 is the whole page up to `</html>`. The wrapper `<div>` holds only the root's markup. The JSON props
  tag and the inline script follow it directly, at byte 11808 and byte 12176.
- HTTP chunk 2 is the later chunk of the component: the hidden `<div>` with C and the `$RC` script. Rails writes it
  after `</html>`.

The code that writes the two HTTP chunks:

`react_on_rails_pro/lib/react_on_rails_pro/concerns/stream.rb:282-286`

```ruby
      initial_chunk = render_stream_template_chunk(template:, render_options:)
      emit_rsc_stream_server_timing_header
      response.stream.write(initial_chunk)

      drain_streams_concurrently(parent_task)
```

- `render_stream_template_chunk` renders the view and the layout. Each `stream_react_component` call in the view
  returns the first chunk of its component.
- `response.stream.write(initial_chunk)` writes the finished page as one HTTP chunk.
- `drain_streams_concurrently` writes every later chunk of every component as it arrives from the Node renderer
  (`stream.rb:474-478`).

Only the first chunk gets the wrapper `<div>` and the two script tags:

`react_on_rails_pro/app/helpers/react_on_rails_pro_helper.rb:2050-2066`

```ruby
      if is_first_chunk
        is_first_chunk = false
        build_react_component_result_for_server_rendered_string(
          server_rendered_html: chunk_json_result["html"],
          component_specification_tag:,
          console_script: chunk_json_result["consoleReplayScript"],
          render_options:
        )
      else
        console_script = chunk_json_result["consoleReplayScript"]
        result_console_script = render_options.replay_console ? wrap_console_script_with_nonce(console_script) : ""
        # No need to prepend component_specification_tag or add rails context again
        # as they're already included in the first chunk
        compose_react_component_html_with_spec_and_console(
          "", chunk_json_result["html"], result_console_script
        )
      end
```

In this run both HTTP chunks arrived within 2 ms of each other. C waits only 40 ms on the server, and Rails needs
about that long to render the layout after it has the first chunk. The proxy sends C slowly in every timed case, so
this does not matter for the measurements.

### Two details that the reading in ticket 15 did not have

- **The Rails context tag comes before the wrapper `<div>`.** Ticket 15 listed the tags from the wrapper `<div>` on.
  Rails writes the Rails context tag in front of the first component of a page
  (`react_on_rails/lib/react_on_rails/helper.rb:800-814` and `:827-831`). Section 5 shows why its position matters.
- **No console replay script.** Ticket 15 listed a `<script id="consoleReplayLog">` after the inline script. Rails
  writes it only when the server render logged something. This page logs nothing on the server, so the tag is not
  there.

## 4. C finished at the first chunk: A waits for C [ran]

This is the page that the ticket asks about. Medians of 5 runs in Chromium, in milliseconds after the request.

| Case           | Client bundle ran (`ReactOnRails` defined) | Inline script ran | `hydrateRoot` called | A committed | Click on A changed A | C last byte sent | Runs where the click worked before C's last byte was sent | C committed | Runs with an error |
| -------------- | ------------------------------------------ | ----------------- | -------------------- | ----------- | -------------------- | ---------------- | --------------------------------------------------------- | ----------- | ------------------ |
| `fast`         | 251                                        | 189               | 283                  | 307         | 321                  | 119              | 0 of 5                                                    | 827         | 0 of 5             |
| `natural`      | 233                                        | 3934              | 3940                 | 4302        | 4328                 | 3933             | 0 of 5                                                    | 4303        | 0 of 5             |
| `bundle-first` | 221                                        | 4558              | 4576                 | 4937        | 4962                 | 4555             | 0 of 5                                                    | 4937        | 0 of 5             |
| `bundle-mid`   | 2031                                       | 3921              | 3938                 | 4298        | 4324                 | 3917             | 0 of 5                                                    | 4298        | 0 of 5             |
| `bundle-last`  | 4356                                       | 3923              | 4387                 | 4658        | 4673                 | 3919             | 0 of 5                                                    | 4658        | 0 of 5             |

"Runs with an error" counts hydration errors, console errors and page errors. There were none. Every run printed two
warnings of the test app that are not about hydration (a note about server-rendering code in the bundle, and a note
about an outdated JSX transform).

**In all four orders, A became interactive only after the last byte of C.** The click on A changed A 395 ms to
754 ms after C's last byte was sent. In no run did it work earlier.

### The case `natural`, as events in time order

```text
  109 ms  Rails has answered. The proxy sends the page up to the start of C at once.
  135 ms  The browser has parsed A and B. The user sees the buttons "A clicks=0" and "B clicks=0" and the
          text "loading C". A click on A does nothing yet.
  233 ms  The client bundle runs. The JSON props tag has not arrived, so the client bundle starts nothing.
          (91 of the 3400 rows of C have arrived.)
 3933 ms  The proxy sends the last byte of C.
 3934 ms  The browser parses the JSON props tag and runs the inline script.
 3940 ms  hydrateRoot is called.
 4302 ms  React commits A, B and C together.
 4328 ms  The mouse click on A changes A to "A clicks=1".
```

The record of run 1:

```text
=== natural   page /ppr_ticket16_pages   proxy options {"bundle":"natural"}   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              106   109   116   105   112     109
    page first byte sent        106   109   116   105   112     109
    C first byte sent           106   109   116   105   112     109
    C last byte sent           3924  3933  3934  3920  3935    3933
    page last byte sent        3924  3933  3935  3920  3935    3933
    last JS file sent           150   155   192   154   170     155
    ReactOnRails defined        227   233   234   224   239     233
    parsed A                    131   135   137   131   138     135
    parsed C-last              3926  3934  3936  3922  3937    3934
    parsed props-tag           3927  3934  3938  3924  3938    3934
    inline script              3927  3934  3938  3924  3938    3934
    componentLoaded called     3928  3935  3939  3925  3940    3935
    hydrateRoot                3934  3940  3953  3940  3956    3940
    commit A                   4278  4298  4316  4302  4309    4302
    commit B                   4279  4298  4316  4302  4309    4302
    click A                    4302  4322  4339  4325  4332    4325
    clicked A                  4304  4324  4342  4328  4335    4328
    visible C-last             3939  3947  3959  3950  3962    3950
    commit C                   4279  4298  4316  4303  4309    4303
    DCL                        3954  3964  3977  4066  4241    3977
    load                       3973  3982  3995  4068  4243    3995
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is object)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    --- run1: every browser mark
         131  parsed:context-tag
         131  parsed:wrapper
         131  parsed:A
         131  parsed:B
         163  parsed:C-first
         227  ReactOnRails defined (the client bundle is running) [readyState=loading A=1 B=1 C-rows=91 C-end=0 fallback-C=1 props-tag=0 ReactOnRails=object]
         265  console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
        3926  parsed:C-last
        3926  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
        3927  parsed:props-tag
        3927  parsed:inline-script (typeof ReactOnRails is object)
        3928  reactOnRailsComponentLoaded(ppr-ticket16-root) called [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 props-tag=1 ReactOnRails=object]
        3929  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        3934  hydrateRoot: React adds its event listeners to the container [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 props-tag=1 ReactOnRails=object]
        3937  $RV(ppr-ticket16-rootB:0) called
        3939  visible:C-first
        3939  visible:C-last
        3946  console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
        3954  DOMContentLoaded
        3954  parsed:after-component
        3955  message (log): TURBO: reactOnRailsPageLoaded [PRO]
        3955  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        3973  load
        4278  commit:A
        4279  commit:B
        4279  commit:C
        4281  commit:A
        4281  commit:B
        4286  commit:C
        4302  click event on #btn-A (isTrusted=true)
        4304  clicked:A (button text shows clicks=1)
    --- run1: the JavaScript files of the client bundle
         120 to 148  the browser asked for 11 files
         123 to 150  the proxy sent 11 files, 2575215 bytes
    --- run1: the page in the log of the proxy (consecutive entries of one kind are shown as one line)
         106  received from Rails                                          58518 bytes
         106  sent the page up to </head>                                   3920 bytes  (page bytes sent 3920)
         106  sent everything else of the page received so far              7869 bytes  (page bytes sent 11789)
         106  sent C                                                       10000 bytes  (page bytes sent 21789)
         106 to 107  received from Rails, 6 pieces                        340453 bytes
         107  rails ended the response
         206 to 3924  sent C, 38 pieces                                   375498 bytes  (page bytes sent 397287)
        3924  sent everything else of the page received so far              1684 bytes  (page bytes sent 398971)
        3924  ended the page response                                                   (page bytes sent 398971)
```

- `ReactOnRails defined … props-tag=0` at 227 ms: the client bundle is running, and the JSON props tag is not in the
  document.
- `parsed:inline-script (typeof ReactOnRails is object)` at 3927 ms: the inline script runs after C's last row.
- `hydrateRoot:` at 3934 ms, `$RV(…) called` at 3937 ms, `commit:A` at 4278 ms. `$RV` moves C into its place
  3 ms after `hydrateRoot`, before React's first render gets there. React then hydrates A, B and C in one render and
  commits them together. Ticket 15 measured the same behavior and traced it (section 4 of
  `selective-hydration-with-ppr.md`).
- The second `commit:` line of each part is the second run of the effect in StrictMode.

### What changes with the order of client bundle and HTML

| Case           | When the client bundle ran                 | What started hydration                           | A committed, after C's last byte |
| -------------- | ------------------------------------------ | ------------------------------------------------ | -------------------------------- |
| `bundle-first` | 221 ms, before `<body>` was parsed         | The inline script, at 4558 ms                    | 382 ms after                     |
| `natural`      | 233 ms, when 91 rows of C had arrived      | The inline script, at 3934 ms                    | 369 ms after                     |
| `bundle-mid`   | 2031 ms, when half of C had arrived        | The inline script, at 3921 ms                    | 381 ms after                     |
| `bundle-last`  | 4356 ms, 436 ms after the page's last byte | The client bundle itself, when it started to run | 739 ms after                     |

- In `bundle-first`, `natural` and `bundle-mid` the client bundle is ready long before C has arrived. It makes no
  difference: nothing can start hydration until the JSON props tag is parsed, and that tag is behind C.
- In `bundle-last` the inline script ran at 3923 ms and did nothing, because `ReactOnRails` did not exist yet
  (`typeof ReactOnRails is undefined` in 5 of 5 runs). The client bundle started hydration itself 31 ms after it
  began to run. Section 6 shows the code for both paths.

### The case `fast`: the same page without slowing

The proxy does not slow C in this case. This is the page as this machine serves it.

```text
    --- run1: every browser mark
         245  parsed:context-tag
         245  parsed:wrapper
         246  parsed:A
         246  parsed:B
         251  parsed:C-first
         304  parsed:C-last
         304  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
         304  parsed:props-tag
         304  parsed:inline-script (typeof ReactOnRails is undefined)
         304  parsed:after-component
         365  ReactOnRails defined (the client bundle is running) [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 props-tag=1 ReactOnRails=object]
         390  console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
         397  hydrateRoot: React adds its event listeners to the container [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 props-tag=1 ReactOnRails=object]
         398  DOMContentLoaded
         398  message (log): TURBO: reactOnRailsPageLoaded [PRO]
         399  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
         399  load
         409  console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
         423  commit:A
         423  commit:B
         424  commit:A
         424  commit:B
         434  click event on #btn-A (isTrusted=true)
         437  clicked:A (button text shows clicks=1)
         551  $RV(ppr-ticket16-rootB:0) called
         556  visible:C-first
         556  visible:C-last
         911  commit:C
         916  commit:C
```

- All of C arrived by 119 ms (median). The inline script ran at 189 ms and did nothing: the client bundle (2.5 MB in
  11 files, development build) was not running yet. This happened in 5 of 5 runs.
- The client bundle ran at 251 ms and started hydration itself. `hydrateRoot` was called at 283 ms.
- A and B were committed at 307 ms. C was committed at 827 ms.
- Here A and B did not wait for C, although C was in the first chunk. The reason is in React's `$RC` function,
  which is visible in the response in section 3: it moves a boundary into place 300 ms after the first animation
  frame of the page, or later. In this run that was at 551 ms (`$RV(…) called`). `hydrateRoot` ran at 397 ms, so
  C's boundary still held its fallback, and React hydrated A and B alone. In the slowed cases those 300 ms had long
  passed when C's last byte arrived. C was moved into place at once, and React hydrated all three parts in one
  render.

## 5. C in a later chunk: A does not wait for C, when the client bundle is there [ran]

This is the second variation of the page (`?c=late`). C is not in the first chunk. Rails writes C after `</html>`
(section 3). The JSON props tag and the inline script now sit in front of C. Medians of 5 runs in Chromium.

| Case                | Client bundle ran (`ReactOnRails` defined) | Inline script ran | `hydrateRoot` called | A committed | Click on A changed A | C last byte sent | Runs where the click worked before C's last byte was sent | C committed | Runs with an error |
| ------------------- | ------------------------------------------ | ----------------- | -------------------- | ----------- | -------------------- | ---------------- | --------------------------------------------------------- | ----------- | ------------------ |
| `late-natural`      | 245                                        | 156               | 272                  | 305         | 315                  | 3939             | 5 of 5                                                    | 4291        | 0 of 5             |
| `late-bundle-first` | 246                                        | 766               | 783                  | 835         | 845                  | 4582             | 5 of 5                                                    | 4940        | 0 of 5             |
| `late-bundle-mid`   | 2071                                       | 151               | 2079                 | 2135        | 2145                 | 3946             | 5 of 5                                                    | 4279        | 0 of 5             |
| `late-bundle-last`  | 4367                                       | 144               | 4401                 | 4660        | 4675                 | 3934             | 0 of 5                                                    | 4660        | 0 of 5             |

**In three of the four orders, the click on A worked more than 1.8 seconds before C's last byte**, in 5 of 5 runs
each. In the fourth order (`late-bundle-last`) the client bundle arrived after the whole page, and A waited for it.

| Case                | What started hydration                                                                                 | A committed |
| ------------------- | ------------------------------------------------------------------------------------------------------ | ----------- |
| `late-bundle-first` | The inline script, at 766 ms, right after the root's markup was parsed                                 | 835 ms      |
| `late-natural`      | The client bundle, when it started to run at 245 ms. The inline script ran at 156 ms and did nothing.  | 305 ms      |
| `late-bundle-mid`   | The client bundle, when it started to run at 2071 ms. The inline script ran at 151 ms and did nothing. | 2135 ms     |
| `late-bundle-last`  | The client bundle, when it started to run at 4367 ms, after C's last byte (3934 ms)                    | 4660 ms     |

### The case `late-natural`, as events in time order

```text
  116 ms  Rails has answered. The proxy sends the page up to the start of C at once. That now includes
          </html>, because C comes after it.
  148 ms  The browser has parsed A and B. The user sees "A clicks=0", "B clicks=0" and "loading C".
  156 ms  The browser parses the JSON props tag and runs the inline script. The client bundle is not running
          yet, so the inline script does nothing.
  245 ms  The client bundle runs. It finds the complete JSON props tag and starts hydration itself.
  272 ms  hydrateRoot is called.
  305 ms  React commits A and B. C's place still holds "loading C".
  315 ms  The mouse click on A changes A to "A clicks=1".
 3939 ms  The proxy sends the last byte of C.
 4291 ms  React commits C.
```

The record of run 1:

```text
=== late-natural   page /ppr_ticket16_pages?c=late   proxy options {"bundle":"natural"}   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              116   145   116   131   114     116
    page first byte sent        116   145   116   131   114     116
    C first byte sent           116   145   116   131   114     116
    C last byte sent           3935  3964  3931  3949  3939    3939
    page last byte sent        3935  3964  3932  3949  3939    3939
    last JS file sent           159   230   170   176   164     170
    ReactOnRails defined        238   267   245   257   238     245
    parsed A                    143   174   148   156   140     148
    parsed C-last              3937  3965  3934  3951  3941    3941
    parsed props-tag            170   175   148   156   140     156
    inline script               170   175   148   156   140     156
    hydrateRoot                 269   272   276   288   244     272
    commit A                    291   333   298   312   305     305
    commit B                    291   333   298   312   305     305
    click A                     298   339   305   318   312     312
    clicked A                   301   342   307   321   315     315
    visible C-last             3944  3967  3941  3958  3946    3946
    commit C                   4266  4293  4291  4308  4279    4291
    DCL                        3944  3969  3945  3962  3947    3947
    load                       3963  3988  3977  4002  3966    3977
    runs 1,2,3,4,5: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    --- run1: every browser mark
         142  parsed:context-tag
         142  parsed:wrapper
         143  parsed:A
         143  parsed:B
         170  parsed:props-tag
         170  parsed:inline-script (typeof ReactOnRails is undefined)
         171  parsed:C-first
         171  parsed:after-component
         238  ReactOnRails defined (the client bundle is running) [readyState=loading A=1 B=1 C-rows=91 C-end=0 fallback-C=1 props-tag=1 ReactOnRails=object]
         263  console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
         269  hydrateRoot: React adds its event listeners to the container [readyState=loading A=1 B=1 C-rows=91 C-end=0 fallback-C=1 props-tag=1 ReactOnRails=object]
         278  console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
         291  commit:A
         291  commit:B
         292  commit:A
         292  commit:B
         298  click event on #btn-A (isTrusted=true)
         301  clicked:A (button text shows clicks=1)
        3937  parsed:C-last
        3938  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
        3942  $RV(ppr-ticket16-rootB:0) called
        3944  visible:C-first
        3944  visible:C-last
        3944  DOMContentLoaded
        3945  message (log): TURBO: reactOnRailsPageLoaded [PRO]
        3945  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        3963  load
        4266  commit:C
        4270  commit:C
    --- run1: the JavaScript files of the client bundle
         131 to 156  the browser asked for 11 files
         133 to 159  the proxy sent 11 files, 2575215 bytes
    --- run1: the page in the log of the proxy (consecutive entries of one kind are shown as one line)
         116  received from Rails                                          12519 bytes
         116  sent the page up to </head>                                   3920 bytes  (page bytes sent 3920)
         116  sent everything else of the page received so far              8599 bytes  (page bytes sent 12519)
         116  received from Rails                                          51559 bytes
         116  sent everything else of the page received so far                38 bytes  (page bytes sent 12557)
         116  sent C                                                       10000 bytes  (page bytes sent 22557)
         117 to 117  received from Rails, 6 pieces                        334912 bytes
         117  rails ended the response
         217 to 3935  sent C, 38 pieces                                   375498 bytes  (page bytes sent 398055)
        3935  sent everything else of the page received so far               935 bytes  (page bytes sent 398990)
        3935  ended the page response                                                   (page bytes sent 398990)
```

### The case `late-bundle-first`: the client bundle runs before `<body>` is parsed

```text
    --- run1: every browser mark
         246  ReactOnRails defined (the client bundle is running) [readyState=loading A=0 B=0 C-rows=0 C-end=0 fallback-C=0 props-tag=0 ReactOnRails=object]
         246  message (debug): [React on Rails] railsContext not available at clientStartup — early Pro hydration skipped, falling back to page-load sweep.
         279  console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
         760  parsed:context-tag
         761  parsed:wrapper
         761  parsed:A
         761  parsed:B
         762  parsed:props-tag
         762  parsed:inline-script (typeof ReactOnRails is object)
         762  reactOnRailsComponentLoaded(ppr-ticket16-root) called [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 props-tag=1 ReactOnRails=object]
         762  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
         772  hydrateRoot: React adds its event listeners to the container [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 props-tag=1 ReactOnRails=object]
         806  console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
         815  parsed:C-first
         815  parsed:after-component
         819  commit:A
         820  commit:B
         821  commit:A
         821  commit:B
         828  click event on #btn-A (isTrusted=true)
         831  clicked:A (button text shows clicks=1)
        4577  parsed:C-last
        4578  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
        4578  $RV(ppr-ticket16-rootB:0) called
        4581  visible:C-first
        4581  visible:C-last
        4583  DOMContentLoaded
        4583  message (log): TURBO: reactOnRailsPageLoaded [PRO]
        4583  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        4601  load
        4905  commit:C
        4909  commit:C
```

- At 246 ms the client bundle runs. The document has no `<body>` content yet. The client bundle logs "railsContext
  not available at clientStartup — early Pro hydration skipped, falling back to page-load sweep".
- At 762 ms the inline script runs and calls `reactOnRailsComponentLoaded`. Hydration starts there, not at the
  page-load sweep. A is committed 57 ms later.
- The page-load sweep runs at `DOMContentLoaded`, after C's last byte. It finds the component already hydrated.

## 6. What starts hydration, in the code and in the runs [source] [ran]

Three places in the client can start hydration of a streamed component. All three end in the same function,
`renderOrHydrateComponent`.

### Place 1: the inline script after the component

Rails writes it:

`react_on_rails/lib/react_on_rails/pro_helper.rb:33-36`

```ruby
                   immediate_script = content_tag(:script, %(
          typeof ReactOnRails === 'object' && ReactOnRails.reactOnRailsComponentLoaded('#{escaped_dom_id}');
        ).html_safe, script_options)
                   "#{component_specification_tag}\n#{immediate_script}"
```

The browser runs it when it reaches it:

`packages/react-on-rails-pro/src/capabilities/proLifecycle.ts:38-40`

```ts
    reactOnRailsComponentLoaded(domId: string): Promise<void> {
      return renderOrHydrateComponent(domId);
    },
```

- `typeof ReactOnRails === 'object' && …`: when the client bundle has not run, `ReactOnRails` does not exist and the
  script does nothing. Nothing remembers that it ran.
- `component_specification_tag` is the JSON props tag. Line 36 puts the inline script right after it.

### Place 2: the start-up of the client bundle

`packages/react-on-rails-pro/src/proClientStartup.ts:74-90`

```ts
const railsContext = getRailsContext();
if (railsContext === null) {
  // Context element not yet in DOM — expected in streaming scenarios.
  // Early Pro hydration skipped; the page-loaded sweep will recover all components.
  // ...
} else if (railsContext.rorPro) {
  // Streaming pages can trigger these incrementally as markup arrives. The later
  // page-loaded sweep is safe because ClientSideRenderer memoizes by DOM/store id.
  void renderOrHydrateCompleteComponents();
  void hydrateCompleteStores();
}

onPageLoaded(reactOnRailsPageLoaded);
```

`packages/react-on-rails-pro/src/ClientSideRenderer.ts:608-621`

```ts
async function forAllCompleteElementsAsync(
  selector: string,
  callback: (el: Element) => Promise<void>,
): Promise<void> {
  const els = document.querySelectorAll(selector);
  const completeEls = Array.from(els).filter((el) => el.nextSibling !== null);
  await Promise.all(completeEls.map(callback));
}
// ...
export const renderOrHydrateCompleteComponents = () =>
  forAllCompleteElementsAsync('.js-react-on-rails-component', renderOrHydrateComponent);
```

- `getRailsContext()` reads the Rails context tag (`packages/react-on-rails/src/context.ts:19`). It returns `null`
  when the browser has not parsed that tag yet. Then the client bundle starts nothing at start-up.
- `.js-react-on-rails-component` selects the JSON props tags that are in the document at that moment.
- `el.nextSibling !== null` keeps only the tags that have something after them. That means the browser has parsed
  the tag to its end.
- This code runs once, when the client bundle starts. It does not run again when more HTML arrives.

### Place 3: the page-load sweep

`packages/react-on-rails-pro/src/capabilities/proLifecycle.ts:24-27`

```ts
export async function reactOnRailsPageLoaded(): Promise<void> {
  debugTurbolinks('reactOnRailsPageLoaded [PRO]');
  await Promise.all([hydrateAllStores(), renderOrHydrateAllComponents()]);
}
```

- `onPageLoaded` calls it at `DOMContentLoaded`, or when the document becomes `complete` if `DOMContentLoaded` has
  already passed (`packages/react-on-rails/src/pageLifecycle.ts:82-97`). The whole HTML has arrived by then.
- It handles every JSON props tag in the document.

### What the three places share

`renderOrHydrateComponent` (`ClientSideRenderer.ts:561`) keeps one renderer per DOM id in the map `renderedRoots`
(line 559). A second call for the same component starts nothing new. The renderer reads the props from the JSON
props tag, waits until the component is registered and its stylesheets are loaded (`:331-334`), and calls
`hydrateRoot` on the wrapper `<div>` with `identifierPrefix` taken from the tag's attribute
`data-ssr-identifier-prefix` (`:228`, `:404-408`).

All three places need the JSON props tag: place 1 sits behind it in the HTML, and places 2 and 3 look for it. They
also need the client bundle to be running. So hydration of a streamed component starts at the later of two moments:

- the browser has parsed the JSON props tag (and the inline script after it), and
- the client bundle is running.

### The nine cases against that rule [ran]

Medians in Chromium, milliseconds after the request.

| Case                | JSON props tag parsed, inline script ran | Client bundle ran | The later of the two | `hydrateRoot` called | Place that started hydration |
| ------------------- | ---------------------------------------- | ----------------- | -------------------- | -------------------- | ---------------------------- |
| `fast`              | 189                                      | 251               | 251                  | 283                  | 2                            |
| `natural`           | 3934                                     | 233               | 3934                 | 3940                 | 1                            |
| `bundle-first`      | 4558                                     | 221               | 4558                 | 4576                 | 1                            |
| `bundle-mid`        | 3921                                     | 2031              | 3921                 | 3938                 | 1                            |
| `bundle-last`       | 3923                                     | 4356              | 4356                 | 4387                 | 2                            |
| `late-natural`      | 156                                      | 245               | 245                  | 272                  | 2                            |
| `late-bundle-first` | 766                                      | 246               | 766                  | 783                  | 1                            |
| `late-bundle-mid`   | 151                                      | 2071              | 2071                 | 2079                 | 2                            |
| `late-bundle-last`  | 144                                      | 4367              | 4367                 | 4401                 | 2                            |

- `hydrateRoot` was called 6 to 34 ms after the later of the two moments, in every case.
- The place is read from the marks of each run by `places.js`: place 1 when the mark
  `reactOnRailsComponentLoaded(…) called` comes before `hydrateRoot:`, place 3 when the message
  `TURBO: reactOnRailsPageLoaded [PRO]` comes before it, place 2 otherwise.

  ```text
  $ node places.js results-chromium
  bundle-first         place per run: 1 1 1 1 1
  bundle-last          place per run: 2 2 2 2 2
  bundle-mid           place per run: 1 1 1 1 1
  fast                 place per run: 2 2 2 2 2
  late-bundle-first    place per run: 1 1 1 1 1
  late-bundle-last     place per run: 2 2 2 2 2
  late-bundle-mid      place per run: 2 2 2 2 2
  late-natural         place per run: 2 2 2 2 2
  natural              place per run: 1 1 1 1 1
  ```

- Place 3 started hydration in no run. It ran in every run and found the component already handled.
- In `bundle-first` and `late-bundle-first` the client bundle ran before the Rails context tag was parsed. Place 2
  logged "railsContext not available at clientStartup" and started nothing. Place 1 started hydration later.

The position of the JSON props tag is what differs between the two page variations. In the first variation it is
behind the 385 kB of C. In the second variation it is in front of them.

## 7. The same cases in Firefox and WebKit [ran]

The same driver ran all nine cases in Firefox 146.0.1 and WebKit 26.0 (the builds that Playwright 1.58.2 installs),
5 runs each. Medians in milliseconds after the request.

### Firefox

| Case                | Client bundle ran (`ReactOnRails` defined) | Inline script ran | `hydrateRoot` called | A committed | Click on A changed A | C last byte sent | Runs where the click worked before C's last byte was sent | C committed | Runs with an error |
| ------------------- | ------------------------------------------ | ----------------- | -------------------- | ----------- | -------------------- | ---------------- | --------------------------------------------------------- | ----------- | ------------------ |
| `fast`              | 408                                        | 244               | 412                  | 598         | 634                  | 113              | 0 of 5                                                    | 609         | 0 of 5             |
| `natural`           | 276                                        | 3923              | 3930                 | 3961        | 4225                 | 3919             | 0 of 5                                                    | 4280        | 0 of 5             |
| `bundle-first`      | 250                                        | 4590              | 4593                 | 4608        | 4849                 | 4589             | 0 of 5                                                    | 4982        | 0 of 5             |
| `bundle-mid`        | 2021                                       | 3920              | 3928                 | 3960        | 4198                 | 3917             | 0 of 5                                                    | 4302        | 0 of 5             |
| `bundle-last`       | 4343                                       | 3922              | 4347                 | 4523        | 4561                 | 3917             | 0 of 5                                                    | 4524        | 0 of 5             |
| `late-natural`      | 302                                        | 209               | 306                  | 315         | 352                  | 3951             | 5 of 5                                                    | 4253        | 0 of 5             |
| `late-bundle-first` | 266                                        | 526               | 530                  | 585         | 615                  | 4337             | 5 of 5                                                    | 4653        | 0 of 5             |
| `late-bundle-mid`   | 2044                                       | 201               | 2048                 | 2057        | 2088                 | 3936             | 5 of 5                                                    | 4249        | 0 of 5             |
| `late-bundle-last`  | 4349                                       | 187               | 4353                 | 4522        | 4555                 | 3931             | 0 of 5                                                    | 4522        | 0 of 5             |

```text
$ node places.js results-firefox
bundle-first         place per run: 1 1 1 1 1
bundle-last          place per run: 2 2 2 2 2
bundle-mid           place per run: 1 1 1 1 1
fast                 place per run: 2 2 2 2 2
late-bundle-first    place per run: 1 1 1 1 1
late-bundle-last     place per run: 2 2 2 2 2
late-bundle-mid      place per run: 2 2 2 2 2
late-natural         place per run: 2 2 2 2 2
natural              place per run: 1 1 1 1 1
```

- The answer is the same as in Chromium. With C in the first chunk, the click on A never worked before C's last
  byte. With C in a later chunk, it worked before C's last byte in the same three cases.
- The place that started hydration is the same as in Chromium in every run.
- One difference: in 13 of the 15 runs of `natural`, `bundle-first` and `bundle-mid`, Firefox committed A and B
  alone, 15 to 32 ms after `hydrateRoot` (medians). Chromium committed A, B and C together, about 360 ms after
  `hydrateRoot`, in all 15 runs. The Firefox record of `natural` shows the order of two events: `commit:A`
  (3961 ms) comes before `$RV(…) called` (3962 ms). In Chromium `$RV` comes first. `$RV` is the function that
  moves C into its place. When React renders before `$RV` has run, C's boundary still holds its fallback and React
  hydrates A and B alone. Both events are queued when the inline scripts run. Which rule of each browser decides
  their order was not determined.
- A is still committed after C's last byte in these cases (42 ms after it in `natural`), because `hydrateRoot` is
  called after C's last byte.
- In the same three cases the click event reached the page 234 to 261 ms after A's commit (medians). In Chromium
  it was 22 to 23 ms. The driver needs two round trips to the page before it sends the click, and in that time the
  page was moving C into place and React was hydrating C. The two were not separated. The click changed A before
  React committed C (4225 ms against 4280 ms in `natural`).

### WebKit

| Case                | Client bundle ran (`ReactOnRails` defined) | Inline script ran | `hydrateRoot` called | A committed | Click on A changed A | C last byte sent | Runs where the click worked before C's last byte was sent | C committed | Runs with an error |
| ------------------- | ------------------------------------------ | ----------------- | -------------------- | ----------- | -------------------- | ---------------- | --------------------------------------------------------- | ----------- | ------------------ |
| `fast`              | 684                                        | 317               | 694                  | 878         | 895                  | 125              | 0 of 5                                                    | 878         | 0 of 5             |
| `natural`           | 356                                        | 3961              | 3978                 | 4489        | 4505                 | 3957             | 0 of 5                                                    | 4489        | 0 of 5             |
| `bundle-first`      | 4384                                       | 4298              | 4404                 | 4906        | 4923                 | 4295             | 0 of 5                                                    | 4906        | 0 of 5             |
| `bundle-mid`        | 2062                                       | 3959              | 3980                 | 4483        | 4499                 | 3957             | 0 of 5                                                    | 4483        | 0 of 5             |
| `bundle-last`       | 4404                                       | 3945              | 4412                 | 4577        | 4594                 | 3942             | 0 of 5                                                    | 4578        | 0 of 5             |
| `late-natural`      | 354                                        | 288               | 375                  | 419         | 430                  | 3954             | 5 of 5                                                    | 4430        | 0 of 5             |
| `late-bundle-first` | 4368                                       | 481               | 4383                 | 4890        | 4906                 | 4288             | 0 of 5                                                    | 4890        | 0 of 5             |
| `late-bundle-mid`   | 2059                                       | 262               | 2081                 | 2111        | 2124                 | 3954             | 5 of 5                                                    | 4446        | 0 of 5             |
| `late-bundle-last`  | 4425                                       | 267               | 4448                 | 4583        | 4602                 | 3955             | 0 of 5                                                    | 4584        | 0 of 5             |

```text
$ node places.js results-webkit
bundle-first         place per run: 2 2 2 2 2
bundle-last          place per run: 2 2 2 2 2
bundle-mid           place per run: 1 1 1 1 1
fast                 place per run: 2 2 2 2 2
late-bundle-first    place per run: 2 2 2 2 2
late-bundle-last     place per run: 2 2 2 2 2
late-bundle-mid      place per run: 2 2 2 2 2
late-natural         place per run: 2 2 2 2 2
natural              place per run: 1 1 1 1 1
```

- In seven of the nine cases the answer is the same as in Chromium.
- **The two `…bundle-first` cases differ.** The proxy sent all 11 JavaScript files by 172 ms, while only `<head>`
  had arrived. In Chromium and Firefox the client bundle then ran at once (221 ms and 250 ms in `bundle-first`).
  In WebKit it ran at 4384 ms, 85 ms after `DOMContentLoaded`, in 5 of 5 runs. The inline script had run before
  it and had done nothing.
- The effect in `late-bundle-first`: A was committed at 4890 ms, after C's last byte (4288 ms), in 5 of 5 runs.
  Chromium committed A at 835 ms and Firefox at 585 ms in the same case.

The record of run 1 of `late-bundle-first` in WebKit:

```text
    --- run1: every browser mark
         488  parsed:context-tag
         488  parsed:wrapper
         488  parsed:A
         488  parsed:B
         489  parsed:props-tag
         489  parsed:inline-script (typeof ReactOnRails is undefined)
         492  parsed:C-first
         492  parsed:after-component
        4302  parsed:C-last
        4303  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
        4304  DOMContentLoaded
        4309  $RV(ppr-ticket16-rootB:0) called
        4320  visible:C-first
        4320  visible:C-last
        4368  ReactOnRails defined (the client bundle is running) [readyState=interactive A=1 B=1 C-rows=3400 C-end=1 fallback-C=0 props-tag=1 ReactOnRails=object]
        4376  hydrateRoot: React adds its event listeners to the container [readyState=interactive A=1 B=1 C-rows=3400 C-end=1 fallback-C=0 props-tag=1 ReactOnRails=object]
        4773  message (log): TURBO: reactOnRailsPageLoaded [PRO]
        4774  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        4774  load
        4890  commit:A
        4890  commit:B
        4890  commit:C
        4893  commit:A
        4893  commit:B
        4896  commit:C
        4903  click event on #btn-A (isTrusted=true)
        4906  clicked:A (button text shows clicks=1)
    --- run1: the JavaScript files of the client bundle
         159 to 176  the browser asked for 11 files
         163 to 180  the proxy sent 11 files, 2575215 bytes
    --- run1: the page in the log of the proxy (consecutive entries of one kind are shown as one line)
         145  received from Rails                                          12522 bytes
         145  sent the page up to </head>                                   3920 bytes  (page bytes sent 3920)
         145 to 145  received from Rails, 7 pieces                        386471 bytes
         145  rails ended the response
         481  page released after the JavaScript files
         482  sent everything else of the page received so far              8640 bytes  (page bytes sent 12560)
         482 to 4299  sent C, 39 pieces                                   385498 bytes  (page bytes sent 398058)
        4299  sent everything else of the page received so far               935 bytes  (page bytes sent 398993)
        4299  ended the page response                                                   (page bytes sent 398993)
```

#### When WebKit runs the client bundle: two probes [ran]

> **First paint**: the first time the browser draws content of the page. The probes read it from the browser's
> `first-contentful-paint` entry.

`probe-paint.js` loads the page once per line and records four moments: the browser has loaded the last of the 11
JavaScript files, the first paint, the first of the 11 files runs, and the client bundle runs (`ReactOnRails` is
defined). The cases `first-wait-30`, `first-wait-100` and `first-wait-200` are `bundle-first` with a shorter wait
between the last JavaScript file and the release of `<body>`.

```text
$ BROWSER=webkit node probe-paint.js natural late-natural first-wait-30 first-wait-100 first-wait-200 bundle-first late-bundle-first bundle-mid
playwright 1.58.2, webkit 26.0 (headless)
times in ms after the proxy received the page request
case                       body sent    last JS sent  last JS loaded last CDN script     first frame     first paint    first JS ran      bundle ran             DCL
natural                          141             175        176 (11)         167 (4)             301             301        305 (11)             364            3971
late-natural                     147             177        182 (11)         177 (4)             328             329        333 (11)             385            3973
first-wait-30                    211             180        179 (11)         137 (4)             346             346       4044 (11)            4089            4038
first-wait-100                   285             178        178 (11)         131 (4)             421             421       4113 (11)            4158            4107
first-wait-200                   554             154        156 (11)         143 (4)             664             664       4399 (11)            4466            4380
bundle-first                     486             184        184 (11)         167 (4)             620             621       4319 (11)            4376            4313
late-bundle-first                481             180        183 (11)         163 (4)             591             591       4317 (11)            4376            4300
bundle-mid                       127            1986       1988 (11)         140 (4)             251             251       1963 (11)            2039            3978
```

Three groups:

- **The files had loaded before the first byte of `<body>` was sent** (`first-wait-…`, `…bundle-first`; 32 ms to
  398 ms before). The first paint came 110 to 136 ms after `<body>` started. The files did not run then. The first
  file ran 6 to 19 ms after `DOMContentLoaded`, about 3.7 seconds after the first paint.
- **The files had loaded after the first byte of `<body>` and before the first paint** (`natural`,
  `late-natural`). The files waited for the first paint. The first file ran 4 ms after it.
- **The files loaded after the first paint** (`bundle-mid`). They ran at once.

`probe-cache.js` loads the page twice in one browser context. On the second visit the 11 JavaScript files come
from the browser's cache (the test app serves them with `cache-control: public, max-age=3600`). The column
"JS requests" counts the requests for these files that reached the proxy.

```text
$ BROWSER=webkit node probe-cache.js natural late-natural      (run twice)
playwright 1.58.2, webkit 26.0 (headless)
times in ms after the proxy received the page request
case          visit     JS requests     body sent   C last byte   first paint  first JS ran    bundle ran   A committed           DCL
natural       1                  11           135          3955           284      289 (11)           334          4451          3968
natural       2                   0           112          3929           139      143 (11)           149          4415          3939
late-natural  1                  11           134          3955           261      281 (11)           327           391          3957
late-natural  2                   0           123          3950           152      156 (11)           163           180          3954
natural       1                  11           113          3940           260      265 (11)           308          4438          3953
natural       2                   0           110          3938           138      142 (11)           147          4385          3944
late-natural  1                  11           125          3950           254      274 (11)           333           384          3955
late-natural  2                   0           141          3968           167      171 (11)           178           194          3968
```

- On the second visit no request for a JavaScript file reached the proxy. All 11 files came from the cache.
- The first file ran 4 ms after the first paint in all four second visits. The client bundle ran at 147 to
  178 ms.
- With C in a later chunk (`late-natural`), A was committed at 180 ms and 194 ms on the second visit. C's last
  byte was sent at 3950 ms and 3968 ms.
- So a client bundle from the cache was **not** held until the end of the page. It was held until the first paint.

What the two probes show together: in this WebKit build, the client bundle ran only after the whole page was
parsed in one condition, which is that its files had loaded before the first byte of `<body>` arrived. On `main`
Rails sends `<head>` and the start of `<body>` in one HTTP chunk (section 3). In these runs only the proxy produced
that condition, by holding the page after `</head>`.

#### The rule in WebKit's source [source: WebKit]

Read in WebKit's public source, `github.com/WebKit/WebKit`, branch `main` at commit `8131469d2c3e` (2026-12-07).
The revision of the WebKit build that Playwright installs was not identified.

`Source/WebCore/dom/Document.cpp:8328-8334`

```cpp
bool Document::shouldDeferAsynchronousScriptsUntilParsingFinishes() const
{
    if (quirks().shouldBypassAsyncScriptDeferring())
        return false;

    return parsing() && !(view() && view()->hasEverPainted());
}
```

`Source/WebCore/dom/ScriptRunner.cpp:104-108` and `:122-138`

```cpp
void ScriptRunner::documentFinishedParsing()
{
    if (!m_scriptsToExecuteSoon.isEmpty() && !m_timer.isActive())
        resume();
}
// ...
void ScriptRunner::timerFired()
{
    Ref document = m_document.get();

    Vector<Ref<PendingScript>> scripts;

    if (document->shouldDeferAsynchronousScriptsUntilParsingFinishes()) {
        // Scripts not added by the parser are executed asynchronously and yet do not have the 'async' attribute set.
        // We only want to delay scripts that were explicitly marked as 'async' by the developer.
        m_scriptsToExecuteSoon.removeAllMatching([&](auto& pendingScript) {
            if (pendingScript->element().hasAsyncAttribute())
                return false;
            scripts.append(WTF::move(pendingScript));
            return true;
        });
    } else
        scripts.swap(m_scriptsToExecuteSoon);
```

- `timerFired` runs shortly after a script has finished loading (`notifyFinished` starts the timer, line 119).
- `parsing() && !(… hasEverPainted())`: the document is still being parsed, and nothing has been painted yet.
- While that is true, a script with the `async` attribute stays in the list `m_scriptsToExecuteSoon`. It is not
  run.
- `timerFired` looks at the list again when another script finishes loading, and when the document has finished
  parsing (`documentFinishedParsing`, called from `Document::finishedParsing`, `Document.cpp:8690-8691`).

This rule explains the first and the third group of the probe:

- The files loaded before anything was painted, so they stayed in the list. No other script finished loading
  later. They ran when the document had finished parsing. On a streamed page that is after the last chunk.
- Files that load after the first paint are not held.

The rule does not explain the second group. There the files ran 4 ms after the first paint, and no other script
finished loading at that time. No code that runs the list at the first paint was found: the function that records a
paint (`LocalFrameView::didPaintContents`, `Source/WebCore/page/LocalFrameView.cpp:6148-6166`) does not call the
script runner, and `Document::createParserYieldToken`, whose end also restarts the timer, is used only by an API
for macOS and iOS (`Source/WebKit/WebProcess/InjectedBundle/API/Cocoa/WKDOMDocument.mm`). What runs the held files
right after the first paint was not determined.

## 8. Differences from the Node.js test server of ticket 15, with causes

The Node.js test server of ticket 15 had two cases that put the script after the closing `</div>`, as Rails does:
`L1-V1-stream-afterdiv` (C in the first chunk) and `L1-V2-stream-afterdiv` (C in a later chunk). Both used
`renderToPipeableStream`, Chromium and the development build. Medians in milliseconds after the request.

| Moment                            | Node.js test server, `L1-V1-stream-afterdiv` | Rails, `natural` | Node.js test server, `L1-V2-stream-afterdiv` | Rails, `late-natural` |
| --------------------------------- | -------------------------------------------- | ---------------- | -------------------------------------------- | --------------------- |
| First byte of the page sent       | 66                                           | 109              | 1                                            | 116                   |
| C last byte sent                  | 3878                                         | 3933             | 4004                                         | 3939                  |
| `hydrateRoot` called              | 3880                                         | 3940             | 117                                          | 272                   |
| A committed                       | 4189                                         | 4302             | 143                                          | 305                   |
| Click on A changed A              | 4263                                         | 4328             | 206                                          | 315                   |
| Click worked before C's last byte | 0 of 5 runs                                  | 0 of 5 runs      | 5 of 5 runs                                  | 5 of 5 runs           |

**The outcome is the same.** With C in the first chunk, A waits for C's last byte. With C in a later chunk, A is
interactive while C is still arriving. The reading of the code in ticket 15 was right.

The differences, each with its cause:

1. **Rails writes its first byte about 110 ms after the request, in both variations.** The Node.js test server
   wrote the page's `<head>` after 1 ms when C came in a later chunk. Cause [ran] [source]: Rails renders the view
   and the layout and waits for the first chunk from the Node renderer before it writes the first byte
   (`stream.rb:282-284`, section 3). The `<head>` is not sent earlier, so the browser cannot start to download the
   client bundle earlier.
2. **`hydrateRoot` is called 6 ms after the inline script runs, not at once.** In the Node.js test server the script
   called `hydrateRoot` directly. Cause [source]: `renderOrHydrateComponent` waits for the component to be
   registered and for its stylesheets before it calls `hydrateRoot` (`ClientSideRenderer.ts:331-339`). These waits
   end in the same task when everything is there.
3. **A is committed 362 ms after `hydrateRoot`, not 309 ms.** (4302 − 3940 against 4189 − 3880.) Two things differ
   and were not separated: the test app wraps the component in `<React.StrictMode>`, and the page of the test app
   is larger (a sidebar with a menu, more CSS). See "Not determined".
4. **The inline script can run before the client bundle and then does nothing.** In the Node.js test server the
   client bundle was one blocking `<script src>` in `<head>`, so it had always run before `<body>` was parsed. In
   the test app the client bundle is 11 `async` files. In `fast`, `late-natural`, `late-bundle-mid` and both
   `…-bundle-last` cases the inline script ran first and did nothing. The client bundle then started hydration
   itself (place 2 in section 6). This is why `hydrateRoot` is at 272 ms in `late-natural` and at 117 ms in
   `L1-V2-stream-afterdiv`: the client bundle started to run at 245 ms.
5. **The client bundle looks for the Rails context tag at start-up.** The Node.js test server had no such tag. When
   the client bundle runs before `<body>` is parsed, place 2 starts nothing (cases `bundle-first` and
   `late-bundle-first`). Place 1 then starts hydration. No effect on the times was measured: A was committed 69 ms
   after the JSON props tag was parsed in `late-bundle-first` (835 − 766).
6. **Every `commit:` mark appears twice.** Cause: `<React.StrictMode>` in the development build of the test app
   (section 2).
7. **The ids of React's elements carry the DOM id.** Rails wrote `ppr-ticket16-rootB:0` and `ppr-ticket16-rootS:0`.
   The Node.js test server wrote ids without a prefix, for example `B:1` and `S:1`. Cause [source]: React on Rails
   Pro passes the DOM id of the component as `identifierPrefix`
   (`packages/react-on-rails-pro/src/streamServerRenderedReactComponent.ts:286`), and the client passes the same
   value to `hydrateRoot` (`ClientSideRenderer.ts:404-408`).
8. **The page has no part D.** The page of ticket 15 had a fourth part that always came in a later chunk. This page
   has three parts. With C finished, the whole component is one chunk, and Rails sends the whole page as one HTTP
   chunk.

## Not determined

- **Safari.** The WebKit runs used the WebKit build that Playwright installs for Linux. Safari was not run. A
  run of the cases `bundle-first` and `late-bundle-first` in Safari on macOS or iOS would show whether Safari
  holds the client bundle in the same way.
- **What makes this WebKit build run held `async` files right after the first paint in one condition and only
  after parsing in the other** (section 7). The code read at `main` explains the hold. It does not show a step
  that runs the files at the first paint. A debug build of WebKit with a breakpoint in `ScriptRunner::timerFired`
  would show the caller.
- **Which real pages put WebKit into the "held until the page is parsed" condition.** The runs produced it with
  the proxy, by holding the page after `</head>` until the JavaScript files had loaded. The second visit with a
  cached client bundle did not produce it. A response that sends `<head>` earlier than `<body>` was not tested
  without the proxy, because Rails on `main` does not send one.
- **Why Firefox runs React's first render before `$RV` and Chromium after it** (section 7). Both are queued tasks.
  A trace of the task order in each browser would show it.

- **Which part of the time between `hydrateRoot` and the commit comes from StrictMode.** On this page React needed
  362 ms from `hydrateRoot` to the commit of A, B and C in Chromium. The Node.js test server needed 309 ms. The test
  app wraps the component in `<React.StrictMode>`, and its page is larger. The two were not separated. A build of
  the test app without the StrictMode wrapper would separate them.
- **A production build of the test app.** Every run used `RAILS_ENV=test` with React's development build and
  bundles that are not minified (2.5 MB of JavaScript in 11 files). A production build is smaller, runs faster, and
  has no StrictMode wrapper. The order rule in section 6 does not depend on the build. The times do. Running the
  same cases against `RAILS_ENV=production` with `pnpm run build:client` and `pnpm run build:server` would give the
  times. Ticket 17 measures the effect of React's production build on the Node.js test server.
- **A connection that is slow as a whole.** The proxy slows only the bytes of C, at a fixed rate. On a real slow
  connection the `<head>`, the 11 JavaScript files and the HTML share the bandwidth, and the browser decides how.
  The four orders in section 4 cover the possible orders of "client bundle ran" and "JSON props tag parsed". They
  do not say which order a given connection produces. Throttling the whole connection, for example with the network
  throttling of the Chrome DevTools Protocol, would show that.
- **Compression and a proxy that buffers.** The proxy asked Rails for an uncompressed body and passed every write
  on at once. A compressing or buffering server in front of Rails can change which bytes reach the browser
  together. Not run.
- **Pages with more than one streamed component, with Redux stores, or with React Server Components.** The test
  page has one client component and no store. `proClientStartup` also calls `hydrateCompleteStores()`, and
  `renderOrHydrateComponent` waits for store dependencies. Not run.
- **The loading strategy `defer`.** The test app loads its packs with `async`. `defer` is the default without Pro
  (`react_on_rails/lib/react_on_rails/configuration.rb:181`). A `defer` script runs only after the whole HTML has
  been parsed, so the client bundle would always run after the last byte, as in `bundle-last`. Read in the code,
  not run.
- **A navigation with Turbo or Turbolinks.** Every run was a full page load. Not run.

## Appendix: the output of every case

### Chromium, every case, with the full record of run 1

```text
$ node run.js report . full
=== fast   page /ppr_ticket16_pages   proxy options {"bundle":"natural","delay":0}   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              203   132   112   117   116     117
    page first byte sent        203   132   112   117   116     117
    C first byte sent           203   132   112   117   116     117
    C last byte sent            207   133   114   118   119     119
    page last byte sent         207   133   114   118   119     119
    last JS file sent           257   185   156   169   170     170
    ReactOnRails defined        365   279   247   251   249     251
    parsed A                    246   164   140   143   144     144
    parsed C-last               304   217   182   189   186     189
    parsed props-tag            304   217   182   189   187     189
    inline script               304   217   182   189   187     189
    hydrateRoot                 397   311   278   283   281     283
    commit A                    423   338   304   307   307     307
    commit B                    423   338   304   308   307     308
    click A                     434   346   312   318   317     318
    clicked A                   437   349   315   321   320     321
    visible C-last              556   480   452   473   455     473
    commit C                    911   827   799   834   802     827
    DCL                         398   312   281   192   283     283
    load                        399   314   282   302   285     302
    runs 1,2,3,4,5: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    --- run1: every browser mark
         245  parsed:context-tag
         245  parsed:wrapper
         246  parsed:A
         246  parsed:B
         251  parsed:C-first
         304  parsed:C-last
         304  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
         304  parsed:props-tag
         304  parsed:inline-script (typeof ReactOnRails is undefined)
         304  parsed:after-component
         365  ReactOnRails defined (the client bundle is running) [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 props-tag=1 ReactOnRails=object]
         390  console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
         397  hydrateRoot: React adds its event listeners to the container [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 props-tag=1 ReactOnRails=object]
         398  DOMContentLoaded
         398  message (log): TURBO: reactOnRailsPageLoaded [PRO]
         399  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
         399  load
         409  console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
         423  commit:A
         423  commit:B
         424  commit:A
         424  commit:B
         434  click event on #btn-A (isTrusted=true)
         437  clicked:A (button text shows clicks=1)
         551  $RV(ppr-ticket16-rootB:0) called
         556  visible:C-first
         556  visible:C-last
         911  commit:C
         916  commit:C
    --- run1: the JavaScript files of the client bundle
         222 to 254  the browser asked for 11 files
         228 to 257  the proxy sent 11 files, 2575215 bytes
    --- run1: the page in the log of the proxy (consecutive entries of one kind are shown as one line)
         203  received from Rails                                          64086 bytes
         203  sent the page up to </head>                                   3920 bytes  (page bytes sent 3920)
         203  sent everything else of the page received so far              7869 bytes  (page bytes sent 11789)
         203 to 203  sent C, 6 pieces                                      52297 bytes  (page bytes sent 64086)
         204  received from Rails                                          65536 bytes
         204 to 204  sent C, 7 pieces                                      65536 bytes  (page bytes sent 129622)
         204  received from Rails                                          65536 bytes
         204 to 204  sent C, 7 pieces                                      65536 bytes  (page bytes sent 195158)
         204  received from Rails                                          65536 bytes
         205 to 205  sent C, 7 pieces                                      65536 bytes  (page bytes sent 260694)
         205  received from Rails                                          65536 bytes
         206 to 206  sent C, 7 pieces                                      65536 bytes  (page bytes sent 326230)
         207  received from Rails                                          65536 bytes
         207 to 207  sent C, 7 pieces                                      65536 bytes  (page bytes sent 391766)
         207  received from Rails                                           7205 bytes
         207  sent C                                                        5521 bytes  (page bytes sent 397287)
         207  sent everything else of the page received so far              1684 bytes  (page bytes sent 398971)
         207  rails ended the response
         207  ended the page response                                                   (page bytes sent 398971)

=== natural   page /ppr_ticket16_pages   proxy options {"bundle":"natural"}   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              106   109   116   105   112     109
    page first byte sent        106   109   116   105   112     109
    C first byte sent           106   109   116   105   112     109
    C last byte sent           3924  3933  3934  3920  3935    3933
    page last byte sent        3924  3933  3935  3920  3935    3933
    last JS file sent           150   155   192   154   170     155
    ReactOnRails defined        227   233   234   224   239     233
    parsed A                    131   135   137   131   138     135
    parsed C-last              3926  3934  3936  3922  3937    3934
    parsed props-tag           3927  3934  3938  3924  3938    3934
    inline script              3927  3934  3938  3924  3938    3934
    componentLoaded called     3928  3935  3939  3925  3940    3935
    hydrateRoot                3934  3940  3953  3940  3956    3940
    commit A                   4278  4298  4316  4302  4309    4302
    commit B                   4279  4298  4316  4302  4309    4302
    click A                    4302  4322  4339  4325  4332    4325
    clicked A                  4304  4324  4342  4328  4335    4328
    visible C-last             3939  3947  3959  3950  3962    3950
    commit C                   4279  4298  4316  4303  4309    4303
    DCL                        3954  3964  3977  4066  4241    3977
    load                       3973  3982  3995  4068  4243    3995
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is object)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    --- run1: every browser mark
         131  parsed:context-tag
         131  parsed:wrapper
         131  parsed:A
         131  parsed:B
         163  parsed:C-first
         227  ReactOnRails defined (the client bundle is running) [readyState=loading A=1 B=1 C-rows=91 C-end=0 fallback-C=1 props-tag=0 ReactOnRails=object]
         265  console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
        3926  parsed:C-last
        3926  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
        3927  parsed:props-tag
        3927  parsed:inline-script (typeof ReactOnRails is object)
        3928  reactOnRailsComponentLoaded(ppr-ticket16-root) called [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 props-tag=1 ReactOnRails=object]
        3929  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        3934  hydrateRoot: React adds its event listeners to the container [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 props-tag=1 ReactOnRails=object]
        3937  $RV(ppr-ticket16-rootB:0) called
        3939  visible:C-first
        3939  visible:C-last
        3946  console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
        3954  DOMContentLoaded
        3954  parsed:after-component
        3955  message (log): TURBO: reactOnRailsPageLoaded [PRO]
        3955  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        3973  load
        4278  commit:A
        4279  commit:B
        4279  commit:C
        4281  commit:A
        4281  commit:B
        4286  commit:C
        4302  click event on #btn-A (isTrusted=true)
        4304  clicked:A (button text shows clicks=1)
    --- run1: the JavaScript files of the client bundle
         120 to 148  the browser asked for 11 files
         123 to 150  the proxy sent 11 files, 2575215 bytes
    --- run1: the page in the log of the proxy (consecutive entries of one kind are shown as one line)
         106  received from Rails                                          58518 bytes
         106  sent the page up to </head>                                   3920 bytes  (page bytes sent 3920)
         106  sent everything else of the page received so far              7869 bytes  (page bytes sent 11789)
         106  sent C                                                       10000 bytes  (page bytes sent 21789)
         106 to 107  received from Rails, 6 pieces                        340453 bytes
         107  rails ended the response
         206 to 3924  sent C, 38 pieces                                   375498 bytes  (page bytes sent 397287)
        3924  sent everything else of the page received so far              1684 bytes  (page bytes sent 398971)
        3924  ended the page response                                                   (page bytes sent 398971)

=== bundle-first   page /ppr_ticket16_pages   proxy options {"bundle":"first"}   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              101    99    99   155   100     100
    page first byte sent        102    99    99   155   100     100
    C first byte sent           727   737   739   798   729     737
    C last byte sent           4550  4555  4557  4614  4548    4555
    page last byte sent        4550  4555  4558  4614  4548    4555
    last JS file sent           226   229   234   334   232     232
    ReactOnRails defined        213   218   224   282   221     221
    parsed A                    729   742   743   801   733     742
    parsed C-last              4552  4557  4559  4616  4549    4557
    parsed props-tag           4553  4558  4561  4618  4550    4558
    inline script              4553  4558  4561  4618  4550    4558
    componentLoaded called     4554  4559  4562  4619  4550    4559
    hydrateRoot                4571  4576  4578  4635  4556    4576
    commit A                   4936  4939  4937  5001  4906    4937
    commit B                   4936  4939  4937  5001  4907    4937
    click A                    4957  4959  4960  5026  4930    4959
    clicked A                  4960  4962  4963  5029  4933    4962
    visible C-last             4584  4588  4587  4644  4562    4587
    commit C                   4936  4939  4937  5001  4907    4937
    DCL                        4605  4608  4870  4760  4578    4608
    load                       4624  4627  4872  4761  4597    4627
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is object)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    --- run1: every browser mark
         213  ReactOnRails defined (the client bundle is running) [readyState=loading A=0 B=0 C-rows=0 C-end=0 fallback-C=0 props-tag=0 ReactOnRails=object]
         213  message (debug): [React on Rails] railsContext not available at clientStartup — early Pro hydration skipped, falling back to page-load sweep.
         253  console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
         728  parsed:context-tag
         729  parsed:wrapper
         729  parsed:A
         729  parsed:B
         730  parsed:C-first
        4552  parsed:C-last
        4552  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
        4553  parsed:props-tag
        4553  parsed:inline-script (typeof ReactOnRails is object)
        4554  reactOnRailsComponentLoaded(ppr-ticket16-root) called [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 props-tag=1 ReactOnRails=object]
        4555  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        4571  hydrateRoot: React adds its event listeners to the container [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 props-tag=1 ReactOnRails=object]
        4579  $RV(ppr-ticket16-rootB:0) called
        4583  visible:C-first
        4584  visible:C-last
        4594  console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
        4605  DOMContentLoaded
        4605  parsed:after-component
        4605  message (log): TURBO: reactOnRailsPageLoaded [PRO]
        4606  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        4624  load
        4936  commit:A
        4936  commit:B
        4936  commit:C
        4938  commit:A
        4938  commit:B
        4942  commit:C
        4957  click event on #btn-A (isTrusted=true)
        4960  clicked:A (button text shows clicks=1)
    --- run1: the JavaScript files of the client bundle
         114 to 224  the browser asked for 11 files
         120 to 226  the proxy sent 11 files, 2575215 bytes
    --- run1: the page in the log of the proxy (consecutive entries of one kind are shown as one line)
         101  received from Rails                                          64086 bytes
         102  sent the page up to </head>                                   3920 bytes  (page bytes sent 3920)
         102 to 102  received from Rails, 6 pieces                        334885 bytes
         102  rails ended the response
         727  page released after the JavaScript files
         727  sent everything else of the page received so far              7869 bytes  (page bytes sent 11789)
         727 to 4550  sent C, 39 pieces                                   385498 bytes  (page bytes sent 397287)
        4550  sent everything else of the page received so far              1684 bytes  (page bytes sent 398971)
        4550  ended the page response                                                   (page bytes sent 398971)

=== bundle-mid   page /ppr_ticket16_pages   proxy options {"bundle":"mid"}   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              103   114   100    99    98     100
    page first byte sent        103   114   100    99    98     100
    C first byte sent           103   114   100    99    98     100
    C last byte sent           3926  3935  3915  3917  3909    3917
    page last byte sent        3926  3935  3915  3917  3910    3917
    last JS file sent          1981  1989  1939  1958  1932    1958
    ReactOnRails defined       2049  2061  2023  2031  2005    2031
    parsed A                    127   138   120   121   120     121
    parsed C-last              3927  3936  3916  3919  3911    3919
    parsed props-tag           3929  3936  3916  3921  3913    3921
    inline script              3929  3936  3916  3921  3913    3921
    componentLoaded called     3930  3937  3917  3922  3914    3922
    hydrateRoot                3947  3942  3922  3938  3930    3938
    commit A                   4313  4297  4276  4312  4298    4298
    commit B                   4314  4297  4276  4312  4298    4298
    click A                    4337  4321  4301  4339  4321    4321
    clicked A                  4340  4324  4305  4342  4324    4324
    visible C-last             3960  3947  3927  3948  3943    3947
    commit C                   4314  4297  4276  4312  4298    4298
    DCL                        3983  3964  3943  4236  3964    3964
    load                       4003  3982  3962  4238  3983    3983
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is object)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    --- run1: every browser mark
         126  parsed:context-tag
         127  parsed:wrapper
         127  parsed:A
         127  parsed:B
         127  parsed:C-first
        2049  ReactOnRails defined (the client bundle is running) [readyState=loading A=1 B=1 C-rows=1686 C-end=0 fallback-C=1 props-tag=0 ReactOnRails=object]
        2086  console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
        3927  parsed:C-last
        3928  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
        3929  parsed:props-tag
        3929  parsed:inline-script (typeof ReactOnRails is object)
        3930  reactOnRailsComponentLoaded(ppr-ticket16-root) called [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 props-tag=1 ReactOnRails=object]
        3931  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        3947  hydrateRoot: React adds its event listeners to the container [readyState=loading A=1 B=1 C-rows=3400 C-end=1 fallback-C=1 props-tag=1 ReactOnRails=object]
        3956  $RV(ppr-ticket16-rootB:0) called
        3960  visible:C-first
        3960  visible:C-last
        3971  console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
        3983  DOMContentLoaded
        3983  parsed:after-component
        3983  message (log): TURBO: reactOnRailsPageLoaded [PRO]
        3984  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        4003  load
        4313  commit:A
        4314  commit:B
        4314  commit:C
        4316  commit:A
        4316  commit:B
        4323  commit:C
        4337  click event on #btn-A (isTrusted=true)
        4340  clicked:A (button text shows clicks=1)
    --- run1: the JavaScript files of the client bundle
         116 to 1978  the browser asked for 11 files
        1932 to 1981  the proxy sent 11 files, 2575215 bytes
    --- run1: the page in the log of the proxy (consecutive entries of one kind are shown as one line)
         103  received from Rails                                          64086 bytes
         103  sent the page up to </head>                                   3920 bytes  (page bytes sent 3920)
         103  sent everything else of the page received so far              7869 bytes  (page bytes sent 11789)
         103  sent C                                                       10000 bytes  (page bytes sent 21789)
         103 to 103  received from Rails, 6 pieces                        334885 bytes
         103  rails ended the response
         205 to 1919  sent C, 18 pieces                                   180000 bytes  (page bytes sent 201789)
        1919  JavaScript files released
        2019 to 3926  sent C, 20 pieces                                   195498 bytes  (page bytes sent 397287)
        3926  sent everything else of the page received so far              1684 bytes  (page bytes sent 398971)
        3926  ended the page response                                                   (page bytes sent 398971)

=== bundle-last   page /ppr_ticket16_pages   proxy options {"bundle":"last"}   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered               98    97   863   100   208     100
    page first byte sent         98    97   863   100   208     100
    C first byte sent            98    97   863   100   208     100
    C last byte sent           3917  3919  4684  3918  4026    3919
    page last byte sent        3917  3920  4684  3918  4026    3920
    last JS file sent          4276  4283  5048  4250  4397    4283
    ReactOnRails defined       4351  4356  5122  4323  4461    4356
    parsed A                    120   120   889   123   232     123
    parsed C-last              3919  3922  4686  3920  4028    3922
    parsed props-tag           3921  3923  4687  3921  4030    3923
    inline script              3921  3923  4687  3921  4030    3923
    hydrateRoot                4356  4387  5153  4354  4466    4387
    commit A                   4658  4645  5416  4621  4768    4658
    commit B                   4658  4645  5416  4621  4768    4658
    click A                    4670  4657  5428  4635  4781    4670
    clicked A                  4673  4659  5431  4638  4784    4673
    visible C-last             3934  3939  4701  3934  4044    3939
    commit C                   4658  4645  5416  4621  4768    4658
    DCL                        3935  3940  4702  3935  4045    3940
    load                       4588  4405  5171  4372  4705    4588
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    --- run1: every browser mark
         119  parsed:context-tag
         119  parsed:wrapper
         120  parsed:A
         120  parsed:B
         120  parsed:C-first
        3919  parsed:C-last
        3920  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
        3921  parsed:props-tag
        3921  parsed:inline-script (typeof ReactOnRails is undefined)
        3921  parsed:after-component
        3928  $RV(ppr-ticket16-rootB:0) called
        3934  visible:C-first
        3934  visible:C-last
        3935  DOMContentLoaded
        4351  ReactOnRails defined (the client bundle is running) [readyState=interactive A=1 B=1 C-rows=3400 C-end=1 fallback-C=0 props-tag=1 ReactOnRails=object]
        4356  hydrateRoot: React adds its event listeners to the container [readyState=interactive A=1 B=1 C-rows=3400 C-end=1 fallback-C=0 props-tag=1 ReactOnRails=object]
        4365  console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
        4408  console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
        4588  message (log): TURBO: reactOnRailsPageLoaded [PRO]
        4588  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        4588  load
        4658  commit:A
        4658  commit:B
        4658  commit:C
        4660  commit:A
        4660  commit:B
        4664  commit:C
        4670  click event on #btn-A (isTrusted=true)
        4673  clicked:A (button text shows clicks=1)
    --- run1: the JavaScript files of the client bundle
         112 to 4272  the browser asked for 11 files
        4234 to 4276  the proxy sent 11 files, 2575215 bytes
    --- run1: the page in the log of the proxy (consecutive entries of one kind are shown as one line)
          98  received from Rails                                          64086 bytes
          98  sent the page up to </head>                                   3920 bytes  (page bytes sent 3920)
          98  sent everything else of the page received so far              7869 bytes  (page bytes sent 11789)
          98  sent C                                                       10000 bytes  (page bytes sent 21789)
          98 to 99  received from Rails, 7 pieces                         334885 bytes
          99  rails ended the response
         200 to 3917  sent C, 38 pieces                                   375498 bytes  (page bytes sent 397287)
        3917  sent everything else of the page received so far              1684 bytes  (page bytes sent 398971)
        3917  ended the page response                                                   (page bytes sent 398971)
        4218  JavaScript files released

=== late-natural   page /ppr_ticket16_pages?c=late   proxy options {"bundle":"natural"}   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              116   145   116   131   114     116
    page first byte sent        116   145   116   131   114     116
    C first byte sent           116   145   116   131   114     116
    C last byte sent           3935  3964  3931  3949  3939    3939
    page last byte sent        3935  3964  3932  3949  3939    3939
    last JS file sent           159   230   170   176   164     170
    ReactOnRails defined        238   267   245   257   238     245
    parsed A                    143   174   148   156   140     148
    parsed C-last              3937  3965  3934  3951  3941    3941
    parsed props-tag            170   175   148   156   140     156
    inline script               170   175   148   156   140     156
    hydrateRoot                 269   272   276   288   244     272
    commit A                    291   333   298   312   305     305
    commit B                    291   333   298   312   305     305
    click A                     298   339   305   318   312     312
    clicked A                   301   342   307   321   315     315
    visible C-last             3944  3967  3941  3958  3946    3946
    commit C                   4266  4293  4291  4308  4279    4291
    DCL                        3944  3969  3945  3962  3947    3947
    load                       3963  3988  3977  4002  3966    3977
    runs 1,2,3,4,5: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    --- run1: every browser mark
         142  parsed:context-tag
         142  parsed:wrapper
         143  parsed:A
         143  parsed:B
         170  parsed:props-tag
         170  parsed:inline-script (typeof ReactOnRails is undefined)
         171  parsed:C-first
         171  parsed:after-component
         238  ReactOnRails defined (the client bundle is running) [readyState=loading A=1 B=1 C-rows=91 C-end=0 fallback-C=1 props-tag=1 ReactOnRails=object]
         263  console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
         269  hydrateRoot: React adds its event listeners to the container [readyState=loading A=1 B=1 C-rows=91 C-end=0 fallback-C=1 props-tag=1 ReactOnRails=object]
         278  console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
         291  commit:A
         291  commit:B
         292  commit:A
         292  commit:B
         298  click event on #btn-A (isTrusted=true)
         301  clicked:A (button text shows clicks=1)
        3937  parsed:C-last
        3938  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
        3942  $RV(ppr-ticket16-rootB:0) called
        3944  visible:C-first
        3944  visible:C-last
        3944  DOMContentLoaded
        3945  message (log): TURBO: reactOnRailsPageLoaded [PRO]
        3945  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        3963  load
        4266  commit:C
        4270  commit:C
    --- run1: the JavaScript files of the client bundle
         131 to 156  the browser asked for 11 files
         133 to 159  the proxy sent 11 files, 2575215 bytes
    --- run1: the page in the log of the proxy (consecutive entries of one kind are shown as one line)
         116  received from Rails                                          12519 bytes
         116  sent the page up to </head>                                   3920 bytes  (page bytes sent 3920)
         116  sent everything else of the page received so far              8599 bytes  (page bytes sent 12519)
         116  received from Rails                                          51559 bytes
         116  sent everything else of the page received so far                38 bytes  (page bytes sent 12557)
         116  sent C                                                       10000 bytes  (page bytes sent 22557)
         117 to 117  received from Rails, 6 pieces                        334912 bytes
         117  rails ended the response
         217 to 3935  sent C, 38 pieces                                   375498 bytes  (page bytes sent 398055)
        3935  sent everything else of the page received so far               935 bytes  (page bytes sent 398990)
        3935  ended the page response                                                   (page bytes sent 398990)

=== late-bundle-first   page /ppr_ticket16_pages?c=late   proxy options {"bundle":"first"}   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              124   123   940   124   139     124
    page first byte sent        124   123   940   124   139     124
    C first byte sent           758   761  1578   760   775     761
    C last byte sent           4576  4582  5397  4580  4594    4582
    page last byte sent        4576  4582  5397  4580  4595    4582
    last JS file sent           252   243  1081   248   283     252
    ReactOnRails defined        246   237  1076   243   270     246
    parsed A                    761   766  1582   765   777     766
    parsed C-last              4577  4584  5399  4581  4597    4584
    parsed props-tag            762   766  1583   766   777     766
    inline script               762   766  1583   766   777     766
    componentLoaded called      762   767  1583   766   777     767
    hydrateRoot                 772   783  1597   783   782     783
    commit A                    819   835  1649   835   821     835
    commit B                    820   835  1649   835   821     835
    click A                     828   843  1657   843   829     843
    clicked A                   831   845  1660   845   832     845
    visible C-last             4581  4595  5406  4585  4603    4595
    commit C                   4905  4946  5725  4915  4940    4940
    DCL                        4583  4596  5406  4585  4604    4596
    load                       4601  4635  5425  4604  4622    4622
    runs 1,2,3,4,5: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is object)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    --- run1: every browser mark
         246  ReactOnRails defined (the client bundle is running) [readyState=loading A=0 B=0 C-rows=0 C-end=0 fallback-C=0 props-tag=0 ReactOnRails=object]
         246  message (debug): [React on Rails] railsContext not available at clientStartup — early Pro hydration skipped, falling back to page-load sweep.
         279  console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
         760  parsed:context-tag
         761  parsed:wrapper
         761  parsed:A
         761  parsed:B
         762  parsed:props-tag
         762  parsed:inline-script (typeof ReactOnRails is object)
         762  reactOnRailsComponentLoaded(ppr-ticket16-root) called [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 props-tag=1 ReactOnRails=object]
         762  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
         772  hydrateRoot: React adds its event listeners to the container [readyState=loading A=1 B=1 C-rows=0 C-end=0 fallback-C=1 props-tag=1 ReactOnRails=object]
         806  console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
         815  parsed:C-first
         815  parsed:after-component
         819  commit:A
         820  commit:B
         821  commit:A
         821  commit:B
         828  click event on #btn-A (isTrusted=true)
         831  clicked:A (button text shows clicks=1)
        4577  parsed:C-last
        4578  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
        4578  $RV(ppr-ticket16-rootB:0) called
        4581  visible:C-first
        4581  visible:C-last
        4583  DOMContentLoaded
        4583  message (log): TURBO: reactOnRailsPageLoaded [PRO]
        4583  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        4601  load
        4905  commit:C
        4909  commit:C
    --- run1: the JavaScript files of the client bundle
         141 to 250  the browser asked for 11 files
         147 to 252  the proxy sent 11 files, 2575215 bytes
    --- run1: the page in the log of the proxy (consecutive entries of one kind are shown as one line)
         124  received from Rails                                          12519 bytes
         124  sent the page up to </head>                                   3920 bytes  (page bytes sent 3920)
         124 to 125  received from Rails, 7 pieces                        386471 bytes
         125  rails ended the response
         757  page released after the JavaScript files
         758  sent everything else of the page received so far              8637 bytes  (page bytes sent 12557)
         758 to 4576  sent C, 39 pieces                                   385498 bytes  (page bytes sent 398055)
        4576  sent everything else of the page received so far               935 bytes  (page bytes sent 398990)
        4576  ended the page response                                                   (page bytes sent 398990)

=== late-bundle-mid   page /ppr_ticket16_pages?c=late   proxy options {"bundle":"mid"}   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              115   145   125   130   122     125
    page first byte sent        115   145   125   130   122     125
    C first byte sent           115   145   125   130   122     125
    C last byte sent           3937  3964  3946  3950  3938    3946
    page last byte sent        3937  3964  3946  3950  3938    3946
    last JS file sent          1985  2020  1996  2000  2023    2000
    ReactOnRails defined       2058  2086  2071  2074  2065    2071
    parsed A                    138   171   151   153   148     151
    parsed C-last              3937  3966  3946  3952  3940    3946
    parsed props-tag            138   172   151   154   148     151
    inline script               139   172   151   154   148     151
    hydrateRoot                2063  2091  2106  2079  2070    2079
    commit A                   2135  2157  2129  2142  2132    2135
    commit B                   2135  2157  2130  2142  2132    2135
    click A                    2142  2165  2136  2149  2139    2142
    clicked A                  2145  2169  2138  2152  2141    2145
    visible C-last             3941  3974  3949  3959  3947    3949
    commit C                   4292  4316  4270  4279  4268    4279
    DCL                        3942  3978  3951  3959  3947    3951
    load                       3961  4016  3970  3978  3965    3970
    runs 1,2,3,4,5: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    --- run1: every browser mark
         138  parsed:context-tag
         138  parsed:wrapper
         138  parsed:A
         138  parsed:B
         138  parsed:props-tag
         139  parsed:inline-script (typeof ReactOnRails is undefined)
         139  parsed:C-first
         139  parsed:after-component
        2058  ReactOnRails defined (the client bundle is running) [readyState=loading A=1 B=1 C-rows=1686 C-end=0 fallback-C=1 props-tag=1 ReactOnRails=object]
        2063  hydrateRoot: React adds its event listeners to the container [readyState=loading A=1 B=1 C-rows=1686 C-end=0 fallback-C=1 props-tag=1 ReactOnRails=object]
        2073  console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
        2125  console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
        2135  commit:A
        2135  commit:B
        2137  commit:A
        2137  commit:B
        2142  click event on #btn-A (isTrusted=true)
        2145  clicked:A (button text shows clicks=1)
        3937  parsed:C-last
        3938  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
        3939  $RV(ppr-ticket16-rootB:0) called
        3941  visible:C-first
        3941  visible:C-last
        3942  DOMContentLoaded
        3942  message (log): TURBO: reactOnRailsPageLoaded [PRO]
        3943  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        3961  load
        4292  commit:C
        4297  commit:C
    --- run1: the JavaScript files of the client bundle
         130 to 1982  the browser asked for 11 files
        1939 to 1985  the proxy sent 11 files, 2575215 bytes
    --- run1: the page in the log of the proxy (consecutive entries of one kind are shown as one line)
         115  received from Rails                                          12519 bytes
         115  sent the page up to </head>                                   3920 bytes  (page bytes sent 3920)
         115  sent everything else of the page received so far              8599 bytes  (page bytes sent 12519)
         115  received from Rails                                          18791 bytes
         115  sent everything else of the page received so far                38 bytes  (page bytes sent 12557)
         115  sent C                                                       10000 bytes  (page bytes sent 22557)
         115 to 115  received from Rails, 6 pieces                        367680 bytes
         115  rails ended the response
         217 to 1927  sent C, 18 pieces                                   180000 bytes  (page bytes sent 202557)
        1927  JavaScript files released
        2028 to 3937  sent C, 20 pieces                                   195498 bytes  (page bytes sent 398055)
        3937  sent everything else of the page received so far               935 bytes  (page bytes sent 398990)
        3937  ended the page response                                                   (page bytes sent 398990)

=== late-bundle-last   page /ppr_ticket16_pages?c=late   proxy options {"bundle":"last"}   runs=5
    playwright 1.58.2, chromium 145.0.7632.6 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              119   126   119   116   116     119
    page first byte sent        119   126   119   116   116     119
    C first byte sent           119   126   119   116   116     119
    C last byte sent           3939  3943  3934  3932  3934    3934
    page last byte sent        3939  3944  3934  3932  3934    3934
    last JS file sent          4289  4295  4294  4290  4265    4290
    ReactOnRails defined       4367  4378  4374  4362  4342    4367
    parsed A                    156   148   143   137   138     143
    parsed C-last              3941  3945  3935  3933  3936    3936
    parsed props-tag            156   148   144   137   138     144
    inline script               156   148   144   137   138     144
    hydrateRoot                4401  4409  4405  4393  4375    4401
    commit A                   4660  4667  4667  4658  4634    4660
    commit B                   4660  4667  4667  4658  4635    4660
    click A                    4672  4680  4679  4671  4646    4672
    clicked A                  4675  4682  4682  4674  4648    4675
    visible C-last             3954  3958  3943  3937  3948    3948
    commit C                   4660  4667  4667  4658  4635    4660
    DCL                        3955  3959  3947  3937  3949    3949
    load                       4419  4427  4423  4412  4393    4419
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    --- run1: every browser mark
         156  parsed:context-tag
         156  parsed:wrapper
         156  parsed:A
         156  parsed:B
         156  parsed:props-tag
         156  parsed:inline-script (typeof ReactOnRails is undefined)
         157  parsed:C-first
         157  parsed:after-component
        3941  parsed:C-last
        3942  $RC(ppr-ticket16-rootB:0,ppr-ticket16-rootS:0) called
        3948  $RV(ppr-ticket16-rootB:0) called
        3954  visible:C-first
        3954  visible:C-last
        3955  DOMContentLoaded
        4367  ReactOnRails defined (the client bundle is running) [readyState=interactive A=1 B=1 C-rows=3400 C-end=1 fallback-C=0 props-tag=1 ReactOnRails=object]
        4395  console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
        4401  hydrateRoot: React adds its event listeners to the container [readyState=interactive A=1 B=1 C-rows=3400 C-end=1 fallback-C=0 props-tag=1 ReactOnRails=object]
        4410  console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
        4418  message (log): TURBO: reactOnRailsPageLoaded [PRO]
        4418  message (log): TURBO: renderOrHydrateComponent ppr-ticket16-root
        4419  load
        4660  commit:A
        4660  commit:B
        4660  commit:C
        4662  commit:A
        4662  commit:B
        4666  commit:C
        4672  click event on #btn-A (isTrusted=true)
        4675  clicked:A (button text shows clicks=1)
    --- run1: the JavaScript files of the client bundle
         135 to 4285  the browser asked for 11 files
        4252 to 4289  the proxy sent 11 files, 2575215 bytes
    --- run1: the page in the log of the proxy (consecutive entries of one kind are shown as one line)
         119  received from Rails                                          12519 bytes
         119  sent the page up to </head>                                   3920 bytes  (page bytes sent 3920)
         119  sent everything else of the page received so far              8599 bytes  (page bytes sent 12519)
         119  received from Rails                                          51506 bytes
         119  sent everything else of the page received so far                38 bytes  (page bytes sent 12557)
         119  sent C                                                       10000 bytes  (page bytes sent 22557)
         119 to 119  received from Rails, 6 pieces                        334965 bytes
         119  rails ended the response
         220 to 3939  sent C, 38 pieces                                   375498 bytes  (page bytes sent 398055)
        3939  sent everything else of the page received so far               935 bytes  (page bytes sent 398990)
        3939  ended the page response                                                   (page bytes sent 398990)
        4240  JavaScript files released
```

The lines `effect:…` and the `visible:` lines of elements that are never hidden are left out.

### Firefox, every case

```text
$ BROWSER=firefox node run.js report .
=== fast   page /ppr_ticket16_pages   proxy options {"bundle":"natural","delay":0}   runs=5
    playwright 1.58.2, firefox 146.0.1 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              112   112   110   101   170     112
    page first byte sent        112   112   110   101   170     112
    C first byte sent           112   112   110   101   170     112
    C last byte sent            113   113   112   103   172     113
    page last byte sent         114   114   112   103   172     114
    last JS file sent           234   195   195   185   251     195
    ReactOnRails defined        406   408   319   411   466     408
    parsed A                    216   193   187   173   235     193
    parsed C-last               282   214   242   190   267     242
    parsed props-tag            284   215   244   192   269     244
    inline script               284   216   244   192   269     244
    hydrateRoot                 408   412   323   416   471     412
    commit A                    609   585   336   598   656     598
    commit B                    609   585   336   598   656     598
    click A                     650   620   361   632   691     632
    clicked A                   654   623   364   634   693     634
    visible C-last              286   219   506   194   272     272
    commit C                    609   585   784   598   656     609
    DCL                         415   359   255   339   408     359
    load                        519   419   330   426   478     426
    runs 1,2,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    runs 3: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== natural   page /ppr_ticket16_pages   proxy options {"bundle":"natural"}   runs=5
    playwright 1.58.2, firefox 146.0.1 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered               98   102   132   111    96     102
    page first byte sent         98   102   132   111    96     102
    C first byte sent            98   102   132   111    96     102
    C last byte sent           3915  3919  3949  3927  3912    3919
    page last byte sent        3915  3920  3949  3927  3912    3920
    last JS file sent           166   180   215   220   178     180
    ReactOnRails defined        276   274   325   296   270     276
    parsed A                    152   169   199   170   161     169
    parsed C-last              3917  3921  3950  3927  3912    3921
    parsed props-tag           3919  3923  3951  3928  3913    3923
    inline script              3919  3923  3952  3928  3913    3923
    componentLoaded called     3921  3925  3953  3928  3914    3925
    hydrateRoot                3927  3930  3957  3932  3915    3930
    commit A                   3961  3967  3992  3948  3935    3961
    commit B                   3961  3967  3992  3948  3935    3961
    click A                    4189  4249  4222  4230  4159    4222
    clicked A                  4192  4251  4225  4234  4162    4225
    visible C-last             3965  3970  3995  3952  3940    3965
    commit C                   4310  4233  4345  4209  4280    4280
    DCL                        3951  3955  3978  3939  3924    3951
    load                       3954  3959  3981  3942  3927    3954
    runs 1,2,3,4,5: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is object)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== bundle-first   page /ppr_ticket16_pages   proxy options {"bundle":"first"}   runs=5
    playwright 1.58.2, firefox 146.0.1 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              103   100   104   102    99     102
    page first byte sent        103   100   104   102    99     102
    C first byte sent           775   774   471   774   476     774
    C last byte sent           4590  4589  4290  4590  4293    4589
    page last byte sent        4590  4589  4290  4590  4293    4589
    last JS file sent           185   183   168   184   172     183
    ReactOnRails defined        250   258   245   261   239     250
    parsed A                    786   788   480   782   485     782
    parsed C-last              4590  4591  4291  4591  4294    4590
    parsed props-tag           4590  4592  4292  4593  4296    4590
    inline script              4590  4593  4292  4593  4297    4590
    componentLoaded called     4591  4594  4292  4595  4298    4591
    hydrateRoot                4593  4600  4296  4600  4303    4593
    commit A                   4608  4632  4603  4634  4337    4608
    commit B                   4608  4632  4603  4635  4337    4608
    click A                    4845  4858  4636  4870  4633    4845
    clicked A                  4849  4861  4639  4873  4635    4849
    visible C-last             4611  4637  4339  4638  4340    4611
    commit C                   4983  4982  4603  4992  4610    4982
    DCL                        4598  4620  4318  4621  4323    4598
    load                       4601  4623  4324  4625  4327    4601
    runs 1,2,4,5: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is object)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    runs 3: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is object)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== bundle-mid   page /ppr_ticket16_pages   proxy options {"bundle":"mid"}   runs=5
    playwright 1.58.2, firefox 146.0.1 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered               97    97   101   105   100     100
    page first byte sent         97    97   101   105   100     100
    C first byte sent            97    97   101   105   100     100
    C last byte sent           3917  3910  3917  3923  3916    3917
    page last byte sent        3917  3910  3917  3923  3916    3917
    last JS file sent          1948  1921  1953  1954  1966    1953
    ReactOnRails defined       2021  1999  2025  2045  2003    2021
    parsed A                    155   156   165   162   166     162
    parsed C-last              3918  3911  3919  3927  3918    3918
    parsed props-tag           3921  3912  3920  3929  3919    3920
    inline script              3921  3913  3920  3929  3920    3920
    componentLoaded called     3922  3914  3922  3930  3921    3922
    hydrateRoot                3928  3919  3928  3935  3926    3928
    commit A                   3959  3955  3960  4246  3961    3960
    commit B                   3959  3955  3960  4246  3961    3960
    click A                    4247  4189  4194  4282  4179    4194
    clicked A                  4249  4192  4198  4286  4182    4198
    visible C-last             3963  3958  3963  3975  3963    3963
    commit C                   4227  4320  4322  4246  4302    4302
    DCL                        3947  3941  3948  3957  3948    3948
    load                       3951  3945  3951  3961  3953    3951
    runs 1,2,3,5: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is object)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
    runs 4: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is object)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== bundle-last   page /ppr_ticket16_pages   proxy options {"bundle":"last"}   runs=5
    playwright 1.58.2, firefox 146.0.1 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              121    99   175    99   100     100
    page first byte sent        121    99   175    99   100     100
    C first byte sent           121    99   175    99   100     100
    C last byte sent           3938  3915  3990  3916  3917    3917
    page last byte sent        3939  3915  3990  3916  3918    3918
    last JS file sent          4252  4254  4329  4253  4257    4254
    ReactOnRails defined       4334  4348  4407  4335  4343    4343
    parsed A                    191   161   232   160   155     161
    parsed C-last              3942  3919  3992  3916  3919    3919
    parsed props-tag           3942  3921  3994  3917  3921    3921
    inline script              3944  3922  3994  3917  3921    3922
    hydrateRoot                4338  4352  4411  4339  4347    4347
    commit A                   4518  4530  4587  4518  4523    4523
    commit B                   4518  4530  4587  4518  4523    4523
    click A                    4544  4566  4619  4560  4556    4560
    clicked A                  4547  4569  4622  4561  4558    4561
    visible C-last             3973  3945  4033  3922  3953    3953
    commit C                   4518  4530  4587  4518  4524    4524
    DCL                        3946  3926  3997  3918  3923    3926
    load                       4347  4361  4419  4348  4354    4354
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== late-natural   page /ppr_ticket16_pages?c=late   proxy options {"bundle":"natural"}   runs=5
    playwright 1.58.2, firefox 146.0.1 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              120   141   115   134   131     131
    page first byte sent        120   141   115   134   131     131
    C first byte sent           120   141   115   134   131     131
    C last byte sent           3937  3960  3934  3951  3952    3951
    page last byte sent        3938  3960  3934  3951  3952    3951
    last JS file sent           199   212   204   210   207     207
    ReactOnRails defined        301   309   302   305   298     302
    parsed A                    183   196   180   193   189     189
    parsed C-last              3941  3963  3935  3952  3953    3952
    parsed props-tag            201   243   194   209   242     209
    inline script               201   243   194   209   242     209
    hydrateRoot                 305   314   306   309   302     306
    commit A                    314   324   315   319   313     315
    commit B                    314   325   315   319   313     315
    click A                     364   361   349   347   349     349
    clicked A                   367   363   352   350   352     352
    visible C-last             3971  3993  3946  3967  3984    3971
    commit C                   4259  4261  4210  4248  4253    4253
    DCL                        3943  3965  3937  3953  3955    3953
    load                       3950  3973  3941  3957  3963    3957
    runs 1,2,3,4,5: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== late-bundle-first   page /ppr_ticket16_pages?c=late   proxy options {"bundle":"first"}   runs=5
    playwright 1.58.2, firefox 146.0.1 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              114   111   133   138   115     115
    page first byte sent        114   112   133   138   115     115
    C first byte sent           781   484   506   517   774     517
    C last byte sent           4604  4301  4324  4337  4592    4337
    page last byte sent        4604  4302  4324  4337  4592    4337
    last JS file sent           192   181   200   211   199     199
    ReactOnRails defined        259   263   280   289   266     266
    parsed A                    789   494   519   525   776     525
    parsed C-last              4605  4304  4326  4339  4594    4339
    parsed props-tag            790   494   520   526   777     526
    inline script               790   494   520   526   777     526
    componentLoaded called      791   495   520   527   777     527
    hydrateRoot                 794   499   524   530   778     530
    commit A                    847   550   570   585   819     585
    commit B                    847   550   570   585   819     585
    click A                     890   586   600   613   855     613
    clicked A                   893   588   603   615   858     615
    visible C-last             4633  4333  4340  4374  4622    4374
    commit C                   4906  4599  4603  4653  4907    4653
    DCL                        4607  4306  4328  4340  4595    4340
    load                       4614  4313  4333  4349  4603    4349
    runs 1,2,3,4,5: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is object)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== late-bundle-mid   page /ppr_ticket16_pages?c=late   proxy options {"bundle":"mid"}   runs=5
    playwright 1.58.2, firefox 146.0.1 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              141   130   114   120   116     120
    page first byte sent        141   130   114   120   116     120
    C first byte sent           141   130   114   120   116     120
    C last byte sent           3958  3948  3935  3936  3933    3936
    page last byte sent        3958  3949  3936  3936  3933    3936
    last JS file sent          1963  1972  1961  1965  1945    1963
    ReactOnRails defined       2044  2046  2040  2045  2018    2044
    parsed A                    201   191   169   182   172     182
    parsed C-last              3961  3950  3937  3938  3935    3938
    parsed props-tag            211   201   180   194   206     201
    inline script               211   201   180   194   206     201
    hydrateRoot                2048  2050  2043  2049  2022    2048
    commit A                   2057  2060  2053  2058  2031    2057
    commit B                   2057  2060  2053  2058  2031    2057
    click A                    2081  2089  2081  2085  2093    2085
    clicked A                  2083  2093  2083  2088  2096    2088
    visible C-last             3993  3979  3949  3969  3964    3969
    commit C                   4262  4249  4215  4254  4243    4249
    DCL                        3964  3952  3939  3942  3937    3942
    load                       3973  3960  3944  3950  3945    3950
    runs 1,2,3,4,5: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== late-bundle-last   page /ppr_ticket16_pages?c=late   proxy options {"bundle":"last"}   runs=5
    playwright 1.58.2, firefox 146.0.1 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              112   111   118   152   115     115
    page first byte sent        112   111   118   152   115     115
    C first byte sent           112   111   118   152   115     115
    C last byte sent           3931  3927  3933  3967  3931    3931
    page last byte sent        3931  3928  3933  3967  3932    3932
    last JS file sent          4244  4260  4286  4306  4267    4267
    ReactOnRails defined       4317  4338  4350  4387  4349    4349
    parsed A                    173   166   177   211   180     177
    parsed C-last              3933  3929  3936  3970  3934    3934
    parsed props-tag            182   176   187   222   214     187
    inline script               182   176   187   222   214     187
    hydrateRoot                4321  4342  4354  4391  4353    4353
    commit A                   4500  4512  4522  4569  4533    4522
    commit B                   4500  4512  4522  4569  4533    4522
    click A                    4530  4544  4552  4602  4568    4552
    clicked A                  4533  4547  4555  4606  4570    4555
    visible C-last             3959  3957  3963  3998  3948    3959
    commit C                   4500  4512  4522  4569  4533    4522
    DCL                        3938  3935  3938  3973  3936    3938
    load                       4331  4349  4361  4399  4361    4361
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
```

### WebKit, every case

```text
$ BROWSER=webkit node run.js report .
=== fast   page /ppr_ticket16_pages   proxy options {"bundle":"natural","delay":0}   runs=5
    playwright 1.58.2, webkit 26.0 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              124   101   138    96   142     124
    page first byte sent        124   101   138    96   142     124
    C first byte sent           124   101   138    96   142     124
    C last byte sent            125   102   139    97   143     125
    page last byte sent         125   102   140    97   143     125
    last JS file sent           199   135   171   131   173     171
    ReactOnRails defined        378   323   724   684   737     684
    parsed A                    154   126   162   120   164     154
    parsed C-last               327   276   316   272   319     316
    parsed props-tag            328   277   317   273   320     317
    inline script               328   277   317   273   320     317
    hydrateRoot                 387   331   732   694   745     694
    commit A                    904   856   878   849   894     878
    commit B                    904   856   878   849   895     878
    click A                     919   869   891   864   908     891
    clicked A                   922   872   895   867   912     895
    visible C-last              419   364   322   278   325     325
    commit C                    904   856   878   849   895     878
    DCL                         329   277   318   273   320     318
    load                        784   722   763   727   778     763
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== natural   page /ppr_ticket16_pages   proxy options {"bundle":"natural"}   runs=5
    playwright 1.58.2, webkit 26.0 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              136   139   144   140   144     140
    page first byte sent        136   139   144   140   144     140
    C first byte sent           136   139   144   140   144     140
    C last byte sent           3952  3957  3960  3956  3958    3957
    page last byte sent        3953  3957  3960  3956  3958    3957
    last JS file sent           164   168   173   169   174     169
    ReactOnRails defined        347   354   361   356   360     356
    parsed A                    156   157   163   158   167     158
    parsed C-last              3955  3959  3960  3958  3959    3959
    parsed props-tag           3957  3961  3961  3960  3961    3961
    inline script              3957  3961  3961  3960  3961    3961
    componentLoaded called     3958  3963  3962  3962  3963    3962
    hydrateRoot                3974  3982  3970  3981  3978    3978
    commit A                   4516  4489  4464  4487  4489    4489
    commit B                   4517  4489  4464  4487  4489    4489
    click A                    4531  4503  4477  4499  4502    4502
    clicked A                  4534  4506  4480  4502  4505    4505
    visible C-last             3990  4001  3983  3994  3989    3990
    commit C                   4517  4489  4464  4487  4489    4489
    DCL                        3978  3987  3972  3984  3980    3980
    load                       3983  3993  3976  3988  3983    3983
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is object)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== bundle-first   page /ppr_ticket16_pages   proxy options {"bundle":"first"}   runs=5
    playwright 1.58.2, webkit 26.0 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              146   142   140   140   141     141
    page first byte sent        146   142   140   140   141     141
    C first byte sent           775   509   473   478   479     479
    C last byte sent           4592  4325  4287  4292  4295    4295
    page last byte sent        4592  4325  4288  4292  4295    4295
    last JS file sent           175   203   168   171   172     172
    ReactOnRails defined       4683  4396  4368  4380  4384    4384
    parsed A                    782   514   478   486   485     486
    parsed C-last              4594  4327  4289  4294  4296    4296
    parsed props-tag           4596  4329  4291  4295  4297    4297
    inline script              4596  4329  4292  4296  4298    4298
    hydrateRoot                4707  4404  4377  4404  4407    4404
    commit A                   5204  4927  4894  4906  4905    4906
    commit B                   5204  4927  4894  4906  4905    4906
    click A                    5217  4940  4906  4920  4918    4920
    clicked A                  5221  4943  4910  4923  4922    4923
    visible C-last             4613  4340  4309  4312  4315    4315
    commit C                   5204  4927  4894  4906  4905    4906
    DCL                        4597  4329  4292  4297  4299    4299
    load                       5097  4827  4795  4805  4796    4805
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== bundle-mid   page /ppr_ticket16_pages   proxy options {"bundle":"mid"}   runs=5
    playwright 1.58.2, webkit 26.0 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              166   122   139   142   140     140
    page first byte sent        166   122   139   142   140     140
    C first byte sent           166   122   139   142   140     140
    C last byte sent           3983  3934  3955  3958  3957    3957
    page last byte sent        3983  3934  3955  3958  3957    3957
    last JS file sent          2038  1977  1992  1993  1987    1992
    ReactOnRails defined       2071  2033  2066  2054  2062    2062
    parsed A                    182   142   157   158   157     157
    parsed C-last              3984  3936  3957  3960  3957    3957
    parsed props-tag           3985  3939  3958  3961  3957    3958
    inline script              3985  3939  3959  3962  3958    3959
    componentLoaded called     3985  3940  3960  3963  3958    3960
    hydrateRoot                3993  3960  3980  3982  3964    3980
    commit A                   4497  4457  4484  4483  4463    4483
    commit B                   4497  4458  4484  4483  4463    4483
    click A                    4511  4471  4498  4496  4475    4496
    clicked A                  4515  4474  4501  4499  4479    4499
    visible C-last             4002  3975  3997  4001  3976    3997
    commit C                   4497  4458  4484  4483  4463    4483
    DCL                        3994  3963  3985  3987  3966    3985
    load                       3997  3968  3990  3993  3969    3990
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is object)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== bundle-last   page /ppr_ticket16_pages   proxy options {"bundle":"last"}   runs=5
    playwright 1.58.2, webkit 26.0 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              103    99   139   125   138     125
    page first byte sent        103    99   139   125   138     125
    C first byte sent           103    99   139   125   138     125
    C last byte sent           3922  3915  3955  3942  3957    3942
    page last byte sent        3922  3915  3955  3942  3957    3942
    last JS file sent          4235  4229  4267  4254  4275    4254
    ReactOnRails defined       4400  4391  4435  4404  4428    4404
    parsed A                    121   116   155   142   156     142
    parsed C-last              3924  3917  3958  3943  3961    3943
    parsed props-tag           3925  3919  3960  3945  3963    3945
    inline script              3926  3919  3960  3945  3964    3945
    hydrateRoot                4408  4400  4459  4412  4436    4412
    commit A                   4579  4544  4577  4564  4581    4577
    commit B                   4579  4544  4578  4564  4581    4578
    click A                    4594  4557  4590  4579  4594    4590
    clicked A                  4598  4560  4594  4582  4598    4594
    visible C-last             3941  3935  3976  3961  3985    3961
    commit C                   4579  4544  4578  4564  4581    4578
    DCL                        3926  3920  3961  3946  3965    3946
    load                       4446  4431  4463  4445  4471    4446
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== late-natural   page /ppr_ticket16_pages?c=late   proxy options {"bundle":"natural"}   runs=5
    playwright 1.58.2, webkit 26.0 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              136   135   143   134   120     135
    page first byte sent        136   135   143   134   120     135
    C first byte sent           136   135   143   134   120     135
    C last byte sent           3954  3950  3957  3955  3940    3954
    page last byte sent        3955  3950  3957  3955  3940    3955
    last JS file sent           165   164   172   163   148     164
    ReactOnRails defined        354   352   363   357   325     354
    parsed A                    152   153   168   150   144     152
    parsed C-last              3955  3952  3958  3957  3942    3955
    parsed props-tag            288   292   168   290   144     288
    inline script               288   292   168   290   144     288
    hydrateRoot                 377   375   371   380   333     375
    commit A                    419   402   430   423   387     419
    commit B                    419   402   430   423   387     419
    click A                     426   412   437   433   397     426
    clicked A                   430   417   441   438   401     430
    visible C-last             3963  3977  3968  3981  3967    3968
    commit C                   4417  4447  4410  4430  4431    4430
    DCL                        3956  3954  3960  3959  3944    3956
    load                       3958  3962  3963  3967  3951    3962
    runs 1,2,3,4,5: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== late-bundle-first   page /ppr_ticket16_pages?c=late   proxy options {"bundle":"first"}   runs=5
    playwright 1.58.2, webkit 26.0 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              145   132   141   123   139     139
    page first byte sent        145   132   141   123   139     139
    C first byte sent           482   468   474   454   506     474
    C last byte sent           4299  4282  4288  4272  4325    4288
    page last byte sent        4299  4283  4288  4272  4325    4288
    last JS file sent           180   164   168   151   202     168
    ReactOnRails defined       4368  4359  4376  4359  4403    4368
    parsed A                    488   474   480   461   513     480
    parsed C-last              4302  4285  4291  4273  4328    4291
    parsed props-tag            489   475   481   461   514     481
    inline script               489   476   481   462   514     481
    hydrateRoot                4376  4367  4399  4383  4411    4383
    commit A                   4890  4888  4893  4886  4929    4890
    commit B                   4890  4889  4893  4887  4929    4890
    click A                    4903  4903  4906  4900  4942    4903
    clicked A                  4906  4906  4909  4903  4946    4906
    visible C-last             4320  4303  4308  4290  4347    4308
    commit C                   4890  4889  4893  4887  4929    4890
    DCL                        4304  4287  4292  4275  4330    4292
    load                       4774  4780  4790  4786  4828    4786
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== late-bundle-mid   page /ppr_ticket16_pages?c=late   proxy options {"bundle":"mid"}   runs=5
    playwright 1.58.2, webkit 26.0 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              131   148   139   127   139     139
    page first byte sent        131   148   139   128   139     139
    C first byte sent           131   148   139   128   139     139
    C last byte sent           3950  3966  3954  3947  3954    3954
    page last byte sent        3950  3967  3955  3947  3954    3954
    last JS file sent          1978  1997  1987  1981  1987    1987
    ReactOnRails defined       2053  2074  2062  2059  2049    2059
    parsed A                    151   167   158   144   163     158
    parsed C-last              3950  3969  3956  3948  3957    3956
    parsed props-tag            262   277   270   255   164     262
    inline script               262   277   270   255   164     262
    hydrateRoot                2076  2098  2085  2081  2057    2081
    commit A                   2103  2125  2112  2108  2111    2111
    commit B                   2103  2125  2112  2108  2111    2111
    click A                    2111  2134  2120  2117  2120    2120
    clicked A                  2115  2137  2124  2120  2124    2124
    visible C-last             3959  3996  3979  3973  3980    3979
    commit C                   4413  4450  4446  4431  4448    4446
    DCL                        3951  3971  3958  3950  3959    3958
    load                       3955  3979  3965  3958  3965    3965
    runs 1,2,3,4,5: commits in order: A B A B C C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]

=== late-bundle-last   page /ppr_ticket16_pages?c=late   proxy options {"bundle":"last"}   runs=5
    playwright 1.58.2, webkit 26.0 (headless), node v24.22.3
    time (ms after request)    run1  run2  run3  run4  run5  median
    rails answered              135   139   137   138   869     138
    page first byte sent        135   139   137   138   870     138
    C first byte sent           135   139   137   138   870     138
    C last byte sent           3950  3955  3950  3957  4689    3955
    page last byte sent        3950  3956  3950  3957  4689    3956
    last JS file sent          4263  4271  4263  4268  5043    4268
    ReactOnRails defined       4423  4425  4418  4441  5152    4425
    parsed A                    155   159   159   156   888     159
    parsed C-last              3953  3957  3953  3959  4692    3957
    parsed props-tag            265   159   270   267  1000     267
    inline script               265   160   270   267  1000     267
    hydrateRoot                4448  4433  4426  4466  5160    4448
    commit A                   4567  4583  4583  4586  5310    4583
    commit B                   4567  4584  4583  4586  5310    4584
    click A                    4580  4596  4599  4600  5324    4599
    clicked A                  4583  4600  4602  4603  5327    4602
    visible C-last             3969  3975  3969  3976  4709    3975
    commit C                   4567  4584  4583  4586  5310    4584
    DCL                        3955  3959  3954  3961  4694    3959
    load                       4451  4465  4458  4469  5195    4465
    runs 1,2,3,4,5: commits in order: A B C A B C
          when the inline script ran: (typeof ReactOnRails is undefined)
          final buttons: A clicks=1 | B clicks=0 | C (static) clicks=0
          rows of C in document 3400, not hidden 3400, #sec-C elements 1
          errors and warnings:
            - console.warn: Optimization opportunity: this bundle includes ~14KB of server-rendering code that browsers may not need. See https://forum.shakacode.com/t/how-to-use-diffe […]
            - console.warn: Your app (or one of its dependencies) is using an outdated JSX transform. Update to the modern JSX transform for faster performance: https://react.dev/link/ […]
```
