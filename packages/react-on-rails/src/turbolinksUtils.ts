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
 * For a `turbo:before-render` event of a Turbo 8 morph refresh, the new body the page is about to be
 * morphed into; null for any other render. Morph events whose new element lies inside it belong to that
 * refresh, unlike those of a Turbo Stream morph that runs while the render waits.
 */
export function turboMorphRenderNewBody(event: Event): Element | null {
  if (!isTurboMorphRender(event)) return null;
  const newBody = (event as CustomEvent<{ newBody?: unknown } | null>).detail?.newBody;
  return newBody instanceof Element ? newBody : null;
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

// JSON text for `value` with object keys sorted, so equal values give equal text.
function canonicalJson(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(',')}]`;
  if (value !== null && typeof value === 'object') {
    const object = value as Record<string, unknown>;
    const members = Object.keys(object)
      .sort()
      .map((key) => `${JSON.stringify(key)}:${canonicalJson(object[key])}`);
    return `{${members.join(',')}}`;
  }
  return JSON.stringify(value) ?? 'null';
}

/**
 * What a component spec (the `.js-react-on-rails-component` script the view helper emits) renders: the
 * component name and its props, as text. Compare two with `sameComponentSpec`.
 */
export function componentSpecText(spec: Element): string {
  return `${spec.getAttribute('data-component-name') ?? ''}\n${spec.textContent ?? ''}`;
}

function canonicalSpecText(specText: string): string {
  const separator = specText.indexOf('\n');
  const props = specText.slice(separator + 1);
  try {
    return `${specText.slice(0, separator)}\n${canonicalJson(JSON.parse(props))}`;
  } catch {
    // Not valid JSON: compare the text as is.
    return specText;
  }
}

/**
 * True when two spec texts render the same component with the same props. A Turbo morph keeps a mounted
 * component only then. Props compare by value, so JSON that differs only in whitespace or key order counts
 * as the same. The props are parsed only when the texts differ, which is rare for a kept component.
 */
export function sameComponentSpec(a: string | null | undefined, b: string | null | undefined): boolean {
  if (a == null || b == null) return false;
  return a === b || canonicalSpecText(a) === canonicalSpecText(b);
}

/**
 * The text of the spec for `domNodeId` inside `root`, such as the detached page or frame a Turbo morph
 * is applying; null when `root` has none.
 */
export function componentSpecTextWithin(root: Node, domNodeId: string): string | null {
  if (!(root instanceof Element || root instanceof Document || root instanceof DocumentFragment)) return null;
  // Compare attribute values directly so valid DOM ids do not need CSS-selector escaping.
  const specs = root.querySelectorAll('.js-react-on-rails-component');
  for (let index = 0; index < specs.length; index += 1) {
    if (specs[index].getAttribute('data-dom-id') === domNodeId) return componentSpecText(specs[index]);
  }
  return null;
}

/**
 * Runs `unmount` for the component in `container` while a Turbo morph is about to morph it, then puts
 * back the nodes it removed. Turbo indexes the page's element ids before it morphs and throws if an
 * indexed element is gone when it looks for it, so the same nodes must stay. The morph then updates them
 * as plain markup.
 */
export function unmountBeforeMorph(container: Element, unmount: () => void): void {
  // Putting nodes back connects custom elements and loads iframes again, so do it only when Turbo needs it.
  if (!container.querySelector('[id]')) {
    unmount();
    return;
  }
  // Every level, since a renderer may mount its own root in an element nested in the container.
  const childrenByParent = [container, ...Array.from(container.querySelectorAll('*'))].map(
    (parent) => [parent, Array.from(parent.childNodes)] as const,
  );
  unmount();
  childrenByParent.forEach(([parent, nodes]) => {
    if (nodes.some((node) => node.parentNode !== parent)) parent.replaceChildren(...nodes);
  });
}

/**
 * Whether `node` is the top node of a React portal, such as an open dialog rendered into `document.body`.
 *
 * React marks the nodes it renders with a `__reactFiber$` key (`__reactInternalInstance$` in React 16). A
 * portal's top node is one whose parent React neither rendered nor uses as a root container. The parent may
 * have other React keys: React 17 stores its event listeners there as `__reactEvents$`.
 */
function isReactPortalTopNode(node: Element): boolean {
  return (
    !!node.parentElement &&
    Object.keys(node).some((key) => /^__react(Fiber|InternalInstance)\$/.test(key)) &&
    !Object.keys(node.parentElement).some((key) =>
      /^(__react(Fiber|InternalInstance|Container)|_reactRootContainer$)/.test(key),
    )
  );
}

/**
 * For a `turbo:before-morph-element` event, keeps the top node of a React portal as it is and returns true;
 * returns false for any other node. The new HTML never contains a portal, but React still manages it, so
 * the morph must not touch it. React removes it itself when the component closes it or unmounts.
 *
 * A morph either removes the node or, as it has no match, reuses it for an unrelated new element with the
 * same tag. Then insert a copy of that element, as the morph does when it finds nothing to reuse.
 */
export function keepPortalThroughMorph(event: Event): boolean {
  const node = event.target;
  if (!turboInstalled() || !(node instanceof Element) || !isReactPortalTopNode(node)) return false;
  event.preventDefault();
  const newElement = turboMorphNewElement(event);
  if (newElement) node.before(document.importNode(newElement, true));
  return true;
}
