# frozen_string_literal: true

require "rails_helper"

def expect_change_text_in_dom_selector(dom_selector)
  new_text = "John Doe"

  within(dom_selector) do
    find("input").set new_text
    within("h3") do
      expect(subject).to have_content new_text
    end
  end
end

def wait_for_ajax
  Timeout.timeout(Capybara.default_max_wait_time) do
    loop until finished_all_ajax_requests?
  end
end

def finished_all_ajax_requests?
  page.evaluate_script("jQuery.active").zero?
end

shared_examples "React Component" do |dom_selector|
  it { is_expected.to have_css dom_selector }

  it "changes name in message according to input" do
    expect_change_text_in_dom_selector(dom_selector)
  end
end

describe "Pages/Index", :js do
  subject { page }

  context "when rendering All in one page" do
    before do
      visit root_path
    end

    context "with legacy Redux server-rendered component" do
      include_examples "React Component", "div#ReduxApp-react-component-0"
    end

    context "with Server Rendered/Cached React Component Without Redux" do
      include_examples "React Component", "div#HelloWorld-react-component-1"
    end

    context "with Simple Client Rendered Component" do
      include_examples "React Component", "div#HelloWorldApp-react-component-2"

      context "with same component with different props" do
        include_examples "React Component", "div#HelloWorldApp-react-component-3"
      end
    end

    context "with Simple Component Without Redux" do
      include_examples "React Component", "div#HelloWorld-react-component-5"
      include_examples "React Component", "div#HelloWorldES5-react-component-5"
    end

    context "with Non-React Component" do
      it { is_expected.to have_content "Time to visit Maui" }
    end

    context "when rendering React Hooks" do
      context "with Simple stateless component" do
        include_examples "React Component", "div#HelloWorld-react-component-6"
      end

      context "with Render-Function that takes props" do
        include_examples "React Component", "div#HelloWorld-react-component-7"
      end
    end
  end
end

context "when Server Rendering with Options", :js do
  subject { page }

  before do
    visit server_side_hello_world_with_options_path
  end

  include_examples "React Component", "div#my-hello-world-id"
end

shared_context "with pro features and immediate hydration" do
  before do
    allow(ReactOnRails::Utils).to receive_messages(
      react_on_rails_pro?: true,
      react_on_rails_pro_version: "",
      rsc_support_enabled?: false
    )

    # Stub ReactOnRailsPro::Utils.pro_attribution_comment for all tests
    # since react_on_rails_pro? is set to true by default
    pro_module = Module.new
    utils_module = Module.new do
      def self.pro_attribution_comment
        "<!-- Powered by React on Rails Pro (c) ShakaCode | Licensed -->"
      end
    end
    stub_const("ReactOnRailsPro", pro_module)
    stub_const("ReactOnRailsPro::Utils", utils_module)

    # Stub react_on_rails_pro? to return true for tests since they expect that behavior
    allow(ReactOnRails::Utils).to receive(:react_on_rails_pro?).and_return(true)
  end
end

describe "Turbolinks across pages", :js do
  subject { page }

  include_context "with pro features and immediate hydration"

  it "changes name in message according to input" do
    visit "/client_side_hello_world"
    expect_change_text_in_dom_selector("#HelloWorld-react-component-0")
    click_on "Hello World Component Server Rendered, with extra options"
    expect_change_text_in_dom_selector("#my-hello-world-id")
  end
end

describe "TurboStream send react component", :js do
  subject { page }

  include_context "with pro features and immediate hydration"

  it "force load hello-world component immediately" do
    visit "/turbo_frame_tag_hello_world"
    click_on "send me hello-turbo-stream component"
    expect(page).to have_text "Hello, Mrs. Client Side Rendering From Turbo Stream!"
  end
end

shared_examples "Turbo Frame navigation with React components" do
  def probe_events(test_id, event)
    events = page.evaluate_script("window.__HYDRATION_SCHEDULING_EVENTS__ || []")
    events.count { |entry| entry["testId"] == test_id && entry["event"] == event }
  end

  it "mounts the incoming frame's component and unmounts only the replaced frame's root" do
    visit "/turbo_frame_navigation"
    expect(page).to have_css("[data-testid='frame-first'][data-hydrated='true']")
    expect(page).to have_css("[data-testid='outside-frame'][data-hydrated='true']")
    # Survives only if the frame navigation does not reload the whole page.
    page.execute_script("window.__TURBO_FRAME_NAVIGATION_MARKER__ = true")

    click_on "Load next frame"

    expect(page).to have_css("[data-testid='frame-second'][data-hydrated='true']")
    expect(page).to have_no_css("[data-testid='frame-first']")
    expect(page.evaluate_script("window.__TURBO_FRAME_NAVIGATION_MARKER__")).to be(true)
    expect(probe_events("frame-first", "unmounted")).to eq(1)
    expect(probe_events("frame-second", "hydrated")).to eq(1)
    expect(probe_events("outside-frame", "unmounted")).to eq(0)
  end
