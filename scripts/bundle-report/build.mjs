import { mkdtempSync, readFileSync, rmSync, symlinkSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { promisify } from 'node:util';
import { gzipSync, brotliCompressSync } from 'node:zlib';
import { pathToFileURL } from 'node:url';

// This workspace app declares both bundlers and a compatible React/Flight set.
// Prefer its dependencies even for imports inside the workspace packages.
const app = resolve('react_on_rails_pro/spec/dummy');
const consumer = createRequire(join(app, 'package.json'));
const compilers = { webpack: 'webpack', rspack: '@rspack/core' };

const peers = ['react', 'react-dom', 'react-on-rails-rsc', 'react-server-dom-webpack'];

export function environment(bundler) {
  const tools = [compilers[bundler], ...peers];
  // Both packages compile with the workspace's tsc before the consumer bundles them.
  const workspace = createRequire(resolve('package.json'));
  const versions = { node: process.version, typescript: workspace('typescript/package.json').version };
  for (const name of tools) versions[name] = consumer(`${name}/package.json`).version;
  const compiler = createRequire(consumer.resolve(compilers[bundler]));
  versions.scheduler = createRequire(consumer.resolve('react-dom'))('scheduler/package.json').version;
  if (bundler === 'webpack') {
    versions['terser-webpack-plugin'] = compiler('terser-webpack-plugin/package.json').version;
    versions.terser = createRequire(compiler.resolve('terser-webpack-plugin'))('terser/package.json').version;
  } else {
    versions['@rspack/binding'] = compiler('@rspack/binding/package.json').version;
  }
  const packages = {};
  for (const name of ['react-on-rails', 'react-on-rails-pro'])
    packages[name] = consumer(resolve('packages', name, 'package.json')).version;
  return { versions, packages };
}

export async function build({ bundler, entry, outputPath, target = 'web', external = false, optimization }) {
  const { default: compile } = await import(pathToFileURL(consumer.resolve(compilers[bundler])));
  // Expose just the app's React peers as packages. Direct file aliases bypass
  // conditional exports, while exposing its whole node_modules shadows nested dependencies.
  const modules = mkdtempSync(join(tmpdir(), 'bundle-peers-'));
  let stats;
  try {
    for (const peer of peers) {
      symlinkSync(dirname(consumer.resolve(`${peer}/package.json`)), join(modules, peer), 'junction');
    }
    stats = await promisify(compile)({
      mode: 'production',
      module: { parser: { javascript: { exportsPresence: 'error' } } },
      // Keep module IDs independent of the random directory name.
      context: dirname(outputPath),
      entry,
      target: target === 'web' ? 'web' : 'node',
      resolve: {
        conditionNames: [
          target === 'web' ? 'ror-client' : 'ror-server',
          ...(target === 'flight' ? ['react-server'] : []),
          '...',
        ],
        modules: [resolve('packages'), modules, 'node_modules', resolve('node_modules')],
      },
      externalsType: 'commonjs',
      externals: external ? [/^react(-dom)?(\/|$)/] : [],
      output: { path: outputPath, filename: '[name].js' },
      optimization,
    });
  } finally {
    rmSync(modules, { recursive: true, force: true });
  }
  if (stats.hasErrors()) throw new Error(stats.toString({ all: false, errors: true }));

  const sizes = new Map();
  function measure(groups) {
    const files = [...new Set([...groups].flatMap((group) => group.getFiles()))]
      .filter((file) => file.endsWith('.js'))
      .sort();
    const result = { files, gzip: 0, brotli: 0 };
    for (const file of files) {
      if (!sizes.has(file)) {
        const bytes = readFileSync(join(outputPath, file));
        sizes.set(file, { gzip: gzipSync(bytes).length, brotli: brotliCompressSync(bytes).length });
      }
      result.gzip += sizes.get(file).gzip;
      result.brotli += sizes.get(file).brotli;
    }
    return result;
  }

  const entries = {};
  for (const [name, root] of stats.compilation.entrypoints) {
    // A shared runtime can belong to unrelated entries. Follow only this
    // entry's group edges, including groups discovered during traversal.
    const groups = new Set([root]);
    for (const group of groups) {
      for (const child of group.childrenIterable) groups.add(child);
    }
    entries[name] = { initial: measure([root]), total: measure(groups) };
  }
  return { entries, stats };
}
