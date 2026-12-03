# Survey: what exists on `main` that PPR would sit on

- **Commit surveyed:** `6898d6cdf` (`main`, 2026-12-03)
- **Method:** read-only pass over the checked-out tree by a subagent. No PPR plan, doc, issue or PR was opened; PPR-named files are listed by path only (section 7).
- **Re-checked by hand after the survey:** no `prerender`/`resume` call sites in shipped source (section 3), the React export table for 19.0.7 and 19.3.1 (section 6), the `react-on-rails-rsc` 19.3.2 export list (section 6), the PPR-named tracked files (section 7), and commit authors (section 8). Everything else is as reported by the subagent with its `path:line` citations, not independently re-read.
- Paths are relative to the repo root.

## Short version

- Streaming (`renderToPipeableStream`), RSC, several caches and async props all exist on `main`.
- Nothing on `main` calls React's `prerender` or `resume` APIs.
- React 19.3.1 (used by the Pro packages and the Pro test app) exports the full `prerender` / `resume` family. React 19.0.7 (what the root workspace pin `~19.0.4` resolves to) does not export `resume`.
- No public `postpone` API exists in any of these stable React builds.
- The `react-on-rails-rsc` package (separate repo) has no static/prerender entry point, although the `react-server-dom-webpack@19.3.1` it wraps does export `./static`.
- PPR plan, analysis and experiment files **are** tracked on `main` (section 7), even though no PPR implementation is.

## 1. Repo layout

- **One repo, open-source and Pro together.** `LICENSE.md:5-24`: `react_on_rails/` and `packages/react-on-rails/` are MIT. `react_on_rails_pro/`, `packages/react-on-rails-pro/` and `packages/react-on-rails-pro-node-renderer/` are under the commercial Pro license. Pro was merged in with full history (`e1f49175e`, Sep 2025) and the repo was reorganised into these two product folders (`b50a74d90`, Nov 2025). Pro source files carry license headers telling AI agents not to copy them.
- **Gems** (both at 17.0.0.rc.6):
  - `react_on_rails/react_on_rails.gemspec` depends on execjs, connection_pool, shakapacker.
  - `react_on_rails_pro/react_on_rails_pro.gemspec:52-62` depends on async, async-http, execjs, jwt, nokogiri, react_on_rails.
  - Renderer protocol version is `"2.0.0"` (`react_on_rails_pro/lib/react_on_rails_pro/version.rb:18`).
- **npm workspaces** (`pnpm-workspace.yaml`, all 17.0.0-rc.6):
  - `react-on-rails`: open-source runtime.
  - `react-on-rails-pro`: uses the `react-server` export condition; `.` resolves to `lib/ReactOnRailsRSC.js` for the RSC bundle, `lib/ReactOnRails.node.js` for Node, `lib/ReactOnRails.full.js` otherwise.
  - `react-on-rails-pro-node-renderer`: the Node renderer.
  - `create-react-on-rails-app`.
- **Node renderer**: `packages/react-on-rails-pro-node-renderer/src/`. A Fastify server with workers (`worker.ts`, `master.ts`). Each worker evaluates bundles in Node `vm` contexts (`worker/vm.ts`). The open-source gem has no Node renderer; it renders through ExecJS (`react_on_rails/lib/react_on_rails/server_rendering_pool/ruby_embedded_java_script.rb`).
- **Test apps**: `react_on_rails/spec/dummy` (open source), `react_on_rails_pro/spec/dummy` (Pro, with three webpack bundles: client, server, RSC), `react_on_rails_pro/spec/execjs-compatible-dummy` (React 18).
- **`react-on-rails-rsc` is not in this repo.** Its package.json points to `git+https://github.com/shakacode/react_on_rails_rsc.git`. It is commercially licensed and wraps `react-server-dom-webpack ~19.3.1`.

## 2. Request path, end to end

**Shared Ruby start for all three paths:** `react_component` (`react_on_rails/lib/react_on_rails/helper.rb:103`) → `internal_react_component` (`:833`) → `server_rendered_react_component` (`:1021`) → `ServerRenderingJsCode.server_rendering_component_js_code` (`:1048`).