end

describe "Turbo Frame navigation", :js do
  include_examples "Turbo Frame navigation with React components"

  # The dummy still runs the OSS client package; stubbing Pro adds the inline mount script, so this
  # checks that the script and the frame listeners do not mount the new component twice.
  context "with pro features and immediate hydration" do
    include_context "with pro features and immediate hydration"

    include_examples "Turbo Frame navigation with React components"
  end
end

# Issue #5232: a Turbo 8 morph updates the page or frame in place. It must unmount the roots whose
# containers it removes, mount the components it inserts, mount a component again when its props
# change, and leave every other root mounted.
shared_examples "Turbo morph with React components" do
  def probe_events(test_id, event)
    events = page.evaluate_script("window.__HYDRATION_SCHEDULING_EVENTS__ || []")
    events.count { |entry| entry["testId"] == test_id && entry["event"] == event }
  end

  def expect_mounted(test_id, text = nil)
    selector = "[data-testid='#{test_id}'][data-hydrated='true']"
    text ? expect(page).to(have_css(selector, text:)) : expect(page).to(have_css(selector))
  end

  it "keeps, updates, removes, and adds components on a morph page refresh" do
    visit "/turbo_morph_refresh"
    %w[morph-kept morph-updated morph-field morph-removed].each { |test_id| expect_mounted(test_id) }
    %w[morph-kept morph-removed].each { |test_id| expect(page).to have_css("[data-testid='#{test_id}-dialog']") }
    # Survives only if the refresh morphs the page instead of reloading it.
    page.execute_script("window.__TURBO_MORPH_MARKER__ = true")

    # Click from script so the link takes no focus, as in a broadcast refresh. Turbo stops looking for elements
    # to reuse at the focused one, which would keep it from reaching the open dialogs.
    find_link("Refresh with morph").execute_script("this.click()")

    expect_mounted("morph-added")
    expect_mounted("morph-updated", "Updated island v2")
    expect(page).to have_no_css("[data-testid='morph-removed']")
    # The kept island still shows what React rendered, though its server markup is empty.
    expect_mounted("morph-kept")
    expect(page.evaluate_script("window.__TURBO_MORPH_MARKER__")).to be(true)
    expect(probe_events("morph-kept", "unmounted")).to eq(0)
    expect(probe_events("morph-kept", "hydrated")).to eq(1)
    expect(probe_events("morph-updated", "unmounted")).to eq(1)
    expect(probe_events("morph-updated", "hydrated")).to eq(2)
    expect_mounted("morph-field", "Field island v2")
    expect(page).to have_css("#morph-field-input", count: 1)
    expect(probe_events("morph-field", "unmounted")).to eq(1)
    expect(probe_events("morph-field", "hydrated")).to eq(2)
    expect(probe_events("morph-removed", "unmounted")).to eq(1)
    expect(probe_events("morph-added", "hydrated")).to eq(1)
    # React still owns the dialogs rendered into the body: the kept one closes, the removed one is gone.
    expect(page).to have_no_css("[data-testid='morph-removed-dialog']")
    click_on "Close Kept island"
    expect(page).to have_no_css("[data-testid='morph-kept-dialog']")
    expect_mounted("morph-added")
    expect_mounted("morph-kept")
  end

  it "keeps, updates, removes, and adds components when a frame reloads with a morph" do
    visit "/turbo_frame_morph"
    %w[frame-morph-outside frame-morph-kept frame-morph-updated frame-morph-field frame-morph-removed].each do |test_id|
      expect_mounted(test_id)
    end
    page.execute_script("window.__TURBO_MORPH_MARKER__ = true")
    fill_in "frame-morph-kept-input", with: "typed"

    page.execute_script(<<~JS)
      document.cookie = "turbo_frame_morph_step=2; path=/";
      document.getElementById("morph-frame").reload();
    JS

    expect_mounted("frame-morph-added")
    expect_mounted("frame-morph-updated", "Updated frame island v2")
    expect(page).to have_no_css("[data-testid='frame-morph-removed']")
    expect_mounted("frame-morph-kept")
    expect(page).to have_field("frame-morph-kept-input", with: "typed", count: 1)
    expect(page.evaluate_script("window.__TURBO_MORPH_MARKER__")).to be(true)
    expect(probe_events("frame-morph-outside", "unmounted")).to eq(0)
    expect(probe_events("frame-morph-kept", "unmounted")).to eq(0)
    expect(probe_events("frame-morph-kept", "hydrated")).to eq(1)
    expect(probe_events("frame-morph-updated", "unmounted")).to eq(1)
    expect(probe_events("frame-morph-updated", "hydrated")).to eq(2)
    expect_mounted("frame-morph-field", "Frame field island v2")
    expect(page).to have_css("#frame-morph-field-input", count: 1)
    expect(probe_events("frame-morph-field", "unmounted")).to eq(1)
    expect(probe_events("frame-morph-field", "hydrated")).to eq(2)
    expect(probe_events("frame-morph-removed", "unmounted")).to eq(1)
    expect(probe_events("frame-morph-added", "hydrated")).to eq(1)
  end
