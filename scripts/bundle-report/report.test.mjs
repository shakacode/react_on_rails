import assert from 'node:assert/strict';
import test from 'node:test';
import { measure, markdown } from './report.mjs';

const shop = { scenario: 'shop', target: 'web', external: true, source: 'globalThis.shop = "open"' };

test('a base without a new export still compares matching entries and starts the new case at its first success', async () => {
  const base = await measure({ bundler: 'rspack', sha: 'before', cases: [shop] });
  const head = await measure({
    bundler: 'rspack',
    sha: 'after',
    cases: [
      shop,
      {
        ...shop,
        scenario: 'forms',
        source: "import { useRailsForm } from 'react-on-rails/useRailsForm'; globalThis.form = useRailsForm;",
      },
    ],
  });
  const result = markdown(head, base);
  assert.match(result, /shop.*\(0\)/);
  assert.match(result, /forms.*new baseline.*after/);
  assert.doesNotMatch(result, /forms.*\(\+?\d+\)/);
});

test('a changed fixture, toolchain or measurement method has no delta', async () => {
  const head = await measure({ bundler: 'rspack', sha: 'after', cases: [shop] });
  for (const change of [
    { rows: [{ ...head.rows[0], source: 'globalThis.shop = "closed"' }] },
    { bundler: 'webpack' },
    { versions: { ...head.versions, react: '18.0.0' } },
    { method: 0 },
  ]) {
    const result = markdown(head, { ...head, ...change, sha: 'before' });
    assert.match(result, /shop.*not comparable/);
    assert.doesNotMatch(result, /shop.*\(0\)/);
  }
  assert.doesNotMatch(markdown(head), /new baseline/);
});

test('production consumers use built package exports on the browser, HTML server and Flight server', async () => {
  const report = await measure({ bundler: 'rspack', sha: 'abc' });
  assert.match(report.versions['@rspack/core'], /^\d+\./);
  assert.match(markdown(report), /react \d+\..*react-dom \d+\./);
  assert.match(markdown(report), /Unavailable.*enableTurbo.*withDeferredRSC.*registerRSC.*prefetchRSC/);

  for (const react of ['included', 'external']) {
    const rows = report.rows.filter((row) => row.react === react);
    const web = new Map(rows.filter((row) => row.target === 'web').map((row) => [row.scenario, row]));
    for (const helper of ['createReactOutput', 'isServerRenderResult', 'buildConsoleReplay']) {
      assert.ok(web.get('Core all exports').source.includes(`react-on-rails/${helper}`), helper);
    }
    for (const pkg of ['Core', 'Pro']) {
      for (const name of [
        'registration',
        'Turbo',
        'stores',
        'getStore',
        'authenticity',
        'forms',
        'all exports',
      ]) {
        const label = `${pkg} ${name}`;
        assert.ok(web.get(label).initial.gzip > 0, label);
      }
      assert.ok(rows.some((row) => row.target === 'node' && row.scenario === `${pkg} all exports`));
    }
    for (const name of [
      'full RSC root',
      'deferred RSC root',
      'registerServerComponent',
      'prefetchServerComponent',
    ]) {
      assert.ok(web.get(`Pro ${name}`).initial.gzip > 0);
    }
    for (const { initial, total } of rows) {
      assert.ok(total.gzip >= initial.gzip);
      assert.ok(total.brotli >= initial.brotli);
    }
    assert.ok(rows.some((row) => row.target === 'flight' && row.scenario === 'Pro all exports'));
  }
});

test('tool changes suppress deltas, product versions can change', async () => {
  const head = await measure({ bundler: 'webpack', sha: 'after', cases: [shop] });
  assert.match(head.versions.typescript, /^\d+\./);
  assert.match(head.versions.terser, /^\d+\./);
  assert.match(head.versions.scheduler, /^\d+\./);
  const base = { ...head, sha: 'before', packages: { 'react-on-rails': '17.0.0' } };
  assert.match(markdown(head, base), /shop.*compared/);
  for (const tool of ['typescript', 'terser']) {
    const versions = { ...head.versions, [tool]: 'older' };
    assert.match(markdown(head, { ...base, versions }), /shop.*not comparable/);
  }
});

test('a merge report identifies the exact package tree and both input revisions', async () => {
  const head = await measure({ bundler: 'rspack', sha: 'merge', cases: [shop] });
  const summary = markdown({ ...head, tree: 'source-tree', parents: ['first-parent', 'pull-request-head'] });
  assert.match(summary, /source-tree.*first-parent.*pull-request-head/);
});