**The request is JavaScript source, not data.** Rails builds a self-invoking JS string that gets evaluated on the other side:

- Open source: `react_on_rails/lib/react_on_rails/server_rendering_js_code.rb:36-50`.
- Pro: `react_on_rails_pro/lib/react_on_rails_pro/server_rendering_js_code.rb:129-183`. It picks the JS entry function at `:131-140` and embeds props, `railsContext` and an optional `generateRSCPayload` function.

### a. Non-streaming SSR (`react_component(..., prerender: true)`)

1. Choose the evaluator. `server_rendering_pool.rb:11-23` → Pro `ProRendering.exec_server_render_js` (`pro_rendering.rb:32-41`, may go through the prerender cache) → `NodeRenderingPool.exec_server_render_js` (`node_rendering_pool.rb:64-69`) → `RubyEmbeddedJavaScript.exec_server_render_js` (`ruby_embedded_java_script.rb:91-117`) → `eval_js`.
   - Open source: `ExecJS` context `eval` (`:145-149`).
   - Pro: `NodeRenderingPool.eval_js` (`node_rendering_pool.rb:110`).
2. HTTP to the renderer. `Request.render_code` (`request.rb:93`) → `perform_render_request` (`:334`).
   - The body is the raw JS string with content-type `application/vnd.react-on-rails.render-request+javascript`; metadata travels as `x-react-on-rails-pro-*` headers (`:346-368`).
   - Transport is async-http, HTTP/2 cleartext when configured (`renderer_http_client.rb:605-617`).
   - Endpoint: `POST /bundles/:bundleHash/render/:requestId` (`node_rendering_pool.rb:185-193`).
   - A 410 response means "upload the bundle"; Rails retries with the bundle attached (`:121-125`).
3. Renderer side. `worker.ts:778` → `normalizeRawRenderRequest` (`:500`) → `handleRenderRequest` (`worker/handleRenderRequest.ts:286`) → `buildExecutionContext` (`worker/vm.ts:1017`) → `vm.runInContext(renderingRequest, context)` (`vm.ts:1123`).
4. JS entry and React API. `ReactOnRails.serverRenderReactComponent` (`packages/react-on-rails/src/capabilities/ssr.ts:27`) → `renderToString` (`packages/react-on-rails/src/serverRenderReactComponent.ts:47,56`).
5. Way back. Result is a length-prefixed string `<metadata JSON>\t<hex length>\n<html>` (`serverRenderUtils.ts:80-101`). Promise results are awaited (`vm.ts:1181-1186`). The renderer returns 200 with that body (`handleRenderRequest.ts:131-139`). Rails parses it with `parse_render_result` (`ruby_embedded_java_script.rb:481`) and `LengthPrefixedParser.parse_one_chunk_result` (`react_on_rails/lib/react_on_rails/length_prefixed_parser.rb:29`).
6. Rails output. `build_react_component_result_for_server_rendered_string` (`helper.rb:689-714`) produces a `<div id=dom_id>` with the HTML, a JSON props `<script class="js-react-on-rails-component">` (`react_on_rails/lib/react_on_rails/pro_helper.rb:7-41`), and a one-time railsContext script (`helper.rb:800-814`). The result is an html_safe string placed into a normally rendered view.

### b. Streaming SSR (`stream_react_component`, Pro only)

