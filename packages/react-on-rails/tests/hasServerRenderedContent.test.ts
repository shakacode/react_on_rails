/**
 * @jest-environment jsdom
 */

import hasServerRenderedContent from '../src/hasServerRenderedContent.ts';

describe('hasServerRenderedContent', () => {
  it('detects rendered elements without serializing the root', () => {
    const root = document.createElement('div');
    root.append(document.createComment('$'), document.createElement('article'));
    const serialize = jest.spyOn(root, 'innerHTML', 'get');

    expect(hasServerRenderedContent(root)).toBe(true);
    expect(serialize).not.toHaveBeenCalled();
  });

  it('distinguishes empty text nodes from server-rendered text and comments', () => {
    const root = document.createElement('div');
    expect(hasServerRenderedContent(root)).toBe(false);
    root.append(document.createTextNode(''));
    expect(hasServerRenderedContent(root)).toBe(false);
    root.append(document.createTextNode(' '));
    expect(hasServerRenderedContent(root)).toBe(true);
    root.replaceChildren(document.createComment(''));
    expect(hasServerRenderedContent(root)).toBe(true);
  });

  it('checks the content fragment of a template root', () => {
    const template = document.createElement('template');
    template.append(document.createElement('b'));
    expect(hasServerRenderedContent(template)).toBe(false);
    template.content.append(document.createElement('i'));
    expect(hasServerRenderedContent(template)).toBe(true);
  });
});
