declare global {
  namespace Turbolinks {
    interface TurbolinksStatic {
      controller?: unknown;
    }
  }
}

/**
 * Formats a message if the `traceTurbolinks` option is enabled.
 * Multiple arguments can be passed like to `console.log`,
 * except format specifiers aren't substituted (because it isn't used as the first argument).
 */
export function debugTurbolinks(...msg: unknown[]): void {
  if (!window) {
    return;
  }

  if (globalThis.ReactOnRails?.option('traceTurbolinks')) {
    console.log('TURBO:', ...msg);
  }
}

export function turbolinksInstalled(): boolean {
  return typeof Turbolinks !== 'undefined';
}

export function turboInstalled() {
  return globalThis.ReactOnRails?.option('turbo') === true;
}

export function turbolinksVersion5(): boolean {
  return typeof Turbolinks.controller !== 'undefined';
}

export function turbolinksSupported(): boolean {
  return Turbolinks.supported;
}

/**
 * True when a `turbo:before-render` or `turbo:render` event belongs to a Turbo 8 morph refresh, which
 * updates the current page in place instead of replacing its body.
 */
export function isTurboMorphRender(event: Event): boolean {
  return (event as CustomEvent<{ renderMethod?: string } | null>).detail?.renderMethod === 'morph';
}

/**
 * For a Turbo 8 `turbo:before-morph-element` event, the element its target is about to be morphed into.
 * Null when Turbo is not enabled, or when the morph removes the target: Turbo fires the same event for a
 * removal, without a new element.
 */
export function turboMorphNewElement(event: Event): Element | null {
  if (!turboInstalled()) return null;
  const newElement = (event as CustomEvent<{ newElement?: unknown } | null>).detail?.newElement;
  return newElement instanceof Element ? newElement : null;
}

/**
 * Identifies what a component spec (the `.js-react-on-rails-component` script the view helper emits) renders:
 * the component name and its props. A Turbo morph keeps a mounted component only when this is unchanged.
 */
export function componentSpecSignature(spec: Element): string {
  return `${spec.getAttribute('data-component-name') ?? ''}\n${spec.textContent ?? ''}`;
}

/**
 * The signature of the spec for `domNodeId` inside `root`, such as the detached page or frame a Turbo morph
 * is applying; null when `root` has none.
 */
export function componentSpecSignatureWithin(root: Node, domNodeId: string): string | null {
  if (!(root instanceof Element || root instanceof Document || root instanceof DocumentFragment)) return null;
  // Compare attribute values directly so valid DOM ids do not need CSS-selector escaping.
  const specs = root.querySelectorAll('.js-react-on-rails-component');
  for (let index = 0; index < specs.length; index += 1) {
    if (specs[index].getAttribute('data-dom-id') === domNodeId) return componentSpecSignature(specs[index]);
  }
  return null;
}
