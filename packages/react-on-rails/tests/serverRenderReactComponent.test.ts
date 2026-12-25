/** @jest-environment node */

import * as React from 'react';
import { Script } from 'node:vm';
import ReactOnRails from '../src/ReactOnRails.full.ts';
import serverRenderReactComponent from '../src/serverRenderReactComponent.ts';
import ComponentRegistry from '../src/ComponentRegistry.ts';
import type {
  RenderParams,
  RailsContext,
  RenderFunction,
  RendererFunction,
  RendererFunctionResult,
} from '../src/types/index.ts';
// eslint-disable-next-line import/no-relative-packages
import LengthPrefixedStreamParser from '../../react-on-rails-pro/src/parseLengthPrefixedStream.ts';

const SOURCE_MAPPED_STACK_REMAPPER_KEY = '__reactOnRailsProRemapStackTrace';

type GlobalWithSourceMappedStackRemapper = typeof globalThis & {
  [SOURCE_MAPPED_STACK_REMAPPER_KEY]?: (stack: unknown) => string | undefined;
};

// Parses a length-prefixed result string using the production parser.
const parseLengthPrefixed = (str: string) => {
  const parser = new LengthPrefixedStreamParser();
  const results: Array<{ html: string; [key: string]: unknown }> = [];
  parser.feed(new TextEncoder().encode(str), (content, metadata) => {
    results.push({ html: new TextDecoder().decode(content), ...metadata });
  });
  if (results.length !== 1) {
    throw new Error(`Expected exactly 1 length-prefixed chunk, got ${results.length}`);
  }
  return results[0]!;
};

const assertIsString: (value: unknown) => asserts value is string = (value: unknown) => {
  if (typeof value !== 'string') {
    throw new Error(`Expected value to be of type 'string', but received type '${typeof value}'`);
  }
};

const assertIsPromise: <T>(value: null | string | Promise<T>) => asserts value is Promise<T> = <T>(
  value: null | string | Promise<T>,
) => {
  if (!value || typeof (value as Promise<T>).then !== 'function') {
    throw new Error(`Expected value to be of type 'Promise', but received type '${typeof value}'`);
  }
};

