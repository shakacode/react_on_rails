export default function hasServerRenderedContent(root: Element): boolean {
  // An element child guarantees nonempty markup without serializing the SSR subtree.
  // Templates serialize their separate content fragment. Keep the original check for them and text-only roots.
  return (root.firstElementChild !== null && root.localName !== 'template') || root.innerHTML !== '';
}