end

describe "Turbo morph", :js do
  include_examples "Turbo morph with React components"

  # Stubbing Pro adds the inline mount script; a frame morph runs every script in the frame again, so
  # this checks that the kept components are not mounted twice.
  context "with pro features and immediate hydration" do
    include_context "with pro features and immediate hydration"

    include_examples "Turbo morph with React components"
  end
end

describe "Pages/client_side_log_throw", :ignore_js_errors, :js do
  subject { page }

  before { visit "/client_side_log_throw" }

  it "client side logging and error handling", :js do
    expect(page).to have_text "This example demonstrates client side logging and error handling."
  end
end

describe "Pages/Pure Component", :js do
  subject { page }

  before { visit "/pure_component" }

  it { is_expected.to have_text "This is a Pure Component!" }
end

describe "Pages/Hello World ReScript Component", :js do
  subject { page }

  before { visit "/client_side_rescript_hello_world" }

  it { expect_change_text_in_dom_selector("#HelloWorld-rescript-react-component-0") }
end

describe "Pages/server_side_log_throw", :ignore_js_errors, :js do
  subject { page }

  before { visit "/server_side_log_throw" }

  it "page has server side throw messages", :js do
    expect(page).to have_text "This example demonstrates server side logging and error handling."
    expect(page).to have_text "Exception in rendering!\n\nMessage: throw in HelloWorldWithLogAndThrow"
  end
end

describe "Pages/server_side_log_throw_raise", :js do
  subject { page }

  before { visit "/server_side_log_throw_raise" }

  it "redirects to /client_side_hello_world and flashes an error" do
    flash_message = page.find(:css, ".flash").text
    expect(flash_message).to eq("Error prerendering in react_on_rails. Redirected back to " \
                                "'/server_side_log_throw_raise_invoker'. See server logs for output.")
    expect(page).to have_current_path("/server_side_log_throw_raise_invoker")
  end
end

describe "Pages/index after using browser's back button", :js do
  subject { page }

  before do
    visit root_path
    visit "/client_side_hello_world"
    go_back
  end

  context "with server-rendered non-Redux component" do
    include_examples "React Component", "div#HelloWorld-react-component-1"
  end

  context "with legacy Redux render function" do
    include_examples "React Component", "div#ReduxApp-react-component-0"
  end
end

describe "React Router", :js do
  subject { page }

  before do
    visit "/react_router"
  end

  context "when rendering /react_router" do
    it { is_expected.to have_text("Woohoo, we can use react-router here!") }

    it "clicking links correctly renders other pages" do
      click_on "Router First Page"
      expect(page).to have_current_path("/react_router/first_page")
      first_page_header_text = page.find(:css, "h2#first-page").text
      expect(first_page_header_text).to eq("React Router First Page")

      click_on "Router Second Page"
      expect(page).to have_current_path("/react_router/second_page")
      second_page_header_text = page.find(:css, "h2#second-page").text
      expect(second_page_header_text).to eq("React Router Second Page")
    end
  end
end

describe "Manual Rendering", :js do
  subject { page }

  before { visit "/client_side_manual_render" }

  it "renderer function is called successfully" do
    header_text = page.find(:css, "h1#manual-render").text
    expect(header_text).to eq("Manual Render Example")
    expect(page).to have_text "If you can see this, you can register renderer functions."
  end