1. The controller calls `stream_view_containing_react_components` (`react_on_rails_pro/lib/react_on_rails_pro/concerns/stream.rb:220`). It includes `ActionController::Live` (`:76`) and sets up an `Async::Barrier` plus an output queue (`:263-266`).
2. The helper `stream_react_component` (`react_on_rails_pro/app/helpers/react_on_rails_pro_helper.rb:184`) calls `consumer_stream_async` (`:1821`) and `internal_stream_react_component` (`:1963`, render mode `:html_streaming`), then the same `internal_react_component` path as above. The JS entry is `streamServerRenderedReactComponent`, or `serverRenderReactComponent` when streaming isn't supported (`server_rendering_js_code.rb:19-21`).
3. Ruby → renderer. `NodeRenderingPool.eval_streaming_js` (`node_rendering_pool.rb:71`) → `Request.render_code_as_stream` (`request.rb:101`) → `StreamRequest` (`stream_request.rb:149`), same `/render` endpoint.
4. Renderer side. `runInVM` gets a Readable back (`vm.ts:1136-1179`), and `prepareResult` returns `{stream}` (`handleRenderRequest.ts:121-128`).
5. JS and React API. `streamServerRenderedComponent` (`packages/react-on-rails-pro/src/streamingUtils.ts:412`) → `renderToPipeableStream` (`streamServerRenderedReactComponent.ts:194`). On `onShellReady` the output is piped through `injectRSCPayload` (`:225-246`). Each React chunk becomes one length-prefixed frame (`streamingUtils.ts:203-229`).
6. Way back to Rails. Frames are parsed with `LengthPrefixedParser` (`stream_request.rb:203`). The first chunk gets the wrapper div and props script; later chunks get only HTML plus console replay (`react_on_rails_pro_helper.rb:2037-2068`).
7. Rails output. The first chunk is returned inline into the template (via a promise). Later chunks go to `@main_output_queue` (`:1955-1961`). The controller writes `render_to_string` output first (`stream.rb:282-284`), then drains the queue to `response.stream` (`:474-489`).
8. Variant: `buffered_stream_react_component` (`helper.rb:212`) collects every chunk into one string and needs no `ActionController::Live`.

### c. React Server Components

- **Two bundles, one request string.** With RSC on, the JS entry is chosen at runtime: `ReactOnRails.isRSCBundle ? 'serverRenderRSCReactComponent' : 'streamServerRenderedReactComponent'` (`server_rendering_js_code.rb:132-135`).
- **The SSR bundle asks the RSC bundle for the payload.** The SSR bundle gets a `generateRSCPayload` function that rewrites the same request string with a new component and props, then calls `runOnOtherBundle(rscBundleHash, …)` (`:60-75`). `runOnOtherBundle` is injected into the VM per request (`vm.ts:1117-1120`).
- **Flight payload generation.** In the RSC bundle, `serverRenderRSCReactComponent` (`packages/react-on-rails-pro/src/capabilities/proRSC.ts:202`) calls `react-on-rails-rsc/server.node` → `buildServerRenderer(clientManifest).renderToPipeableStream` (`cache/manifestLoaderServer.ts:50-52`, `proRSC.ts:166-167`).
- **SSR of server components.** `registerServerComponent` wraps each component in `<RSCRoute>` (`registerServerComponent/server.tsx:40-49`). `getReactServerComponent.server.ts:111` gets the stream through `RSCRequestTracker.getRSCPayloadStream`, which tees it (`RSCRequestTracker.ts:278-367`):
  - one copy goes to `createFromNodeStream` from `react-on-rails-rsc/client.node` (`getReactServerComponent.server.ts:43,71`) and feeds the HTML render;
  - the other goes to `injectRSCPayload`.
- **Embedding in HTML.** `injectRSCPayload` (`injectRSCPayload.ts:1655`, `:1992-2065`) writes `<script>` tags that create and push to `(self.REACT_ON_RAILS_RSC_PAYLOADS||={})[key]||=[]` (`:39-41,63-76`). The key is component name + props hash + domNodeId (`utils.ts:57-64`).
- **Client hydration.** The browser entry is `wrapServerComponentRenderer/client.tsx`. `getReactServerComponent.client.ts:429-438` reads the embedded array and feeds it to `createFromReadableStream` (`react-on-rails-rsc/client.browser`, `:315-389`). Then `hydrateRoot` runs if server HTML exists (`client.tsx:164`; `hasServerRenderedContent.ts`).
- **Fetching instead of embedding** (navigation or refetch). `fetchRSC` does `GET /<rsc_payload_generation_url_path>/:component_name?props=…` (`getReactServerComponent.client.ts:241-284`).
  - Server side: route `routes.rb:18-24` → `RSCPayloadRenderer#rsc_payload` (`concerns/rsc_payload_renderer.rb:25-56`) → `rsc_payload.text.erb` → `rsc_payload_react_component` (`helper.rb:310`, render mode `:rsc_payload_streaming`, `:1974-1990`). That request goes to the RSC bundle hash (`node_rendering_pool.rb:185-193`) and streams `application/x-ndjson` length-prefixed frames, which the client parses (`getReactServerComponent.client.ts:86-184`).

