// This page gets its own client import so the startup tick can run before DOMContentLoaded.
it('waits for the last deferred script when the Core startup tick runs while interactive', () => {
  jest.useFakeTimers();
  const readyState = jest.spyOn(document, 'readyState', 'get').mockReturnValue('interactive');
  document.body.innerHTML = `
    <script id="js-react-on-rails-context" type="application/json">{}</script>
    <div id="cart"></div>
    <script type="application/json" class="js-react-on-rails-component"
      data-dom-id="cart" data-component-name="Cart">{}</script>
    <div id="checkout"></div>
    <script type="application/json" class="js-react-on-rails-component"
      data-dom-id="checkout" data-component-name="Checkout">{}</script>`;
  const Cart = jest.fn((_props, _context, _id) => undefined);
  const Checkout = jest.fn((_props, _context, _id) => undefined);

  try {
    const client = require('../src/ReactOnRails.client.ts').default;
    client.register({ Cart });
    jest.advanceTimersByTime(0);
    expect(Cart).not.toHaveBeenCalled();

    client.register({ Checkout });
    expect(Checkout).not.toHaveBeenCalled();
    document.dispatchEvent(new Event('DOMContentLoaded'));
    expect(Cart).toHaveBeenCalledTimes(1);
    expect(Checkout).toHaveBeenCalledTimes(1);
  } finally {
    readyState.mockRestore();
    jest.useRealTimers();
  }
});
