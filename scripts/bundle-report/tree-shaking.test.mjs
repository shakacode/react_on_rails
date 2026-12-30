import assert from 'node:assert/strict';
import { mkdtempSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { build } from './build.mjs';
import { productionCases } from './consumers.mjs';
import entryModules from './entry-modules.mjs';

const { chromium } = createRequire(resolve('react_on_rails_pro/spec/dummy/package.json'))('@playwright/test');
let browser;
test.after(async () => browser?.close());

async function visit(t, { outputPath, stats, entries }, { markup = '', names = ['app'], flight } = {}) {
  browser ??= await chromium.launch({ channel: 'chrome' });
  const page = await browser.newPage();
  const errors = [];
  const downloads = [];
  page.on('pageerror', (error) => errors.push(error.message));
  page.on('requestfailed', (request) => errors.push(request.url()));
  page.on('requestfinished', (request) => {
    if (request.resourceType() === 'script') downloads.push(new URL(request.url()).pathname.slice(1));
  });
  t.after(async () => {
    await page.close();
    assert.deepEqual(errors, []);
    // Check the entry chunks independently of the group's script list. Shared
    // internals may download on both pages, but each pack must be opt-in.
    for (const [name, group] of stats.compilation.entrypoints) {
      const pack = [...group.getEntrypointChunk().files].filter((file) => file.endsWith('.js'));
      assert.ok(pack.length, `No JS entry chunk for ${name}`);
      for (const file of pack) assert.equal(downloads.includes(file), names.includes(name), file);
    }
    const expected = new Set(names.flatMap((name) => entries[name].initial.files));
    assert.deepEqual(downloads.sort(), [...expected].sort());
    if (names.includes('products')) t.diagnostic(`${names.join(' + ')} downloaded ${downloads.join(', ')}`);
  });
  const files = readdirSync(outputPath);
  const context = flight ? { rscPayloadGenerationUrlPath: '/rsc_payload' } : {};
  // Emit in compiler order, deduplicating the shared runtime across script tags.
  const ordered = new Set(names.flatMap((name) => stats.compilation.entrypoints.get(name).getFiles()));
  const scripts = [...ordered].map((file) => `<script defer src="/${file}"></script>`).join('');
  await page.route('**/*', (route) => {
    const file = new URL(route.request().url()).pathname.slice(1);
    if (!file)
      return route.fulfill({
        contentType: 'text/html',
        body: `<meta name="csrf-token" content="test-token">
        <script id="js-react-on-rails-context" type="application/json">${JSON.stringify(context)}</script>
        ${markup}${scripts}`,
      });
    if (flight && file === 'rsc_payload/Recommendations') {
      // Rails prefixes each Flight record with metadata and its byte length in hex.
      return route.fulfill({ body: `{}\t${Buffer.byteLength(flight).toString(16)}\n${flight}` });
    }
    if (files.includes(file)) return route.fulfill({ path: join(outputPath, file) });
    return route.abort();
  });
  await page.goto('http://bundle.test/');
  return page;
}

function consumer(scenario, target = 'web') {
  const fixture = [...productionCases()].find(
    (c) => !c.external && c.target === target && c.scenario === scenario,
  );
  assert.ok(fixture, `Missing ${target} consumer: ${scenario}`);
  return fixture.source;
}

async function bundle(t, bundler, sources, { target, optimization, files = {} } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'tree-shaking-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const outputPath = join(dir, 'dist');
  const entry = {};
  for (const [name, source] of Object.entries(sources)) {
    entry[name] = join(dir, `${name}.mjs`);
    writeFileSync(entry[name], source);
  }
  for (const [name, source] of Object.entries(files)) writeFileSync(join(dir, name), source);
  return { outputPath, ...(await build({ bundler, entry, target, optimization, outputPath })) };
}

function includes(paths, pattern) {
  assert.ok(
    [...paths].some((path) => pattern.test(path)),
    `Missing ${pattern} in ${[...paths].join('\n')}`,
  );
}

function excludes(paths, pattern) {
  for (const path of paths) assert.doesNotMatch(path, pattern);
}

const forms = /\/(?:railsAction|useRailsForm)\.js$/;
const serverHelpers =
  /\/(?:ReactDOMServer\.cjs|(?:serverRender(?:ReactComponent|Utils)?|streamServerRenderedReactComponent)\.js|react-dom\/server[.-])/;
const serverRenderer = /\/react-dom\/cjs\/react-dom-server[.-]/;
const flightRuntime = /\/(?:react-server-dom-webpack|react-on-rails-rsc)\//;
// v17 streaming roots use rscPreparation even without a provider. Reject the
// rest of the RSC family, including independently reachable prefetch state.
const rscClient = /\/react-on-rails-pro\/lib\/(?!rscPreparation\.js$).*(?:RSC|ServerComponent)/i;
const browserDOM =
  /\/react-dom\/(?:client\.js|profiling\.js|(?:server|static)\.browser\.|cjs\/react-dom-(?:client|profiling|server(?:-legacy)?\.browser)\.)/;
const store = '<script type="application/json" data-js-react-on-rails-store="Cart">{"items":3}</script>';
const sharedRuntime = { runtimeChunk: 'single', splitChunks: { chunks: 'all', minSize: 0 } };

for (const bundler of ['webpack', 'rspack']) {
  for (const product of ['Core', 'Pro']) {
    async function isolated(t, feature, markup) {
      const result = await bundle(t, bundler, { app: consumer(`${product} ${feature}`) });
      const { initial, total } = entryModules(result, 'app');
      if (feature === 'registration') includes(initial, browserDOM);
      excludes(total, forms);
      excludes(total, serverHelpers);
      excludes(total, serverRenderer);
      excludes(total, flightRuntime);
      excludes(total, rscClient);
      return visit(t, result, { markup });
    }

    test(`${bundler} ${product} registration keeps rendering without forms, SSR or RSC`, async (t) => {
      const page = await isolated(t, 'registration');
      assert.equal(await page.evaluate(() => window.ReactOnRails.registeredComponents().has('Cart')), true);
    });

    test(`${bundler} ${product} HTML server exports include the SSR renderer`, async (t) => {
      const result = await bundle(
        t,
        bundler,
        { app: consumer(`${product} all exports`, 'node') },
        { target: 'node' },
      );
      includes(entryModules(result, 'app').total, serverRenderer);
    });

    test(`${bundler} ${product} hydrates a store without registering a component`, async (t) => {
      const page = await isolated(t, 'stores', store);
      await page.waitForFunction(() => window.ReactOnRails.getStore('Cart', false));
      assert.deepEqual(await page.evaluate(() => window.ReactOnRails.getStore('Cart').getState()), {
        items: 3,
      });
      assert.equal(await page.evaluate(() => window.ReactOnRails.registeredComponents().size), 0);
    });

    test(`${bundler} ${product} getStore alone allows a missing store`, async (t) => {
      const page = await isolated(t, 'getStore');
      assert.equal(
        await page.evaluate(() => Object.hasOwn(window, 'cart') && window.cart === undefined),
        true,
      );
    });

    test(`${bundler} ${product} authenticity alone reads the Rails CSRF token`, async (t) => {
      const page = await isolated(t, 'authenticity');
      assert.equal(await page.evaluate(() => window.csrf['X-CSRF-Token']), 'test-token');
    });

    test(`${bundler} ${product} downloads the dashboard pack only with products that need it`, async (t) => {
      const result = await bundle(
        t,
        bundler,
        {
          products: `${consumer(`${product} registration`)}
          window.ReactOnRails.register({
            Products: ({ dashboard }) => dashboard
              ? 'Products in cart: ' + window.ReactOnRails.getStore('Cart').getState().items
              : 'Products'
          });`,
          dashboard: consumer(`${product} stores`),
        },
        { optimization: sharedRuntime },
      );
      const products = entryModules(result, 'products');
      const dashboard = entryModules(result, 'dashboard');
      includes(products.initial, /\/products\.mjs$/);
      excludes(products.total, /\/dashboard\.mjs$/);
      includes(dashboard.initial, /\/dashboard\.mjs$/);
      excludes(dashboard.total, /\/products\.mjs$/);
      for (const entry of [products, dashboard]) includes(entry.initial, /\/ReactOnRails\.client\.js$/);

      const root = (dashboard) => `<div id="products"></div>
        <script type="application/json" class="js-react-on-rails-component"
          data-dom-id="products" data-component-name="Products"
          data-store-dependencies='${dashboard ? '["Cart"]' : '[]'}'>${JSON.stringify({ dashboard })}</script>`;
      const alone = await visit(t, result, { markup: root(false), names: ['products'] });
      await alone.getByText('Products', { exact: true }).waitFor();
      assert.equal(await alone.evaluate(() => window.ReactOnRails.storeGenerators().has('Cart')), false);
      const both = await visit(t, result, { markup: root(true) + store, names: ['products', 'dashboard'] });
      await both.getByText('Products in cart: 3', { exact: true }).waitFor();
    });

    test(`${bundler} ${product} forms submit with CSRF without loading the renderer`, async (t) => {
      const result = await bundle(t, bundler, { app: consumer(`${product} forms`) });
      const { initial, total } = entryModules(result, 'app');
      includes(initial, /\/react-on-rails\/lib\/railsAction\.js$/);
      includes(initial, /\/react-on-rails\/lib\/useRailsForm\.js$/);
      excludes(total, /\/react-dom\//);
      const page = await visit(t, result);
      await page.route('**/cart', (route) =>
        route.fulfill({ json: { csrf: route.request().headers()['x-csrf-token'] } }),
      );
      assert.deepEqual(
        await page.evaluate(() => window.forms.createRailsAction({ path: '/cart' })({ item: 'hat' })),
        { csrf: 'test-token' },
      );
    });
  }

  test(`${bundler} Pro RSC registration renders a Flight response`, async (t) => {
    const result = await bundle(t, bundler, { app: consumer('Pro full RSC root') });
    const { initial } = entryModules(result, 'app');
    includes(initial, flightRuntime);
    includes(initial, rscClient);
    includes(initial, browserDOM);
    const page = await visit(t, result, {
      markup: `<div id="cart"></div>
        <script type="application/json" class="js-react-on-rails-component"
          data-component-name="Cart" data-dom-id="cart">{}</script>`,
      flight: '0:"Recommended hat"\n',
    });
    await page.getByText('Recommended hat', { exact: true }).waitFor();
  });

  test(`${bundler} Flight payload excludes browser React DOM even from lazy chunks`, async (t) => {
    const result = await bundle(
      t,
      bundler,
      { app: consumer('Pro all exports', 'flight') },
      { target: 'flight' },
    );
    const { initial, total } = entryModules(result, 'app');
    includes(initial, /\/ReactOnRailsRSC\.js$/);
    includes(initial, /\/react-server-dom-webpack\/server\.node\.js$/);
    excludes(total, browserDOM);
  });

  test(`${bundler} rejects eager and nested lazy form leaks only in the affected entries`, async (t) => {
    const registration = consumer('Core registration');
    const result = await bundle(
      t,
      bundler,
      {
        clean: `${registration} window.more = () => import("./other.mjs");`,
        eager: `${registration} import "./forms.mjs";`,
        lazy: `${registration} window.more = () => import("./step.mjs");`,
      },
      {
        optimization: sharedRuntime,
        files: {
          'other.mjs': 'window.other = true;',
          'step.mjs': 'window.next = () => import("./forms.mjs");',
          'forms.mjs': consumer('Core forms'),
        },
      },
    );
    const clean = entryModules(result, 'clean');
    const eager = entryModules(result, 'eager');
    const lazy = entryModules(result, 'lazy');
    includes(clean.total, /\/other\.mjs$/);
    excludes(clean.total, forms);
    excludes(lazy.total, /\/other\.mjs$/);
    excludes(lazy.initial, forms);
    assert.throws(() => excludes(eager.initial, forms), { actual: forms });
    assert.throws(() => excludes(lazy.total, forms), { actual: forms });
  });

  test(`${bundler} detects standalone RSC and SSR helpers behind dynamic imports`, async (t) => {
    const result = await bundle(t, bundler, {
      app: `${consumer('Pro registration')}
        window.loadError = () => import('react-on-rails-pro/ServerComponentFetchError');
        window.loadSSR = () => import('react-on-rails-pro/tanstack-router').then(m => m.serverRenderTanStackAppAsync);`,
    });
    const { initial, total } = entryModules(result, 'app');
    excludes(initial, rscClient);
    excludes(initial, serverHelpers);
    assert.throws(() => excludes(total, rscClient), { actual: /\/ServerComponentFetchError\.js$/ });
    assert.throws(() => excludes(total, serverHelpers), { actual: /\/tanstack-router\/serverRender\.js$/ });
  });
}