## 3. Which React server APIs are called, and where

| API                                                                               | Call sites                                                                                                                                                                                                                                                                   |
| --------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `react-dom/server` `renderToString`                                               | `packages/react-on-rails/src/serverRenderReactComponent.ts:47,56`; `handleError.ts:9` (via `ReactDOMServer.cts:4`)                                                                                                                                                           |
| `react-dom/server` `renderToPipeableStream`                                       | `packages/react-on-rails-pro/src/streamServerRenderedReactComponent.ts:194`; capability check only at `capabilities/proStreaming.ts:30`                                                                                                                                      |
| `react-on-rails-rsc/server.node` (`buildServerRenderer().renderToPipeableStream`) | `proRSC.ts:166`; `cache/unstable_cache.ts:102`; `handleErrorRSC.ts:17,41`                                                                                                                                                                                                    |
| `react-on-rails-rsc/client.node` (`buildClientRenderer().createFromNodeStream`)   | `getReactServerComponent.server.ts:43,71`; `cache/manifestLoader.ts:49-52`; `unstable_cache.ts:71,86,152`                                                                                                                                                                    |
| `react-on-rails-rsc/client.browser` (`createFromReadableStream`)                  | `getReactServerComponent.client.ts:17,173,377`; `registerDefaultRSCProvider.client.tsx:33`                                                                                                                                                                                   |
| `react-dom/client` `hydrateRoot` / `createRoot`                                   | `packages/react-on-rails/src/reactApis.cts:81,90`; `wrapServerComponentRenderer/client.tsx:164,170`                                                                                                                                                                          |
| `react-dom/static` (any), `resume`, `resumeToPipeableStream`                      | **No calls** in `packages/*/src` or Ruby (re-checked by grep). Only a jest module mapping (`packages/react-on-rails-pro/jest.config.js:85`), a resolution test (`scripts/check-react-server-resolution.test.mjs:90-111`), and `internal/analysis/experiments/**` (not read). |

## 4. Caching that exists today

### Pro, Ruby side

- **View-level component cache.** Helpers: `cached_react_component`, `cached_react_component_hash`, `cached_async_react_component`, `cached_stream_react_component`, `cached_buffered_stream_react_component`, `cached_static_rsc_component` (`react_on_rails_pro_helper.rb:106,137,467,346,357,390`).
  - Stores rendered HTML in `Rails.cache`; props are passed as a block so they're only evaluated on a miss.
  - Key (`react_on_rails_pro/lib/react_on_rails_pro/cache.rb:193-209`): `"ror_component"`, gem versions, plus server and RSC bundle hashes when prerendering (`:151-161`), a dependency-globs digest (`:163-173`), a CSP-nonce partition segment, the component name, and the user's `cache_key`.
  - Streaming hits read an array of chunks and replay them (`helper.rb:1601-1656`). Misses write after the stream completes and never cache errored renders (`:1669-1705`, `concerns/stream.rb:21-56`).
  - The buffered and static-RSC variants add `"buffered_stream_react_component"` / `"static_rsc_component"` to the key (`:372`, `:1086`).
  - The static-RSC variant strips the embedded RSC payload scripts before caching (`:1203-1227`).
- **CSP nonce handling for cached HTML.** Cached renders use a placeholder nonce, swapped for the live request's nonce on every response (`helper.rb:43-76,555-600`).
- **Prerender cache** (enabled by `config.prerender_caching`).
  - Key: `base_cache_key("ror_pro_rendered_html")` + MD5 of the JS request string, with random dom ids removed (`server_rendering_pool/pro_rendering.rb:44-60,115-129`).
  - Non-streaming uses `Rails.cache.fetch` (`:77`). Streaming uses `StreamCache` (`:93-113`, `stream_cache.rb:33-56`), which also rewrites the dom id on cached chunks.
  - Skipped when async props are used (`pro_rendering.rb:64-68`).
