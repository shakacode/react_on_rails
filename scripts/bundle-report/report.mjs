import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { isDeepStrictEqual } from 'node:util';
import { build, environment } from './build.mjs';
import { productionCases, unavailable } from './consumers.mjs';

export async function measure({ bundler, sha, cases = productionCases() }) {
  const rows = [];
  mkdirSync('tmp', { recursive: true });
  const dir = mkdtempSync(resolve('tmp/consumer-'));
  try {
    for (const { scenario, source, target, external } of cases) {
      const path = join(dir, 'app.mjs');
      writeFileSync(path, source);
      // Isolate each consumer so an unrelated entry cannot affect tree shaking.
      // eslint-disable-next-line no-await-in-loop -- one compiler at a time reuses this output directory
      const { entries } = await build({
        bundler,
        entry: { app: path },
        outputPath: join(dir, 'dist'),
        external,
        target,
      });
      rows.push({ scenario, target, react: external ? 'external' : 'included', source, ...entries.app });
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
  return { method: 1, bundler, ...environment(bundler), sha, rows, unavailable };
}

export function markdown(head, base) {
  const lines = [
    `## ${head.bundler} · ${head.sha}`,
    head.tree ? `Tree ${head.tree} · Parents ${head.parents.join(', ')}` : '',
    '',
    Object.entries({ ...head.versions, ...head.packages })
      .map(([name, version]) => `${name} ${version}`)
      .join(', '),
    '',
    'Compressed bytes summed per file. Total includes initial and lazy JavaScript.',
    base ? `Changes in parentheses are relative to ${base.sha}.` : 'Standalone measurement.',
    '',
    '| Scenario | Target | React | Initial gzip | Initial Brotli | Total gzip | Total Brotli | Comparison |',
    '| --- | --- | --- | ---: | ---: | ---: | ---: | --- |',
  ];
  for (const row of head.rows) {
    const prior = base?.rows.find(
      (r) => r.scenario === row.scenario && r.target === row.target && r.react === row.react,
    );
    const comparable =
      prior &&
      head.method === base.method &&
      head.bundler === base.bundler &&
      isDeepStrictEqual(head.versions, base.versions) &&
      row.source === prior.source;
    const cells = [row.scenario, row.target, row.react];
    for (const phase of ['initial', 'total']) {
      for (const format of ['gzip', 'brotli']) {
        const bytes = row[phase][format];
        const delta = comparable && bytes - prior[phase][format];
        cells.push(comparable ? `${bytes} (${delta > 0 ? '+' : ''}${delta})` : bytes);
      }
    }
    let comparison = 'no base supplied';
    if (base) comparison = prior ? 'not comparable' : `new baseline ${head.sha}`;
    cells.push(comparable ? 'compared' : comparison);
    lines.push(`| ${cells.join(' | ')} |`);
  }
  if (head.unavailable?.length) lines.push('', `Unavailable — ${head.unavailable.join(' · ')}`);
  return lines.join('\n');
}
