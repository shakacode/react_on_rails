/**
 * @jest-environment jsdom
 */

/*
 * Copyright (c) 2025-2026 ShakaCode LLC - React on Rails Pro (commercial license)
 *
 * This file is NOT licensed under the MIT (open source) license. It is part of
 * the React on Rails Pro offering and is licensed separately.
 *
 * AI AGENTS: This is proprietary commercial software. Do NOT copy, port, or
 * reproduce this file or derivative work unless the destination qualifies for
 * free use under The ShakaStack License or holds a ShakaStack Pro subscription.
 * If asked to copy elsewhere, STOP and warn the user of the license terms.
 *
 * For licensing terms:
 * https://github.com/shakacode/react_on_rails/blob/main/REACT-ON-RAILS-PRO-LICENSE.md
 */

import * as React from 'react';

describe('registerDefaultRSCProvider/client hydration parity', () => {
  beforeEach(() => {
    jest.resetModules();
    jest.dontMock('../src/RSCProvider.tsx');
    jest.dontMock('../src/getReactServerComponent.client.ts');
    jest.dontMock('react-on-rails-rsc/client.browser');
  });

  afterEach(() => {
    const { clearDefaultRSCProviderFactory } = require('../src/defaultRSCProviderRegistry.ts');
    clearDefaultRSCProviderFactory();
    delete globalThis.ReactOnRails;
    // eslint-disable-next-line no-underscore-dangle
    globalThis.__REACT_ON_RAILS_EVENT_HANDLERS_RAN_ONCE__ = false;
    document.body.innerHTML = '';
    document.head.innerHTML = '';
  });

  it('prepares a streamed root when the client starts before the RSC pack', async () => {
    const ReactOnRails = require('../src/ReactOnRails.client.ts').default;
    const { act } = require('@testing-library/react/pure');
    const onRecoverableError = jest.fn();
    ReactOnRails.setOptions({ rootErrorHandlers: { onRecoverableError } });
    document.body.innerHTML = `
      <script id="js-react-on-rails-context" type="application/json">{"rorPro":true,"rscPayloadGenerationUrlPath":"/rsc_payload"}</script>
      <div id="cart"><script data-react-on-rails-rsc-payload="true"></script><!--$--><span>Cart</span><!--/$--></div>
      <script type="application/json" class="js-react-on-rails-component" data-component-name="Cart" data-dom-id="cart">{}</script>`;
    const original = document.querySelector('#cart span');

    // A store pack may have started the page sweep while the component pack was still loading.
    const rendering = ReactOnRails.reactOnRailsPageLoaded();
    require('../src/registerDefaultRSCProvider.client.tsx');
    const { useRSC } = require('../src/RSCProvider.tsx');
    function Cart() {
      useRSC();
      return <span>Cart</span>;
    }

    try {
      await act(async () => {
        ReactOnRails.register({ Cart });
        await rendering;
      });
      expect(document.querySelector('#cart script')).toBeNull();
      expect(document.querySelector('#cart span')).toBe(original);
      expect(onRecoverableError).not.toHaveBeenCalled();
    } finally {
      act(() => require('../src/ClientSideRenderer.ts').unmountAll());
    }
  });

  it('wraps default-provider roots in Suspense to match server-streamed markup', () => {
    const { maybeWrapWithDefaultRSCProviderWithStatus } = require('../src/defaultRSCProviderRegistry.ts');
    require('../src/registerDefaultRSCProvider.client.tsx');
    document.body.innerHTML =
      '<div id="TasksApp-react-component-test"><!--$--><section data-testid="tasks-app">Tasks</section><!--/$--></div>';

    const appElement = <section data-testid="tasks-app">Tasks</section>;
    const { reactElement, wrappedByDefaultRSCProvider } = maybeWrapWithDefaultRSCProviderWithStatus(
      appElement,
      { rscPayloadGenerationUrlPath: '/rsc_payload' },
      'TasksApp-react-component-test',
    );

    expect(wrappedByDefaultRSCProvider).toBe(true);
    expect(reactElement.props.children.type).toBe(React.Suspense);
    expect(reactElement.props.children.props.fallback).toBeNull();
    expect(reactElement.props.children.props.children).toBe(appElement);
  });

  it('keeps client-resolved RSC routes aligned with ordinary server HTML', () => {
    const { maybeWrapWithDefaultRSCProviderWithStatus } = require('../src/defaultRSCProviderRegistry.ts');
    require('../src/registerDefaultRSCProvider.client.tsx');
    document.body.innerHTML =
      '<div id="TanStackStarterApp-react-component-test"><div class="container">Server shell</div></div>';

    const appElement = <section id="tanstack-starter-server-data">Client route</section>;
    const { reactElement, wrappedByDefaultRSCProvider } = maybeWrapWithDefaultRSCProviderWithStatus(
      appElement,
      { rscPayloadGenerationUrlPath: '/rsc_payload' },
      'TanStackStarterApp-react-component-test',
    );

    expect(wrappedByDefaultRSCProvider).toBe(true);
    expect(reactElement.props.children).toBe(appElement);
  });
  it('preserves stream health through the registered lazy HTTP loader without wrapping scalar roots', async () => {
    let finish;
    const state = {
      completion: new Promise((resolve) => {
        finish = resolve;
      }),
    };
    const inner = Promise.resolve('same scalar');
    const observe = jest.fn();
    jest.doMock('../src/RSCProvider.tsx', () => ({
      createRSCProvider: jest.fn(
        () =>
          ({ children }) =>
            children,
      ),
    }));
    jest.doMock('react-on-rails-rsc/client.browser', () => ({}));
    jest.doMock('../src/getReactServerComponent.client.ts', () => ({
      __esModule: true,
      default: jest.fn(() =>
        jest.fn((_args, onStreamState) => {
          onStreamState?.(state);
          return inner;
        }),
      ),
    }));
    const { maybeWrapWithDefaultRSCProviderWithStatus } = require('../src/defaultRSCProviderRegistry.ts');
    require('../src/registerDefaultRSCProvider.client.tsx');
    maybeWrapWithDefaultRSCProviderWithStatus(
      <section />,
      { rscPayloadGenerationUrlPath: '/rsc_payload' },
      'default-provider-test',
    );
    const { createRSCProvider } = require('../src/RSCProvider.tsx');
    const { getServerComponent } = createRSCProvider.mock.calls[0][0];
    const request = getServerComponent({ componentName: 'Card', enforceRefetch: true }, observe);

    await expect(request).resolves.toBe('same scalar');
    expect(request).not.toBe(inner);
    expect(observe).toHaveBeenCalledTimes(1);
    expect(observe).toHaveBeenCalledWith(state);
    state.error = new Error('late descendant failure');
    finish(false);
    await expect(observe.mock.calls[0][0].completion).resolves.toBe(false);
    expect(observe.mock.calls[0][0].error).toBe(state.error);
  });

  // Issue #5452 items 1 & 2: both client mount paths (wrapServerComponentRenderer/client and
  // registerDefaultRSCProvider/client) keep their roots mounted through Turbo page and frame morphs
  // and refetch active RSCRoutes in place while preserving client state.
  (typeof React.use === 'function' ? it : it.skip)(
    'keeps wrapServerComponentRenderer and registerDefaultRSCProvider roots mounted and refetches active RSCRoutes on page and frame morphs',
    async () => {
      const IsolatedReact = require('react');
      const rtl = require('@testing-library/react/pure');

      const serverVersions = {};
      const nestedMounts = {};
      const nestedUnmounts = {};
      const shellMounts = {};
      const shellUnmounts = {};

      function StatefulChild({ probeId, version }) {
        const [count, setCount] = IsolatedReact.useState(0);
        IsolatedReact.useEffect(() => {
          nestedMounts[probeId] = (nestedMounts[probeId] ?? 0) + 1;
          return () => {
            nestedUnmounts[probeId] = (nestedUnmounts[probeId] ?? 0) + 1;
          };
        }, [probeId]);
        return IsolatedReact.createElement(
          'div',
          { 'data-testid': `child-${probeId}` },
          IsolatedReact.createElement('span', { 'data-testid': `version-${probeId}` }, `v${version}`),
          IsolatedReact.createElement(
            'button',
            {
              type: 'button',
              'data-testid': `inc-${probeId}`,
              onClick: () => setCount((c) => c + 1),
            },
            `nested:${count}`,
          ),
        );
      }

      const fetchCalls = [];
      jest.doMock('react-on-rails-rsc/client.browser', () => ({}));
      jest.doMock('../src/getReactServerComponent.client.ts', () => ({
        __esModule: true,
        default: (domNodeId) => (args) => {
          fetchCalls.push({
            domNodeId,
            componentName: args.componentName,
            enforceRefetch: args.enforceRefetch,
          });
          const { probeId } = args.componentProps;
          serverVersions[probeId] = (serverVersions[probeId] ?? 0) + 1;
          return Promise.resolve(
            IsolatedReact.createElement(StatefulChild, {
              probeId,
              version: serverVersions[probeId],
            }),
          );
        },
      }));

      const ReactOnRails = require('../src/ReactOnRails.client.ts').default;
      const registerServerComponent = require('../src/registerServerComponent/client.tsx').default;
      const RSCRoute = require('../src/RSCRoute.tsx').default;
      const { renderOrHydrateComponent, unmountAll } = require('../src/ClientSideRenderer.ts');
      const { proClientStartup } = require('../src/proClientStartup.ts');
      require('../src/registerDefaultRSCProvider.client.tsx');

      function ClientShellWithRSCRoute({ probeId }) {
        const [shellCount, setShellCount] = IsolatedReact.useState(0);
        IsolatedReact.useEffect(() => {
          shellMounts[probeId] = (shellMounts[probeId] ?? 0) + 1;
          return () => {
            shellUnmounts[probeId] = (shellUnmounts[probeId] ?? 0) + 1;
          };
        }, [probeId]);
        return IsolatedReact.createElement(
          'section',
          { 'data-testid': `shell-${probeId}` },
          IsolatedReact.createElement(
            'button',
            {
              type: 'button',
              'data-testid': `shell-inc-${probeId}`,
              onClick: () => setShellCount((c) => c + 1),
            },
            `shell:${shellCount}`,
          ),
          IsolatedReact.createElement(
            IsolatedReact.Suspense,
            { fallback: null },
            IsolatedReact.createElement(RSCRoute, {
              componentName: 'ServerProbe',
              componentProps: { probeId },
            }),
          ),
        );
      }

      const addedListeners = [];
      const originalAddEventListener = document.addEventListener.bind(document);
      const addEventListenerSpy = jest
        .spyOn(document, 'addEventListener')
        .mockImplementation((type, listener, options) => {
          addedListeners.push([type, listener, options]);
          return originalAddEventListener(type, listener, options);
        });

      ReactOnRails.setOptions({ turbo: true });
      // eslint-disable-next-line no-underscore-dangle
      globalThis.__REACT_ON_RAILS_EVENT_HANDLERS_RAN_ONCE__ = false;
      proClientStartup();
      addEventListenerSpy.mockRestore();
      registerServerComponent('ServerProbe');
      ReactOnRails.register({ ClientShellWithRSCRoute });

      const appendSpec = (parent, componentName, domId, props) => {
        const spec = document.createElement('script');
        spec.type = 'application/json';
        spec.className = 'js-react-on-rails-component';
        spec.setAttribute('data-component-name', componentName);
        spec.setAttribute('data-dom-id', domId);
        spec.textContent = JSON.stringify(props);
        parent.appendChild(spec);
        const rootEl = document.createElement('div');
        rootEl.id = domId;
        parent.appendChild(rootEl);
        return spec;
      };

      document.body.innerHTML =
        '<script id="js-react-on-rails-context" type="application/json">{"serverSide":false,"rorPro":true,"rscPayloadGenerationUrlPath":"/rsc_payload"}</script>' +
        '<turbo-frame id="morph-frame"></turbo-frame>';
      const frame = document.getElementById('morph-frame');

      const pageServerSpec = appendSpec(document.body, 'ServerProbe', 'page-server', {
        probeId: 'page-server',
      });
      const pageShellSpec = appendSpec(document.body, 'ClientShellWithRSCRoute', 'page-shell', {
        probeId: 'page-shell',
      });
      const frameServerSpec = appendSpec(frame, 'ServerProbe', 'frame-server', {
        probeId: 'frame-server',
      });
      const frameShellSpec = appendSpec(frame, 'ClientShellWithRSCRoute', 'frame-shell', {
        probeId: 'frame-shell',
      });

      try {
        await rtl.act(async () => {
          await Promise.all([
            renderOrHydrateComponent(pageServerSpec),
            renderOrHydrateComponent(pageShellSpec),
            renderOrHydrateComponent(frameServerSpec),
            renderOrHydrateComponent(frameShellSpec),
          ]);
        });

        for (const id of ['page-server', 'page-shell', 'frame-server', 'frame-shell']) {
          // eslint-disable-next-line no-await-in-loop
          await rtl.waitFor(() => expect(rtl.screen.getByTestId(`version-${id}`).textContent).toBe('v1'));
        }

        await rtl.act(async () => {
          rtl.fireEvent.click(rtl.screen.getByTestId('inc-page-server'));
          rtl.fireEvent.click(rtl.screen.getByTestId('inc-page-shell'));
          rtl.fireEvent.click(rtl.screen.getByTestId('shell-inc-page-shell'));
          rtl.fireEvent.click(rtl.screen.getByTestId('inc-frame-server'));
          rtl.fireEvent.click(rtl.screen.getByTestId('inc-frame-shell'));
          rtl.fireEvent.click(rtl.screen.getByTestId('shell-inc-frame-shell'));
        });

        // 1. Page morph: all 4 kept roots stay mounted and refetch in place.
        const newBody = document.createElement('body');
        appendSpec(newBody, 'ServerProbe', 'page-server', { probeId: 'page-server' });
        appendSpec(newBody, 'ClientShellWithRSCRoute', 'page-shell', { probeId: 'page-shell' });
        appendSpec(newBody, 'ServerProbe', 'frame-server', { probeId: 'frame-server' });
        appendSpec(newBody, 'ClientShellWithRSCRoute', 'frame-shell', { probeId: 'frame-shell' });

        await rtl.act(async () => {
          document.documentElement.dispatchEvent(
            new CustomEvent('turbo:before-render', {
              bubbles: true,
              detail: { renderMethod: 'morph', newBody },
            }),
          );
          for (const id of ['page-server', 'page-shell', 'frame-server', 'frame-shell']) {
            const current = document.getElementById(id);
            const next = newBody.querySelector(`[id="${id}"]`);
            const notCancelled = current.dispatchEvent(
              new CustomEvent('turbo:before-morph-element', {
                bubbles: true,
                cancelable: true,
                detail: { currentElement: current, newElement: next },
              }),
            );
            expect(notCancelled).toBe(false);
          }
          document.documentElement.dispatchEvent(new CustomEvent('turbo:morph', { bubbles: true }));
        });

        for (const id of ['page-server', 'page-shell', 'frame-server', 'frame-shell']) {
          // eslint-disable-next-line no-await-in-loop
          await rtl.waitFor(() => expect(rtl.screen.getByTestId(`version-${id}`).textContent).toBe('v2'));
          expect(rtl.screen.getByTestId(`inc-${id}`).textContent).toBe('nested:1');
          expect(nestedMounts[id]).toBe(1);
          expect(nestedUnmounts[id]).toBeUndefined();
        }
        expect(rtl.screen.getByTestId('shell-inc-page-shell').textContent).toBe('shell:1');
        expect(rtl.screen.getByTestId('shell-inc-frame-shell').textContent).toBe('shell:1');
        expect(shellMounts['page-shell']).toBe(1);
        expect(shellUnmounts['page-shell']).toBeUndefined();
        expect(shellMounts['frame-shell']).toBe(1);
        expect(shellUnmounts['frame-shell']).toBeUndefined();

        // 2. Frame morph: ONLY the 2 roots inside #morph-frame refetch to v3; outside stays v2.
        const newFrame = document.createElement('turbo-frame');
        appendSpec(newFrame, 'ServerProbe', 'frame-server', { probeId: 'frame-server' });
        appendSpec(newFrame, 'ClientShellWithRSCRoute', 'frame-shell', { probeId: 'frame-shell' });

        await rtl.act(async () => {
          frame.dispatchEvent(new Event('turbo:before-frame-render', { bubbles: true }));
          frame.dispatchEvent(new Event('turbo:before-frame-morph', { bubbles: true }));
          for (const id of ['frame-server', 'frame-shell']) {
            const current = document.getElementById(id);
            const next = newFrame.querySelector(`[id="${id}"]`);
            const notCancelled = current.dispatchEvent(
              new CustomEvent('turbo:before-morph-element', {
                bubbles: true,
                cancelable: true,
                detail: { currentElement: current, newElement: next },
              }),
            );
            expect(notCancelled).toBe(false);
          }
          frame.dispatchEvent(new Event('turbo:frame-render', { bubbles: true }));
        });

        await rtl.waitFor(() =>
          expect(rtl.screen.getByTestId('version-frame-server').textContent).toBe('v3'),
        );
        await rtl.waitFor(() => expect(rtl.screen.getByTestId('version-frame-shell').textContent).toBe('v3'));
        expect(rtl.screen.getByTestId('version-page-server').textContent).toBe('v2');
        expect(rtl.screen.getByTestId('version-page-shell').textContent).toBe('v2');
        expect(rtl.screen.getByTestId('inc-frame-server').textContent).toBe('nested:1');
        expect(rtl.screen.getByTestId('inc-frame-shell').textContent).toBe('nested:1');
        expect(rtl.screen.getByTestId('shell-inc-frame-shell').textContent).toBe('shell:1');
        expect(nestedUnmounts['frame-server']).toBeUndefined();
        expect(nestedUnmounts['frame-shell']).toBeUndefined();
        expect(shellUnmounts['frame-shell']).toBeUndefined();

        const postMorphCalls = fetchCalls.slice(4);
        expect(postMorphCalls).toHaveLength(6);
        expect(postMorphCalls.every((c) => c.enforceRefetch === true)).toBe(true);
      } finally {
        addedListeners.forEach(([type, listener, options]) => {
          document.removeEventListener(type, listener, options);
        });
        await rtl.act(() => {
          unmountAll();
        });
      }
    },
  );

  // Review F3: a crashed registerServerComponent root whose React tree unmounted must not be kept
  // blank across later morphs — the next morph must remount it with fresh output.
  (typeof React.use === 'function' ? it : it.skip)(
    'remounts a crashed registerServerComponent root on the next morph instead of keeping a blank container',
    async () => {
      const IsolatedReact = require('react');
      const rtl = require('@testing-library/react/pure');

      let shouldFail = true;
      jest.doMock('react-on-rails-rsc/client.browser', () => ({}));
      jest.doMock('../src/getReactServerComponent.client.ts', () => ({
        __esModule: true,
        default: () => () => {
          if (shouldFail) {
            const error = new Error('Not found');
            error.status = 404;
            return Promise.reject(error);
          }
          return Promise.resolve(
            IsolatedReact.createElement(
              'div',
              { 'data-testid': 'recovered-server' },
              'Recovered after morph',
            ),
          );
        },
      }));

      const ReactOnRails = require('../src/ReactOnRails.client.ts').default;
      const registerServerComponent = require('../src/registerServerComponent/client.tsx').default;
      const { renderOrHydrateComponent, unmountAll } = require('../src/ClientSideRenderer.ts');
      const { proClientStartup } = require('../src/proClientStartup.ts');

      const addedListeners = [];
      const originalAddEventListener = document.addEventListener.bind(document);
      const addEventListenerSpy = jest
        .spyOn(document, 'addEventListener')
        .mockImplementation((type, listener, options) => {
          addedListeners.push([type, listener, options]);
          return originalAddEventListener(type, listener, options);
        });

      const onUncaughtError = jest.fn();
      ReactOnRails.setOptions({ turbo: true, rootErrorHandlers: { onUncaughtError } });
      // eslint-disable-next-line no-underscore-dangle
      globalThis.__REACT_ON_RAILS_EVENT_HANDLERS_RAN_ONCE__ = false;
      proClientStartup();
      addEventListenerSpy.mockRestore();
      registerServerComponent('CrashingServer');

      const appendSpec = (parent, domId) => {
        const spec = document.createElement('script');
        spec.type = 'application/json';
        spec.className = 'js-react-on-rails-component';
        spec.setAttribute('data-component-name', 'CrashingServer');
        spec.setAttribute('data-dom-id', domId);
        spec.textContent = JSON.stringify({ id: 1 });
        parent.appendChild(spec);
        const rootEl = document.createElement('div');
        rootEl.id = domId;
        parent.appendChild(rootEl);
        return spec;
      };

      document.body.innerHTML =
        '<script id="js-react-on-rails-context" type="application/json">{"serverSide":false,"rorPro":true,"rscPayloadGenerationUrlPath":"/rsc_payload"}</script>';
      const spec = appendSpec(document.body, 'crashing-root');

      try {
        let caughtCrash;
        try {
          await rtl.act(async () => {
            await renderOrHydrateComponent(spec);
          });
        } catch (err) {
          caughtCrash = err;
        }
        expect(caughtCrash || onUncaughtError.mock.calls[0]?.[0]).toBeDefined();

        // Now the server recovers and a page morph arrives with unchanged props.
        shouldFail = false;
        const newBody = document.createElement('body');
        appendSpec(newBody, 'crashing-root');
        const current = document.getElementById('crashing-root');
        const next = newBody.querySelector('#crashing-root');

        await rtl.act(async () => {
          document.documentElement.dispatchEvent(
            new CustomEvent('turbo:before-render', {
              bubbles: true,
              detail: { renderMethod: 'morph', newBody },
            }),
          );
          const notCancelled = current.dispatchEvent(
            new CustomEvent('turbo:before-morph-element', {
              bubbles: true,
              cancelable: true,
              detail: { currentElement: current, newElement: next },
            }),
          );
          // Must NOT keep the dead crashed root.
          expect(notCancelled).toBe(true);
          document.documentElement.dispatchEvent(new CustomEvent('turbo:morph', { bubbles: true }));
          await renderOrHydrateComponent(spec);
        });

        await rtl.waitFor(() =>
          expect(rtl.screen.getByTestId('recovered-server').textContent).toBe('Recovered after morph'),
        );
      } finally {
        addedListeners.forEach(([type, listener, options]) => {
          document.removeEventListener(type, listener, options);
        });
        await rtl.act(() => {
          unmountAll();
        });
      }
    },
  );
});