- **Cache tags and invalidation.**
  - `cache_tags:` option on the helpers.
  - `ReactOnRailsPro.revalidate_tag(s)` (`react_on_rails_pro.rb:61,69`) → `Cache.revalidate_tags` (`cache.rb:98`) → `Cache::TagIndex` (`cache/tag_index.rb`, index keys prefixed `rorp:tag:v1:`; best effort, so entries also need an expiry).
  - `Cache::Revalidates` ActiveRecord concern triggers revalidation from `after_commit` (`cache/revalidates.rb:20-60`).

### Pro, JS side (RSC bundle only)

- `unstable_cache(fn, {id, revalidate, kind})` (`packages/react-on-rails-pro/src/cache/unstable_cache.ts`). Caches the Flight bytes of a sub-tree; a hit is replayed through `createFromNodeStream`.
- Key: sha256 of BUILD_ID + id + serialized args (`cache/buildCacheKey.ts:87`).
- Storage handlers: in-memory LRU, Redis, tiered (`cache/index.ts`). Exported only under the `react-server` condition.

### Other

- A client-side LRU cache of RSC payload promises (`RSCProviderCache.ts`). Inferred from the file name and commit `80dbe0378`; not read.
- `pre_seed_renderer_cache` / `renderer_cache_path` cache bundles on the renderer, not rendered output.

## 5. Async props / incremental rendering

What it does: a React Server Component can await props that Rails sends after rendering has started.

1. `stream_react_component_with_async_props(name) { |emit| emit.call("users", …) }` (`helper.rb:238`) requires RSC and sets `async_props_block`.
2. The JS request gets `addAsyncPropsCapabilityToComponentProps`, which adds `getReactOnRailsAsyncProp` to props (`server_rendering_js_code.rb:103-120`, `proRSC.ts:210-223`).
3. Ruby opens a two-way request to `POST …/incremental-render/…` with content-type `application/x-ndjson` (`node_rendering_pool.rb:77-96`, `request.rb:146-203`).
   - Line 1: `{renderingRequest, onRequestClosedUpdateChunk, …}`.
   - Each `emit.call` sends `{bundleTimestamp, updateChunk: "<JS calling asyncPropsManager.setProp(...)>"}` (`async_props_emitter.rb:174-226`).
   - Closing the request body triggers `endStream`, which rejects any props still unresolved.
4. The renderer runs each update chunk in the same per-request `sharedExecutionContext` (`worker/handleIncrementalRenderRequest.ts:205-358`, `vm.ts:1072`). `AsyncPropsManager` resolves the promise React suspended on (`AsyncPropsManager.ts:100-147`).
5. Pull mode (`push_props:`): the renderer sends `propRequest` / `renderComplete` control frames back on the response stream (`handleIncrementalRenderRequest.ts:239-310`, `stream_request.rb:119,257-275`).
6. On the RSC payload endpoint, async props come from the `config.register_async_props` registry (`rsc_payload_renderer.rb:102-140`).
7. Related but separate: `async_react_component` renders several non-streamed components concurrently via `AsyncRendering` (`helper.rb:430`).

## 6. React versions and available APIs

### Pins

- Root workspace: `react`/`react-dom ~19.0.4`, `react-on-rails-rsc 19.0.5` (`package.json:72-74`).
- pnpm overrides (`package.json:135-151`):
  - Pro package, node renderer and Pro dummy app: React 19.3.1, `react-on-rails-rsc 19.3.2`, `react-server-dom-webpack 19.3.1`.
  - Open-source dummy app: `^19.2.0`.
  - The `app` package: `^18.3.1`.
- execjs dummy app: `^18.3.1`.
- Peer ranges: `react-on-rails` `react >=16`; `react-on-rails-pro` `react >=16`, `react-on-rails-rsc >=19.2.1 <20.0.0`.
- Lockfile resolves React 18.3.1, 19.0.7, 19.2.7 and 19.3.1 (`pnpm-lock.yaml:8572-8692`).

