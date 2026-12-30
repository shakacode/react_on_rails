# Error Reporting and Tracing

> **Pro Feature** — Available with [React on Rails Pro](../../../pro/react-on-rails-pro.md).
> React on Rails Pro is free in development, test, CI, and staging solely to prepare an application before production. Production is free for organizations meeting all three license questions, charities, educational institutions, and hospitals. Other production use needs ShakaStack Pro for the whole organization at https://pro.reactonrails.com/ ($1,800 per year). No license key is needed to run Pro.

For versions before 4.0.0, error reporting was configured via `honeybadgerApiKey` and `sentryDsn` options. These options were removed in 4.0.0 and will cause an error if used. See the current integration approach below.

To integrate with error reporting and tracing services,
you need a custom configuration script as described in [Node Renderer JavaScript Configuration](./js-configuration.md).

It should initialize the services according to your requirements and then enable integrations.

## Sentry

1. [Set up Sentry](https://docs.sentry.io/platforms/javascript/guides/fastify/). You may create an `instrument.js` file as described there and require it in your configuration script, but it is simpler to call `Sentry.init` directly in your configuration script.
2. Call `Sentry.init` with the desired options according to [the documentation](https://docs.sentry.io/platforms/javascript/guides/fastify/configuration/).
3. Then load the integration:

   ```js
   require('react-on-rails-pro-node-renderer/integrations/sentry').init();
   ```

   - The `.../sentry` integration supports Sentry SDK 7.63.0 through 11.x.
     Use `react-on-rails-pro-node-renderer/integrations/sentry6` instead for versions of Sentry SDK older than 7.63.0.
   - For Sentry SDK v8 through v10, use `.init({ fastify: true })` to report errors thrown in the renderer's Fastify routes.
     Sentry SDK v11 reports them through its default `fastifyIntegration`, so `fastify: true` is optional there and changes nothing.
   - Sentry SDK v11 requires Node.js 20.19.0+, 22.12.0+, or 23.2.0+, so Node.js 22.0–22.11 and 23.0–23.1 cannot use it.
     Calling `Sentry.init` in your configuration script, directly or by requiring `instrument.js` from it, still works.
     Sentry SDK v11 no longer supports preloading `instrument.js` with `node --require`; preload it with `node --import` instead.

### Sentry Tracing

To enable Sentry Tracing:

1. Include `enableTracing`, `tracesSampleRate`, or `tracesSampler` in your `Sentry.init` call. See [the Sentry documentation](https://docs.sentry.io/platforms/javascript/tracing/) for details, but ignore `Sentry.browserTracingIntegration()`.
2. Depending on your Sentry SDK version:
   - if it is older than 7.63.0, install `@sentry/tracing` as well as `@sentry/node` (with the same exact version) and pass `integrations: [new Sentry.Integrations.Http({ tracing: true })]` to `Sentry.init`.
   - for newer v7.x.y, pass `integrations: Sentry.autoDiscoverNodePerformanceMonitoringIntegrations()`.
   - for v8 and later, Node HTTP tracing is included by default. Sentry SDK v11 sends spans as they finish instead of one transaction per request.
3. Pass `{ tracing: true }` to the `init` function of the integration. It can be combined with `fastify: true`.

### Sentry with the OpenTelemetry integration

The renderer's [OpenTelemetry integration](../../../pro/node-renderer.md#observability-with-opentelemetry) registers `@fastify/otel` when its built-in instrumentations are on. Sentry's own `fastifyIntegration` decorates each Fastify request the same way, so a renderer worker using both fails at startup with `The decorator 'opentelemetry' has already been added!`. This affects Sentry SDK v11 always, and v10 when Sentry tracing is enabled.

To use both, remove Sentry's Fastify integration:

```js
Sentry.init({
  // ...your options
  integrations: (defaults) => defaults.filter((integration) => integration.name !== 'Fastify'),
});
```

Errors from rendering requests still reach Sentry through `.../integrations/sentry`. With Sentry SDK v11, other errors thrown in Fastify routes are then no longer reported automatically.

With Sentry SDK v10, the filter only prevents the startup failure. Sentry v10 registers its own OpenTelemetry tracer provider, so whichever integration initializes first owns tracing and the other logs an error. Use only one of them for tracing.

### Sentry Profiling

[Follow this documentation](https://docs.sentry.io/platforms/javascript/guides/fastify/profiling/).

## Honeybadger

1. [Set up Honeybadger](https://docs.honeybadger.io/lib/javascript/integration/node/). Call `Honeybadger.configure` with the desired options in the configuration script.
2. Then load the integration:

   ```js
   require('react-on-rails-pro-node-renderer/integrations/honeybadger').init();
   ```

   Use `init({ fastify: true })` to capture additional Fastify-related information.

## Other services

You can create your own integrations in the same way as the provided ones.
You can use [the built-in implementations](https://github.com/shakacode/react_on_rails/tree/main/packages/react-on-rails-pro-node-renderer/src/integrations) as examples.
Import these functions from `react-on-rails-pro-node-renderer/integrations/api`:

### Error reporting services

- `addErrorNotifier` and `addMessageNotifier` tell React on Rails Pro how to report errors to your chosen service.
- Use `addNotifier` if the service uses the same reporting function for both JavaScript `Error`s and string messages.

For example, integrating with BugSnag can be as simple as

```js
const Bugsnag = require('@bugsnag/js');
const { addNotifier } = require('react-on-rails-pro-node-renderer/integrations/api');

Bugsnag.start({
  /* your options */
});

addNotifier((msg) => {
  Bugsnag.notify(msg);
});
```

### Tracing services

- `setupTracing` takes an object with two properties:
  - `executor` should wrap an async function in the service's unit of work.
  - Since the only units of work we currently track are rendering requests, the options to start them are specified in `startSsrRequestOptions`.

To track requests as sessions in BugSnag 8.x+,
the above example becomes

```js
const Bugsnag = require('@bugsnag/js');
const { addNotifier, setupTracing } = require('react-on-rails-pro-node-renderer/integrations/api');

Bugsnag.start({
  /* your options */
});

addNotifier((msg) => {
  Bugsnag.notify(msg);
});
setupTracing({
  executor: async (fn) => {
    Bugsnag.startSession();
    try {
      return await fn();
    } finally {
      Bugsnag.pauseSession();
    }
  },
});
```

You can optionally add `startSsrRequestOptions` property to capture the request data:

```js
setupTracing({
  startSsrRequestOptions: ({ renderingRequest }) => ({ bugsnag: { renderingRequest } }),
  executor: async (fn, { bugsnag }) => {
    Bugsnag.startSession();
    // bugsnag will look like { renderingRequest }
    Bugsnag.leaveBreadcrumb('SSR request', bugsnag, 'request');
    try {
      return await fn();
    } finally {
      Bugsnag.pauseSession();
    }
  },
});
```

Bugsnag v7 is a bit more complicated:

```js
const Bugsnag = require('@bugsnag/js');
const { addNotifier, setupTracing } = require('react-on-rails-pro-node-renderer/integrations/api');

Bugsnag.start({
  /* your options */
});

addNotifier((msg, { bugsnag = Bugsnag }) => {
  bugsnag.notify(msg);
});
setupTracing({
  executor: async (fn) => {
    const bugsnag = Bugsnag.startSession();
    try {
      return await fn({ bugsnag });
    } finally {
      bugsnag.pauseSession();
    }
  },
});
```

### Fastify integrations

If you want to report HTTP requests from Fastify, you can use `configureFastify` to add hooks or plugins as necessary.
Extending the above example:

```js
const { configureFastify } = require('react-on-rails-pro-node-renderer/integrations/api');

configureFastify((app) => {
  app.addHook('onError', (_req, _reply, error, done) => {
    Bugsnag.notify(error);
    done();
  });
});
```

You could also treat Fastify requests as sessions
using [onRequest](https://fastify.dev/docs/latest/Reference/Hooks/#onrequest)
or [preHandler](https://fastify.dev/docs/latest/Reference/Hooks/#prehandler) hooks.

It isn't recommended to use the [fastify-bugsnag](https://github.com/ZigaStrgar/fastify-bugsnag) plugin
since it wants to start Bugsnag on its own.
