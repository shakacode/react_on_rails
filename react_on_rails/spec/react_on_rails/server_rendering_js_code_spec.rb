# frozen_string_literal: true

require_relative "spec_helper"

# Issue #5374: a pooled ExecJS context (for example mini_racer) runs promise callbacks after a call returned, so
# their console output stayed in console.history and the next react_component prerender replayed it.
RSpec.describe ReactOnRails::ServerRenderingJsCode do
  describe ".render console history" do
    let(:runtime_available) do
      ExecJS.runtime&.available?
    rescue ExecJS::RuntimeUnavailable
      false
    end

    let(:render_options) do
      instance_double(ReactOnRails::ReactComponent::RenderOptions, dom_id: "App-react-component-0", trace: false)
    end

    # The generated renders run inside one ExecJS call so they share one JS context, like a pooled mini_racer
    # context. ExecJS's Node runtime starts a fresh process for every call. The ReactOnRails stub replays and
    # then resets console.history like serverRenderReactComponent does.
    let(:shared_js_context) do
      ExecJS.compile(<<~JS)
        #{ReactOnRails::ServerRenderingPool::RubyEmbeddedJavaScript.console_polyfill}
        var ReactOnRails = {
          clearHydratedStores: function() {},
          serverRenderReactComponent: function(options) {
            try {
              console.log(options.name + ' rendered');
              var consoleReplayScript = console.history.map(function(entry) {
                return entry.arguments.join(' ');
              }).join('\\n');
              return JSON.stringify({ html: '<div></div>', consoleReplayScript: consoleReplayScript });
            } finally {
              console.history = [];
            }
          }
        };
        function runInOneContext(generatedCodes) {
          return generatedCodes.map(function(generatedCode) { return JSON.parse(eval(generatedCode)); });
        }
      JS
    end

    let(:redux_stores) { "ReactOnRails.clearHydratedStores();\n" }

    before do
      skip "ExecJS runtime not available" unless runtime_available
    end

    def render_code(component_name, stores = redux_stores)
      described_class.render("{}", "{}", stores, component_name, render_options)
    end

    it "does not replay console output logged after an earlier render returned" do
      # Stands in for a promise callback of the first render that the runtime runs after that render returned.
      late_callback = 'console.log("late promise callback"); "null"'

      first_result, _, second_result =
        shared_js_context.call("runInOneContext", [render_code("First"), late_callback, render_code("Second")])

      expect(first_result["consoleReplayScript"]).to eq("[SERVER] First rendered")
      expect(second_result["consoleReplayScript"]).to eq("[SERVER] Second rendered")
    end

    it "still replays console output that the render's Redux stores log" do
      stores = "#{redux_stores}console.log('store generator');\n"

      (result,) = shared_js_context.call("runInOneContext", [render_code("App", stores)])

      expect(result["consoleReplayScript"]).to eq("[SERVER] store generator\n[SERVER] App rendered")
    end

    it "evaluates safely when console is undefined" do
      bare_context = ExecJS.compile(<<~JS)
        var ReactOnRails = {
          clearHydratedStores: function() {},
          serverRenderReactComponent: function(options) {
            return JSON.stringify({ html: '<div>' + options.name + '</div>' });
          }
        };
        function runWithoutConsole(generatedCode) {
          return JSON.parse((function(console) { return eval(generatedCode); })(undefined));
        }
      JS

      result = bare_context.call("runWithoutConsole", render_code("App"))

      expect(result["html"]).to eq("<div>App</div>")
    end
  end
end