end

describe "renderedHtml from generator function", :js do
  subject { page }

  before { visit "/rendered_html" }

  it "renderedHtml should not have any errors" do
    expect(page).to have_text 'Props: {"hello":"world"}'
    expect(page.html).to include("[SERVER] RENDERED RenderedHtml to dom node with id")
  end
end

describe "Manual client hydration", :js do
  before { visit "/xhr_refresh" }

  it "HelloWorldRehydratable onChange should trigger" do
    within("form") do
      click_on "refresh"
    end
    wait_for_ajax
    within("#HelloWorldRehydratable-react-component-1") do
      find("input").set "Should update"
      within("h3") do
        expect(page).to have_content "Should update"
      end
    end
  end
end

describe "returns hash if hash_result == true even with prerendering error", :ignore_js_errors, :js do
  subject { page }

  before do
    visit "/broken_app"
  # rubocop:disable Lint/SuppressedException
  rescue Selenium::WebDriver::Error::JavascriptError
  end
  # rubocop:enable Lint/SuppressedException

  it "react_component should return hash" do
    expect(page.html).to include("Exception in rendering!")
  end
end

describe "generator function returns renderedHtml as an object with additional HTML markups" do
  shared_examples "renderedHtmls should not have any errors and set correct page title" do
    subject { page }

    before { visit react_helmet_path }

    it "renderedHtmls should not have any errors" do
      expect(page).to have_text 'Props: {"helloWorldData":{"name":"Mr. Server Side Rendering"}}'
      expect(page).to have_css "title", text: /\ACustom page title\z/, visible: :hidden
      expect(page.html).to include("[SERVER] RENDERED ReactHelmetApp to dom node with id")
    end
  end

  describe "with disabled JS", :rack_test do
    include_examples "renderedHtmls should not have any errors and set correct page title"
  end

  describe "with enabled JS", :js do
    include_examples "renderedHtmls should not have any errors and set correct page title"
    it "renders the name change" do
      expect_change_text_in_dom_selector("div#react-helmet-0")
    end
  end
end

describe "display images", :js do
  subject { page }

  before { visit "/image_example" }

  it "image_example should not have any errors" do
    expect(page).to have_text "Here is a label with a background-image from the CSS modules imported"
    expect(page.html).to include("[SERVER] RENDERED ImageExample to dom node with id")
  end
end

describe "use different props for server/client", :js do
  subject { page }

  before { visit "/server_side_hello_world_props" }

  it "image_example should not have any errors" do
    expect(page.html).to include("[SERVER] HelloWorldProps modification target prop value: server-only")
    expect(page.text).to include("Value of modification target prop: client-only")
  end
end

shared_examples "React Component Shared Store" do |url|
  subject { page }

  before { visit url }

  context url do
    it "Type in one component changes the other component" do
      expect(page).to have_current_path(url, ignore_query: true)
      new_text = "John Doe"
      new_text2 = "Jane Smith"
      within("#ReduxSharedStoreApp-react-component-0") do
        find("input").set new_text
        within("h3") do
          expect(page).to have_content new_text
        end
      end
      within("#ReduxSharedStoreApp-react-component-1") do
        within("h3") do
          expect(page).to have_content new_text
        end
        find("input").set new_text2
      end
      within("#ReduxSharedStoreApp-react-component-0") do
        within("h3") do
          expect(page).to have_content new_text2
        end
      end
    end
  end
end

describe "legacy Redux shared store, client only", :js do
  include_examples "React Component Shared Store", "/client_side_hello_world_shared_store"
end

describe "legacy Redux shared store, server side", :js do
  include_examples "React Component Shared Store", "/server_side_hello_world_shared_store"
end

describe "legacy Redux shared store, controller setup, client only", :js do
  include_examples "React Component Shared Store", "/client_side_hello_world_shared_store_controller"
end

describe "legacy Redux shared store, controller setup, server side", :js do
  include_examples "React Component Shared Store", "/server_side_hello_world_shared_store_controller"
end

describe "legacy Redux shared store, client side, defer", :js do
  include_examples "React Component Shared Store", "/client_side_hello_world_shared_store_defer"
end

describe "legacy Redux shared store, server side, defer", :js do
  include_examples "React Component Shared Store", "/server_side_hello_world_shared_store_defer"
end