### How the exports were inspected

This worktree has no `node_modules`. The exact lockfile versions were extracted from the pnpm v10 store (`~/.local/share/pnpm/store/v10`) and loaded with `require`. Matching was by name@version; tarball integrity was not cross-checked against the lockfile. The 19.0.7 and 19.3.1 columns were re-run by hand afterwards with the same result.

| Export                                              | 19.0.7 | 19.2.7 | 19.3.1 |
| --------------------------------------------------- | ------ | ------ | ------ |
| `react-dom/static` `prerender`                      | no     | yes    | yes    |
| `react-dom/static` `prerenderToNodeStream`          | yes    | yes    | yes    |
| `react-dom/static` `resumeAndPrerender`             | no     | yes    | yes    |
| `react-dom/static` `resumeAndPrerenderToNodeStream` | no     | yes    | yes    |
| `react-dom/server` `resume`                         | no     | yes    | yes    |
| `react-dom/server` `resumeToPipeableStream`         | no     | yes    | yes    |
| `react` `unstable_postpone` / `postpone`            | no     | no     | no     |

React DOM contains internal postpone handling code, but no public postpone API is exported in these stable builds.

### `react-on-rails-rsc` exports

- 19.3.2: `./client` (node/browser), `./client.browser`, `./client.node`, `./server.node`, `./server` (`react-server` → `flight-server.*`), `./WebpackPlugin`, `./WebpackLoader`, `./RSCReferenceDiscoveryPlugin`, `./RspackPlugin`, `./RspackLoader`, `.`, `./package.json`.
- 19.0.5: same keys, but `./server` maps to `dist/react-server-dom-webpack/*`.
- Neither version has a static or prerender entry, and their `dist/*.js` files don't mention `prerender` or `resume`.
- The underlying `react-server-dom-webpack@19.3.1` does export `./static`, `./static.node`, `./static.edge` and `./static.browser`.

## 7. PPR remnants on `main` (paths only, contents not read)

On this branch, `internal/planning/ppr-plan.md`, the four `internal/analysis/ppr-*.md` files and the whole
`internal/analysis/experiments/` folder were deleted after this survey, together with their lint-ignore entries.
The other files listed below only mention PPR in passing and were left as they are.

### Shipped source (real mentions)

- `packages/react-on-rails-pro/src/cache/buildIdProvider.ts:67`: a comment that lists "PPR resume" among RSC entry points.
- `eslint.config.ts:91`, `.prettierignore:34,45`: ignore entries for the PPR experiment files.
- `.github/actions/claude-review-report/verify.test.cjs:109`: a test string containing the branch name `ppr-event-logger`.

### Plans, analysis, experiments

- `internal/planning/ppr-plan.md`, `internal/planning/CONTEXT.md`
- `internal/analysis/ppr-rsc-payload-by-example.md`, `ppr-settle-by-example.md`, `ppr-settle-criterion-findings.md`, `ppr-spike-findings.md`
- `internal/analysis/nextjs-turbopack-rsc-vs-react-on-rails-pro.md`, `nextjs-vs-react-on-rails-pro-async-streaming.md`, `scroll-priority-candidate-evaluation-2026-08-02.md`
- `internal/analysis/experiments/multi-round-resume/*` (4 jsx, README, package.json)
- `internal/analysis/experiments/settle-criterion/*` (`01`–`15` `.mjs`, README, package.json)
- `internal/agent-evals/pro-app-buildability/runs/final-codex-06d962d0-1/command-evidence.json`
- `docs/pro/react-server-components/nextjs-comparison.md`, `docs/pro/react-server-components/images/react-cache-vs-prop-drilling.svg`
- `llms-full-pro.txt`, `ROADMAP.md`

### False positives (checked)