describe('serverRenderReactComponent', () => {
  beforeEach(() => {
    ComponentRegistry.components().clear();
  });

  afterEach(() => {
    delete (globalThis as GlobalWithSourceMappedStackRemapper)[SOURCE_MAPPED_STACK_REMAPPER_KEY];
  });

  it('replays a failed Rails render’s console messages only for that request', () => {
    const Greeting: React.FC = () => React.createElement('div', null, 'Olá');
    ReactOnRails.register({ Greeting });
    const render = (name: string) => {
      const result = globalThis.ReactOnRails?.serverRenderReactComponent({
        name,
        domNodeId: 'greeting',
        trace: false,
        throwJsErrors: false,
        renderingReturnsPromises: false,
      });
      assertIsString(result);
      return parseLengthPrefixed(result);
    };

    // ExecJS supplies this history to the Rails-facing renderer.
    console.history = [{ level: 'log', arguments: ['first request'] }];
    const failure = render('MissingGreeting');
    expect(failure.hasErrors).toBe(true);
    expect(failure.renderingError).toMatchObject({ message: expect.stringContaining('MissingGreeting') });
    assertIsString(failure.consoleReplayScript);
    const log = jest.fn();
    new Script(failure.consoleReplayScript).runInNewContext({ console: { log } });
    expect(log.mock.calls).toEqual([['first request']]);

    expect(render('Greeting')).toMatchObject({
      html: '<div>Olá</div>',
      hasErrors: false,
      consoleReplayScript: '',
    });
  });

  it('serverRenderReactComponent renders errors', () => {
    const X2: React.FC = () => {
      throw new Error('XYZ');
    };

    ComponentRegistry.register({ X2 });

    const renderParams: RenderParams = {
      name: 'X2',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: false,
    };

    const renderResult = serverRenderReactComponent(renderParams);
    assertIsString(renderResult);
    const { html, hasErrors } = parseLengthPrefixed(renderResult);

    assertIsString(html);
    const result = html && html.indexOf('XYZ') > 0 && html.indexOf('Exception in rendering!') > 0;
    expect(result).toBeTruthy();
    expect(hasErrors).toBeTruthy();
  });

  it('applies the optional Pro VM stack remapper to error HTML and metadata', () => {
    (globalThis as GlobalWithSourceMappedStackRemapper)[SOURCE_MAPPED_STACK_REMAPPER_KEY] = (stack) =>
      typeof stack === 'string' ? stack.replace('Error: XYZ', 'Error: remapped XYZ') : undefined;
    const crossRealmError: unknown = new Script(`
      const error = new Error("XYZ");
      error.stack = "Error: XYZ\\n    at hostCallback (/tmp/bundle.js:3:1)";
      error;
    `).runInNewContext();

    const X2: RenderFunction = () => {
      throw crossRealmError;
    };
    X2.renderFunction = true;

    ComponentRegistry.register({ X2 });

    const renderResult = serverRenderReactComponent({
      name: 'X2',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: false,
    });
    assertIsString(renderResult);
    const { html, renderingError } = parseLengthPrefixed(renderResult);

    assertIsString(html);
    expect(html).toContain('Error: remapped XYZ');
    expect(renderingError).toMatchObject({ message: 'XYZ' });
    expect((renderingError as { stack?: string }).stack).toContain('Error: remapped XYZ');
  });

  it('serverRenderReactComponent renders html renderedHtml property', () => {
    const expectedHtml = '<div>Hello</div>';
    const X3: RenderFunction = () => ({
      renderedHtml: expectedHtml,
    });
    X3.renderFunction = true;

    ComponentRegistry.register({ X3 });

    const renderParams: RenderParams = {
      name: 'X3',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: false,
    };

    const renderResult = serverRenderReactComponent(renderParams);
    assertIsString(renderResult);
    const { html, hasErrors } = parseLengthPrefixed(renderResult);

    expect(html).toEqual(expectedHtml);
    expect(hasErrors).toBeFalsy();
  });

  it('passes clientProps from serverRenderHash to the final render result', () => {
    const X3ClientProps: RenderFunction = () => ({
      renderedHtml: React.createElement('div', null, 'Hello with client props'),
      clientProps: {
        __tanstackRouterDehydratedState: { url: '/test' },
      },
    });
    X3ClientProps.renderFunction = true;

    ComponentRegistry.register({ X3ClientProps });

    const renderResult = serverRenderReactComponent({
      name: 'X3ClientProps',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: false,
    });
    assertIsString(renderResult);
    const { html, hasErrors, clientProps } = parseLengthPrefixed(renderResult);

    expect(html).toEqual('<div>Hello with client props</div>');
    expect(clientProps).toEqual({
      __tanstackRouterDehydratedState: { url: '/test' },
    });
    expect(hasErrors).toBeFalsy();
  });

  it('passes httpResponse from serverRenderHash to the final render result', () => {
    const X3HttpResponse: RenderFunction = () => ({
      renderedHtml: React.createElement('div', null, 'Page not found'),
      httpResponse: { status: 404 },
    });
    X3HttpResponse.renderFunction = true;

    ComponentRegistry.register({ X3HttpResponse });

    const renderResult = serverRenderReactComponent({
      name: 'X3HttpResponse',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: false,
    });
    assertIsString(renderResult);
    const { html, hasErrors, httpResponse } = parseLengthPrefixed(renderResult);

    expect(html).toEqual('<div>Page not found</div>');
    expect(httpResponse).toEqual({ status: 404 });
    expect(hasErrors).toBeFalsy();
  });

  it('does not add an httpResponse key when the render function returns none', () => {
    const X3NoHttpResponse: RenderFunction = () => ({
      renderedHtml: React.createElement('div', null, 'Normal page'),
    });
    X3NoHttpResponse.renderFunction = true;

    ComponentRegistry.register({ X3NoHttpResponse });

    const renderResult = serverRenderReactComponent({
      name: 'X3NoHttpResponse',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: false,
    });
    assertIsString(renderResult);

    // The metadata JSON for a normal page must stay exactly as it was before this feature.
    expect(renderResult).not.toContain('httpResponse');
  });

  it("doesn't render object without renderedHtml property", () => {
    const X4 = (): { foo: string } => ({
      foo: 'bar',
    });
    X4.renderFunction = true;

    ComponentRegistry.register({ X4: X4 as unknown as RenderFunction });
    const renderResult = serverRenderReactComponent({
      name: 'X4',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: false,
    });
    assertIsString(renderResult);
    const { html, hasErrors } = parseLengthPrefixed(renderResult);

    expect(html).toContain('Exception in rendering!');
    expect(html).toContain('Element type is invalid');
    expect(hasErrors).toBeTruthy();
  });

  // If a render function returns a string, serverRenderReactComponent will interpret it as a React component type.
  // For example, if the render function returns the string 'div', it will be treated as if React.createElement('div', props)
  // was called. Thus, calling `serverRenderReactComponent({ name: 'X4', props: { foo: 'bar' } })` with a render function
  // that returns 'div' will result in the HTML `<div foo="bar"></div>`.
  // This behavior is an unintended side effect of the implementation.
  // If the render function returns a real HTML string, it will most likely throw an invalid tag React error.
  // For example, calling `serverRenderReactComponent({ name: 'X4', props: { foo: 'bar' } })` with a render function
  // that returns '<div>Hello</div>' will result in the error:
  // "Error: Invalid tag name <div>Hello</div>"
  it("doesn't render html string returned directly from render function", () => {
    const expectedHtml = '<div>Hello</div>';
    const X4: RenderFunction = (): string => expectedHtml;
    X4.renderFunction = true;

    ComponentRegistry.register({ X4 });

    const renderParams: RenderParams = {
      name: 'X4',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: false,
    };

    const renderResult = serverRenderReactComponent(renderParams);
    assertIsString(renderResult);
    const { html, hasErrors } = parseLengthPrefixed(renderResult);

    // Instead of expecting exact strings, check that it contains key parts of the error
    expect(html).toContain('Exception in rendering!');
    expect(html).toContain('Invalid tag');
    expect(html).toContain('div&gt;Hello&lt;/div');
    expect(hasErrors).toBeTruthy();
  });

  it('serverRenderReactComponent renders promise of string html', async () => {
    const expectedHtml = '<div>Hello</div>';
    const X5: RenderFunction = (): Promise<string> => Promise.resolve(expectedHtml);
    X5.renderFunction = true;

    ComponentRegistry.register({ X5 });

    const renderParams: RenderParams = {
      name: 'X5',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: true,
    };

    const renderResult = serverRenderReactComponent(renderParams);
    assertIsPromise(renderResult);
    const parsed = parseLengthPrefixed(await renderResult);

    expect(parsed.html).toEqual(expectedHtml);
    expect(parsed.hasErrors).toBeFalsy();
  });

  it('serverRenderReactComponent processes async serverRenderHash renderedHtml', async () => {
    const resultObject = { renderedHtml: '<div>Hello</div>' };
    const X6 = (() => Promise.resolve(resultObject)) as RenderFunction;
    X6.renderFunction = true;

    ComponentRegistry.register({ X6 });

    const renderParams: RenderParams = {
      name: 'X6',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: true,
    };

    const renderResult = serverRenderReactComponent(renderParams);
    assertIsPromise(renderResult);
    const result = parseLengthPrefixed(await renderResult);
    expect(result.html).toEqual('<div>Hello</div>');
    expect(result.hasErrors).toBeFalsy();
  });

  it('serverRenderReactComponent processes async serverRenderHash with clientProps', async () => {
    const X6WithClientProps = (() =>
      Promise.resolve({
        renderedHtml: React.createElement('div', null, 'Hello with async hash client props'),
        clientProps: { __tanstackRouterDehydratedState: { url: '/products?category=tools' } },
      })) as RenderFunction;
    X6WithClientProps.renderFunction = true;

    ComponentRegistry.register({ X6WithClientProps });

    const renderResult = serverRenderReactComponent({
      name: 'X6WithClientProps',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: true,
    });
    assertIsPromise(renderResult);
    const result = parseLengthPrefixed(await renderResult);
    expect(result.html).toEqual('<div>Hello with async hash client props</div>');
    expect(result.clientProps).toEqual({
      __tanstackRouterDehydratedState: { url: '/products?category=tools' },
    });
  });

  it('serverRenderReactComponent processes async serverRenderHash with httpResponse', async () => {
    const X6WithHttpResponse = (() =>
      Promise.resolve({
        renderedHtml: '',
        httpResponse: { status: 307, location: '/login' },
      })) as RenderFunction;
    X6WithHttpResponse.renderFunction = true;

    ComponentRegistry.register({ X6WithHttpResponse });

    const renderResult = serverRenderReactComponent({
      name: 'X6WithHttpResponse',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: true,
    });
    assertIsPromise(renderResult);
    const result = parseLengthPrefixed(await renderResult);
    expect(result.html).toEqual('');
    expect(result.httpResponse).toEqual({ status: 307, location: '/login' });
    expect(result.hasErrors).toBeFalsy();
  });

  // Because the object returned by the async render function is returned as it is,
  // we can make the async render function returns an object with `componentHtml` property.
  // This is useful when we want to render a component using the `react_component_hash` helper.
  it('can render async render function used with react_component_hash helper', async () => {
    const reactComponentHashResult = { componentHtml: '<div>Hello</div>' };
    const X7: RenderFunction = () => Promise.resolve(reactComponentHashResult);
    X7.renderFunction = true;

    ComponentRegistry.register({ X7 });

    const renderParams: RenderParams = {
      name: 'X7',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: true,
    };

    const renderResult = serverRenderReactComponent(renderParams);
    assertIsPromise(renderResult);
    const result = parseLengthPrefixed(await renderResult);
    // html is a JSON-serialized ServerRenderHashRenderedHtml object
    expect(JSON.parse(result.html as string)).toMatchObject(reactComponentHashResult);
  });

  it('serverRenderReactComponent renders async render function that returns react component', async () => {
    const X8: RenderFunction = () => Promise.resolve(() => React.createElement('div', null, 'Hello'));
    X8.renderFunction = true;

    ComponentRegistry.register({ X8 });

    const renderResult = serverRenderReactComponent({
      name: 'X8',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: true,
    });
    assertIsPromise(renderResult);
    const result = parseLengthPrefixed(await renderResult);
    expect(result.html).toBe('<div>Hello</div>');
  });

  it('serverRenderReactComponent renders an error if attempting to render a renderer', () => {
    const X4: RendererFunction = (
      // eslint-disable-next-line @typescript-eslint/no-unused-vars
      _props: unknown,
      // eslint-disable-next-line @typescript-eslint/no-unused-vars
      _railsContext?: RailsContext,
      // eslint-disable-next-line @typescript-eslint/no-unused-vars
      _domNodeId?: string,
    ): RendererFunctionResult => undefined;

    ComponentRegistry.register({ X4 });

    const renderParams: RenderParams = {
      name: 'X4',
      domNodeId: 'myDomId',
      trace: false,
      throwJsErrors: false,
      renderingReturnsPromises: false,
    };

    const renderResult = serverRenderReactComponent(renderParams);
    assertIsString(renderResult);
    const { html, hasErrors } = parseLengthPrefixed(renderResult);

    assertIsString(html);
    const result = html && html.indexOf('renderer') > 0 && html.indexOf('Exception in rendering!') > 0;
    expect(result).toBeTruthy();
    expect(hasErrors).toBeTruthy();
  });
});
