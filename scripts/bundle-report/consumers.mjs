// Explicit omissions. A missing import in an enabled fixture must fail compilation.
export const unavailable = [
  'Core and Pro named register, registerStoreGenerators, getStore, authenticity, /server and /client-and-server',
  'Core and Pro enableTurbo and enableTurbolinks',
  'Pro withRSC, withDeferredRSC, registerRSC and prefetchRSC',
];

// Keep every runtime export live without calling every function in an app.
function surface(pkg, paths) {
  const imports = paths.map((path, i) => `import * as api${i} from '${pkg}${path}';`);
  return `${imports.join('\n')}\nglobalThis.apis = [${paths.map((_, i) => `api${i}`).join(',')}];`;
}

const core = 'react-on-rails';
const pro = 'react-on-rails-pro';
const forms = ['/railsAction', '/useRailsForm'];
const serverRsc = ['/registerServerComponent/server', '/wrapServerComponentRenderer/server'];
const proHelpers = [
  '/cache',
  '/tanstack-router',
  '/RSCRoute',
  '/prefetchServerComponent',
  '/RSCProvider',
  '/ServerComponentFetchError',
];

function browser(name, pkg) {
  const client = `import Rails from '${pkg}/client';`;
  const register = 'Rails.register({ Cart: () => null });';
  return {
    [`${name} registration`]: `${client} ${register}`,
    [`${name} Turbo`]: `${client} Rails.setOptions({ turbo: true }); ${register}`,
    [`${name} stores`]: `${client} Rails.registerStoreGenerators({ Cart: state => ({ getState: () => state }) });`,
    [`${name} getStore`]: `${client} globalThis.cart = Rails.getStore('Cart', false);`,
    [`${name} authenticity`]: `${client} globalThis.csrf = Rails.authenticityHeaders();`,
    [`${name} forms`]: `import { useRailsForm } from '${pkg}/useRailsForm';
      import { createRailsAction } from '${pkg}/railsAction';
      globalThis.forms = { useRailsForm, createRailsAction };`,
  };
}

function rscRoot(deferred) {
  const setup = deferred
    ? "import 'react-on-rails-pro/registerDefaultRSCProvider/client';"
    : "import wrap from 'react-on-rails-pro/wrapServerComponentRenderer/client';";
  return `${setup}
    import Rails from 'react-on-rails-pro/client';
    import { createElement, Suspense } from 'react';
    import Route from 'react-on-rails-pro/RSCRoute';
    const Cart = () => createElement(Suspense, { fallback: null },
      createElement(Route, { componentName: 'Recommendations', componentProps: {}, ssr: ${!deferred} }));
    Rails.register({ Cart: ${deferred ? 'Cart' : "wrap(Cart, 'Cart')"} });`;
}

function consumers(target) {
  if (target === 'flight')
    return {
      'Pro all exports': surface(pro, [
        '',
        '/cache',
        '/prefetchServerComponent',
        '/ServerComponentFetchError',
        ...serverRsc,
      ]),
    };
  if (target === 'node')
    return {
      'Core all exports': surface(core, [
        '',
        ...forms,
        '/types',
        '/context',
        '/createReactOutput',
        '/isServerRenderResult',
        '/isRenderFunction',
        '/handleError',
        '/generateRenderingErrorMessage',
        '/captureReactOwnerStack',
        '/serverRenderUtils',
        '/buildConsoleReplay',
        '/ReactDOMServer',
        '/serverRenderReactComponent',
      ]),
      'Pro all exports': surface(pro, ['', ...forms, ...serverRsc, ...proHelpers]),
    };
  return {
    ...browser('Core', core),
    ...browser('Pro', pro),
    'Core all exports': surface(core, [
      '/client',
      ...forms,
      '/context',
      '/pageLifecycle',
      '/types',
      '/reactApis',
      '/reactHydrateOrRender',
      '/turbolinksUtils',
      '/isRenderFunction',
      '/captureReactOwnerStack',
    ]),
    'Pro all exports': surface(pro, [
      '/client',
      ...forms,
      ...proHelpers,
      '/registerDefaultRSCProvider/client',
      '/registerServerComponent/client',
      '/wrapServerComponentRenderer/client',
    ]),
    'Pro full RSC root': rscRoot(false),
    'Pro deferred RSC root': rscRoot(true),
    'Pro registerServerComponent': `import register from 'react-on-rails-pro/registerServerComponent/client'; register('Cart');`,
    'Pro prefetchServerComponent': `import { prefetchServerComponent } from 'react-on-rails-pro/prefetchServerComponent'; prefetchServerComponent('Cart', {});`,
  };
}

// A later feature test can run these same sources in a shared runtime via build().
export function* productionCases() {
  for (const target of ['web', 'node', 'flight']) {
    for (const external of [false, true]) {
      for (const [scenario, source] of Object.entries(consumers(target))) {
        yield { target, external, scenario, source };
      }
    }
  }
}
