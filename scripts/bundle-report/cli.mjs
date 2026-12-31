import { execFileSync } from 'node:child_process';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { markdown, measure } from './report.mjs';

const {
  values: { bundler, base, out },
} = parseArgs({
  options: {
    bundler: { type: 'string' },
    base: { type: 'string' },
    out: { type: 'string', default: 'tmp/bundle-report' },
  },
});
if (!['webpack', 'rspack'].includes(bundler))
  throw new Error('Specify --bundler webpack or --bundler rspack');
const before = base ? JSON.parse(readFileSync(base, 'utf8')) : undefined;
const [sha, tree, ...parents] = execFileSync('git', ['show', '-s', '--format=%H %T %P', 'HEAD'], {
  encoding: 'utf8',
})
  .trim()
  .split(' ');
const report = { ...(await measure({ bundler, sha })), tree, parents };
const summary = markdown(report, before);
mkdirSync(out, { recursive: true });
writeFileSync(join(out, `${bundler}.json`), `${JSON.stringify(report, null, 2)}\n`);
writeFileSync(join(out, `${bundler}.md`), `${summary}\n`);
console.log(summary);
