import * as React from 'react';
import { act } from '@testing-library/react';

it('lets ordered scripts register before the Core sweep and hydrates an idle sibling separately', async () => {
  jest.useFakeTimers();
  const readyState = jest.spyOn(document, 'readyState', 'get').mockReturnValue('interactive');
  window.Turbolinks = { supported: true, controller: {} };
  document.body.innerHTML = `
    <script id="js-react-on-rails-context" type="application/json">{}</script>
    <div id="cart"></div>
    <script type="application/json" class="js-react-on-rails-component"
      data-dom-id="cart" data-component-name="Cart">{}</script>
    <div id="checkout"><button>Pay</button></div>
    <script type="application/json" class="js-react-on-rails-component"
      data-dom-id="checkout" data-component-name="Checkout" data-hydrate-on="idle">{}</script>`;
  const button = document.querySelector('button');
  const pay = jest.fn();
  const teardown = jest.fn();
  const Cart = jest.fn((_props, _context, _id) => ({ teardown }));
  const Checkout = () => <button onClick={pay}>Pay</button>;

  try {
    // v17 starts on import (#5423) and automatically follows Turbolinks (#5425).
    const client = require('../src/ReactOnRails.client.ts').default;
    client.register({ Cart });
    client.register({ Checkout });
    document.dispatchEvent(new Event('DOMContentLoaded'));
    expect(Cart).not.toHaveBeenCalled();

    jest.advanceTimersByTime(0);
    expect(Cart).toHaveBeenCalledTimes(1);
    button.click();
    expect(pay).not.toHaveBeenCalled();

    await act(() => jest.runOnlyPendingTimers());
    expect(document.querySelector('button')).toBe(button);
    button.click();
    expect(pay).toHaveBeenCalledTimes(1);
    await client.reactOnRailsPageLoaded();
    expect(Cart).toHaveBeenCalledTimes(1);
    act(() => {
      document.dispatchEvent(new Event('turbolinks:before-render'));
    });
    expect(teardown).toHaveBeenCalledTimes(1);
  } finally {
    readyState.mockRestore();
    jest.useRealTimers();
  }
});
