# Production consumer sizes

From the repository root, use the Node version in `.tool-versions` and the pinned pnpm version.

```sh
pnpm install --frozen-lockfile
pnpm run build
node --test scripts/bundle-report/*.test.mjs
node scripts/bundle-report/cli.mjs --bundler webpack
node scripts/bundle-report/cli.mjs --bundler rspack
```

Each command prints Markdown and writes Markdown and JSON to `tmp/bundle-report/`. Use
`--out DIR` to retain a run. Use clean revisions for comparisons. The SHA identifies
`HEAD`, so local edits and stale package builds can invalidate a comparison.

## Test tree shaking

After the install and build above, run `node --test scripts/bundle-report/tree-shaking.test.mjs`
to check both compilers. The Rspack leg of the Bundle Size workflow includes
this suite via `*.test.mjs`. Both environments need the Pro dummy app's
Playwright and Google Chrome. Each visit uses a fresh browser context.
Playwright serves the emitted scripts and static HTML with Rails markup.
It checks completed downloads against both the requested entry chunks and the
full initial file list. Missing fixtures, build errors and browser failures
fail the suite.

`entryModules(result, name)` takes a `build()` result and an entry name. Its
`initial` and `total` sets contain normalized module paths from the corresponding
emitted files, including concatenated modules. Check exclusions against `total`
to catch unused lazy code. The negative controls add the forms consumer to Core
registration directly and behind two dynamic imports. A Pro control loads the
RSC error helper and TanStack server renderer lazily. Enabled consumers submit a Rails
action with a CSRF header, render a controlled Flight response in the browser
and retain the server renderer in the HTML builds.

The v17 products page omits the dashboard **pack**. Both still share client
internals, including store coordination. Flight can include React DOM's
`client.react-server.js` stub. The browser renderer must stay out.

Extend the cases with the corresponding v18 exports as they land in #5411.

- With named registration and stores (#5423, #5424, #5426), exclude store
  initialization from plain registration, rendering from store-only packs and
  both from standalone lookup. Keep lightweight coordination and Pro streaming.
- With navigation opt-ins (#5425), logging and error handlers (#5427), and
  manual rendering and hydration (#5428), prove each is absent when unused
  and exercise its enabled consumer.
- With independent authenticity helpers (#5430), exclude rendering, navigation
  and stores. With explicit RSC roots and prefetch (#5431–#5433), distinguish
  deferred runtime downloads from features absent across all chunks.

## What the report measures

Each row builds an isolated, minified consumer of the workspace packages through
their public export maps. The Pro dummy app supplies both compilers and one React
and Flight dependency set. External mode excludes React, React DOM and their
subpaths, including both JSX runtimes. It leaves other dependencies in the bundle.

Initial includes the entry's synchronous JS files. Total includes those files and
all reachable async descendants. A file shared across paths counts once per entry.
Each file is compressed independently using Node's default gzip and Brotli settings.
JSON includes the filenames and consumer source. Sizes describe emitted assets,
not browser requests or execution time.

- Web registration uses the current default `/client` export with no RSC opt-in.
  Turbo adds `setOptions` with Turbo enabled. Stores, lookup, authenticity and
  forms have independent fixtures. Both Pro RSC roots register a cart containing
  a route. The full root wraps it for SSR. The deferred root imports the default
  provider and sets `ssr` to false. Server Component registration and prefetch
  have separate fixtures.
- All-exports rows keep the target's public runtime namespaces live. Browser
  uses `/client`, Node HTML uses the root and Flight uses the Pro root with
  `react-server`. Tooling, internal imports, compatibility aliases and entry
  points for other targets are excluded. Node results are compilation checks.
- The report lists unavailable v18 opt-ins. Add each new consumer to
  `consumers.mjs` under its own scenario name when the export lands. Remove its
  unavailable note then. A failed build of any enabled consumer fails the run.
  `productionCases()` exposes the sources and `build()` accepts multiple entries
  and returns the entry files and native stats, including access to nested modules.

## Compare revisions

Run each revision's own commands above, saving the base JSON in a directory outside
the checkout. At the candidate revision, for example, run

```sh
node scripts/bundle-report/cli.mjs --bundler webpack --base "$BASE_DIR/webpack.json"
node scripts/bundle-report/cli.mjs --bundler rspack --base "$BASE_DIR/rspack.json"
```

Bundle Size CI compares the merge commit with its first parent. It uses the same
branch skip as size-limit and uploads both revisions' JSON and the Markdown summary.
The PR merge SHA can expire. Retain the reported tree and parent SHAs with the
artifact to identify the inputs and verify a reconstructed merge. A failed base
build leaves the candidate report standalone and fails the job after upload.
There are no byte budgets here. A base predating the reporter has zero rows.
A new scenario starts at its first successful measurement. Save that artifact for
long-term comparisons. Deltas require the same scenario, source, target, React
mode, bundler, dependency versions and method. Increment `method` in `report.mjs`
when changing the measurement protocol. Product packages are the subject of the
comparison and can change version.

## Preserve the last v17 result

Keep the existing size-limit measurements separate. The original job archives
its base SHA, Node version, config and original results when the PR's config
matches the base. Once the final v17 commit on main is known, use a trusted,
maintainer-controlled Bundle Size run for both downloads and log recovery.
Save the Bundle Size run ID (`RUN_ID`) and its checkout's merge SHA (`MERGE_SHA`)
while the source PR is open. GitHub can replace the merge ref on the next push.
Check both parents because several runs can share the same base. The run's
`head_sha` identifies the PR head, the merge commit's second parent.
A PR can change the workflow that prints the SHA and produces the artifact.
CI also selects pnpm from the PR's root `package.json` before checking out
the base. Verify the pnpm pin, workflow and runtime setup against the
trusted revision before relying on either source.

```sh
sha=$(git rev-parse --verify "$LAST_V17^{commit}") &&
  pr_head=$(gh api "repos/shakacode/react_on_rails/actions/runs/$RUN_ID" |
    jq -er 'select(.event == "pull_request" and .path == ".github/workflows/bundle-size.yml") | .head_sha') &&
  test "$(git show -s --format=%P "$MERGE_SHA")" = "$sha $pr_head" &&
  pin=$(git show "$sha:package.json" | jq -er '.packageManager | select(startswith("pnpm@"))') &&
  test "$(git show "$MERGE_SHA:package.json" | jq -r .packageManager)" = "$pin" &&
  git diff --exit-code "$sha" "$MERGE_SHA" -- .github/workflows/bundle-size.yml \
    .github/actions/read-tool-versions bin/read-tool-version .tool-versions \
    .minimum.tool-versions .size-limit.json
```

If any check fails, reject that run. Download before the artifact expires.

```sh
gh run download "$RUN_ID" --repo shakacode/react_on_rails --name "size-limit-$sha" --dir "tmp/v17-$sha"
record="tmp/v17-$sha/size-limit.json"
jq -e --arg sha "$sha" '.sha == $sha and (.sizes | length > 0)' "$record"
diff -u <(git show "$sha:.size-limit.json" | jq -S .) <(jq -S .config "$record")
jq '.sizes[] | {name, size}' "$record"
```

Check that each original gzip and Brotli row is present. Retain the verified
record with the release evidence and the run URL.

If the artifact has expired, recover the base SHA and original JSON from CI
logs only when the **same job attempt** shows a successful upload of
`size-limit-$sha`. That upload runs only after the base and candidate configs
match byte for byte. The job prints sizes even for changed imports with
identical row names. Without proof of a match, leave the historical result
unknown. Do not substitute a moving branch tip or consumer sizes.
