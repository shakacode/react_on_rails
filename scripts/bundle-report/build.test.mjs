import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { brotliCompressSync, gzipSync } from 'node:zlib';
import { build } from './build.mjs';

function fixture(t, sources) {
  const dir = mkdtempSync(join(tmpdir(), 'bundle-test-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  for (const [name, source] of Object.entries(sources)) writeFileSync(join(dir, name), source);
  return dir;
}

for (const bundler of ['webpack', 'rspack']) {
  test(`${bundler} counts a shared file once across lazy branches and follows only this entry’s descendants`, async (t) => {
    const dir = fixture(t, {
      'shop.js': `globalThis.shop = () => [
        import(/* webpackChunkName: "cart" */ './cart.js'),
        import(/* webpackChunkName: "stock" */ './stock.js')
      ]`,
      'cart.js': `import './shared.js'; globalThis.pay = () => import(/* webpackChunkName: "payment" */ './payment.js')`,
      'stock.js': "import './shared.js'; globalThis.stock = true",
      'shared.js': 'globalThis.shared = true',
      'payment.js': 'globalThis.payment = true',
      'admin.js': 'globalThis.admin = () => import(/* webpackChunkName: "settings" */ "./settings.js")',
      'settings.js': 'globalThis.settings = true',
    });
    const { entries } = await build({
      bundler,
      outputPath: join(dir, 'out'),
      entry: { shop: join(dir, 'shop.js'), admin: join(dir, 'admin.js') },
      optimization: {
        runtimeChunk: 'single',
        splitChunks: { minSize: 0, cacheGroups: { shared: { name: 'shared', minChunks: 2, enforce: true } } },
      },
    });
    assert.deepEqual(entries.shop.initial.files, ['runtime.js', 'shop.js']);
    assert.deepEqual(entries.shop.total.files, [
      'cart.js',
      'payment.js',
      'runtime.js',
      'shared.js',
      'shop.js',
      'stock.js',
    ]);
    assert.deepEqual(entries.admin.total.files, ['admin.js', 'runtime.js', 'settings.js']);
    const emitted = (name) => readFileSync(join(dir, 'out', name));
    const initial = [emitted('runtime.js'), emitted('shop.js')];
    const total = [
      ...initial,
      emitted('cart.js'),
      emitted('payment.js'),
      emitted('shared.js'),
      emitted('stock.js'),
    ];
    for (const [format, compress] of Object.entries({ gzip: gzipSync, brotli: brotliCompressSync })) {
      const bytes = (files) => files.reduce((sum, file) => sum + compress(file).byteLength, 0);
      assert.equal(entries.shop.initial[format], bytes(initial));
      assert.equal(entries.shop.total[format], bytes(total));
      assert.ok(entries.shop.total[format] > entries.shop.initial[format]);
    }
  });

  test(`${bundler} measures both built registration exports with React included or externalized`, async (t) => {
    const dir = fixture(t, {
      'core.mjs': "import Rails from 'react-on-rails/client'; Rails.register({ Cart: () => null });",
      'pro.mjs': "import Rails from 'react-on-rails-pro/client'; Rails.register({ Cart: () => null });",
    });
    const entry = { core: join(dir, 'core.mjs'), pro: join(dir, 'pro.mjs') };
    const included = await build({ bundler, entry, outputPath: join(dir, 'included') });
    const external = await build({ bundler, entry, outputPath: join(dir, 'external'), external: true });
    for (const name of ['core', 'pro']) {
      assert.ok(included.entries[name].initial.gzip > 0);
      assert.ok(external.entries[name].initial.gzip > 0);
    }
    function externalizesDOM({ stats }) {
      const { modules } = stats.toJson({ all: false, modules: true, nestedModules: true });
      return modules.some((module) => module.name?.includes('external "react-dom/client"'));
    }
    assert.equal(externalizesDOM(included), false);
    assert.equal(externalizesDOM(external), true);
  });

  test(`${bundler} preserves a consumer's own dependency even when the dummy app also installs it`, async (t) => {
    const dir = fixture(t, {
      'app.mjs': "import { nestedVersion } from 'redux'; globalThis.name = nestedVersion;",
    });
    const nested = join(dir, 'node_modules/redux');
    mkdirSync(nested, { recursive: true });
    writeFileSync(join(nested, 'package.json'), JSON.stringify({ exports: './index.mjs' }));
    writeFileSync(join(nested, 'index.mjs'), "export const nestedVersion = 'local-redux';");
    const outputPath = join(dir, 'out');
    await build({ bundler, entry: { app: join(dir, 'app.mjs') }, outputPath });
    assert.match(readFileSync(join(outputPath, 'app.js'), 'utf8'), /local-redux/);
  });

  test(`${bundler} fails a broken consumer instead of reporting an unavailable scenario`, async (t) => {
    const dir = fixture(t, {
      'app.js': "import { register } from './published.js'; register({});",
      'published.js': 'export const other = 1;',
    });
    await assert.rejects(
      build({ bundler, entry: { app: join(dir, 'app.js') }, outputPath: join(dir, 'out') }),
      /register/,
    );
  });
}