- Uppercase words containing "PPR" (APPROVED, SUPPRESS, APPROACH) in benchmark, release and ledger scripts.
- Two binary `OpenSans-Light.ttf` fonts.
- Nine minified `server-bundle*.js` test fixtures under `packages/react-on-rails-pro-node-renderer/tests/fixtures/`; some contain bundled React internals such as `resumeToPipeableStream`.

## 8. Notable rendering-pipeline commits since 2024-12-01

1,956 commits in total; 484 match rendering keywords. Selected:

| Date       | Commit      | Subject                                                                              |
| ---------- | ----------- | ------------------------------------------------------------------------------------ |
| 2025-01-16 | `846d02dd9` | Separate streamServerRenderedReactComponent from ReactOnRails (#1680)                |
| 2025-03-08 | `4dee1ff3c` | Add support for RSC (#1644)                                                          |
| 2025-06-16 | `c3f432bb8` | Use RSC payload to render server components on server (#1696)                        |
| 2025-06-18 | `236e47557` | Refactor the component that embeds the RSC payload into the HTML stream (#1738)      |
| 2025-08-22 | `e83402310` | Cache streamed components (#548)                                                     |
| 2025-09-08 | `ddc7600a4` | Add cached_stream_react_component helper (#549)                                      |
| 2025-09-25 | `e1f49175e` | Merge react_on_rails_pro repository via git subtree                                  |
| 2025-10-30 | `43accf328` | Better RSC payload error handling; drop react-dom/server from the RSC bundle (#1888) |
| 2025-11-16 | `4ffba19dc` | Concurrently drain streaming fibers (#2015)                                          |
| 2025-11-24 | `b50a74d90` | Restructure monorepo with two top-level product directories (#2114)                  |
| 2025-11-28 | `35c477b56` | Add async_react_component and cached_async_react_component helpers (#2139)           |
| 2026-05-18 | `814c19c50` | Async props & incremental RSC rendering + length-prefixed streaming protocol (#2903) |
| 2026-05-25 | `475807816` | Migrate HTTP transport from HTTPX to async-http (#3320)                              |
| 2026-05-30 | `ceb7d8c94` | Add unstable_cache for RSC fragment caching (#3325)                                  |
| 2026-06-02 | `7d0db4c6f` | `RSCRoute ssr={false}` skips initial RSC payload generation (#3318)                  |
| 2026-06-08 | `d5d5e65d8` | Share unstable_cache across renderer workers via Redis (#3705)                       |
| 2026-06-14 | `848e23bda` | Declarative cache_tags revalidation for Pro fragment caching (#3964)                 |
| 2026-06-17 | `84d82c563` | Abort in-flight SSR/RSC render on client disconnect (#4093)                          |
| 2026-06-21 | `c32a19d84` | Bidirectional streaming for async props, pull mode (#4048)                           |
| 2026-06-30 | `edb02c7c6` | Buffered RSC rendering helpers for static pages (#4268)                              |
| 2026-07-02 | `ca28fe8a2` | Cached static RSC helper and diagnostics (#4386)                                     |
| 2026-07-23 | `5246202de` | Raw request bodies to avoid render-request escaping (#4579)                          |
| 2026-09-03 | `0b9b51436` | Rebind prerender-cached streams to the current dom id (#4996)                        |
| 2026-09-27 | `60bf95d5c` | Support React 19.3 with react-on-rails-rsc 19.3.1-rc.0 (#5094)                       |
| 2026-09-30 | `b58214f5a` | Re-stamp CSP nonces on cached component cache hits (#5025)                           |
| 2026-10-21 | `1b7edcfe5` | Skip the request-digest MD5 on uncached Pro renders (#5223)                          |
| 2026-10-29 | `c54769ef2` | Re-stamp only framework-emitted CSP nonces on cache hits (#5270)                     |
| 2026-11-06 | `20a16876a` | Build Node renderer VM contexts with DONT_CONTEXTIFY (#5313)                         |
| 2026-11-30 | `3d88d5648` | Buffer incremental-render NDJSON lines in linear time (#5360)                        |

## Not determined

- `RSCProviderCache.ts`, the TanStack Router server-render internals, and the rolling-deploy bundle staging code were not read beyond their entry points.
