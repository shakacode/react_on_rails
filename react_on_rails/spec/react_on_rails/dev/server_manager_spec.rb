# frozen_string_literal: true

require_relative "../spec_helper"
require "react_on_rails/dev/server_manager"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "socket"
require "stringio"
require "tmpdir"

RSpec.describe ReactOnRails::Dev::ServerManager do
  # Suppress stdout/stderr during tests
  before(:all) do
    @original_stderr = $stderr
    @original_stdout = $stdout
    $stderr = File.open(File::NULL, "w")
    $stdout = File.open(File::NULL, "w")
  end

  after(:all) do
    $stderr = @original_stderr
    $stdout = @original_stdout
  end

  shared_context "with clean port env" do
    around do |example|
      old = {}
      # REACT_ON_RAILS_BASE_PORT and CONDUCTOR_PORT must be cleared too: if either
      # is set in the developer's shell (common inside a Conductor workspace),
      # the real PortSelector.select_ports! enters base-port mode, and any test
      # that doesn't stub select_ports! will see unexpected port assignments.
      # Mirrors port_selector_spec.rb's outer `around`.
      %w[PORT SHAKAPACKER_DEV_SERVER_PORT RENDERER_PORT REACT_RENDERER_URL
         RENDERER_URL REACT_ON_RAILS_BASE_PORT CONDUCTOR_PORT].each do |k|
        old[k] = ENV.fetch(k, nil)
        ENV.delete(k)
      end
      example.run
    ensure
      # `old` is assigned on the first line of the block and cannot fail, but
      # guard with `&.` so the ensure stays correct (and CodeQL-clean) if a
      # future change moves the assignment below something that can raise.
      old&.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    end
  end

  def mock_system_calls
    mock_process_managers
    mock_port_selector_defaults
    # Default to "Pro renderer active" so legacy base-port tests that expect
    # RENDERER_PORT / REACT_RENDERER_URL to be set still pass without each
    # context having to pre-set a renderer env var. The OSS guard is exercised
    # in a dedicated context below.
    allow(described_class).to receive(:pro_renderer_active?).and_return(true)
  end

  def mock_process_managers
    allow(ReactOnRails::Dev::PackGenerator).to receive(:generate).with(any_args)
    allow_any_instance_of(Kernel).to receive(:system).and_return(true)
    allow_any_instance_of(Kernel).to receive(:exit)
    allow(ReactOnRails::Dev::ProcessManager).to receive(:ensure_procfile)
    allow(ReactOnRails::Dev::ProcessManager).to receive(:run_with_process_manager)
    allow(ReactOnRails::Dev::DatabaseChecker).to receive(:check_database).and_return(true)
  end

  def mock_port_selector_defaults
    # Default to "no base port active" so a developer running specs inside a
    # Conductor workspace (REACT_ON_RAILS_BASE_PORT set in their shell) doesn't
    # silently redirect tests into the base-port branch. Individual contexts
    # that exercise base-port mode override these stubs.
    allow(ReactOnRails::Dev::PortSelector).to receive_messages(
      base_port_ports: nil,
      select_ports!: { rails: 3000, webpack: 3035, renderer: nil, base_port_mode: false }
    )
    allow(ReactOnRails::Dev::PortSelector).to receive(:find_available_port) { |start_port| start_port }
  end

  def capture_stdout
    output = StringIO.new
    original_stdout = $stdout
    $stdout = output
    yield
    output.string
  ensure
    $stdout = original_stdout
  end

  def run_start_contract_probe(code, rbs:)
    env = {
      "RUBYOPT" => "-rbundler/setup",
      "RBS_TEST_TARGET" => "ReactOnRails::Dev::ServerManager",
      "RBS_TEST_OPT" => "-I sig"
    }
    hooks = rbs ? ["-rrbs/test/setup"] : []
    Open3.capture3(env, RbConfig.ruby, *hooks, "-Ilib", "-rreact_on_rails/dev", "-e", code)
  end

  # `.start` now wraps the process-manager run in a real, flock-backed dev
  # session that writes tmp/react_on_rails/dev-session.json under the cwd. The
  # session mechanics have dedicated coverage in "worktree-scoped dev sessions";
  # everywhere else the wrapper is a pass-through.
  before { allow(described_class).to receive(:with_dev_session).and_yield }

  describe ".start" do
    before { mock_system_calls }

    around do |example|
      original_port = ENV.fetch("PORT", nil)
      ENV.delete("PORT")
      example.run
    ensure
      if original_port.nil?
        ENV.delete("PORT")
      else
        ENV["PORT"] = original_port
      end
    end

    it "starts development mode by default" do
      expect(ReactOnRails::Dev::PackGenerator).to receive(:generate)
      expect(ReactOnRails::Dev::ProcessManager).to receive(:ensure_procfile).with("Procfile.dev")
      expect(ReactOnRails::Dev::ProcessManager).to receive(:run_with_process_manager).with("Procfile.dev")

      described_class.start(:development)
    end

    it "accepts omitted mode and procfile" do
      expect(ReactOnRails::Dev::ProcessManager).to receive(:ensure_procfile).with("Procfile.dev")
      expect(ReactOnRails::Dev::ProcessManager).to receive(:run_with_process_manager).with("Procfile.dev")

      described_class.start
    end

    it "sets default PORT=3000 for development mode" do
      expect(ReactOnRails::Dev::ProcessManager).to receive(:run_with_process_manager).with("Procfile.dev") do
        expect(ENV.fetch("PORT", nil)).to eq("3000")
      end

      described_class.start(:development)
    end

    it "starts HMR mode same as development" do
      expect(ReactOnRails::Dev::PackGenerator).to receive(:generate)
      expect(ReactOnRails::Dev::ProcessManager).to receive(:ensure_procfile).with("Procfile.dev")
      expect(ReactOnRails::Dev::ProcessManager).to receive(:run_with_process_manager).with("Procfile.dev")

      described_class.start(:hmr)
    end

    it "starts static development mode" do
      expect(ReactOnRails::Dev::PackGenerator).to receive(:generate)
      expect(ReactOnRails::Dev::ProcessManager).to receive(:ensure_procfile).with("Procfile.dev-static-assets")
      expect(ReactOnRails::Dev::ProcessManager).to receive(:run_with_process_manager).with("Procfile.dev-static-assets")

      described_class.start(:static)
    end

    it "schedules a one-time browser open when requested" do
      expect(described_class).to receive(:schedule_browser_open).with(3000, route: "/", once: true, explicit: false)
      expect(ReactOnRails::Dev::ProcessManager).to receive(:run_with_process_manager).with("Procfile.dev")

      described_class.start(:development, nil, route: "/", open_browser_once: true)
    end

    it "schedules an explicit browser open when --open-browser is passed" do
      expect(described_class).to receive(:schedule_browser_open).with(3000, route: "/", once: false, explicit: true)
      expect(ReactOnRails::Dev::ProcessManager).to receive(:run_with_process_manager).with("Procfile.dev")

      described_class.start(:development, nil, route: "/", open_browser: true)
    end

    it "starts production-like mode" do
      env = { "NODE_ENV" => "production" }
      argv = ["bundle", "exec", "rails", "assets:precompile"]
      status_double = instance_double(Process::Status, success?: true)
      expect(Open3).to receive(:capture3).with(env, *argv).and_return(["output", "", status_double])
      expect(ReactOnRails::Dev::ProcessManager).to receive(:ensure_procfile).with("Procfile.dev-prod-assets")
      expect(ReactOnRails::Dev::ProcessManager).to receive(:run_with_process_manager).with("Procfile.dev-prod-assets")

      described_class.start(:production_like)
    end

    it "passes procfile_port to print_server_info in production-like mode" do
      ENV["PORT"] = "4000"
      env = { "NODE_ENV" => "production" }
      argv = ["bundle", "exec", "rails", "assets:precompile"]
      status_double = instance_double(Process::Status, success?: true)
      allow(Open3).to receive(:capture3).with(env, *argv).and_return(["output", "", status_double])

      port_at_server_info_time = nil
      allow(described_class).to receive(:print_server_info).and_wrap_original do |m, *args, **kwargs|
        port_at_server_info_time = args[2]
        m.call(*args, **kwargs)
      end

      described_class.start(:production_like)

      expect(port_at_server_info_time).to eq(4000)
    ensure
      ENV.delete("PORT")
    end

    it "normalizes an invalid PORT to an auto-selected port in production-like mode" do
      ENV["PORT"] = "abc"
      env = { "NODE_ENV" => "production" }
      argv = ["bundle", "exec", "rails", "assets:precompile"]
      status_double = instance_double(Process::Status, success?: true)
      allow(Open3).to receive(:capture3).with(env, *argv).and_return(["output", "", status_double])
      allow(ReactOnRails::Dev::PortSelector).to receive(:find_available_port).with(3001).and_return(3005)
      expect(ReactOnRails::Dev::ProcessManager)
        .to receive(:run_with_process_manager).with("Procfile.dev-prod-assets") do
          expect(ENV.fetch("PORT", nil)).to eq("3005")
        end

      expect { described_class.start(:production_like) }
        .to output(/PORT=.*not a valid port/).to_stderr
    ensure
      ENV.delete("PORT")
    end

    it "sets default PORT=3001 for production-like mode" do
      env = { "NODE_ENV" => "production" }
      argv = ["bundle", "exec", "rails", "assets:precompile"]
      status_double = instance_double(Process::Status, success?: true)
      expect(Open3).to receive(:capture3).with(env, *argv).and_return(["output", "", status_double])
      expect(ReactOnRails::Dev::ProcessManager)
        .to receive(:run_with_process_manager).with("Procfile.dev-prod-assets") do
          expect(ENV.fetch("PORT", nil)).to eq("3001")
        end

      described_class.start(:production_like)
    end

    it "does not override an existing PORT value" do
      ENV["PORT"] = "4242"
      expect(ReactOnRails::Dev::ProcessManager).to receive(:run_with_process_manager).with("Procfile.dev") do
        expect(ENV.fetch("PORT", nil)).to eq("4242")
      end

      described_class.start(:development)
    end

    it "starts production-like mode with custom rails_env" do
      env = { "NODE_ENV" => "production", "RAILS_ENV" => "staging" }
      argv = ["bundle", "exec", "rails", "assets:precompile"]
      status_double = instance_double(Process::Status, success?: true)
      expect(Open3).to receive(:capture3).with(env, *argv).and_return(["output", "", status_double])
      expect(ReactOnRails::Dev::ProcessManager).to receive(:ensure_procfile).with("Procfile.dev-prod-assets")
      expect(ReactOnRails::Dev::ProcessManager).to receive(:run_with_process_manager).with("Procfile.dev-prod-assets")

      described_class.start(:production_like, nil, verbose: false, rails_env: "staging")
    end

    it "prints the bundler compilation hint for rspack precompile errors" do
      allow(described_class).to receive(:configured_assets_bundler).and_return("rspack")
      allow(ReactOnRails::Dev::ServiceChecker).to receive(:check_services).and_return(true)
      allow(ReactOnRails::Dev::PortSelector).to receive(:find_available_port).with(3001).and_return(3001)
      env = { "NODE_ENV" => "production" }
      argv = ["bundle", "exec", "rails", "assets:precompile"]
      status_double = instance_double(Process::Status, success?: false)
      expect(Open3).to receive(:capture3)
        .with(env, *argv)
        .and_return(["", "Rspack build failed", status_double])

      expect { described_class.start(:production_like) }
        .to output(%r{Rspack compilation:.*Check JavaScript/rspack errors above}m).to_stdout_from_any_process
    end

    it "rejects invalid rails_env with shell injection characters" do
      expect_any_instance_of(Kernel).to receive(:exit).with(1)
      allow_any_instance_of(Kernel).to receive(:puts) # Allow other puts calls
      error_pattern = /Invalid rails_env.*Must contain only letters, numbers, and underscores/
      expect_any_instance_of(Kernel).to receive(:puts).with(error_pattern)

      described_class.start(:production_like, nil, verbose: false, rails_env: "production; rm -rf /")
    end

    it "raises error for unknown mode" do
      # Test Ruby's error contract independently: RBS reports its type error
      # instead when this invalid literal is passed under runtime checking.
      code = <<~RUBY
        begin
          ReactOnRails::Dev::ServerManager.start(:unknown)
          abort "unknown mode was accepted"
        rescue ArgumentError => error
          abort error.message unless error.message == "Unknown mode: unknown"
          puts error.class
        end
      RUBY
      stdout, stderr, status = run_start_contract_probe(code, rbs: false)

      expect(status.success?).to be(true), stderr
      expect(stdout).to eq("ArgumentError\n")
    end

    it "rejects invalid start arguments through the real RBS hook" do
      code = <<~RUBY
        require "rspec/mocks/standalone"
        manager = ReactOnRails::Dev::ServerManager
        # RBS reports violations after invoking the method. Isolate all startup
        # side effects while retaining the real hook on the public entry point.
        allow(manager).to receive(:run_development)
        allow(manager).to receive(:run_static_development)
        allow(manager).to receive(:run_production_like)
        invalid_calls = [
          -> { manager.start(:unknown) },
          -> { manager.start(nil) },
          -> { manager.start(:development, 123) },
          -> { manager.start(:development, nil, skip_database_check: "yes") },
          -> { manager.start(:development, nil, open_browser: "yes") },
          -> { manager.start(:development, nil, open_browser_once: "yes") },
          -> { manager.start(:development, nil, unknown_option: true) }
        ]
        invalid_calls.each do |call|
          begin
            call.call
            abort "invalid start arguments were accepted"
          rescue RBS::Test::Tester::TypeError => error
            abort error.message unless error.message.include?("ServerManager.start") &&
                                       error.message.match?(/Argument(?:Type)?Error/)
          end
        end
        puts "rejected 7 invalid calls"
      RUBY
      stdout, stderr, status = run_start_contract_probe(code, rbs: true)

      expect(status.success?).to be(true), stderr
      expect(stdout).to eq("rejected 7 invalid calls\n")
    end

    context "when REACT_ON_RAILS_BASE_PORT is set in production-like mode" do
      include_context "with clean port env"

      before do
        # production-like mode does not call configure_ports directly, so stub
        # the base-port accessor to simulate an active base port without
        # touching PortSelector internals. The non-base-port branch still runs
        # sync_renderer_port_and_url for RENDERER_PORT auto-derivation (see the
        # separate context below).
        allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_ports)
          .and_return({ rails: 4000, webpack: 4001, renderer: 4002, base_port_mode: true })
        status_double = instance_double(Process::Status, success?: true)
        allow(Open3).to receive(:capture3).and_return(["output", "", status_double])
      end

      it "derives PORT from the base port instead of the 3001 default" do
        described_class.start(:production_like)
        expect(ENV.fetch("PORT", nil)).to eq("4000")
      end

      it "applies SHAKAPACKER_DEV_SERVER_PORT from base+1 even though prod mode doesn't use webpack-dev-server" do
        # Intentional, not a bug: prod mode runs static assets and does not use
        # webpack-dev-server, but applying all three env vars keeps prod mode
        # consistent with dev/static so any tooling that reads them (shell aliases,
        # process inspectors, a subsequent `bin/dev` in the same shell) sees the
        # same derived values regardless of which bin/dev mode is active. See
        # the matching comment above #apply_base_port_env in server_manager.rb.
        described_class.start(:production_like)
        expect(ENV.fetch("SHAKAPACKER_DEV_SERVER_PORT", nil)).to eq("4001")
      end

      it "applies RENDERER_PORT from base+2" do
        described_class.start(:production_like)
        expect(ENV.fetch("RENDERER_PORT", nil)).to eq("4002")
      end

      it "applies the derived REACT_RENDERER_URL" do
        described_class.start(:production_like)
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("http://localhost:4002")
      end

      it "does not fall through to find_available_port(3001) when base port is active" do
        expect(ReactOnRails::Dev::PortSelector).not_to receive(:find_available_port)
        described_class.start(:production_like)
      end

      it "overrides a pre-set PORT=3001 with the base-derived value" do
        # Mirrors the dev-mode contract: base port > explicit per-service env vars.
        ENV["PORT"] = "3001"
        described_class.start(:production_like)
        expect(ENV.fetch("PORT", nil)).to eq("4000")
      end
    end

    context "when CONDUCTOR_PORT is set in production-like mode (no REACT_ON_RAILS_BASE_PORT)" do
      include_context "with clean port env"

      before do
        allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_ports)
          .and_return({ rails: 5000, webpack: 5001, renderer: 5002, base_port_mode: true })
        status_double = instance_double(Process::Status, success?: true)
        allow(Open3).to receive(:capture3).and_return(["output", "", status_double])
      end

      it "honors the base port just like REACT_ON_RAILS_BASE_PORT" do
        described_class.start(:production_like)
        expect(ENV.fetch("PORT", nil)).to eq("5000")
      end
    end

    # `bin/dev prod` used to skip `sync_renderer_port_and_url` — dev and static
    # modes auto-derived REACT_RENDERER_URL from a bare RENDERER_PORT and
    # warned on mismatches, but prod-like mode did not. These specs lock in
    # the new parity: without base port mode, production-like now runs the
    # same renderer env sync that `bin/dev` and `bin/dev static` do.
    context "when production-like mode runs without base port" do
      include_context "with clean port env"

      before do
        allow(ReactOnRails::Dev::PortSelector).to receive_messages(base_port_ports: nil, find_available_port: 3001)
        status_double = instance_double(Process::Status, success?: true)
        allow(Open3).to receive(:capture3).and_return(["output", "", status_double])
      end

      it "auto-derives REACT_RENDERER_URL from a bare RENDERER_PORT" do
        ENV["RENDERER_PORT"] = "3800"
        described_class.start(:production_like)
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("http://localhost:3800")
      end

      it "warns when RENDERER_PORT and REACT_RENDERER_URL disagree" do
        ENV["RENDERER_PORT"] = "3801"
        ENV["REACT_RENDERER_URL"] = "http://localhost:3800"
        expect { described_class.start(:production_like) }
          .to output(%r{RENDERER_PORT=3801 does not match REACT_RENDERER_URL=http://localhost:3800}).to_stderr
      end
    end

    context "when running production-like mode without a base port" do
      include_context "with clean port env"

      before do
        allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_ports).and_return(nil)
        status_double = instance_double(Process::Status, success?: true)
        allow(Open3).to receive(:capture3).and_return(["output", "", status_double])
      end

      it "still uses the 3001 prod-specific default when no base port is set" do
        described_class.start(:production_like)
        expect(ENV.fetch("PORT", nil)).to eq("3001")
      end

      it "still respects a pre-set valid PORT when no base port is set" do
        # Preserves the existing "PORT is sticky" behavior so users who pin a
        # specific prod-assets port in their env aren't surprised by the
        # base-port change.
        ENV["PORT"] = "4242"
        described_class.start(:production_like)
        expect(ENV.fetch("PORT", nil)).to eq("4242")
      end

      it "exits cleanly when find_available_port raises NoPortAvailable" do
        # Mirrors the existing rescue in `configure_ports`. Without the rescue
        # in `run_production_like`, an exhausted port range produced an
        # unhandled Ruby backtrace instead of a one-line warning.
        allow(ReactOnRails::Dev::PortSelector).to receive(:find_available_port)
          .and_raise(ReactOnRails::Dev::PortSelector::NoPortAvailable, "No port found")
        ENV["PORT"] = "abc"
        expect_any_instance_of(Kernel).to receive(:exit).with(1)
        expect { described_class.start(:production_like) }.to output(/No port found/).to_stderr
      end
    end

    context "when configuring ports" do
      before do
        mock_system_calls
        allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
          .and_return({ rails: 3000, webpack: 3035, renderer: nil, base_port_mode: false })
      end

      around do |example|
        old_port = ENV.fetch("PORT", nil)
        old_webpack_port = ENV.fetch("SHAKAPACKER_DEV_SERVER_PORT", nil)
        ENV.delete("PORT")
        ENV.delete("SHAKAPACKER_DEV_SERVER_PORT")
        example.run
      ensure
        ENV["PORT"] = old_port
        ENV["SHAKAPACKER_DEV_SERVER_PORT"] = old_webpack_port
      end

      it "sets PORT env var before starting development mode" do
        described_class.start(:development)
        expect(ENV.fetch("PORT", nil)).to eq("3000")
      end

      it "sets SHAKAPACKER_DEV_SERVER_PORT env var before starting development mode" do
        described_class.start(:development)
        expect(ENV.fetch("SHAKAPACKER_DEV_SERVER_PORT", nil)).to eq("3035")
      end

      it "sets PORT env var before starting static mode" do
        described_class.start(:static)
        expect(ENV.fetch("PORT", nil)).to eq("3000")
      end

      it "uses auto-detected ports when defaults are occupied" do
        allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
          .and_return({ rails: 3001, webpack: 3036, renderer: nil, base_port_mode: false })
        described_class.start(:development)
        expect(ENV.fetch("PORT", nil)).to eq("3001")
        expect(ENV.fetch("SHAKAPACKER_DEV_SERVER_PORT", nil)).to eq("3036")
      end

      it "has PORT set when print_procfile_info is called in development mode" do
        allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
          .and_return({ rails: 3001, webpack: 3036, renderer: nil, base_port_mode: false })

        port_at_print_time = nil
        allow(described_class).to receive(:print_procfile_info).and_wrap_original do |m, *args, **kwargs|
          port_at_print_time = ENV.fetch("PORT", nil)
          m.call(*args, **kwargs)
        end

        described_class.start(:development)

        expect(port_at_print_time).to eq("3001")
      end

      it "passes the auto-detected port to print_server_info in static mode" do
        allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
          .and_return({ rails: 3001, webpack: 3036, renderer: nil, base_port_mode: false })

        port_at_server_info_time = nil
        allow(described_class).to receive(:print_server_info).and_wrap_original do |m, *args, **kwargs|
          port_at_server_info_time = args[2]
          m.call(*args, **kwargs)
        end

        described_class.start(:static)

        expect(port_at_server_info_time).to eq(3001)
      end

      it "has PORT set when print_procfile_info is called in static mode" do
        allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
          .and_return({ rails: 3001, webpack: 3036, renderer: nil, base_port_mode: false })

        port_at_print_time = nil
        allow(described_class).to receive(:print_procfile_info).and_wrap_original do |m, *args, **kwargs|
          port_at_print_time = ENV.fetch("PORT", nil)
          m.call(*args, **kwargs)
        end

        described_class.start(:static)

        expect(port_at_print_time).to eq("3001")
      end

      it "exits cleanly when no port pair is available" do
        allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
          .and_raise(ReactOnRails::Dev::PortSelector::NoPortAvailable, "No available port pair found")

        expect_any_instance_of(Kernel).to receive(:exit).with(1)
        expect { described_class.start(:development) }.not_to raise_error
      end
    end

    context "when configuring ports with a base port active" do
      include_context "with clean port env"

      before do
        mock_system_calls
        # configure_ports calls select_ports! once; select_ports! internally
        # consults base_port_ports and returns that hash when base-port mode
        # is active. Stub both so every code path (select_ports! callers and
        # direct base_port_ports callers like run_production_like) sees the
        # same base-port result.
        base_port_hash = { rails: 5000, webpack: 5001, renderer: 5002, base_port_mode: true }
        allow(ReactOnRails::Dev::PortSelector).to receive_messages(
          base_port_ports: base_port_hash,
          select_ports!: base_port_hash
        )
      end

      it "overrides a pre-existing PORT with the base-derived Rails port" do
        ENV["PORT"] = "3000"
        described_class.start(:development)
        expect(ENV.fetch("PORT", nil)).to eq("5000")
      end

      it "overrides a pre-existing SHAKAPACKER_DEV_SERVER_PORT with the base-derived webpack port" do
        ENV["SHAKAPACKER_DEV_SERVER_PORT"] = "3035"
        described_class.start(:development)
        expect(ENV.fetch("SHAKAPACKER_DEV_SERVER_PORT", nil)).to eq("5001")
      end

      it "overrides pre-existing RENDERER_PORT and REACT_RENDERER_URL with base-derived values" do
        ENV["RENDERER_PORT"] = "3800"
        ENV["REACT_RENDERER_URL"] = "http://localhost:3800"
        described_class.start(:development)
        expect(ENV.fetch("RENDERER_PORT", nil)).to eq("5002")
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("http://localhost:5002")
      end

      it "warns before overriding a non-localhost REACT_RENDERER_URL" do
        ENV["REACT_RENDERER_URL"] = "http://renderer.internal:3800"
        expect { described_class.start(:development) }
          .to output(%r{Overriding REACT_RENDERER_URL="http://renderer.internal:3800"}).to_stderr
      end

      it "rewrites a remote REACT_RENDERER_URL to the standard localhost derived URL" do
        ENV["REACT_RENDERER_URL"] = "http://renderer.internal:3800"
        described_class.start(:development)
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("http://localhost:5002")
      end

      it "warns before overriding a localhost REACT_RENDERER_URL on a different port" do
        ENV["REACT_RENDERER_URL"] = "http://localhost:3800"
        expect { described_class.start(:development) }
          .to output(%r{Overriding REACT_RENDERER_URL="http://localhost:3800" with http://localhost:5002}).to_stderr
      end

      it "preserves an explicit IPv4 localhost REACT_RENDERER_URL host in base-port mode" do
        ENV["REACT_RENDERER_URL"] = "http://127.0.0.1:3800"
        expect { described_class.start(:development) }
          .to output(%r{Overriding REACT_RENDERER_URL="http://127.0.0.1:3800" with http://127.0.0.1:5002})
          .to_stderr
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("http://127.0.0.1:5002")
      end

      it "preserves an explicit IPv6 localhost REACT_RENDERER_URL host in base-port mode" do
        ENV["REACT_RENDERER_URL"] = "http://[::1]:3800"
        expect { described_class.start(:development) }
          .to output(%r{Overriding REACT_RENDERER_URL="http://\[::1\]:3800" with http://\[::1\]:5002})
          .to_stderr
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("http://[::1]:5002")
      end

      it "warns before overriding an HTTPS localhost REACT_RENDERER_URL on a different port" do
        ENV["REACT_RENDERER_URL"] = "https://localhost:3800"
        expect { described_class.start(:development) }
          .to output(%r{Overriding REACT_RENDERER_URL="https://localhost:3800"}).to_stderr
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("https://localhost:5002")
      end

      it "does not warn when REACT_RENDERER_URL already equals the derived URL" do
        ENV["REACT_RENDERER_URL"] = "http://localhost:5002"
        expect { described_class.start(:development) }
          .not_to output(/Overriding REACT_RENDERER_URL/).to_stderr
      end

      it "rewrites a legacy RENDERER_URL to the derived URL" do
        ENV["RENDERER_URL"] = "http://localhost:3800"
        described_class.start(:development)
        expect(ENV.fetch("RENDERER_URL", nil)).to eq("http://localhost:5002")
      end

      it "preserves a legacy localhost-equivalent RENDERER_URL host when REACT_RENDERER_URL is unset" do
        ENV["RENDERER_URL"] = "http://127.0.0.1:3800"
        described_class.start(:development)
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("http://127.0.0.1:5002")
        expect(ENV.fetch("RENDERER_URL", nil)).to eq("http://127.0.0.1:5002")
      end

      it "warns before overriding a legacy RENDERER_URL on a different port" do
        ENV["RENDERER_URL"] = "http://localhost:3800"
        expect { described_class.start(:development) }
          .to output(%r{Overriding RENDERER_URL="http://localhost:3800" with http://localhost:5002}).to_stderr
      end

      it "does not introduce RENDERER_URL when it is unset" do
        described_class.start(:development)
        expect(ENV).not_to have_key("RENDERER_URL")
      end

      it "does not warn when RENDERER_URL already equals the derived URL" do
        ENV["RENDERER_URL"] = "http://localhost:5002"
        expect { described_class.start(:development) }
          .not_to output(/Overriding RENDERER_URL/).to_stderr
      end

      it "warns before overriding a pre-existing PORT" do
        ENV["PORT"] = "3000"
        expect { described_class.start(:development) }
          .to output(/Overriding PORT="3000" with 5000/).to_stderr
      end

      it "warns before overriding a pre-existing SHAKAPACKER_DEV_SERVER_PORT" do
        ENV["SHAKAPACKER_DEV_SERVER_PORT"] = "3035"
        expect { described_class.start(:development) }
          .to output(/Overriding SHAKAPACKER_DEV_SERVER_PORT="3035" with 5001/).to_stderr
      end

      it "warns before overriding a pre-existing RENDERER_PORT" do
        ENV["RENDERER_PORT"] = "3800"
        expect { described_class.start(:development) }
          .to output(/Overriding RENDERER_PORT="3800" with 5002/).to_stderr
      end

      it "does not warn when PORT is unset" do
        expect { described_class.start(:development) }
          .not_to output(/Overriding PORT/).to_stderr
      end

      it "does not warn when PORT already matches the derived value" do
        ENV["PORT"] = "5000"
        expect { described_class.start(:development) }
          .not_to output(/Overriding PORT/).to_stderr
      end

      it "does not warn when PORT matches the derived value with surrounding whitespace" do
        ENV["PORT"] = " 5000 "
        expect { described_class.start(:development) }
          .not_to output(/Overriding PORT/).to_stderr
      end

      it "does not warn when RENDERER_PORT already matches the derived value" do
        ENV["RENDERER_PORT"] = "5002"
        expect { described_class.start(:development) }
          .not_to output(/Overriding RENDERER_PORT/).to_stderr
      end

      it "applies the base-derived PORT in static mode" do
        # Both run_static_development and run_development call configure_ports,
        # so the base-port behavior should be identical across modes. This
        # locks in :static so a future refactor that drops configure_ports
        # from run_static_development gets caught.
        described_class.start(:static)
        expect(ENV.fetch("PORT", nil)).to eq("5000")
      end

      it "applies the base-derived SHAKAPACKER_DEV_SERVER_PORT in static mode" do
        described_class.start(:static)
        expect(ENV.fetch("SHAKAPACKER_DEV_SERVER_PORT", nil)).to eq("5001")
      end

      it "applies the base-derived RENDERER_PORT in static mode" do
        described_class.start(:static)
        expect(ENV.fetch("RENDERER_PORT", nil)).to eq("5002")
      end
    end

    context "when base port mode is active in an OSS-only environment" do
      include_context "with clean port env"

      before do
        mock_system_calls
        # Disable the default Pro stub so the OSS guard runs for real.
        allow(described_class).to receive(:pro_renderer_active?).and_call_original
        allow(Gem.loaded_specs).to receive(:key?).and_call_original
        allow(Gem.loaded_specs).to receive(:key?).with("react_on_rails_pro").and_return(false)
        base_port_hash = { rails: 5000, webpack: 5001, renderer: 5002, base_port_mode: true }
        allow(ReactOnRails::Dev::PortSelector).to receive_messages(
          base_port_ports: base_port_hash,
          select_ports!: base_port_hash
        )
      end

      it "still applies the base-derived PORT" do
        described_class.start(:development)
        expect(ENV.fetch("PORT", nil)).to eq("5000")
      end

      it "still applies the base-derived SHAKAPACKER_DEV_SERVER_PORT" do
        described_class.start(:development)
        expect(ENV.fetch("SHAKAPACKER_DEV_SERVER_PORT", nil)).to eq("5001")
      end

      it "does not set RENDERER_PORT for OSS users without a renderer" do
        described_class.start(:development)
        expect(ENV).not_to have_key("RENDERER_PORT")
      end

      it "does not set REACT_RENDERER_URL for OSS users without a renderer" do
        described_class.start(:development)
        expect(ENV).not_to have_key("REACT_RENDERER_URL")
      end

      it "still applies RENDERER_PORT when the user has pre-set a renderer env var" do
        # A user without the Pro gem who is configuring their own node renderer
        # is signaled by any RENDERER_* env var. The guard should treat them
        # the same as a Pro user and apply the derived block.
        ENV["RENDERER_PORT"] = "3800"
        described_class.start(:development)
        expect(ENV.fetch("RENDERER_PORT", nil)).to eq("5002")
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("http://localhost:5002")
      end
    end

    context "when PORT/SHAKAPACKER_DEV_SERVER_PORT are set to empty strings" do
      include_context "with clean port env"

      before do
        mock_system_calls
        allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
          .and_return({ rails: 3000, webpack: 3035, renderer: nil, base_port_mode: false })
      end

      it "treats PORT='' as unset and applies the selected Rails port" do
        ENV["PORT"] = ""
        described_class.start(:development)
        expect(ENV.fetch("PORT", nil)).to eq("3000")
      end

      it "treats SHAKAPACKER_DEV_SERVER_PORT='' as unset and applies the selected webpack port" do
        ENV["SHAKAPACKER_DEV_SERVER_PORT"] = ""
        described_class.start(:development)
        expect(ENV.fetch("SHAKAPACKER_DEV_SERVER_PORT", nil)).to eq("3035")
      end
    end

    context "when PORT/SHAKAPACKER_DEV_SERVER_PORT hold invalid values" do
      include_context "with clean port env"

      before do
        mock_system_calls
        allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
          .and_return({ rails: 3000, webpack: 3035, renderer: nil, base_port_mode: false })
      end

      it "overwrites an out-of-range PORT with the selected Rails port" do
        ENV["PORT"] = "99999"
        described_class.start(:development)
        expect(ENV.fetch("PORT", nil)).to eq("3000")
      end

      it "overwrites a non-numeric PORT with the selected Rails port" do
        ENV["PORT"] = "abc"
        described_class.start(:development)
        expect(ENV.fetch("PORT", nil)).to eq("3000")
      end

      it "overwrites an out-of-range SHAKAPACKER_DEV_SERVER_PORT" do
        ENV["SHAKAPACKER_DEV_SERVER_PORT"] = "99999"
        described_class.start(:development)
        expect(ENV.fetch("SHAKAPACKER_DEV_SERVER_PORT", nil)).to eq("3035")
      end
    end

    context "when REACT_RENDERER_URL is set without RENDERER_PORT" do
      include_context "with clean port env"

      before do
        mock_system_calls
        allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
          .and_return({ rails: 3000, webpack: 3035, renderer: nil, base_port_mode: false })
      end

      it "warns that the node renderer may bind to a different port" do
        ENV["REACT_RENDERER_URL"] = "http://localhost:3801"
        expect { described_class.start(:development) }
          .to output(/set without RENDERER_PORT/).to_stderr
      end

      it "does not warn for a remote renderer URL when no local renderer process is being configured" do
        ENV["REACT_RENDERER_URL"] = "http://renderer:3801"
        expect { described_class.start(:development) }
          .not_to output(/set without RENDERER_PORT/).to_stderr
      end
    end

    context "when legacy RENDERER_URL is set without REACT_RENDERER_URL" do
      include_context "with clean port env"

      before do
        mock_system_calls
        allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
          .and_return({ rails: 3000, webpack: 3035, renderer: nil, base_port_mode: false })
      end

      it "warns about the rename so silent fallback to the default URL is surfaced" do
        ENV["RENDERER_URL"] = "http://renderer:3800"
        expect { described_class.start(:development) }
          .to output(/RENDERER_URL is set but REACT_RENDERER_URL is not/).to_stderr
      end

      it "does not warn when both are set to the same value" do
        ENV["RENDERER_URL"] = "http://renderer:3800"
        ENV["REACT_RENDERER_URL"] = "http://renderer:3800"
        expect { described_class.start(:development) }
          .not_to output(/RENDERER_URL/).to_stderr
      end

      it "warns when both are set but the values disagree" do
        ENV["RENDERER_URL"] = "http://renderer:3800"
        ENV["REACT_RENDERER_URL"] = "http://renderer:3801"
        expect { described_class.start(:development) }
          .to output(/both set but disagree/).to_stderr
      end

      it "tolerates whitespace-only differences as equivalent" do
        ENV["RENDERER_URL"] = "  http://renderer:3800  "
        ENV["REACT_RENDERER_URL"] = "http://renderer:3800"
        expect { described_class.start(:development) }
          .not_to output(/RENDERER_URL/).to_stderr
      end
    end

    context "when RENDERER_PORT is set explicitly without a base port" do
      include_context "with clean port env"

      before do
        mock_system_calls
        allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
          .and_return({ rails: 3000, webpack: 3035, renderer: nil, base_port_mode: false })
      end

      it "derives REACT_RENDERER_URL from the explicit RENDERER_PORT" do
        ENV["RENDERER_PORT"] = "3801"
        described_class.start(:development)
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("http://localhost:3801")
      end

      it "announces the derived REACT_RENDERER_URL on stderr alongside other env-mutation warnings" do
        ENV["RENDERER_PORT"] = "3801"
        expect { described_class.start(:development) }
          .to output(%r{RENDERER_PORT=3801 set without REACT_RENDERER_URL; deriving REACT_RENDERER_URL=http://localhost:3801}).to_stderr
      end

      it "leaves a pre-existing REACT_RENDERER_URL untouched" do
        ENV["RENDERER_PORT"] = "3801"
        ENV["REACT_RENDERER_URL"] = "http://renderer.internal:3801"
        described_class.start(:development)
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("http://renderer.internal:3801")
      end

      it "warns when RENDERER_PORT and REACT_RENDERER_URL disagree" do
        ENV["RENDERER_PORT"] = "3801"
        ENV["REACT_RENDERER_URL"] = "http://localhost:3800"
        expect { described_class.start(:development) }
          .to output(%r{RENDERER_PORT=3801 does not match REACT_RENDERER_URL=http://localhost:3800}).to_stderr
      end

      it "does not warn when RENDERER_PORT appears inside REACT_RENDERER_URL" do
        ENV["RENDERER_PORT"] = "3801"
        ENV["REACT_RENDERER_URL"] = "http://renderer.internal:3801"
        expect { described_class.start(:development) }.not_to output(/does not match/).to_stderr
      end

      # Basic-auth password digits used to trick the pre-URI.parse guard regex:
      # `[^/]+` would backtrack, match `user` as host, and consume `:3800` from
      # the password. The early `return true` was skipped, URI.parse returned
      # the scheme default (80), and the mismatch check fired spuriously.
      it "does not warn for a basic-auth URL where the password contains digits matching RENDERER_PORT" do
        ENV["RENDERER_PORT"] = "3800"
        ENV["REACT_RENDERER_URL"] = "http://user:3800@renderer.internal:3800"
        expect { described_class.start(:development) }.not_to output(/does not match/).to_stderr
      end

      it "warns when a short RENDERER_PORT is only a substring of the URL port" do
        # :80 is a substring of :3800 — substring matching would miss this mismatch.
        ENV["RENDERER_PORT"] = "80"
        ENV["REACT_RENDERER_URL"] = "http://localhost:3800"
        expect { described_class.start(:development) }
          .to output(/RENDERER_PORT=80 does not match/).to_stderr
      end

      it "warns, deletes the bad RENDERER_PORT, and skips URL construction when RENDERER_PORT is non-numeric" do
        ENV["RENDERER_PORT"] = "abc"
        expect { described_class.start(:development) }
          .to output(/RENDERER_PORT=.*not a valid port \(1\.\.65535\)/).to_stderr
        expect(ENV.fetch("RENDERER_PORT", nil)).to be_nil
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to be_nil
      end

      it "clears a localhost REACT_RENDERER_URL when invalid RENDERER_PORT would otherwise " \
         "leave Rails on a stale port" do
        ENV["RENDERER_PORT"] = "abc"
        ENV["REACT_RENDERER_URL"] = "http://localhost:3900"
        expect { described_class.start(:development) }
          .to output(%r{Clearing REACT_RENDERER_URL=http://localhost:3900}).to_stderr
        expect(ENV.fetch("RENDERER_PORT", nil)).to be_nil
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to be_nil
      end

      it "keeps a remote REACT_RENDERER_URL when invalid RENDERER_PORT is ignored" do
        ENV["RENDERER_PORT"] = "abc"
        ENV["REACT_RENDERER_URL"] = "http://renderer.internal:3900"
        described_class.start(:development)
        expect(ENV.fetch("RENDERER_PORT", nil)).to be_nil
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("http://renderer.internal:3900")
      end

      it "deletes an out-of-range RENDERER_PORT so the Procfile fallback can apply" do
        ENV["RENDERER_PORT"] = "99999"
        described_class.start(:development)
        expect(ENV.fetch("RENDERER_PORT", nil)).to be_nil
      end

      it "warns and skips URL construction when RENDERER_PORT is out of range" do
        ENV["RENDERER_PORT"] = "0"
        expect { described_class.start(:development) }
          .to output(/RENDERER_PORT=.*not a valid port/).to_stderr
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to be_nil
      end

      it "accepts RENDERER_PORT with surrounding whitespace and writes the stripped value back to ENV" do
        ENV["RENDERER_PORT"] = "  3801  "
        described_class.start(:development)
        # Derived URL uses the stripped value, not the raw whitespace-padded env.
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("http://localhost:3801")
        # ENV is also normalized so the Procfile's ${RENDERER_PORT:-3800} expansion
        # propagates the clean value to the node renderer subprocess.
        expect(ENV.fetch("RENDERER_PORT", nil)).to eq("3801")
      end

      # URI preserves host case, so `URI.parse("http://LOCALHOST:3900").hostname`
      # returns "LOCALHOST". Without downcasing in `localhost_renderer_url?`, the
      # invalid-port remediation path would treat the URL as remote and skip
      # clearing it, leaving Rails targeting the stale port while node falls
      # back to 3800.
      it "clears an uppercase localhost REACT_RENDERER_URL when RENDERER_PORT is invalid" do
        ENV["RENDERER_PORT"] = "abc"
        ENV["REACT_RENDERER_URL"] = "http://LOCALHOST:3900"
        expect { described_class.start(:development) }
          .to output(%r{Clearing REACT_RENDERER_URL=http://LOCALHOST:3900}).to_stderr
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to be_nil
      end

      # Sibling helpers in this file use `.strip.empty?` for the same env var;
      # without that here, a whitespace-only REACT_RENDERER_URL would bypass
      # the empty check and trigger a confusing mismatch warning instead of
      # auto-deriving the URL from RENDERER_PORT.
      it "treats a whitespace-only REACT_RENDERER_URL as empty and derives from RENDERER_PORT" do
        ENV["RENDERER_PORT"] = "3801"
        ENV["REACT_RENDERER_URL"] = "   "
        expect { described_class.start(:development) }
          .to output(%r{deriving REACT_RENDERER_URL=http://localhost:3801}).to_stderr
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to eq("http://localhost:3801")
      end
    end

    context "with IPv6 localhost REACT_RENDERER_URL" do
      include_context "with clean port env"

      before do
        mock_system_calls
        allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
          .and_return({ rails: 3000, webpack: 3035, renderer: nil, base_port_mode: false })
      end

      # URI.parse("http://[::1]:3800").host returns "[::1]" (with brackets),
      # while .hostname returns "::1" (bracket-stripped). Using .host here
      # would make IPv6 localhost URLs silently bypass the localhost-only
      # advisory paths.
      it "warns for an IPv6 localhost URL set without RENDERER_PORT" do
        ENV["REACT_RENDERER_URL"] = "http://[::1]:3801"
        expect { described_class.start(:development) }
          .to output(/set without RENDERER_PORT/).to_stderr
      end

      it "clears an IPv6 localhost URL when RENDERER_PORT is invalid" do
        ENV["RENDERER_PORT"] = "abc"
        ENV["REACT_RENDERER_URL"] = "http://[::1]:3900"
        expect { described_class.start(:development) }
          .to output(%r{Clearing REACT_RENDERER_URL=http://\[::1\]:3900}).to_stderr
        expect(ENV.fetch("REACT_RENDERER_URL", nil)).to be_nil
      end

      # The pre-URI.parse regex used `[^@/:]+` for the host, which stops at the
      # `[` of `[::1]` so `:\d+` never anchors on the real port — the function
      # returned `true` (mismatch) even when RENDERER_PORT agreed with the URL.
      it "does not warn when RENDERER_PORT agrees with an IPv6 REACT_RENDERER_URL" do
        ENV["RENDERER_PORT"] = "3801"
        ENV["REACT_RENDERER_URL"] = "http://[::1]:3801"
        expect { described_class.start(:development) }.not_to output(/does not match/).to_stderr
      end

      it "warns when RENDERER_PORT disagrees with an IPv6 REACT_RENDERER_URL" do
        ENV["RENDERER_PORT"] = "3801"
        ENV["REACT_RENDERER_URL"] = "http://[::1]:3800"
        expect { described_class.start(:development) }
          .to output(%r{RENDERER_PORT=3801 does not match REACT_RENDERER_URL=http://\[::1\]:3800}).to_stderr
      end
    end

    context "when REACT_RENDERER_URL has no explicit port" do
      include_context "with clean port env"

      before do
        mock_system_calls
        allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
          .and_return({ rails: 3000, webpack: 3035, renderer: nil, base_port_mode: false })
      end

      # URI.parse("http://localhost").port returns the scheme default (80),
      # which would silently "match" RENDERER_PORT=80 without this check.
      it "warns about the mismatch when RENDERER_PORT is set and the URL omits a port" do
        ENV["RENDERER_PORT"] = "3801"
        ENV["REACT_RENDERER_URL"] = "http://localhost"
        expect { described_class.start(:development) }
          .to output(%r{RENDERER_PORT=3801 does not match REACT_RENDERER_URL=http://localhost}).to_stderr
      end

      it "still flags the mismatch when RENDERER_PORT matches the scheme default" do
        ENV["RENDERER_PORT"] = "80"
        ENV["REACT_RENDERER_URL"] = "http://localhost"
        expect { described_class.start(:development) }
          .to output(%r{RENDERER_PORT=80 does not match REACT_RENDERER_URL=http://localhost}).to_stderr
      end
    end
  end

  describe "invalid PORT / SHAKAPACKER_DEV_SERVER_PORT warnings" do
    include_context "with clean port env"

    before do
      allow(ReactOnRails::Dev::PackGenerator).to receive(:generate).with(any_args)
      allow_any_instance_of(Kernel).to receive(:system).and_return(true)
      allow_any_instance_of(Kernel).to receive(:exit)
      allow(ReactOnRails::Dev::ProcessManager).to receive(:ensure_procfile)
      allow(ReactOnRails::Dev::ProcessManager).to receive(:run_with_process_manager)
      allow(ReactOnRails::Dev::DatabaseChecker).to receive(:check_database).and_return(true)
      allow(ReactOnRails::Dev::PortSelector).to receive(:select_ports!)
        .and_return({ rails: 3000, webpack: 3035, renderer: nil, base_port_mode: false })
    end

    it "warns when overwriting a non-numeric PORT" do
      ENV["PORT"] = "abc"
      expect { described_class.start(:development) }
        .to output(/PORT=.*"abc".*not a valid port; using 3000/).to_stderr
    end

    it "warns when overwriting a non-numeric SHAKAPACKER_DEV_SERVER_PORT" do
      ENV["SHAKAPACKER_DEV_SERVER_PORT"] = "xyz"
      expect { described_class.start(:development) }
        .to output(/SHAKAPACKER_DEV_SERVER_PORT=.*"xyz".*not a valid port; using 3035/).to_stderr
    end

    it "does not warn when PORT is unset" do
      expect { described_class.start(:development) }
        .not_to output(/PORT=.*not a valid port/).to_stderr
    end
  end

  describe "browser auto-open readiness" do
    it "normalizes routes to request paths" do
      expect(described_class.send(:build_request_path, nil)).to eq("/")
      expect(described_class.send(:build_request_path, "/")).to eq("/")
      expect(described_class.send(:build_request_path, "hello_world")).to eq("/hello_world")
      expect(described_class.send(:build_request_path, "/hello_server")).to eq("/hello_server")
    end

    it "treats a successful response as ready" do
      response = Net::HTTPOK.new("1.1", "200", "OK")
      allow(described_class).to receive(:http_get_localhost).with(3000, "/").and_return(response)

      expect(described_class.send(:app_route_ready?, 3000, "/")).to be true
    end

    it "treats a redirect response as ready" do
      response = Net::HTTPFound.new("1.1", "302", "Found")
      allow(described_class).to receive(:http_get_localhost).with(3000, "/").and_return(response)

      expect(described_class.send(:app_route_ready?, 3000, "/")).to be true
    end

    it "does not treat a server error response as ready" do
      response = Net::HTTPInternalServerError.new("1.1", "500", "Internal Server Error")
      allow(described_class).to receive(:http_get_localhost).with(3000, "/").and_return(response)

      expect(described_class.send(:app_route_ready?, 3000, "/")).to be false
    end

    it "waits for the route to respond successfully before opening the browser" do
      allow(described_class).to receive(:browser_auto_open_allowed?).and_return(true)
      allow(Thread).to receive(:new).and_yield
      allow(described_class).to receive(:wait_for_app_route).with(3000, "/").and_return(true)
      allow(described_class).to receive(:prepare_browser_open_once_marker).with(true).and_return(:claimed)
      expect(described_class).to receive(:open_browser).with("http://localhost:3000").and_return(true)

      described_class.send(:schedule_browser_open, 3000, route: "/", once: true)
    end
  end

  describe ".browser_auto_open_allowed?" do
    around do |example|
      original_ci = ENV.fetch("CI", nil)
      example.run
    ensure
      original_ci.nil? ? ENV.delete("CI") : ENV["CI"] = original_ci
    end

    it "returns true when explicit is true, even in CI" do
      ENV["CI"] = "1"
      expect(described_class.send(:browser_auto_open_allowed?, explicit: true)).to be true
    end

    it "returns false in CI when explicit is false" do
      ENV["CI"] = "1"
      expect(described_class.send(:browser_auto_open_allowed?, explicit: false)).to be false
    end
  end

  describe "WSL detection" do
    saved = {}

    around do |example|
      saved = {}
      saved = ENV.to_h.slice("WSL_DISTRO_NAME", "WSLENV")
      ENV.delete("WSL_DISTRO_NAME")
      ENV.delete("WSLENV")
      example.run
    ensure
      saved.each { |k, v| ENV[k] = v }
      (%w[WSL_DISTRO_NAME WSLENV] - saved.keys).each { |k| ENV.delete(k) }
    end

    it "detects WSL when WSL_DISTRO_NAME is set" do
      ENV["WSL_DISTRO_NAME"] = "Ubuntu"
      expect(described_class.send(:wsl?)).to be true
    end

    it "detects WSL when WSLENV is set" do
      ENV["WSLENV"] = "USERPROFILE"
      expect(described_class.send(:wsl?)).to be true
    end

    it "returns false when neither WSL variable is set" do
      expect(described_class.send(:wsl?)).to be false
    end

    it "returns wslview on WSL when available" do
      ENV["WSL_DISTRO_NAME"] = "Ubuntu"
      allow(described_class).to receive(:command_available?).and_return(false)
      allow(described_class).to receive(:command_available?).with("wslview").and_return(true)

      expect(described_class.send(:linux_browser_command)).to eq(["wslview"])
    end

    it "falls back to wsl-open on WSL when wslview is unavailable" do
      ENV["WSL_DISTRO_NAME"] = "Ubuntu"
      allow(described_class).to receive(:command_available?).and_return(false)
      allow(described_class).to receive(:command_available?).with("wsl-open").and_return(true)

      expect(described_class.send(:linux_browser_command)).to eq(["wsl-open"])
    end

    it "falls back to xdg-open on WSL when neither WSL launcher is available" do
      ENV["WSL_DISTRO_NAME"] = "Ubuntu"
      allow(described_class).to receive(:command_available?).and_return(false)
      allow(described_class).to receive(:command_available?).with("xdg-open").and_return(true)

      expect(described_class.send(:linux_browser_command)).to eq(["xdg-open"])
    end

    it "returns nil on WSL when no launcher is available" do
      ENV["WSL_DISTRO_NAME"] = "Ubuntu"
      allow(described_class).to receive(:command_available?).and_return(false)

      expect(described_class.send(:linux_browser_command)).to be_nil
    end

    it "returns xdg-open on non-WSL Linux" do
      allow(described_class).to receive(:command_available?).and_return(false)
      allow(described_class).to receive(:command_available?).with("xdg-open").and_return(true)

      expect(described_class.send(:linux_browser_command)).to eq(["xdg-open"])
    end
  end

  describe "worktree-scoped dev sessions" do
    include_context "with clean port env"

    # These examples deliberately use real processes, real process groups, real
    # flocks and real Unix sockets. The bug they cover (machine-global
    # `pgrep -f rails` plus an unfiltered `lsof -ti :PORT`) was invisible to
    # mock-shaped tests: every stub agreed with the implementation while the
    # implementation was signalling other people's checkouts.
    let(:spawned) { [] }
    let(:servers) { [] }
    let(:handles) { [] }

    around do |example|
      Dir.mktmpdir("rk", short_tmp_root) do |tmpdir|
        @dev_session_base = File.realpath(tmpdir)
        example.run
      end
    end

    before do
      # The port fallback shells out to lsof against real ports; examples that
      # exercise it opt in explicitly.
      allow(described_class).to receive(:killable_ports).and_return([])
      stub_const("#{described_class}::SHUTDOWN_TERM_GRACE_SECS", 3)
      stub_const("#{described_class}::SHUTDOWN_KILL_GRACE_SECS", 2)
      stub_const("#{described_class}::SHUTDOWN_POLL_INTERVAL_SECS", 0.05)
    end

    after do
      spawned.each do |pid|
        Process.kill("KILL", -pid)
      rescue Errno::ESRCH, Errno::EPERM
        nil
      end
      servers.each do |server|
        server.close
      rescue IOError, SystemCallError
        nil
      end
      handles.each do |handle|
        handle.close
      rescue IOError, SystemCallError
        nil
      end
    end

    # macOS's default TMPDIR is deep enough that a Unix socket underneath it
    # blows past the 104-byte sun_path limit, so anchor these fixtures on the
    # shortest writable temp root available.
    def short_tmp_root
      base = ["/tmp", Dir.tmpdir].find { |dir| File.directory?(dir) && File.writable?(dir) } || Dir.tmpdir
      File.realpath(base)
    end

    # A Gemfile makes the fixture look like a real app root, which is what
    # `current_app_root` walks up to find when a command runs from a
    # subdirectory.
    def app_root(name)
      root = File.join(@dev_session_base, name)
      FileUtils.mkdir_p(File.join(root, "tmp", "react_on_rails"))
      File.write(File.join(root, "Gemfile"), "# fixture app root\n")
      root
    end

    def session_path(root)
      File.join(root, "tmp", "react_on_rails", "dev-session.json")
    end

    def session_lock_path(root)
      File.join(root, "tmp", "react_on_rails", "dev-session.lock")
    end

    # Stand-in for a running `bin/dev`: leads its own process group, holds the
    # session flock for its whole life, and has a child of its own so
    # descendant shutdown is genuinely exercised rather than asserted.
    def owner_script(trap_term:)
      <<~RUBY
        require "json"
        root, ready, socket = ARGV
        #{trap_term ? 'Signal.trap("TERM") { nil }' : ''}
        file = File.open(File.join(root, "tmp", "react_on_rails", "dev-session.json"),
                         File::RDWR | File::CREAT)
        file.flock(File::LOCK_EX)
        file.truncate(0)
        file.write(JSON.generate("schema" => 1, "app_root" => root, "pid" => Process.pid,
                                 "pgid" => Process.getpgrp,
                                 "overmind_socket" => (socket.empty? ? nil : socket),
                                 "ports" => [],
                                 "started_at" => "2026-01-01T00:00:00Z"))
        file.flush
        child = spawn("sleep", "120")
        File.write(ready, child.to_s)
        sleep 300
      RUBY
    end

    def start_owner(root, socket: nil, trap_term: false)
      ready = File.join(root, "owner-ready")
      pid = Process.spawn(RbConfig.ruby, "-e", owner_script(trap_term:),
                          root, ready, socket.to_s,
                          pgroup: true, out: File::NULL, err: File::NULL)
      spawned << pid
      # Reap promptly: an unreaped zombie is still a process-group member, and
      # would make the shutdown verification below read as "still running".
      Process.detach(pid)
      raise "dev session owner for #{root} never started" unless wait_for { owner_ready?(ready) }

      { pid:, pgid: pid, child: Integer(File.read(ready).strip) }
    end

    def owner_ready?(ready)
      File.exist?(ready) && !File.read(ready).strip.empty?
    end

    # Alive, leads its own process group, holds no session lock. Used to prove
    # that stale recorded numbers never become signal authority.
    def start_unrelated_process
      pid = Process.spawn("sleep", "120", pgroup: true, out: File::NULL, err: File::NULL)
      spawned << pid
      Process.detach(pid)
      { pid:, pgid: pid }
    end

    def wait_for(timeout = 5)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      loop do
        return true if yield
        return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        sleep 0.02
      end
    end

    def alive?(pid)
      Process.kill(0, pid)
      true
    rescue Errno::ESRCH
      false
    rescue Errno::EPERM
      true
    end

    def group_alive?(pgid)
      Process.kill(0, -pgid)
      true
    rescue Errno::ESRCH
      false
    rescue Errno::EPERM
      true
    end

    def write_session(root, overrides = {})
      payload = { "schema" => 1, "app_root" => root, "pid" => 999_999, "pgid" => nil,
                  "overmind_socket" => nil, "started_at" => "2026-01-01T00:00:00Z" }.merge(overrides)
      File.write(session_path(root), JSON.generate(payload))
    end

    def kill_in(root)
      capture_stdout { Dir.chdir(root) { described_class.kill_processes } }
    end

    describe ".with_dev_session" do
      before { allow(described_class).to receive(:with_dev_session).and_call_original }

      it "records worktree-scoped state, holds its lock, and removes it afterwards" do
        root = app_root("start")
        path = session_path(root)
        write_session(root)
        previous_inode = File.stat(path).ino
        recorded = nil
        recorded_inode = nil
        lock_taken = nil
        claim_read_lock_taken = nil

        Dir.chdir(root) do
          described_class.send(:with_dev_session) do
            recorded = JSON.parse(File.read(path))
            recorded_inode = File.stat(path).ino
            lock_taken = File.open(path, File::RDWR) { |file| file.flock(File::LOCK_EX | File::LOCK_NB) }
            claim_read_lock_taken = File.open(session_lock_path(root), File::RDWR) do |file|
              file.flock(File::LOCK_SH | File::LOCK_NB)
            end
          end
        end

        aggregate_failures do
          expect(recorded["schema"]).to eq(1)
          expect(recorded["app_root"]).to eq(root)
          expect(recorded["pid"]).to eq(Process.pid)
          expect(recorded_inode).not_to eq(previous_inode)
          # Failing to take the lock is the liveness proof `bin/dev kill` relies on.
          expect(lock_taken).to be false
          # Publication has completed before the wrapped command starts.
          expect(claim_read_lock_taken).to eq(0)
          expect(File.exist?(path)).to be false
        end
      end

      it "opens an existing fixed lock writable before taking its exclusive lock" do
        root = app_root("writable-existing-session-lock")
        lock_path = session_lock_path(root)
        File.write(lock_path, "")
        process_manager_started = false

        allow(File).to receive(:open).and_call_original
        expect(File).to receive(:open)
          .with(lock_path, satisfy { |flags| (flags & File::RDWR) == File::RDWR })
          .and_call_original

        Dir.chdir(root) do
          described_class.send(:with_dev_session) { process_manager_started = true }
        end

        expect(process_manager_started).to be true
      end

      it "refuses to start while a kill owns the fixed lock, then claims normally after release" do
        skip "file permissions are not enforceable for root" if Process.euid.zero?

        root = app_root("start-during-kill")
        fixed_lock_path = session_lock_path(root)
        fixed_lock = File.open(fixed_lock_path, File::RDWR | File::CREAT, 0o644)
        handles << fixed_lock
        expect(fixed_lock.flock(File::LOCK_EX | File::LOCK_NB)).to eq(0)
        File.chmod(0o444, fixed_lock_path)
        process_manager_started = false
        nonzero_exit = raise_error(SystemExit) { |error| expect(error.status).to eq(1) }

        expect do
          Dir.chdir(root) do
            described_class.send(:with_dev_session) { process_manager_started = true }
          end
        end.to output(/Cannot start.*Wait for it to finish, then retry/m).to_stderr.and(nonzero_exit)

        aggregate_failures do
          expect(process_manager_started).to be false
          expect(File.exist?(session_path(root))).to be false
        end

        fixed_lock.flock(File::LOCK_UN)
        fixed_lock.close
        recorded = nil

        Dir.chdir(root) do
          described_class.send(:with_dev_session) do
            recorded = JSON.parse(File.read(session_path(root)))
          end
        end

        aggregate_failures do
          expect(recorded["app_root"]).to eq(root)
          expect(File.exist?(session_path(root))).to be false
        end
      ensure
        File.chmod(0o644, fixed_lock_path) if fixed_lock_path && File.exist?(fixed_lock_path)
      end

      it "records the Overmind endpoint it would use, and only when it is inside the app root" do
        root = app_root("endpoint")
        recorded = Dir.chdir(root) { described_class.send(:owned_overmind_socket_path, root) }
        expect(recorded).to eq(File.join(root, ".overmind.sock"))

        ENV["OVERMIND_SOCKET"] = File.join(@dev_session_base, "elsewhere.sock")
        expect(Dir.chdir(root) { described_class.send(:owned_overmind_socket_path, root) }).to be_nil
      ensure
        ENV.delete("OVERMIND_SOCKET")
      end

      # Round-trips the REAL write path rather than asserting on
      # owned_process_group in isolation: the bug was that the writer emitted a
      # pgid the reader then rejected, so only writing a document and reading it
      # back can catch it. A minimal container with no init wrapper runs bin/dev
      # as PID 1 and typically setsid()s it, giving pgid == pid == 1.
      it "writes a document it can read back when bin/dev is PID 1 in its own session" do
        root = app_root("pid-one-roundtrip")
        allow(Process).to receive_messages(pid: 1, getpgrp: 1)

        recorded = nil
        Dir.chdir(root) do
          described_class.send(:with_dev_session) do
            recorded = JSON.parse(File.read(session_path(root)))
          end
        end

        aggregate_failures do
          expect(recorded["pid"]).to eq(1)
          # Group 1 can never be signalled - Process.kill(sig, -1) broadcasts -
          # so it must not be recorded at all.
          expect(recorded["pgid"]).to be_nil
          expect(described_class.send(:valid_dev_session_document?, recorded)).to be true
          expect(described_class.send(:parse_dev_session, JSON.generate(recorded))).not_to be_nil
        end
      end

      it "does not refuse the session document it wrote as PID 1" do
        root = app_root("pid-one-kill")
        allow(Process).to receive_messages(pid: 1, getpgrp: 1)
        # with_dev_session removes the file on exit, so keep a copy of exactly
        # what the real write path produced and restore it for the kill.
        written = nil
        Dir.chdir(root) do
          described_class.send(:with_dev_session) { written = File.read(session_path(root)) }
        end
        File.write(session_path(root), written)

        expect(kill_in(root)).not_to include("Refusing to signal anything")
      end

      it "records the ports this run actually selected" do
        root = app_root("recorded-ports")
        ENV["PORT"] = "4000"
        ENV["SHAKAPACKER_DEV_SERVER_PORT"] = "4035"
        recorded = nil

        Dir.chdir(root) do
          described_class.send(:with_dev_session) { recorded = JSON.parse(File.read(session_path(root))) }
        end

        expect(recorded["ports"]).to eq([4000, 4035])
      end

      it "preserves a restrictive caller umask on the published session" do
        root = app_root("restrictive-session-umask")
        previous_umask = File.umask(0o077)
        published_mode = nil

        Dir.chdir(root) do
          described_class.send(:with_dev_session) do
            published_mode = File.stat(session_path(root)).mode & 0o777
          end
        end

        expect(published_mode).to eq(0o600)
      ensure
        File.umask(previous_umask) unless previous_umask.nil?
      end

      it "verifies the union of the recorded and derived ports" do
        allow(described_class).to receive(:killable_ports).and_return([3000, 3035])

        aggregate_failures do
          expect(described_class.send(:shutdown_ports, { session: { ports: [4000, 4035] } }))
            .to eq([4000, 4035, 3000, 3035])
          expect(described_class.send(:shutdown_ports, { session: { ports: [] } })).to eq([3000, 3035])
          expect(described_class.send(:shutdown_ports, {})).to eq([3000, 3035])
          expect(described_class.send(:shutdown_ports, { session: { ports: [3000] } })).to eq([3000, 3035])
        end
      end

      # Recorded ports only cover variables present in the parent environment.
      # The generated Pro Procfile starts the renderer with
      # `RENDERER_PORT=${RENDERER_PORT:-3800}`, so a defaulted renderer port is
      # never recorded - preferring recorded exclusively hid it entirely.
      it "still covers a renderer port the Procfile defaulted rather than exported" do
        allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_hash).and_return(nil)
        allow(described_class).to receive_messages(pro_renderer_active?: true, killable_ports: [3000, 3035, 3800])

        ports = described_class.send(:shutdown_ports, { session: { ports: [3000, 3035] } })

        expect(ports).to include(3800)
      end

      it "opens session publication handles with Windows delete sharing" do
        root = app_root("delete-sharing-session")
        path = session_path(root)
        delete_sharing_flags = described_class.const_get(:DEV_SESSION_DELETE_SHARING_FLAGS)
        session_open_flags = nil
        tempfile_mode = nil
        allow(File).to receive(:open).and_wrap_original do |original, *args, **kwargs, &block|
          session_open_flags ||= args.fetch(1) if args.first == path
          original.call(*args, **kwargs, &block)
        end
        allow(Tempfile).to receive(:create).and_wrap_original do |original, *args, **kwargs|
          tempfile_mode = kwargs[:mode]
          original.call(*args, **kwargs)
        end

        Dir.chdir(root) { described_class.send(:with_dev_session) { :ran } }

        aggregate_failures do
          expect(delete_sharing_flags).to eq(File::BINARY | File::SHARE_DELETE)
          expect(session_open_flags & delete_sharing_flags).to eq(delete_sharing_flags)
          expect(tempfile_mode).to eq(delete_sharing_flags)
        end
      end

      it "derives no ports at all for a refused session" do
        expect(described_class).not_to receive(:killable_ports)

        expect(described_class.send(:shutdown_ports, { kind: :refused })).to eq([])
      end

      # The previous owner can unlink the path between our open and our flock,
      # leaving us locking an inode `dev-session.json` no longer names.
      it "retries when the session path is unlinked between open and lock" do
        root = app_root("claim-detached")
        path = session_path(root)
        unlinked = false
        allow(File).to receive(:open).and_wrap_original do |original, *args, **kwargs, &block|
          handle = original.call(*args, **kwargs, &block)
          if !unlinked && args.first == path
            unlinked = true
            File.delete(path)
          end
          handle
        end

        recorded = nil
        Dir.chdir(root) do
          described_class.send(:with_dev_session) do
            recorded = File.exist?(path) ? JSON.parse(File.read(path)) : nil
          end
        end

        aggregate_failures do
          expect(unlinked).to be true
          expect(recorded).to be_a(Hash)
          expect(recorded["app_root"]).to eq(root)
        end
      end

      it "refuses to write through a symlink planted at the session path" do
        root = app_root("symlinked-session")
        target = File.join(root, "target.json")
        File.write(target, "original")
        File.symlink(target, session_path(root))

        expect do
          Dir.chdir(root) { described_class.send(:with_dev_session) { :ran } }
        end.to output(/Could not record dev session state/).to_stderr

        expect(File.read(target)).to eq("original")
      end

      it "refuses to claim through a symlink planted at the session lock path" do
        root = app_root("symlinked-session-lock")
        target = File.join(root, "target.lock")
        File.write(target, "original")
        File.symlink(target, session_lock_path(root))
        process_manager_started = false
        nonzero_exit = raise_error(SystemExit) { |error| expect(error.status).to eq(1) }

        expect do
          Dir.chdir(root) do
            described_class.send(:with_dev_session) { process_manager_started = true }
          end
        end.to output(/Cannot start.*symlink/m).to_stderr.and(nonzero_exit)

        aggregate_failures do
          expect(process_manager_started).to be false
          expect(File.read(target)).to eq("original")
          expect(File.exist?(session_path(root))).to be false
        end
      end

      it "refuses to start when the ownership-lock directory cannot be prepared" do
        root = app_root("unpreparable-session-lock-directory")
        session_directory = File.dirname(session_path(root))
        allow(FileUtils).to receive(:mkdir_p).with(session_directory).and_raise(Errno::EACCES)
        process_manager_started = false
        nonzero_exit = raise_error(SystemExit) { |error| expect(error.status).to eq(1) }

        expect do
          Dir.chdir(root) do
            described_class.send(:with_dev_session) { process_manager_started = true }
          end
        end.to output(/Cannot start.*directory.*Errno::EACCES/m).to_stderr.and(nonzero_exit)

        aggregate_failures do
          expect(process_manager_started).to be false
          expect(File.exist?(session_path(root))).to be false
        end
      end

      it "refuses to start when the session lock path is not a regular file" do
        root = app_root("non-regular-session-lock")
        FileUtils.mkdir_p(session_lock_path(root))
        process_manager_started = false
        nonzero_exit = raise_error(SystemExit) { |error| expect(error.status).to eq(1) }

        expect do
          Dir.chdir(root) do
            described_class.send(:with_dev_session) { process_manager_started = true }
          end
        end.to output(/Cannot start.*not a regular file/m).to_stderr.and(nonzero_exit)

        aggregate_failures do
          expect(process_manager_started).to be false
          expect(File.exist?(session_path(root))).to be false
        end
      end

      it "refuses to start when the fixed session lock cannot be opened" do
        root = app_root("unopenable-session-lock")
        allow(described_class).to receive(:open_existing_or_create_dev_session_lock).and_raise(Errno::EACCES)
        process_manager_started = false
        nonzero_exit = raise_error(SystemExit) { |error| expect(error.status).to eq(1) }

        expect do
          Dir.chdir(root) do
            described_class.send(:with_dev_session) { process_manager_started = true }
          end
        end.to output(/Cannot start.*Errno::EACCES/m).to_stderr.and(nonzero_exit)

        aggregate_failures do
          expect(process_manager_started).to be false
          expect(File.exist?(session_path(root))).to be false
        end
      end

      it "refuses to start when the fixed session lock cannot be acquired" do
        root = app_root("unacquirable-session-lock")
        claim_handle = File.open(session_lock_path(root), File::RDWR | File::CREAT, 0o644)
        handles << claim_handle
        allow(described_class).to receive(:open_dev_session_claim_lock).and_return(claim_handle)
        allow(claim_handle).to receive(:flock).and_wrap_original do |original, operation|
          raise Errno::EIO if operation == (File::LOCK_EX | File::LOCK_NB)

          original.call(operation)
        end
        process_manager_started = false
        nonzero_exit = raise_error(SystemExit) { |error| expect(error.status).to eq(1) }

        expect do
          Dir.chdir(root) do
            described_class.send(:with_dev_session) { process_manager_started = true }
          end
        end.to output(/Cannot start.*Errno::EIO/m).to_stderr.and(nonzero_exit)

        aggregate_failures do
          expect(process_manager_started).to be false
          expect(claim_handle).to be_closed
          expect(File.exist?(session_path(root))).to be false
        end
      end

      it "refuses to start when the fixed session lock is replaced during acquisition" do
        root = app_root("replaced-session-lock")
        allow(described_class).to receive(:dev_session_handle_detached?)
          .with(session_lock_path(root), instance_of(File)).and_return(true)
        process_manager_started = false
        nonzero_exit = raise_error(SystemExit) { |error| expect(error.status).to eq(1) }

        expect do
          Dir.chdir(root) do
            described_class.send(:with_dev_session) { process_manager_started = true }
          end
        end.to output(/Cannot start.*replaced/m).to_stderr.and(nonzero_exit)

        aggregate_failures do
          expect(process_manager_started).to be false
          expect(File.exist?(session_path(root))).to be false
        end
      end

      it "cleans up both session handles when publication is interrupted" do
        root = app_root("interrupted-session-write")
        path = session_path(root)
        write_session(root, "pid" => 424_242)
        original_handle = nil
        temporary_handle = nil
        view = nil
        allow(File).to receive(:open).and_wrap_original do |original, *args, **kwargs, &block|
          handle = original.call(*args, **kwargs, &block)
          original_handle ||= handle if args.first == path
          handle
        end
        allow(Tempfile).to receive(:create).and_wrap_original do |original, *args, **kwargs|
          temporary_handle = original.call(*args, **kwargs)
        end
        allow(File).to receive(:rename).and_raise(Interrupt)

        expect do
          Dir.chdir(root) { described_class.send(:with_dev_session) { :ran } }
        end.to raise_error(Interrupt)

        view = described_class.send(:dev_session_view, root)
        aggregate_failures do
          expect(original_handle).to be_closed
          expect(temporary_handle).to be_closed
          expect(view[:kind]).not_to eq(:owner_alive)
          expect(File.exist?(path)).to be false
          expect(Dir.glob(File.join(File.dirname(path), "dev-session-*.json"))).to be_empty
        end
      ensure
        described_class.send(:close_session_handle, view)
      end

      it "removes canonical state when interruption lands after atomic publication" do
        root = app_root("interrupted-after-session-rename")
        path = session_path(root)
        write_session(root, "pid" => 424_242)
        original_handle = nil
        temporary_handle = nil
        allow(File).to receive(:open).and_wrap_original do |original, *args, **kwargs, &block|
          handle = original.call(*args, **kwargs, &block)
          original_handle ||= handle if args.first == path
          handle
        end
        allow(Tempfile).to receive(:create).and_wrap_original do |original, *args, **kwargs|
          temporary_handle = original.call(*args, **kwargs)
        end
        allow(File).to receive(:rename).and_wrap_original do |original, *args|
          original.call(*args)
          raise Interrupt
        end

        expect do
          Dir.chdir(root) { described_class.send(:with_dev_session) { :ran } }
        end.to raise_error(Interrupt)

        aggregate_failures do
          expect(original_handle).to be_closed
          expect(temporary_handle).to be_closed
          expect(File.exist?(path)).to be false
          expect(Dir.glob(File.join(File.dirname(path), "dev-session-*.json"))).to be_empty
        end
      end

      it "cleans up the published session when releasing the previous handle is interrupted" do
        root = app_root("interrupted-session-release")
        path = session_path(root)
        write_session(root, "pid" => 424_242)
        original_handle = nil
        published_handle = nil
        allow(File).to receive(:open).and_wrap_original do |original, *args, **kwargs, &block|
          handle = original.call(*args, **kwargs, &block)
          if args.first == path && original_handle.nil?
            original_handle = handle
            handles << handle
          end
          handle
        end
        allow(described_class).to receive(:write_dev_session).and_wrap_original do |original, *args|
          published_handle = original.call(*args)
          handles << published_handle
          published_handle
        end
        allow(described_class).to receive(:release_dev_session_lock).and_wrap_original do |original, handle|
          raise Interrupt if handle.equal?(original_handle)

          original.call(handle)
        end

        expect do
          Dir.chdir(root) { described_class.send(:with_dev_session) { :ran } }
        end.to raise_error(Interrupt)

        aggregate_failures do
          expect(original_handle).to be_closed
          expect(published_handle).to be_closed
          expect(File.exist?(path)).to be false
          lock_free = File.open(path, File::RDWR | File::CREAT) do |file|
            file.flock(File::LOCK_EX | File::LOCK_NB)
          end
          expect(lock_free).to eq(0)
        end
      end

      it "leaves no held lock and no partial file when the session write fails" do
        root = app_root("write-fails")
        path = session_path(root)
        allow(described_class).to receive(:write_dev_session).and_raise(Errno::ENOSPC)

        Dir.chdir(root) { described_class.send(:with_dev_session) { :ran } }

        aggregate_failures do
          # No partial file left behind...
          expect(File.exist?(path)).to be false
          # ...and no lock still held, so a later kill is not stuck refusing.
          lock_free = File.open(path, File::RDWR | File::CREAT) do |file|
            file.flock(File::LOCK_EX | File::LOCK_NB)
          end
          expect(lock_free).to eq(0)
        end
      end

      it "closes a discarded session handle when deleting its path fails" do
        root = app_root("discard-delete-fails")
        path = session_path(root)
        File.write(path, "partial")
        handle = File.open(path, File::RDWR)
        handles << handle
        allow(File).to receive(:delete).with(path).and_raise(Errno::EACCES)

        described_class.send(:discard_partial_dev_session, handle, path)

        expect(handle).to be_closed
      end

      it "closes a discarded session handle when unlocking it fails" do
        root = app_root("discard-unlock-fails")
        path = session_path(root)
        File.write(path, "partial")
        handle = File.open(path, File::RDWR)
        handles << handle
        allow(handle).to receive(:flock).with(File::LOCK_UN).and_raise(IOError, "forced unlock failure")

        described_class.send(:discard_partial_dev_session, handle, path)

        aggregate_failures do
          expect(handle).to be_closed
          expect(File.exist?(path)).to be false
        end
      end

      it "closes a released session handle when deleting its path fails" do
        root = app_root("release-delete-fails")
        path = session_path(root)
        File.write(path, "session")
        handle = File.open(path, File::RDWR)
        handles << handle
        allow(File).to receive(:delete).with(path).and_raise(Errno::EACCES)

        described_class.send(:release_dev_session, { path:, handle: })

        expect(handle).to be_closed
      end

      it "degrades to port-scoped cleanup after a failed session write" do
        root = app_root("write-fails-warns")
        allow(described_class).to receive(:write_dev_session).and_raise(Errno::ENOSPC)

        expect do
          Dir.chdir(root) { described_class.send(:with_dev_session) { :ran } }
        end.to output(/Could not record dev session state/).to_stderr
      end

      it "leaves state owned by another running bin/dev untouched" do
        root = app_root("contended")
        start_owner(root)
        before_contents = File.read(session_path(root))

        output = capture_stdout do
          Dir.chdir(root) { described_class.send(:with_dev_session) { :ran } }
        end

        aggregate_failures do
          expect(output).to include("Another `bin/dev` already owns")
          # The untracked second run must say plainly that `bin/dev kill` will
          # not control it.
          expect(output).to include("This run is NOT recorded")
          expect(File.read(session_path(root))).to eq(before_contents)
        end
      end
    end

    describe ".kill_processes" do
      it "releases both ownership handles when shutdown port derivation raises" do
        root = app_root("shutdown-port-error")
        session_handle = File.open(session_path(root), File::RDWR | File::CREAT, 0o644)
        claim_handle = File.open(session_lock_path(root), File::RDWR | File::CREAT, 0o644)
        handles.push(session_handle, claim_handle)
        view = { kind: :absent, root:, path: session_path(root), handle: session_handle, claim_handle: }
        allow(described_class).to receive(:dev_session_view).and_return(view)
        allow(described_class).to receive(:shutdown_ports).and_raise("port derivation failed")

        expect do
          described_class.send(:shutdown_dev_session)
        end.to raise_error(RuntimeError, "port derivation failed")

        aggregate_failures do
          expect(session_handle).to be_closed
          expect(claim_handle).to be_closed
        end
      end

      it "stops this worktree's process tree and leaves another worktree running" do
        root_a = app_root("worktree-a")
        root_b = app_root("worktree-b")
        owner_a = start_owner(root_a)
        owner_b = start_owner(root_b)

        output = kill_in(root_a)

        aggregate_failures do
          expect(wait_for { !group_alive?(owner_a[:pgid]) }).to be(true), "worktree A's process group survived"
          expect(alive?(owner_a[:child])).to be false
          expect(group_alive?(owner_b[:pgid])).to be(true), "worktree B's process group was killed"
          expect(alive?(owner_b[:pid])).to be true
          expect(alive?(owner_b[:child])).to be true
          expect(File.exist?(session_path(root_b))).to be true
          expect(JSON.parse(File.read(session_path(root_b)))["app_root"]).to eq(root_b)
          expect(File.exist?(session_path(root_a))).to be false
          expect(output).to include("verified gone")
        end
      end

      it "sends TERM first and escalates to KILL only for the survivors" do
        root = app_root("stubborn")
        owner = start_owner(root, trap_term: true)
        signals = []
        allow(described_class).to receive(:signal_process_group).and_wrap_original do |original, pgid, signal|
          signals << [pgid, signal]
          original.call(pgid, signal)
        end

        output = kill_in(root)

        aggregate_failures do
          expect(signals.map(&:last)).to eq(%w[TERM KILL])
          expect(signals.map(&:first).uniq).to eq([owner[:pgid]])
          expect(wait_for { !group_alive?(owner[:pgid]) }).to be true
          expect(output).to include("verified gone")
        end
      end

      it "recovers stale session state without signalling the recorded pgid" do
        root = app_root("stale")
        unrelated = start_unrelated_process
        write_session(root, "pgid" => unrelated[:pgid], "pid" => unrelated[:pid])
        socket_path = File.join(root, ".overmind.sock")
        UNIXServer.new(socket_path).close

        expect(described_class).not_to receive(:signal_process_group)
        expect(described_class).not_to receive(:terminate_processes)

        output = kill_in(root)

        aggregate_failures do
          expect(File.exist?(session_path(root))).to be false
          expect(File.exist?(socket_path)).to be false
          expect(alive?(unrelated[:pid])).to be true
          expect(output).to include("Cleaned up stale dev session state")
        end
      end

      it "reports nothing to do when this app directory has no session and no listeners" do
        root = app_root("idle")

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("No development processes owned by this app directory")
          expect(output).not_to include("verified gone")
          expect(File.exist?(session_lock_path(root))).to be false
        end
      end

      [
        ["malformed JSON", "{not json"],
        ["a JSON number", "7"],
        ["a JSON string", '"running"'],
        ["JSON null", "null"],
        ["an unknown schema", '{"schema":99,"app_root":"/x","pid":2,"pgid":null}'],
        ["a non-integer pid", '{"schema":1,"app_root":"/x","pid":"2","pgid":null}']
      ].each do |label, contents|
        it "refuses to signal anything when the session state is #{label}" do
          root = app_root("bad-#{label.gsub(/\W+/, '-')}")
          File.write(session_path(root), contents)

          expect(described_class).not_to receive(:signal_process_group)
          expect(described_class).not_to receive(:terminate_processes)

          output = kill_in(root)

          aggregate_failures do
            expect(output).to include("Refusing to signal anything")
            expect(output).not_to include("verified gone")
            # Fail closed: untrusted state is reported, never quietly discarded.
            expect(File.exist?(session_path(root))).to be true
          end
        end
      end

      it "refuses session state recorded against a different app root" do
        root = app_root("mine")
        foreign = app_root("theirs")
        unrelated = start_unrelated_process
        write_session(root, "app_root" => foreign, "pgid" => unrelated[:pgid])

        expect(described_class).not_to receive(:signal_process_group)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Refusing to signal anything")
          expect(output).to include(foreign)
          expect(alive?(unrelated[:pid])).to be true
        end
      end

      it "refuses a live owner that recorded no controllable handle" do
        root = app_root("no-handle")
        path = session_path(root)
        holder = File.open(path, File::RDWR | File::CREAT)
        handles << holder
        holder.flock(File::LOCK_EX)
        holder.write(JSON.generate("schema" => 1, "app_root" => root, "pid" => Process.pid,
                                   "pgid" => nil, "overmind_socket" => nil))
        holder.flush

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Refusing to signal anything")
          expect(output).to include("recorded no process group")
          expect(File.exist?(path)).to be true
        end
      end

      it "prints an explicit failure when the shutdown cannot be verified" do
        root = app_root("unverified")
        owner = start_owner(root)
        allow(described_class).to receive(:signal_process_group).and_return(false)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("process group #{owner[:pgid]} still has members")
          expect(output).not_to include("verified gone")
          expect(group_alive?(owner[:pgid])).to be true
          expect(File.exist?(session_path(root))).to be true
        end
      end

      it "detects a leftover listener on a recorded port instead of reporting success" do
        root = app_root("leftover")
        start_owner(root)
        listener = start_unrelated_process
        allow(described_class).to receive(:shutdown_ports).and_return([4567])
        allow(described_class).to receive(:probe_port_listeners).with(4567).and_return([[listener[:pid]], :ok])
        allow(described_class).to receive(:working_directory_for_pid).with(listener[:pid]).and_return(root)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("port 4567 is still held by this app directory")
          expect(output).not_to include("verified gone")
        end
      end

      # The previous owner deletes its state on exit, so owner_release_state
      # returns :released without taking the lock - leaving the path free for a
      # newer `bin/dev` to claim while the lsof-backed listener scan runs.
      # Reporting :verified then would tell `bin/dev kill && bin/dev` to start a
      # second session on top of the one that just claimed this directory.
      it "refuses when a newer bin/dev claims the path during the listener scan" do
        root = app_root("claimed-mid-scan")
        path = session_path(root)
        start_owner(root)
        replacement = nil

        # Stand in for the replacement appearing while lsof is out: the original
        # inode is unlinked and a fresh, locked session file takes its place.
        allow(described_class).to receive(:leftover_owned_listeners).and_wrap_original do |original, view|
          result = original.call(view)
          if replacement.nil?
            FileUtils.rm_f(path)
            replacement = File.open(path, File::RDWR | File::CREAT)
            handles << replacement
            replacement.flock(File::LOCK_EX | File::LOCK_NB)
            replacement.write(JSON.generate("schema" => 1, "app_root" => root, "pid" => Process.pid,
                                            "pgid" => nil, "overmind_socket" => nil, "ports" => []))
            replacement.flush
          end
          result
        end

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("was replaced by a newer `bin/dev`")
          expect(output).not_to include("verified gone")
          # The replacement's own state must survive - it is a different session.
          expect(File.exist?(path)).to be true
        end
      end

      # The session file carries the ports this run actually selected, so it
      # has to outlive an unverified outcome - otherwise the retry falls back to
      # a re-derived guess, and the printed advice names a file already gone.
      it "keeps the session file when a leftover listener blocks verification" do
        root = app_root("leftover-retry")
        start_owner(root)
        listener = start_unrelated_process
        allow(described_class).to receive(:shutdown_ports).and_return([4567])
        allow(described_class).to receive(:probe_port_listeners).with(4567).and_return([[listener[:pid]], :ok])
        allow(described_class).to receive(:working_directory_for_pid).with(listener[:pid]).and_return(root)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(File.exist?(session_path(root))).to be true
          expect(JSON.parse(File.read(session_path(root)))).to have_key("ports")
          expect(output).to include("dev-session.json")
        end
      end

      it "keeps stale session state when a leftover listener blocks verification" do
        root = app_root("stale-retry")
        write_session(root, "ports" => [4568])
        listener = start_unrelated_process
        allow(described_class).to receive(:probe_port_listeners).with(4568).and_return([[listener[:pid]], :ok])
        allow(described_class).to receive(:working_directory_for_pid).with(listener[:pid]).and_return(root)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(File.exist?(session_path(root))).to be true
          expect(JSON.parse(File.read(session_path(root)))["ports"]).to eq([4568])
        end
      end

      it "does not claim verified when the listener probe could not run" do
        root = app_root("lsof-down")
        start_owner(root)
        allow(described_class).to receive(:shutdown_ports).and_return([4567])
        allow(described_class).to receive(:probe_port_listeners).with(4567).and_return([[], :unavailable])

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("could not verify port 4567 is free")
          expect(output).not_to include("verified gone")
        end
      end

      it "refuses when the session path exists but cannot be opened" do
        root = app_root("unopenable")
        # A self-referential symlink: open(2) fails with ELOOP, which is NOT
        # ENOENT and so must not be read as "there is no session here" - that
        # would bypass a lock we could not inspect and go on to signal.
        File.symlink(session_path(root), session_path(root))

        expect(described_class).not_to receive(:kill_port_processes)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Refusing to signal anything")
          expect(output).to include("must be a regular file")
          expect(output).not_to include("No development processes owned by this app directory")
        end
      end

      # The security claim of this whole change: a symlink at the session path
      # must never become authority to signal the process group it names.
      it "refuses a symlinked session path instead of signalling the group it names" do
        root = app_root("symlink-read")
        victim = start_unrelated_process
        # A locked, entirely valid-looking document that names THIS app root and
        # an arbitrary pgid, reachable only through a symlink at the session path.
        planted = File.join(root, "planted.json")
        File.write(planted, JSON.generate("schema" => 1, "app_root" => root, "pid" => victim[:pid],
                                          "pgid" => victim[:pgid], "overmind_socket" => nil, "ports" => []))
        holder = File.open(planted, File::RDWR)
        handles << holder
        holder.flock(File::LOCK_EX | File::LOCK_NB)
        File.symlink(planted, session_path(root))

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Refusing to signal anything")
          expect(output).to include("must be a regular file")
          # The point of the test: the planted group is untouched.
          expect(group_alive?(victim[:pgid])).to be(true), "the planted process group was signalled"
          expect(alive?(victim[:pid])).to be true
        end
      end

      it "refuses a symlinked session lock path before inspecting signal authority" do
        root = app_root("symlink-read-lock")
        unrelated = start_unrelated_process
        write_session(root, "pid" => unrelated[:pid], "pgid" => unrelated[:pgid])
        target = File.join(root, "planted.lock")
        File.write(target, "not a lock")
        File.symlink(target, session_lock_path(root))

        expect(described_class).not_to receive(:signal_process_group)
        expect(described_class).not_to receive(:kill_port_processes)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Refusing to signal anything")
          expect(output).to include("dev session lock must be a regular file")
          expect(group_alive?(unrelated[:pgid])).to be true
        end
      end

      it "closes the fixed-lock handle when locking and unlocking it raise" do
        root = app_root("fixed-lock-read-error")
        fixed_lock = File.open(session_lock_path(root), File::RDWR | File::CREAT, 0o644)
        handles << fixed_lock
        allow(described_class).to receive(:open_existing_or_create_dev_session_lock).and_return(fixed_lock)
        allow(fixed_lock).to receive(:flock).and_raise(Errno::EIO)

        outcome, message = described_class.send(:open_dev_session_read_lock, root)

        aggregate_failures do
          expect(outcome).to eq(:refused)
          expect(message).to include("Errno::EIO")
          expect(fixed_lock).to be_closed
        end
      end

      it "stops a session when its existing ownership lock is not writable" do
        skip "file permissions are not enforceable for root" if Process.euid.zero?

        root = app_root("read-only-session-lock")
        owner = start_owner(root)
        File.write(session_lock_path(root), "")
        File.chmod(0o444, session_lock_path(root))

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("verified gone")
          expect(wait_for { !group_alive?(owner[:pgid]) }).to be true
        end
      ensure
        File.chmod(0o644, session_lock_path(root)) if root && File.exist?(session_lock_path(root))
      end

      it "stops a session when its existing ownership lock is not readable" do
        skip "file permissions are not enforceable for root" if Process.euid.zero?

        root = app_root("write-only-session-lock")
        owner = start_owner(root)
        File.write(session_lock_path(root), "")
        File.chmod(0o200, session_lock_path(root))

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("verified gone")
          expect(wait_for { !group_alive?(owner[:pgid]) }).to be true
        end
      ensure
        File.chmod(0o644, session_lock_path(root)) if root && File.exist?(session_lock_path(root))
      end

      it "refuses a session path that is not a regular file" do
        root = app_root("dir-session")
        FileUtils.mkdir_p(session_path(root))

        expect(described_class).not_to receive(:kill_port_processes)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Refusing to signal anything")
          expect(output).to include("not a regular file")
        end
      end

      it "releases both session handles when inspecting session state raises IOError" do
        root = app_root("session-read-error")
        write_session(root)
        session_handle = File.open(session_path(root), File::RDONLY)
        handles << session_handle
        allow(session_handle).to receive(:stat).and_raise(IOError, "forced read failure")
        allow(File).to receive(:open).and_wrap_original do |original, *args, **kwargs, &block|
          if args.first == session_path(root)
            session_handle
          else
            original.call(*args, **kwargs, &block)
          end
        end

        output = kill_in(root)
        fixed_lock_available = File.open(session_lock_path(root), File::RDWR) do |file|
          file.flock(File::LOCK_EX | File::LOCK_NB)
        end

        aggregate_failures do
          expect(output).to include("Refusing to signal anything")
          expect(output).to include("IOError")
          expect(session_handle).to be_closed
          expect(fixed_lock_available).to eq(0)
        end
      end

      # Without O_NONBLOCK the open never returns, so the regular-file check
      # below it is unreachable and `bin/dev kill` hangs outright.
      it "refuses a FIFO at the session path without blocking on the open" do
        root = app_root("fifo-session")
        File.mkfifo(session_path(root))

        output = Timeout.timeout(20) { kill_in(root) }

        aggregate_failures do
          expect(output).to include("Refusing to signal anything")
          expect(output).to include("not a regular file")
        end
      end

      it "refuses an old payload while a replacement claimant holds the same session inode" do
        root = app_root("same-inode-claim")
        unrelated = start_unrelated_process
        write_session(root, "pid" => unrelated[:pid], "pgid" => unrelated[:pgid])

        session_handle = File.open(session_path(root), File::RDWR)
        claim_handle = File.open(session_lock_path(root), File::RDWR | File::CREAT, 0o644)
        handles.push(session_handle, claim_handle)
        session_handle.flock(File::LOCK_EX)
        claim_handle.flock(File::LOCK_EX)

        expect(described_class).not_to receive(:signal_process_group)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Refusing to signal anything")
          expect(output).to include("another dev session operation is still in progress")
          expect(group_alive?(unrelated[:pgid])).to be true
        end
      end

      it "refuses a second kill reader while the first owns a stale session" do
        root = app_root("concurrent-kill-readers")
        unrelated = start_unrelated_process
        write_session(root, "pid" => unrelated[:pid], "pgid" => unrelated[:pgid])
        first_view = described_class.send(:dev_session_view, root)

        expect(described_class).not_to receive(:open_dev_session)
        second_view = described_class.send(:dev_session_view, root)

        aggregate_failures do
          expect(first_view[:kind]).to eq(:stale)
          expect(second_view[:kind]).to eq(:refused)
          expect(second_view).not_to have_key(:session)
          expect(group_alive?(unrelated[:pgid])).to be true
        end
      ensure
        described_class.send(:close_session_handle, second_view)
        described_class.send(:close_session_handle, first_view)
      end

      it "refuses when the payload changed under a freshly observed lock" do
        # Keep the same-payload re-read as defense in depth: unexpected
        # mutation while a held lock is being classified must still fail closed.
        root = app_root("payload-race")
        write_session(root, "pgid" => 4321)
        allow(described_class).to receive(:lock_dev_session).and_return(:held)
        first_read = true
        allow(described_class).to receive(:parse_dev_session).and_wrap_original do |original, raw|
          parsed = original.call(raw)
          next parsed unless first_read && parsed

          first_read = false
          parsed.merge(pgid: 9999)
        end

        expect(described_class).not_to receive(:signal_process_group)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Refusing to signal anything")
          expect(output).to include("changed while its owner was being identified")
        end
      end

      it "refuses when the payload is truncated under the lock" do
        root = app_root("payload-truncated")
        write_session(root)
        allow(described_class).to receive(:lock_dev_session).and_return(:held)
        reads = 0
        allow(described_class).to receive(:parse_dev_session).and_wrap_original do |original, raw|
          reads += 1
          reads == 1 ? original.call(raw) : nil
        end

        expect(described_class).not_to receive(:signal_process_group)

        expect(kill_in(root)).to include("Refusing to signal anything")
      end

      it "stops the session when run from a subdirectory of the app root" do
        root = app_root("subdir")
        nested = File.join(root, "app", "models")
        FileUtils.mkdir_p(nested)
        start_owner(root)

        output = capture_stdout { Dir.chdir(nested) { described_class.kill_processes } }

        aggregate_failures do
          expect(output).to include(root)
          expect(output).not_to include("No development processes owned by this app directory")
          expect(output).to include("verified gone")
        end
      end

      it "signals only listeners whose working directory is inside this app root" do
        root = app_root("ports")
        mine = start_unrelated_process
        theirs = start_unrelated_process
        allow(described_class).to receive(:killable_ports).and_return([4567, 4568])
        allow(described_class).to receive(:probe_port_listeners) do |port|
          case port
          when 4567 then [alive?(mine[:pid]) ? [mine[:pid]] : [], :ok]
          when 4568 then [alive?(theirs[:pid]) ? [theirs[:pid]] : [], :ok]
          else [[], :ok]
          end
        end
        allow(described_class).to receive(:working_directory_for_pid).with(mine[:pid]).and_return(root)
        allow(described_class).to receive(:working_directory_for_pid)
          .with(theirs[:pid]).and_return(File.join(@dev_session_base, "elsewhere"))

        output = kill_in(root)

        aggregate_failures do
          expect(wait_for { !alive?(mine[:pid]) }).to be true
          expect(alive?(theirs[:pid])).to be true
          expect(output).to include("Leaving port 4568 alone")
          expect(output).to include("not attributable to this app directory")
        end
      end

      it "leaves a positively foreign listener alone without blocking verification" do
        root = app_root("foreign-listener")
        theirs = start_unrelated_process
        other_dir = app_root("foreign-listener-owner")
        allow(described_class).to receive(:killable_ports).and_return([4569])
        allow(described_class).to receive(:probe_port_listeners).with(4569).and_return([[theirs[:pid]], :ok])
        # The cwd probe SUCCEEDED and says the listener belongs elsewhere.
        allow(described_class).to receive(:working_directory_for_pid).with(theirs[:pid]).and_return(other_dir)

        expect(described_class).not_to receive(:terminate_processes)

        output = kill_in(root)

        aggregate_failures do
          expect(alive?(theirs[:pid])).to be true
          expect(output).to include("Leaving port 4569 alone")
          expect(output).not_to include("Shutdown could not be verified")
        end
      end

      # A listener we may not signal cannot be one of this app's dev
      # processes - `bin/dev` starts them all as the invoking user - so it must
      # not block verification forever the way a genuinely unknown one does.
      it "does not block verification on a listener owned by another user" do
        root = app_root("other-user")
        theirs = start_unrelated_process
        allow(described_class).to receive_messages(killable_ports: [4573])
        allow(described_class).to receive(:probe_port_listeners).with(4573).and_return([[theirs[:pid]], :ok])
        allow(described_class).to receive(:working_directory_for_pid).with(theirs[:pid]).and_return(nil)
        allow(Process).to receive(:kill).and_call_original
        allow(Process).to receive(:kill).with(0, theirs[:pid]).and_raise(Errno::EPERM)

        expect(described_class).not_to receive(:terminate_processes)

        output = kill_in(root)

        aggregate_failures do
          expect(alive?(theirs[:pid])).to be true
          expect(output).to include("Leaving port 4573 alone")
          expect(output).not_to include("Shutdown could not be verified")
          expect(output).to include("No development processes owned by this app directory")
        end
      end

      # This example fails if :unattributable is ever folded back into
      # :foreign. A pid whose owner could not be determined is NOT evidence
      # that this app directory's listener is gone.
      it "blocks verification on a listener whose owner could not be determined" do
        root = app_root("unattributable")
        theirs = start_unrelated_process
        allow(described_class).to receive(:killable_ports).and_return([4569])
        allow(described_class).to receive(:probe_port_listeners).with(4569).and_return([[theirs[:pid]], :ok])
        # The cwd probe FAILED: missing tool, permission denied, unparsable.
        allow(described_class).to receive(:working_directory_for_pid).with(theirs[:pid]).and_return(nil)

        expect(described_class).not_to receive(:terminate_processes)

        output = kill_in(root)

        aggregate_failures do
          expect(alive?(theirs[:pid])).to be true
          expect(output).to include("Could not determine who owns port 4569")
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("could not be attributed")
          expect(output).not_to include("No development processes owned by this app directory")
          expect(output).not_to include("verified gone")
        end
      end

      # A: the no-session path used to map "could not check" to "nothing was
      # running", so `bin/dev kill && bin/dev` started a second stack on top of
      # a live one whenever lsof was unavailable.
      it "reports an unverified shutdown when no port could be inspected" do
        root = app_root("probe-down")
        allow(described_class).to receive_messages(killable_ports: [4570, 4571],
                                                   probe_port_listeners: [
                                                     [], :unavailable
                                                   ])

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("could not verify port 4570 is free")
          expect(output).to include("could not verify port 4571 is free")
          expect(output).not_to include("No development processes owned by this app directory")
        end
      end

      it "exits non-zero when no port could be inspected" do
        root = app_root("probe-down-exit")
        allow(described_class).to receive_messages(killable_ports: [4572], probe_port_listeners: [[], :unavailable])

        expect do
          capture_stdout { Dir.chdir(root) { described_class.run_from_command_line(["kill"]) } }
        end.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
      end

      # B: an old handle can be an unlinked inode. Re-locking it would say
      # "released" while a brand-new session holds the real file.
      it "refuses instead of succeeding when a newer bin/dev replaces the session mid-shutdown" do
        root = app_root("replaced")
        owner = start_owner(root)
        path = session_path(root)

        # Once the owned group is gone, stand in for a newer `bin/dev`:
        # unlink the old inode and put a fresh, locked file at the same path.
        allow(described_class).to receive(:signal_process_group).and_wrap_original do |original, pgid, signal|
          result = original.call(pgid, signal)
          if signal == "TERM"
            wait_for { !group_alive?(owner[:pgid]) }
            File.delete(path)
            replacement = File.open(path, File::RDWR | File::CREAT)
            handles << replacement
            replacement.flock(File::LOCK_EX | File::LOCK_NB)
            replacement.write(JSON.generate("schema" => 1, "app_root" => root, "pid" => Process.pid,
                                            "pgid" => nil, "overmind_socket" => nil, "ports" => []))
            replacement.flush
          end
          result
        end

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("was replaced by a newer `bin/dev`")
          expect(output).not_to include("verified gone")
          # The replacement's state must survive - it is a different session.
          expect(File.exist?(path)).to be true
        end
      end
    end

    describe "Overmind endpoint handling" do
      it "controls an orphaned endpoint instead of guessing at the stale pgid" do
        root = app_root("orphan")
        socket_path = File.join(root, ".overmind.sock")
        server = UNIXServer.new(socket_path)
        servers << server
        unrelated = start_unrelated_process
        write_session(root, "pgid" => unrelated[:pgid], "overmind_socket" => socket_path)

        allow(described_class).to receive(:overmind_control) do |_subcommand, endpoint|
          expect(endpoint).to eq(socket_path)
          server.close
          File.delete(socket_path)
          true
        end
        expect(described_class).not_to receive(:signal_process_group)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("orphaned Overmind endpoint")
          expect(output).to include("verified gone")
          expect(alive?(unrelated[:pid])).to be true
        end
      end

      it "controls a discovered live Overmind endpoint under tmp/sockets" do
        root = app_root("discovered-endpoint")
        sockets_dir = File.join(root, "tmp", "sockets")
        FileUtils.mkdir_p(sockets_dir)
        socket_path = File.join(sockets_dir, "overmind-renamed.sock")
        server = UNIXServer.new(socket_path)
        servers << server

        allow(described_class).to receive(:overmind_control) do |_subcommand, endpoint|
          expect(endpoint).to eq(socket_path)
          server.close
          File.delete(socket_path)
          true
        end

        output = kill_in(root)

        aggregate_failures do
          expect(described_class).to have_received(:overmind_control)
            .with("quit", socket_path, timeout_secs: kind_of(Numeric))
          expect(output).to include("orphaned Overmind endpoint")
          expect(output).to include("verified gone")
        end
      end

      it "controls and verifies every discovered live Overmind endpoint" do
        root = app_root("multiple-discovered-endpoints")
        sockets_dir = File.join(root, "tmp", "sockets")
        FileUtils.mkdir_p(sockets_dir)
        socket_paths = %w[overmind-a.sock overmind-b.sock].map { |name| File.join(sockets_dir, name) }
        servers_by_path = socket_paths.to_h do |socket_path|
          server = UNIXServer.new(socket_path)
          servers << server
          [socket_path, server]
        end

        allow(described_class).to receive(:overmind_control) do |_subcommand, endpoint|
          servers_by_path.fetch(endpoint).close
          File.delete(endpoint)
          true
        end

        output = kill_in(root)

        aggregate_failures do
          socket_paths.each do |socket_path|
            expect(described_class).to have_received(:overmind_control)
              .with("quit", socket_path, timeout_secs: kind_of(Numeric))
            expect(File.exist?(socket_path)).to be false
          end
          expect(output).to include("verified gone")
        end
      end

      it "stops the endpoint batch when session replacement becomes observable" do
        root = app_root("replaced-between-endpoints")
        path = session_path(root)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, "old session")
        handle = File.open(path)
        handles << handle
        view = { root:, path:, handle: }
        endpoints = %w[first.sock second.sock].map { |name| File.join(root, name) }

        # Conforming claimants respect the fixed lock. Model unexpected inode
        # replacement, which the existing escalation guard must also respect.
        allow(described_class).to receive(:overmind_control) do |_command, _endpoint, **_options|
          File.unlink(path)
          File.write(path, "replacement session")
          true
        end
        expect(described_class).not_to receive(:signal_process_group)

        capture_stdout { described_class.send(:request_owner_shutdown, view, nil, endpoints) }

        expect(described_class).to have_received(:overmind_control).once
        expect(described_class).to have_received(:overmind_control)
          .with("quit", endpoints.first, timeout_secs: kind_of(Numeric))
        expect(File.read(path)).to eq("replacement session")
      end

      it "discovers sockets when the app root contains glob metacharacters" do
        root = app_root("discovered-[literal]-root")
        sockets_dir = File.join(root, "tmp", "sockets")
        FileUtils.mkdir_p(sockets_dir)
        socket_path = File.join(sockets_dir, "overmind-renamed.sock")
        server = UNIXServer.new(socket_path)
        servers << server

        allow(described_class).to receive(:overmind_control) do |_subcommand, endpoint|
          server.close
          File.delete(endpoint)
          true
        end

        output = kill_in(root)

        aggregate_failures do
          expect(described_class).to have_received(:overmind_control)
            .with("quit", socket_path, timeout_secs: kind_of(Numeric))
          expect(output).to include("verified gone")
        end
      end

      it "keeps realpath containment on discovered Overmind endpoints" do
        root = app_root("discovered-symlink")
        other = app_root("discovered-symlink-target")
        sockets_dir = File.join(root, "tmp", "sockets")
        FileUtils.mkdir_p(sockets_dir)
        victim_socket = File.join(other, ".overmind.sock")
        discovered = File.join(sockets_dir, "overmind-escape.sock")
        servers << UNIXServer.new(victim_socket)
        File.symlink(victim_socket, discovered)

        candidates = Dir.chdir(root) { described_class.send(:overmind_endpoint_candidates, root, nil) }

        aggregate_failures do
          expect(candidates).to include(discovered)
          expect(Dir.chdir(root) { described_class.send(:overmind_endpoint_owned?, discovered) }).to be false
          expect(Dir.chdir(root) { described_class.send(:live_overmind_endpoint, root, nil) }).to be_nil
        end
      end

      it "blocks verification on an unprobeable discovered Overmind endpoint" do
        root = app_root("discovered-unknown")
        sockets_dir = File.join(root, "tmp", "sockets")
        FileUtils.mkdir_p(sockets_dir)
        socket_path = File.join(sockets_dir, "overmind-unknown.sock")
        servers << UNIXServer.new(socket_path)
        allow(described_class).to receive(:overmind_endpoint_state) do |path|
          path == socket_path ? :unknown : :gone
        end

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("could not determine whether the Overmind endpoint #{socket_path} is still live")
          expect(output).not_to include("verified gone")
        end
      end

      it "names the socket directory symlink that must be corrected without controlling foreign endpoints" do
        root = app_root("external-sockets")
        other = app_root("external-sockets-target")
        socket_path = File.join(other, "overmind-foreign.sock")
        servers << UNIXServer.new(socket_path)
        FileUtils.mkdir_p(File.join(root, "tmp"))
        File.symlink(other, File.join(root, "tmp", "sockets"))
        expect(described_class).not_to receive(:overmind_control)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("resolves outside this app root")
          expect(output).to include("inspect the symlink and configure an app-local socket directory")
          expect(output).to include("Resolve the blockers above before retrying")
          expect(output).not_to include("verified gone")
          expect(File.socket?(socket_path)).to be true
        end
      end

      it "fails closed when a live orphan endpoint is hidden by an unreadable socket directory" do
        skip "file permissions are not enforceable for root" if Process.euid.zero?

        root = app_root("discovered-unreadable-orphan")
        sockets_dir = File.join(root, "tmp", "sockets")
        FileUtils.mkdir_p(sockets_dir)
        socket_path = File.join(sockets_dir, "overmind-hidden.sock")
        servers << UNIXServer.new(socket_path)
        File.chmod(0o111, sockets_dir)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("could not inspect #{sockets_dir} for Overmind endpoints")
          expect(output).not_to include("No development processes owned by this app directory")
          expect(output).not_to include("verified gone")
          expect(File.socket?(socket_path)).to be true
        end
      ensure
        File.chmod(0o755, sockets_dir) if sockets_dir && File.exist?(sockets_dir)
      end

      it "fails closed after stopping an owner when its socket directory cannot be inspected" do
        skip "file permissions are not enforceable for root" if Process.euid.zero?

        root = app_root("discovered-unreadable-owner")
        sockets_dir = File.join(root, "tmp", "sockets")
        FileUtils.mkdir_p(sockets_dir)
        socket_path = File.join(sockets_dir, "overmind-hidden.sock")
        servers << UNIXServer.new(socket_path)
        owner = start_owner(root)
        File.chmod(0o111, sockets_dir)

        output = kill_in(root)

        aggregate_failures do
          expect(wait_for { !group_alive?(owner[:pgid]) }).to be true
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("could not inspect #{sockets_dir} for Overmind endpoints")
          expect(output).not_to include("verified gone")
          expect(File.socket?(socket_path)).to be true
        end
      ensure
        File.chmod(0o755, sockets_dir) if sockets_dir && File.exist?(sockets_dir)
      end

      it "fails closed when a discovered endpoint name is readable but cannot be inspected" do
        skip "file permissions are not enforceable for root" if Process.euid.zero?

        root = app_root("discovered-readable-unsearchable")
        sockets_dir = File.join(root, "tmp", "sockets")
        FileUtils.mkdir_p(sockets_dir)
        socket_path = File.join(sockets_dir, "overmind-hidden.sock")
        servers << UNIXServer.new(socket_path)
        File.chmod(0o444, sockets_dir)
        expect(Dir.children(sockets_dir)).to include("overmind-hidden.sock")

        output = kill_in(root)
        File.chmod(0o755, sockets_dir)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("could not inspect #{socket_path} as an Overmind endpoint")
          expect(output).not_to include("No development processes owned by this app directory")
          expect(output).not_to include("verified gone")
          expect(File.socket?(socket_path)).to be true
        end
      ensure
        File.chmod(0o755, sockets_dir) if sockets_dir && File.exist?(sockets_dir)
      end

      it "treats a readable empty socket directory as an observed absence" do
        root = app_root("discovered-empty")
        FileUtils.mkdir_p(File.join(root, "tmp", "sockets"))

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("No development processes owned by this app directory")
          expect(output).not_to include("Shutdown could not be verified")
        end
      end

      it "rejects an endpoint that symlinks outside this app root" do
        # `File.socket?` follows symlinks, so comparing the unresolved string
        # let <root>/.overmind.sock point at another checkout's live endpoint
        # and still pass containment - no session-file tampering needed,
        # because the default path is always a candidate.
        root = app_root("symlink-escape")
        other = app_root("symlink-target")
        victim_socket = File.join(other, ".overmind.sock")
        servers << UNIXServer.new(victim_socket)
        File.symlink(victim_socket, File.join(root, ".overmind.sock"))

        aggregate_failures do
          expect(Dir.chdir(root) do
            described_class.send(:overmind_endpoint_owned?, File.join(root, ".overmind.sock"))
          end).to be false
          expect(Dir.chdir(root) { described_class.send(:live_overmind_endpoint, root, nil) }).to be_nil
        end
      end

      it "rejects a recorded endpoint that escapes the app root with .." do
        root = app_root("dotdot-escape")
        other = app_root("dotdot-target")
        victim_socket = File.join(other, ".overmind.sock")
        servers << UNIXServer.new(victim_socket)
        escaped = File.join(root, "..", File.basename(other), ".overmind.sock")

        aggregate_failures do
          expect(Dir.chdir(root) { described_class.send(:overmind_endpoint_owned?, escaped) }).to be false
          expect(Dir.chdir(root) { described_class.send(:live_overmind_endpoint, root, escaped) }).to be_nil
        end
      end

      it "never tears down another checkout's session through a symlinked endpoint" do
        root = app_root("attacker")
        victim = app_root("victim")
        victim_socket = File.join(victim, ".overmind.sock")
        servers << UNIXServer.new(victim_socket)
        File.symlink(victim_socket, File.join(root, ".overmind.sock"))

        expect(described_class).not_to receive(:overmind_control)

        kill_in(root)

        expect(File.socket?(victim_socket)).to be true
      end

      # `bin/dev` starts the process manager through ProcessManager, which
      # falls back to a Bundler-free context when the globally installed binary
      # is not usable inside the bundle - the documented install shape for this
      # project. A bare `system("overmind", ...)` here repeats the context that
      # already failed, and the process-group fallback cannot reach an Overmind
      # session because its tmux server daemonizes to PPID 1.
      it "uses ProcessManager's public execution API for Overmind control" do
        expect(ReactOnRails::Dev::ProcessManager).to receive(:exec_process_if_available)
          .with("overmind", ["kill", "-s", "/tmp/overmind.sock"]).and_return(true)

        result = described_class.send(:execute_overmind_command, ["kill", "-s", "/tmp/overmind.sock"])

        expect(result).to be true
      end

      # Regression for #5289: when Overmind stops on `bin/dev kill` and a child
      # process (such as the Pro node renderer on SIGINT) exits 130, Overmind
      # propagates exit status 130. `bin/dev` must exit cleanly without falling
      # through to Foreman, leave the app ports free, release `dev-session.json`,
      # and let a second `bin/dev kill` report nothing running cleanly.
      it "stops cleanly without falling back to foreman when Overmind exits 130 on kill" do
        root = app_root("overmind-exit-130")
        fake_bin = File.join(root, "fake-bin")
        ready_path = File.join(root, "overmind-ready")
        foreman_started_path = File.join(root, "foreman-started")
        FileUtils.mkdir_p(fake_bin)
        File.write(File.join(root, "Procfile.dev"), "rails: sleep 30\nnode-renderer: sleep 30\n")

        rails_port, renderer_port = TCPServer.open("127.0.0.1", 0) do |first|
          TCPServer.open("127.0.0.1", 0) { |second| [first.addr[1], second.addr[1]] }
        end

        overmind_path = File.join(fake_bin, "overmind")
        File.write(
          overmind_path,
          <<~RUBY
            #!#{RbConfig.ruby}
            require "socket"

            case ARGV[0]
            when "--version"
              exit 0
            when "quit"
              UNIXSocket.open(ARGV[2]) { |client| client.puts("quit") }
              exit 0
            when "start"
              servers = [
                TCPServer.new("127.0.0.1", Integer(ENV.fetch("PORT"), 10)),
                TCPServer.new("127.0.0.1", Integer(ENV.fetch("RENDERER_PORT"), 10))
              ]
              socket_path = File.expand_path(".overmind.sock")
              unix_server = UNIXServer.new(socket_path)
              File.write(ENV.fetch("FAKE_OVERMIND_READY_PATH"), Process.pid.to_s)

              loop do
                client = unix_server.accept
                command = client.gets&.strip
                client.close
                break if command == "quit"
              end

              servers.each(&:close)
              unix_server.close
              File.delete(socket_path) if File.exist?(socket_path)
              exit 130
            else
              exit 1
            end
          RUBY
        )
        File.chmod(0o755, overmind_path)

        foreman_path = File.join(fake_bin, "foreman")
        File.write(
          foreman_path,
          <<~RUBY
            #!#{RbConfig.ruby}
            require "socket"

            case ARGV[0]
            when "--version", "-v"
              exit 0
            when "start"
              File.write(ENV.fetch("FAKE_FOREMAN_STARTED_PATH"), Process.pid.to_s)
              servers = [
                TCPServer.new("127.0.0.1", Integer(ENV.fetch("PORT"), 10)),
                TCPServer.new("127.0.0.1", Integer(ENV.fetch("RENDERER_PORT"), 10))
              ]
              sleep 30
              servers.each(&:close)
              exit 0
            else
              exit 1
            end
          RUBY
        )
        File.chmod(0o755, foreman_path)

        lib_dir = File.expand_path("../../../lib", __dir__)
        dev_runner = <<~RUBY
          require "react_on_rails/dev"

          ReactOnRails::Dev::ServerManager.send(:with_dev_session) do
            ReactOnRails::Dev::ProcessManager.run_with_process_manager("Procfile.dev")
          end
        RUBY

        previous_path = ENV.fetch("PATH")
        ENV["PATH"] = "#{fake_bin}:#{previous_path}"

        # Spawn via `sh` as the process-group leader without `exec` so the Ruby
        # `bin/dev` child does not lead its own process group (`pgid: nil` in
        # dev-session.json), matching non-job-control background invocations.
        wrapper_pid = Process.spawn(
          {
            "PATH" => ENV.fetch("PATH"),
            "PORT" => rails_port.to_s,
            "RENDERER_PORT" => renderer_port.to_s,
            "SHAKAPACKER_DEV_SERVER_PORT" => nil,
            "OVERMIND_SOCKET" => nil,
            "FAKE_OVERMIND_READY_PATH" => ready_path,
            "FAKE_FOREMAN_STARTED_PATH" => foreman_started_path
          },
          "/bin/sh", "-c", '"$@" ; exit $?', "sh",
          RbConfig.ruby, "-I", lib_dir, "-e", dev_runner,
          chdir: root, pgroup: true, out: File::NULL, err: File::NULL
        )
        wrapper_reaped = false

        expect(wait_for do
          File.exist?(ready_path) && File.socket?(File.join(root, ".overmind.sock")) &&
            File.exist?(session_path(root))
        end).to be true
        recorded_session = JSON.parse(File.read(session_path(root)))
        expect(recorded_session["pgid"]).to be_nil
        expect(recorded_session["ports"]).to contain_exactly(rails_port, renderer_port)

        allow(described_class).to receive(:probe_port_listeners).and_wrap_original do |original, port|
          pids, state = original.call(port)
          next [pids, state] unless state == :unavailable

          # Minimal containers without `lsof` still check port availability via bind probe.
          bound = begin
            TCPServer.open("127.0.0.1", port) { false }
          rescue Errno::EADDRINUSE
            true
          end
          [bound ? [Process.pid] : [], :ok]
        end

        first_output = capture_stdout do
          Dir.chdir(root) { expect { described_class.run_from_command_line(["kill"]) }.not_to raise_error }
        end

        dev_exit_status = nil
        wait_for do
          waited_pid, status = Process.wait2(wrapper_pid, Process::WNOHANG)
          if waited_pid
            dev_exit_status = status
            wrapper_reaped = true
          end
          wrapper_reaped
        end

        second_output = capture_stdout do
          Dir.chdir(root) { expect { described_class.run_from_command_line(["kill"]) }.not_to raise_error }
        end

        ports_free = [rails_port, renderer_port].all? do |port|
          TCPServer.open("127.0.0.1", port) { true }
        rescue Errno::EADDRINUSE
          false
        end

        aggregate_failures do
          expect(File.exist?(foreman_started_path)).to be(false), "foreman was launched after Overmind exited 130"
          expect(first_output).to include("verified gone")
          expect(first_output).not_to include("overmind kill")
          expect(dev_exit_status&.exitstatus).to eq(1)
          expect(File.exist?(session_path(root))).to be false
          expect(ports_free).to be(true), "ports #{rails_port}/#{renderer_port} stayed bound after bin/dev kill"
          expect(second_output).to include("No development processes owned by this app directory")
          expect(second_output).not_to include("Refusing to signal anything")
        end
      ensure
        ENV["PATH"] = previous_path if previous_path
        if wrapper_pid && !wrapper_reaped
          begin
            Process.kill("KILL", -wrapper_pid)
          rescue Errno::ESRCH, Errno::EPERM
            nil
          end
          begin
            Process.waitpid(wrapper_pid)
          rescue Errno::ECHILD
            nil
          end
        end
      end

      it "boots the production Overmind launcher, preserves arguments, and reaps the child" do
        root = app_root("real-overmind-launcher")
        fake_bin = File.join(root, "fake-bin")
        overmind = File.join(fake_bin, "overmind")
        FileUtils.mkdir_p(fake_bin)
        File.write(
          overmind,
          <<~SH
            #!/bin/sh
            [ "$1" = "--version" ] && exit 0
            [ "$#" -eq 3 ] && [ "$1" = "quit" ] && [ "$2" = "-s" ] &&
              [ "$3" = "/tmp/overmind endpoint.sock" ]
          SH
        )
        File.chmod(0o755, overmind)
        previous_path = ENV.fetch("PATH")
        ENV["PATH"] = "#{fake_bin}:#{previous_path}"
        runner_pid = nil
        allow(Process).to receive(:spawn).and_wrap_original do |original, *args, **kwargs|
          runner_pid = original.call(*args, **kwargs)
        end

        result = described_class.send(:run_overmind_command, ["quit", "-s", "/tmp/overmind endpoint.sock"])

        aggregate_failures do
          expect(result).to be true
          expect(runner_pid).not_to be_nil
          expect { Process.waitpid(runner_pid, Process::WNOHANG) }.to raise_error(Errno::ECHILD) if runner_pid
        end
      ensure
        ENV["PATH"] = previous_path if previous_path
      end

      # The timeout must bound the process, not only Ruby's wait for it. A
      # control client left running can race the next escalation step against
      # the same live socket, and an unreaped client remains a zombie.
      it "terminates a wedged Overmind control process so the ladder can proceed" do
        root = app_root("wedged-overmind")
        fake_bin = File.join(root, "fake-bin")
        pid_path = File.join(root, "overmind-control.pid")
        overmind = File.join(fake_bin, "overmind")
        FileUtils.mkdir_p(fake_bin)
        File.write(
          overmind,
          <<~SH
            #!/bin/sh
            [ "$1" = "--version" ] && exit 0

            trap '' TERM
            echo $$ > "$OVERMIND_CONTROL_PID_PATH"
            exec sleep 30
          SH
        )
        File.chmod(0o755, overmind)
        previous_path = ENV.fetch("PATH")
        previous_pid_path = ENV.fetch("OVERMIND_CONTROL_PID_PATH", nil)
        ENV["PATH"] = "#{fake_bin}:#{previous_path}"
        ENV["OVERMIND_CONTROL_PID_PATH"] = pid_path
        stub_const("#{described_class}::OVERMIND_CONTROL_TIMEOUT_SECS", 1.0)
        stub_const("#{described_class}::OVERMIND_CONTROL_TERMINATION_GRACE_SECS", 0.1)
        allow(Process).to receive(:fork).and_raise(NotImplementedError, "fork is unavailable")
        runner_pid = nil
        started = nil
        # Spawn the real fake client directly so this regression measures its
        # process-group supervision, not a busy machine's Ruby CLI load time.
        # Launcher routing and exec selection are covered by the examples above.
        allow(described_class).to receive(:spawn_overmind_command) do |arguments|
          runner_pid = Process.spawn(overmind, *arguments, pgroup: true)
          expect(wait_for { File.exist?(pid_path) && File.read(pid_path).strip == runner_pid.to_s }).to be true
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          runner_pid
        end

        result = nil
        output = capture_stdout do
          result = described_class.send(:run_overmind_command, ["quit", "-s", "/tmp/none.sock"])
        end
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
        control_pid = Integer(File.read(pid_path), 10) if File.exist?(pid_path)

        aggregate_failures do
          expect(result).to be false
          expect(elapsed).to be < 5
          expect(output).to include("did not return within")
          expect(control_pid).not_to be_nil
          expect(control_pid).to eq(runner_pid)
          expect(alive?(control_pid)).to be false if control_pid
          expect(runner_pid).not_to be_nil
          expect { Process.waitpid(runner_pid, Process::WNOHANG) }.to raise_error(Errno::ECHILD) if runner_pid
        end
      ensure
        ENV["PATH"] = previous_path if previous_path
        ENV["OVERMIND_CONTROL_PID_PATH"] = previous_pid_path
        if runner_pid
          begin
            unless Process.waitpid(runner_pid, Process::WNOHANG)
              Process.kill("KILL", -runner_pid)
              Process.waitpid(runner_pid)
            end
          rescue Errno::ESRCH, Errno::ECHILD
            nil
          end
        end
      end

      it "bounds a batch of wedged Overmind control processes with one deadline per phase" do
        root = app_root("wedged-overmind-batch")
        sockets_dir = File.join(root, "tmp", "sockets")
        fake_bin = File.join(root, "fake-bin")
        overmind = File.join(fake_bin, "overmind")
        FileUtils.mkdir_p([sockets_dir, fake_bin])
        socket_paths = Array.new(4) do |index|
          socket_path = File.join(sockets_dir, "overmind-#{index}.sock")
          servers << UNIXServer.new(socket_path)
          socket_path
        end
        File.write(
          overmind,
          <<~SH
            #!/bin/sh
            [ "$1" = "--version" ] && exit 0

            trap '' TERM
            exec sleep 30
          SH
        )
        File.chmod(0o755, overmind)
        previous_path = ENV.fetch("PATH")
        ENV["PATH"] = "#{fake_bin}:#{previous_path}"
        stub_const("#{described_class}::OVERMIND_CONTROL_TIMEOUT_SECS", 0.2)
        stub_const("#{described_class}::OVERMIND_CONTROL_BATCH_TIMEOUT_SECS", 0.25)
        stub_const("#{described_class}::OVERMIND_CONTROL_TERMINATION_GRACE_SECS", 0.05)
        runner_pids = []
        allow(described_class).to receive(:spawn_overmind_command) do |arguments|
          pid = Process.spawn(overmind, *arguments, pgroup: true)
          runner_pids << pid
          pid
        end

        steps = described_class.send(:shutdown_steps, { handle: nil }, nil, socket_paths).first(2)
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        output = capture_stdout do
          Dir.chdir(root) { steps.each { |_label, _grace, action| action.call } }
        end
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
        blockers = described_class.send(
          :outstanding_overmind_endpoint_blockers,
          { root:, session: nil, ports: [] }
        )

        aggregate_failures do
          expect(elapsed).to be < 1.2
          expect(output).to include("shared Overmind control budget was exhausted")
          expect(runner_pids.length).to eq(2)
          runner_pids.each do |pid|
            expect(alive?(pid)).to be false
            expect { Process.waitpid(pid, Process::WNOHANG) }.to raise_error(Errno::ECHILD)
          end
          socket_paths.each do |socket_path|
            expect(blockers).to include("the Overmind endpoint #{socket_path} is still accepting connections")
          end
        end
      ensure
        ENV["PATH"] = previous_path if previous_path
        runner_pids&.each do |pid|
          Process.kill("KILL", -pid)
          Process.waitpid(pid)
        rescue Errno::ESRCH, Errno::ECHILD
          nil
        end
      end

      it "fails closed when the control process was already reaped" do
        allow(described_class).to receive(:spawn_overmind_command).and_return(42_424)
        allow(Process).to receive(:wait2).with(42_424, Process::WNOHANG).and_raise(Errno::ECHILD)
        expect(described_class).not_to receive(:terminate_overmind_command)

        result = nil
        output = capture_stdout do
          result = described_class.send(:run_overmind_command, ["quit", "-s", "/tmp/none.sock"])
        end

        aggregate_failures do
          expect(result).to be false
          expect(output).to include("exit status was unavailable")
        end
      end

      it "reaps a control process that exits on TERM without spending the KILL grace" do
        stub_const("#{described_class}::OVERMIND_CONTROL_TERMINATION_GRACE_SECS", 0.5)
        control_pid = Process.spawn(RbConfig.ruby, "-e", "sleep 30", pgroup: true)
        allow(described_class).to receive(:signal_process_group).and_call_original

        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        output = capture_stdout { described_class.send(:terminate_overmind_command, control_pid) }
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

        aggregate_failures do
          expect(elapsed).to be < 0.5
          expect(output).not_to include("Permission denied")
          expect(described_class).to have_received(:signal_process_group).with(control_pid, "TERM").once
          expect(described_class).not_to have_received(:signal_process_group).with(control_pid, "KILL")
          expect { Process.waitpid(control_pid, Process::WNOHANG) }.to raise_error(Errno::ECHILD)
        end
      ensure
        if control_pid
          begin
            Process.kill("KILL", -control_pid)
            Process.waitpid(control_pid)
          rescue Errno::ESRCH, Errno::ECHILD
            nil
          end
        end
      end

      it "reports an Overmind control command that could not be run" do
        root = app_root("runner-fail")
        socket_path = File.join(root, "rf.sock")
        servers << UNIXServer.new(socket_path)
        allow(described_class).to receive(:run_overmind_command).and_return(false)

        result = nil
        output = capture_stdout do
          Dir.chdir(root) { result = described_class.send(:overmind_control, "kill", socket_path) }
        end

        aggregate_failures do
          expect(result).to be false
          expect(output).to include("`overmind kill` did not run successfully")
        end
      end

      it "refuses to control an endpoint outside this app root" do
        root = app_root("outside")
        outside = File.join(@dev_session_base, "other.sock")
        servers << UNIXServer.new(outside)

        result = nil
        output = capture_stdout do
          Dir.chdir(root) { result = described_class.send(:overmind_control, "quit", outside) }
        end

        aggregate_failures do
          expect(result).to be false
          expect(output).to include("no longer this app's endpoint")
        end
      end

      it "revalidates the recorded endpoint immediately before control" do
        root = app_root("revalidate")
        socket_path = File.join(root, ".overmind.sock")
        server = UNIXServer.new(socket_path)
        servers << server
        resolved = Dir.chdir(root) { described_class.send(:live_overmind_endpoint, root, socket_path) }
        expect(resolved).to eq(socket_path)

        server.close
        File.delete(socket_path)

        result = nil
        output = capture_stdout do
          Dir.chdir(root) { result = described_class.send(:overmind_control, "quit", socket_path) }
        end

        aggregate_failures do
          expect(result).to be false
          expect(output).to include("Skipping `overmind quit`")
        end
      end

      it "distinguishes a live endpoint from a dead one" do
        root = app_root("es")
        live = File.join(root, "live.sock")
        dead = File.join(root, "dead.sock")
        servers << UNIXServer.new(live)
        UNIXServer.new(dead).close

        aggregate_failures do
          expect(described_class.send(:overmind_endpoint_state, live)).to eq(:alive)
          expect(described_class.send(:overmind_endpoint_state, dead)).to eq(:gone)
          expect(described_class.send(:overmind_endpoint_state, File.join(root, "absent.sock"))).to eq(:gone)
        end
      end

      it "treats an unprobeable endpoint as unknown rather than gone" do
        root = app_root("eu")
        socket_path = File.join(root, "u.sock")
        servers << UNIXServer.new(socket_path)
        allow_any_instance_of(Socket).to receive(:connect_nonblock).and_raise(Errno::EACCES)

        expect(described_class.send(:overmind_endpoint_state, socket_path)).to eq(:unknown)
      end

      # A blocking `UNIXSocket.new` hangs indefinitely against a full accept
      # queue, which would stall `bin/dev kill` outside any of its own timeouts.
      it "gives up on a stalled connect within its budget and reports unknown" do
        root = app_root("et")
        socket_path = File.join(root, "t.sock")
        servers << UNIXServer.new(socket_path)
        allow_any_instance_of(Socket).to receive(:connect_nonblock).and_raise(IO::EAGAINWaitWritable)
        allow_any_instance_of(Socket).to receive(:wait_writable).and_return(nil)

        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        state = described_class.send(:overmind_endpoint_state, socket_path)
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

        aggregate_failures do
          expect(state).to eq(:unknown)
          expect(elapsed).to be < 2
        end
      end

      it "blocks verification when the endpoint state cannot be determined" do
        root = app_root("endpoint-unknown")
        socket_path = File.join(root, ".overmind.sock")
        UNIXServer.new(socket_path).close
        allow(described_class).to receive(:overmind_endpoint_state).and_return(:unknown)

        blockers = described_class.send(:endpoint_blockers, socket_path)

        expect(blockers).to include(a_string_matching(/could not determine whether the Overmind endpoint/))
      end

      # An endpoint we could not probe is not an absent one. Falling through to
      # port-only cleanup would call the session gone without ever reaching it,
      # and Overmind workers that hold no listening socket never show up in the
      # port scan.
      it "reports unverified when an orphan endpoint could not be probed" do
        root = app_root("op")
        socket_path = File.join(root, ".overmind.sock")
        servers << UNIXServer.new(socket_path)
        allow(described_class).to receive(:overmind_endpoint_state).and_return(:unknown)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("could not determine whether the Overmind endpoint")
          expect(output).not_to include("No development processes owned by this app directory")
          expect(output).not_to include("verified gone")
          # An unprobeable socket is retained, never deleted.
          expect(File.socket?(socket_path)).to be true
        end
      end

      it "reports unverified when a live owner's endpoint could not be probed" do
        root = app_root("ou")
        socket_path = File.join(root, ".overmind.sock")
        servers << UNIXServer.new(socket_path)
        start_owner(root)
        allow(described_class).to receive(:overmind_endpoint_state).and_return(:unknown)

        output = kill_in(root)

        aggregate_failures do
          expect(output).to include("Shutdown could not be verified")
          expect(output).to include("could not determine whether the Overmind endpoint")
          expect(output).not_to include("verified gone")
        end
      end

      it "controls a live custom OVERMIND_SOCKET inside the app root" do
        root = app_root("cs")
        custom = File.join(root, "custom.sock")
        servers << UNIXServer.new(custom)
        ENV["OVERMIND_SOCKET"] = custom

        expect(Dir.chdir(root) { described_class.send(:live_overmind_endpoint, root, nil) }).to eq(custom)
      ensure
        ENV.delete("OVERMIND_SOCKET")
      end

      it "ignores a custom OVERMIND_SOCKET pointing outside the app root" do
        root = app_root("co")
        other = app_root("ct")
        custom = File.join(other, "custom.sock")
        servers << UNIXServer.new(custom)
        ENV["OVERMIND_SOCKET"] = custom

        expect(Dir.chdir(root) { described_class.send(:live_overmind_endpoint, root, nil) }).to be_nil
      ensure
        ENV.delete("OVERMIND_SOCKET")
      end

      it "ignores a recorded endpoint that no longer answers" do
        root = app_root("dead-endpoint")
        socket_path = File.join(root, ".overmind.sock")
        UNIXServer.new(socket_path).close

        resolved = Dir.chdir(root) { described_class.send(:live_overmind_endpoint, root, socket_path) }
        expect(resolved).to be_nil
      end

      it "leaves a live socket in place while removing dead ones" do
        root = app_root("sockets")
        FileUtils.mkdir_p(File.join(root, "tmp", "sockets"))
        live = File.join(root, "tmp", "sockets", "overmind-live.sock")
        dead = File.join(root, "tmp", "sockets", "overmind-dead.sock")
        servers << UNIXServer.new(live)
        UNIXServer.new(dead).close

        Dir.chdir(root) { capture_stdout { described_class.cleanup_socket_files } }

        aggregate_failures do
          expect(File.exist?(live)).to be true
          expect(File.exist?(dead)).to be false
        end
      end
    end

    describe "attributing a listener whose working directory is unreadable" do
      # `Process.kill(0, pid)` runs the existence and permission checks without
      # sending a signal, which is enough to separate "somebody else's" from
      # "genuinely cannot tell" without parsing any more lsof output.
      it "treats a process it may not signal as foreign" do
        allow(described_class).to receive(:working_directory_for_pid).with(4242).and_return(nil)
        allow(Process).to receive(:kill).with(0, 4242).and_raise(Errno::EPERM)

        expect(described_class.send(:attribute_pid, 4242, "/app")).to eq(:foreign)
      end

      it "treats a process that has already exited as gone" do
        allow(described_class).to receive(:working_directory_for_pid).with(4242).and_return(nil)
        allow(Process).to receive(:kill).with(0, 4242).and_raise(Errno::ESRCH)

        expect(described_class.send(:attribute_pid, 4242, "/app")).to eq(:gone)
      end

      it "keeps a signalable process with an unreadable cwd genuinely unknown" do
        allow(described_class).to receive(:working_directory_for_pid).with(4242).and_return(nil)
        allow(Process).to receive(:kill).with(0, 4242).and_return(1)

        expect(described_class.send(:attribute_pid, 4242, "/app")).to eq(:unknown)
      end

      it "drops an exited listener from every bucket" do
        allow(described_class).to receive(:probe_port_listeners).with(3000).and_return([[4242], :ok])
        allow(described_class).to receive(:working_directory_for_pid).with(4242).and_return(nil)
        allow(Process).to receive(:kill).with(0, 4242).and_raise(Errno::ESRCH)

        scan = described_class.send(:classify_port_listeners, [3000])

        aggregate_failures do
          expect(scan[:owned]).to be_empty
          expect(scan[:foreign]).to be_empty
          expect(scan[:unattributable]).to be_empty
          expect(scan[:unavailable]).to be_empty
        end
      end
    end

    describe "session document validation" do
      # A minimal Docker dev container with no init wrapper runs bin/dev as
      # PID 1. Rejecting that disabled the mechanism outright.
      it "accepts a session recorded by a bin/dev running as PID 1" do
        document = { "schema" => 1, "app_root" => "/app", "pid" => 1, "pgid" => nil,
                     "overmind_socket" => nil, "ports" => [] }

        expect(described_class.send(:valid_dev_session_document?, document)).to be true
      end

      it "does not refuse a session file written by a PID 1 owner" do
        root = app_root("pid-one")
        write_session(root, "pid" => 1)

        expect(kill_in(root)).not_to include("Refusing to signal anything")
      end

      # The asymmetry is load-bearing: pid is identity only, pgid gets
      # signalled and `Process.kill(sig, -1)` broadcasts.
      it "keeps rejecting a pgid of 1 while accepting a pid of 1" do
        aggregate_failures do
          expect(described_class.send(:valid_session_pid?, 1)).to be true
          expect(described_class.send(:valid_session_pgid?, 1)).to be false
          expect(described_class.send(:valid_session_pid?, 0)).to be false
          expect(described_class.send(:valid_session_pid?, -1)).to be false
          expect(described_class.send(:valid_session_pgid?, nil)).to be true
        end
      end
    end

    describe "app root discovery" do
      it "anchors on the nearest ancestor that looks like an app root" do
        root = app_root("anchor")
        nested = File.join(root, "app", "assets", "config")
        FileUtils.mkdir_p(nested)

        expect(Dir.chdir(nested) { described_class.send(:current_app_root) }).to eq(root)
      end

      it "anchors on the app root itself when invoked there" do
        root = app_root("anchor-self")

        expect(Dir.chdir(root) { described_class.send(:current_app_root) }).to eq(root)
      end

      it "recognises a directory holding only dev session state" do
        root = File.join(@dev_session_base, "session-only")
        FileUtils.mkdir_p(File.join(root, "tmp", "react_on_rails"))
        File.write(File.join(root, "tmp", "react_on_rails", "dev-session.json"), "{}")
        nested = File.join(root, "lib")
        FileUtils.mkdir_p(nested)

        expect(Dir.chdir(nested) { described_class.send(:current_app_root) }).to eq(root)
      end
    end

    describe "owner liveness re-observation" do
      # `flock` locks attach to the open file description, not the process, so
      # a second descriptor can be denied by our OWN lock - which would report
      # a successful shutdown as "the owner is still running".
      it "does not mistake this process's own lock for a live owner" do
        root = app_root("own-lock")
        write_session(root)
        handle = File.open(session_path(root), File::RDONLY)
        handles << handle
        expect(described_class.send(:lock_dev_session, handle)).to eq(:acquired)

        second_fd_result = File.open(session_path(root), File::RDONLY) do |file|
          file.flock(File::LOCK_EX | File::LOCK_NB)
        end

        aggregate_failures do
          expect(second_fd_result).to be false
          expect(described_class.send(:owner_release_state, { path: session_path(root), handle: })).to eq(:released)
        end
      end

      it "reports a genuinely live owner as not released" do
        root = app_root("live-lock")
        start_owner(root)
        handle = File.open(session_path(root), File::RDONLY)
        handles << handle

        expect(described_class.send(:owner_release_state, { path: session_path(root), handle: })).to eq(:held)
      end

      it "treats a removed session file as released" do
        root = app_root("gone-lock")

        expect(described_class.send(:owner_release_state, { path: session_path(root), handle: nil })).to eq(:released)
      end
    end

    describe "process-group ownership" do
      it "records a pgid only when bin/dev leads its own process group" do
        allow(Process).to receive_messages(getpgrp: 4321, pid: 4321)
        expect(described_class.send(:owned_process_group)).to eq(4321)

        allow(Process).to receive(:pid).and_return(9999)
        expect(described_class.send(:owned_process_group)).to be_nil
      end

      it "never signals its own process group or an impossible pgid" do
        other = Process.getpgrp + 1

        aggregate_failures do
          expect(described_class.send(:signalable_pgid, Process.getpgrp)).to be_nil
          expect(described_class.send(:signalable_pgid, 1)).to be_nil
          expect(described_class.send(:signalable_pgid, 0)).to be_nil
          expect(described_class.send(:signalable_pgid, nil)).to be_nil
          expect(described_class.send(:signalable_pgid, "4321")).to be_nil
          expect(described_class.send(:signalable_pgid, other)).to eq(other)
        end
      end

      it "treats an unobservable process group as still alive" do
        allow(Process).to receive(:kill).with(0, -4321).and_raise(Errno::EPERM)
        expect(described_class.send(:process_group_alive?, 4321)).to be true
      end
    end
  end

  describe ".find_port_pids" do
    it "asks lsof only for LISTEN sockets" do
      # Regression: the previous `lsof -ti :PORT` also matched established
      # client sockets (a browser tab, a curl), and those pids were signalled.
      expect(Open3).to receive(:capture2)
        .with("lsof", "-nP", "-t", "-iTCP:3000", "-sTCP:LISTEN", err: File::NULL)
        .and_return(["1234\n5678", nil])
      allow(Process).to receive(:pid).and_return(9999)

      expect(described_class.find_port_pids(3000)).to eq([1234, 5678])
    end

    it "excludes the current process and impossible pids" do
      allow(Open3).to receive(:capture2).and_return(["1234\n9999\n0\n1", nil])
      allow(Process).to receive(:pid).and_return(9999)

      expect(described_class.find_port_pids(3000)).to eq([1234])
    end

    it "returns empty array when lsof is not found" do
      allow(Open3).to receive(:capture2).and_raise(Errno::ENOENT)

      expect(described_class.find_port_pids(3000)).to eq([])
    end

    it "returns empty array on permission denied" do
      allow(Open3).to receive(:capture2).and_raise(Errno::EACCES)

      expect(described_class.find_port_pids(3000)).to eq([])
    end
  end

  describe ".probe_port_listeners" do
    # Verification must distinguish "lsof ran and found nothing" from "lsof
    # could not run": treating a failed probe as an empty result would silently
    # upgrade a surviving listener to a verified shutdown.
    it "reports a missing lsof as unavailable rather than as an empty result" do
      allow(Open3).to receive(:capture2).and_raise(Errno::ENOENT)

      expect(described_class.send(:probe_port_listeners, 3000)).to eq([[], :unavailable])
    end

    it "reports an lsof exit status above 1 as unavailable" do
      allow(Open3).to receive(:capture2).and_return(["", instance_double(Process::Status, exitstatus: 127)])

      expect(described_class.send(:probe_port_listeners, 3000)).to eq([[], :unavailable])
    end

    it "treats lsof exit 1 with no output as a genuine empty result" do
      allow(Open3).to receive(:capture2).and_return(["", instance_double(Process::Status, exitstatus: 1)])

      expect(described_class.send(:probe_port_listeners, 3000)).to eq([[], :ok])
    end
  end

  describe "shutdown exit status" do
    it "exits non-zero when `bin/dev kill` refuses to signal anything" do
      allow(described_class).to receive(:kill_processes).and_return(:refused)

      expect { described_class.run_from_command_line(["kill"]) }
        .to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
    end

    it "exits non-zero when the shutdown could not be verified" do
      allow(described_class).to receive(:kill_processes).and_return(:unverified)

      expect { described_class.run_from_command_line(["kill"]) }
        .to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
    end

    it "exits zero when the shutdown is verified" do
      allow(described_class).to receive(:kill_processes).and_return(:verified)

      expect { described_class.run_from_command_line(["kill"]) }.not_to raise_error
    end

    # `bin/dev clean` deletes pack outputs. Doing that after an explicit refusal
    # would leave a still-running dev server serving files it just removed.
    it "refuses to delete bundles when the shutdown could not be verified" do
      allow(described_class).to receive(:kill_processes).and_return(:unverified)

      expect(described_class).not_to receive(:remove_clean_targets)

      output = capture_stdout { expect(described_class.clean_generated_assets_and_caches).to be false }
      expect(output).to include("Not cleaning")
    end

    it "cleans normally once the shutdown is verified" do
      allow(described_class).to receive_messages(kill_processes: :verified,
                                                 print_shakapacker_config_status: nil,
                                                 clean_targets: [], remove_clean_targets: true)

      output = capture_stdout { expect(described_class.clean_generated_assets_and_caches).to be true }
      expect(output).to include("Generated bundles and caches cleaned")
    end
  end

  describe ".killable_ports" do
    include_context "with clean port env"

    def killable_ports_for_procfile(contents)
      Dir.mktmpdir("react-on-rails-kill-ports") do |root|
        File.write(File.join(root, "Gemfile"), "# fixture app root\n")
        File.write(File.join(root, "Procfile.dev"), contents)
        return Dir.chdir(root) { described_class.killable_ports }
      end
    end

    let(:active_default_renderer_procfile) do
      <<~PROCFILE
        rails: bundle exec rails server
        node-renderer: RENDERER_PORT=${RENDERER_PORT:-3800} node renderer/node-renderer.js
      PROCFILE
    end

    it "targets base-port-derived ports when REACT_ON_RAILS_BASE_PORT is active" do
      # Without base-port awareness, `bin/dev kill` in a worktree running on
      # 5000/5001/5002 would fall back to 3000/3001 and leave the actual ports
      # untouched.
      ENV["RENDERER_PORT"] = "5002"
      allow(ReactOnRails::Dev::PortSelector)
        .to receive(:base_port_hash)
        .and_return({ rails: 5000, webpack: 5001, renderer: 5002, base_port_mode: true })

      expect(described_class.killable_ports).to eq([5000, 5001, 5002])
    end

    it "skips the base-port-derived renderer port when Pro renderer support is inactive" do
      allow(ReactOnRails::Dev::PortSelector)
        .to receive(:base_port_hash)
        .and_return({ rails: 5000, webpack: 5001, renderer: 5002, base_port_mode: true })
      allow(described_class).to receive(:pro_renderer_active?).and_return(false)

      expect(described_class.killable_ports).to eq([5000, 5001])
    end

    it "includes the base-port-derived renderer port when the Pro gem is loaded without renderer env vars" do
      allow(ReactOnRails::Dev::PortSelector)
        .to receive(:base_port_hash)
        .and_return({ rails: 5000, webpack: 5001, renderer: 5002, base_port_mode: true })
      allow(described_class).to receive(:pro_renderer_active?).and_return(true)

      expect(capture_stdout { expect(described_class.killable_ports).to eq([5000, 5001, 5002]) })
        .to include("Including renderer port 5002")
    end

    it "covers the Shakapacker dev-server port in default mode" do
      # Regression: this list used to be [3000, 3001]. Shakapacker's dev server
      # defaults to 3035 and `Procfile.dev` runs it, so a default-mode kill
      # neither stopped it nor noticed it was still there - and because
      # verification reuses the same list, `bin/dev kill` reported a verified
      # shutdown while the dev server was still serving.
      allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_hash).and_return(nil)
      allow(described_class).to receive(:pro_renderer_active?).and_return(false)

      expect(described_class.killable_ports).to eq([3000, 3035])
    end

    it "prefers explicit PORT / SHAKAPACKER_DEV_SERVER_PORT over the defaults" do
      ENV["PORT"] = "4000"
      ENV["SHAKAPACKER_DEV_SERVER_PORT"] = "4035"
      allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_hash).and_return(nil)
      allow(described_class).to receive(:pro_renderer_active?).and_return(false)

      expect(described_class.killable_ports).to eq([4000, 4035])
    end

    it "falls back to the dev_server port configured in shakapacker.yml" do
      allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_hash).and_return(nil)
      allow(described_class).to receive_messages(pro_renderer_active?: false,
                                                 development_dev_server_config: { "port" => 3210 })

      expect(described_class.killable_ports).to eq([3000, 3210])
    end

    it "ignores an unusable dev_server port in shakapacker.yml" do
      allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_hash).and_return(nil)
      allow(described_class).to receive_messages(pro_renderer_active?: false,
                                                 development_dev_server_config: { "port" => "auto" })

      expect(described_class.killable_ports).to eq([3000, 3035])
    end

    it "does not widen scope to 3800 when the Pro gem is loaded but no renderer env vars are set" do
      allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_hash).and_return(nil)
      allow(described_class).to receive(:pro_renderer_active?).and_return(true)

      expect(killable_ports_for_procfile("rails: bundle exec rails server\n")).to eq([3000, 3035])
    end

    it "targets the generated renderer default when an active Procfile starts it without exported env" do
      allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_hash).and_return(nil)
      allow(described_class).to receive(:pro_renderer_active?).and_return(true)

      expect(killable_ports_for_procfile(active_default_renderer_procfile)).to eq([3000, 3035, 3800])
    end

    it "targets 3800 when a localhost REACT_RENDERER_URL is set without an explicit port" do
      ENV["REACT_RENDERER_URL"] = "http://localhost"
      allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_hash).and_return(nil)
      allow(described_class).to receive(:pro_renderer_active?).and_return(true)

      expect(described_class.killable_ports).to eq([3000, 3035, 3800])
    end

    it "targets the configured renderer port when Pro renderer support is active without a base port" do
      ENV["RENDERER_PORT"] = "3900"
      allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_hash).and_return(nil)
      allow(described_class).to receive(:pro_renderer_active?).and_return(true)

      expect(killable_ports_for_procfile(active_default_renderer_procfile)).to eq([3000, 3035, 3900])
    end

    it "does not target the default renderer port for a remote renderer URL" do
      ENV["REACT_RENDERER_URL"] = "https://renderer.internal:3800"
      allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_hash).and_return(nil)

      expect(killable_ports_for_procfile(active_default_renderer_procfile)).to eq([3000, 3035])
    end

    it "targets the local renderer URL port when RENDERER_PORT is not set" do
      ENV["REACT_RENDERER_URL"] = "http://localhost:3900"
      allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_hash).and_return(nil)

      expect(described_class.killable_ports).to eq([3000, 3035, 3900])
    end

    it "does not treat userinfo digits as an explicit local renderer URL port" do
      ENV["REACT_RENDERER_URL"] = "http://user:3800@localhost"
      allow(ReactOnRails::Dev::PortSelector).to receive(:base_port_hash).and_return(nil)
      allow(described_class).to receive(:pro_renderer_active?).and_return(true)

      expect(described_class.killable_ports).to eq([3000, 3035, 3800])
    end
  end

  describe ".clean_generated_assets_and_caches" do
    around do |example|
      original_renderer_cache_path = ENV.fetch("RENDERER_SERVER_BUNDLE_CACHE_PATH", nil)
      Dir.mktmpdir("react-on-rails-clean") do |tmpdir|
        Dir.mktmpdir("react-on-rails-clean-outside") do |outside_tmpdir|
          @clean_test_outside_root = outside_tmpdir
          Dir.chdir(tmpdir) do
            example.run
          end
        end
      end
    ensure
      @clean_test_outside_root = nil
      if original_renderer_cache_path.nil?
        ENV.delete("RENDERER_SERVER_BUNDLE_CACHE_PATH")
      else
        ENV["RENDERER_SERVER_BUNDLE_CACHE_PATH"] = original_renderer_cache_path
      end
    end

    before do
      allow(Rails).to receive(:root).and_return(Pathname.new(Dir.pwd))
      allow(described_class).to receive(:kill_processes)
    end

    def write_clean_test_shakapacker_config(content)
      FileUtils.mkdir_p("config")
      File.write("config/shakapacker.yml", content)
    end

    def create_clean_test_dirs(*paths)
      paths.each { |path| FileUtils.mkdir_p(path) }
    end

    def clean_test_outside_path(*parts)
      File.join(@clean_test_outside_root, *parts)
    end

    it "removes bundle outputs and cache paths derived from shakapacker.yml" do
      ENV["RENDERER_SERVER_BUNDLE_CACHE_PATH"] = "tmp/custom-renderer-cache"
      write_clean_test_shakapacker_config(<<~YAML)
        default:
          public_root_path: public
          public_output_path: packs
          private_output_path: ssr-generated
          cache_path: tmp/shakapacker

        development:
          public_output_path: webpack/development

        test:
          public_output_path: webpack/test
          cache_path: tmp/shakapacker-test

        production:
          public_output_path: webpack/production

        staging:
          public_output_path: webpack/staging
      YAML
      create_clean_test_dirs(
        "public/packs",
        "public/webpack/development",
        "public/webpack/test",
        "public/webpack/production",
        "public/webpack/staging",
        "ssr-generated",
        "tmp/shakapacker",
        "tmp/shakapacker-test",
        "tmp/cache",
        "node_modules/.cache",
        ".node-renderer-bundles",
        "tmp/custom-renderer-cache",
        "tmp/node-renderer-bundles-test-0"
      )

      output = capture_stdout { described_class.clean_generated_assets_and_caches }

      aggregate_failures do
        expect(described_class).to have_received(:kill_processes)
        expect(output).to include("config/shakapacker.yml")
        expect(output).to include("public/webpack/development")
        expect(output).to include("public/webpack/staging")
        expect(output).to include("tmp/shakapacker-test")
        expect(output).to include("Generated bundles and caches cleaned")
        expect(File).not_to exist("public/packs")
        expect(File).not_to exist("public/webpack/development")
        expect(File).not_to exist("public/webpack/test")
        expect(File).not_to exist("public/webpack/production")
        expect(File).not_to exist("public/webpack/staging")
        expect(File).not_to exist("ssr-generated")
        expect(File).not_to exist("tmp/shakapacker")
        expect(File).not_to exist("tmp/shakapacker-test")
        expect(File).not_to exist("tmp/cache")
        expect(File).not_to exist("node_modules/.cache")
        expect(File).not_to exist(".node-renderer-bundles")
        expect(File).not_to exist("tmp/custom-renderer-cache")
        expect(File).not_to exist("tmp/node-renderer-bundles-test-0")
      end
    end

    it "reports missing shakapacker.yml and still removes common caches" do
      create_clean_test_dirs(
        "tmp/cache",
        "node_modules/.cache",
        ".node-renderer-bundles"
      )

      output = capture_stdout { described_class.clean_generated_assets_and_caches }

      aggregate_failures do
        expect(output).to include("Shakapacker config not found: config/shakapacker.yml")
        expect(output).to include("Skipping configured Shakapacker output/cache paths")
        expect(output).not_to include("Reading Shakapacker config")
        expect(File).not_to exist("tmp/cache")
        expect(File).not_to exist("node_modules/.cache")
        expect(File).not_to exist(".node-renderer-bundles")
      end
    end

    it "reports invalid shakapacker.yml and still removes common caches" do
      write_clean_test_shakapacker_config("<% if %>")
      create_clean_test_dirs(
        "tmp/cache",
        "node_modules/.cache",
        ".node-renderer-bundles"
      )

      output = capture_stdout { described_class.clean_generated_assets_and_caches }

      aggregate_failures do
        expect(output).to include("Could not parse Shakapacker config: config/shakapacker.yml")
        expect(output).to include("Skipping configured Shakapacker output/cache paths")
        expect(output).not_to include("Reading Shakapacker config")
        expect(File).not_to exist("tmp/cache")
        expect(File).not_to exist("node_modules/.cache")
        expect(File).not_to exist(".node-renderer-bundles")
      end
    end

    it "removes broken symlink cleanup targets when the link target stays inside the app root" do
      write_clean_test_shakapacker_config(<<~YAML)
        default:
          public_root_path: public
          public_output_path: broken-packs
      YAML
      FileUtils.mkdir_p("public")
      File.symlink(File.expand_path("tmp/deleted-packs", Dir.pwd), "public/broken-packs")

      output = capture_stdout { described_class.clean_generated_assets_and_caches }

      aggregate_failures do
        expect(output).to include("Removed public/broken-packs")
        expect(File).not_to be_symlink("public/broken-packs")
      end
    end

    it "removes broken symlink cleanup targets when the app root path is a symlink" do
      Dir.mktmpdir("react-on-rails-real-root") do |real_root|
        symlink_root = clean_test_outside_path("symlink-root")
        File.symlink(real_root, symlink_root)

        Dir.chdir(symlink_root) do
          allow(Rails).to receive(:root).and_return(Pathname.new(symlink_root))
          write_clean_test_shakapacker_config(<<~YAML)
            default:
              public_root_path: public
              public_output_path: broken-packs
          YAML
          FileUtils.mkdir_p("public")
          File.symlink("../tmp/deleted-packs", "public/broken-packs")

          output = capture_stdout { described_class.clean_generated_assets_and_caches }

          aggregate_failures do
            expect(output).to include("Removed public/broken-packs")
            expect(File).not_to be_symlink("public/broken-packs")
          end
        end
      end
    end

    it "skips cleanup targets when realpath is blocked by permissions" do
      write_clean_test_shakapacker_config(<<~YAML)
        default:
          public_root_path: public
          public_output_path: restricted-packs
      YAML
      create_clean_test_dirs("public/restricted-packs")
      restricted_path = File.expand_path("public/restricted-packs", Dir.pwd)
      allow(File).to receive(:realpath).and_call_original
      allow(File).to receive(:realpath).with(restricted_path).and_raise(Errno::EACCES)

      output = capture_stdout { described_class.clean_generated_assets_and_caches }

      aggregate_failures do
        expect(output).to include("Skipping unsafe cleanup path: public/restricted-packs")
        expect(output).to include("Cleanup completed with warnings")
        expect(File).to exist("public/restricted-packs")
      end
    end

    it "skips cleanup targets when realpath is blocked by operation permissions" do
      write_clean_test_shakapacker_config(<<~YAML)
        default:
          public_root_path: public
          public_output_path: restricted-packs
      YAML
      create_clean_test_dirs("public/restricted-packs")
      restricted_path = File.expand_path("public/restricted-packs", Dir.pwd)
      allow(File).to receive(:realpath).and_call_original
      allow(File).to receive(:realpath).with(restricted_path).and_raise(Errno::EPERM)

      output = capture_stdout { described_class.clean_generated_assets_and_caches }

      aggregate_failures do
        expect(output).to include("Skipping unsafe cleanup path: public/restricted-packs")
        expect(output).to include("Cleanup completed with warnings")
        expect(File).to exist("public/restricted-packs")
      end
    end

    it "skips broken symlink cleanup targets when readlink is blocked by operation permissions" do
      write_clean_test_shakapacker_config(<<~YAML)
        default:
          public_root_path: public
          public_output_path: blocked-link
      YAML
      FileUtils.mkdir_p("public")
      File.symlink("../tmp/deleted-packs", "public/blocked-link")
      blocked_path = File.expand_path("public/blocked-link", Dir.pwd)
      allow(File).to receive(:readlink).and_call_original
      allow(File).to receive(:readlink).with(blocked_path).and_raise(Errno::EPERM)

      output = capture_stdout { described_class.clean_generated_assets_and_caches }

      aggregate_failures do
        expect(output).to include("Skipping unsafe cleanup path: public/blocked-link")
        expect(output).to include("Cleanup completed with warnings")
        expect(File).to be_symlink("public/blocked-link")
      end
    end

    it "warns when a cleanup target remains after removal" do
      write_clean_test_shakapacker_config(<<~YAML)
        default:
          public_root_path: public
          public_output_path: partial-packs
      YAML
      create_clean_test_dirs("public/partial-packs")
      partial_path = File.expand_path("public/partial-packs", Dir.pwd)
      allow(FileUtils).to receive(:rm_rf).and_call_original
      allow(FileUtils).to receive(:rm_rf).with(partial_path)

      output = capture_stdout { described_class.clean_generated_assets_and_caches }

      aggregate_failures do
        expect(output).to include("Partially removed public/partial-packs")
        expect(output).to include("Cleanup completed with warnings")
        expect(output).not_to include("Generated bundles and caches cleaned")
        expect(File).to exist("public/partial-packs")
      end
    end

    it "skips shakapacker.yml paths that resolve outside the app root or to broad root directories" do
      outside_packs = clean_test_outside_path("outside-packs")
      outside_cache = clean_test_outside_path("outside-cache")
      outside_webpack = clean_test_outside_path("outside-webpack")
      outside_renderer_cache = clean_test_outside_path("outside-renderer-cache")
      ENV["RENDERER_SERVER_BUNDLE_CACHE_PATH"] = outside_renderer_cache
      FileUtils.mkdir_p(outside_packs)
      FileUtils.mkdir_p(File.join(outside_webpack, "development"))
      FileUtils.mkdir_p(outside_renderer_cache)
      FileUtils.mkdir_p("public")
      File.write(File.join(outside_packs, "keep.txt"), "keep")
      File.write(File.join(outside_webpack, "development", "keep.txt"), "keep")
      File.write(File.join(outside_renderer_cache, "keep.txt"), "keep")
      File.symlink(outside_webpack, "public/webpack")
      write_clean_test_shakapacker_config(<<~YAML)
        default:
          public_root_path: #{@clean_test_outside_root}
          public_output_path: outside-packs
          cache_path: #{outside_cache}

        test:
          public_root_path: public
          public_output_path: .
          cache_path: tmp

        development:
          public_root_path: public
          public_output_path: webpack/development
      YAML

      output = capture_stdout { described_class.clean_generated_assets_and_caches }

      aggregate_failures do
        expect(File).to exist(File.join(outside_packs, "keep.txt"))
        expect(File).to exist(File.join(outside_webpack, "development", "keep.txt"))
        expect(File).to exist(File.join(outside_renderer_cache, "keep.txt"))
        expect(File).to exist("public")
        expect(output).to include("Skipping unsafe cleanup path")
        expect(output).to include("Cleanup completed with warnings")
      end
    end
  end

  describe ".kill_port_processes" do
    it "signals only listeners whose working directory is inside this app root" do
      allow(described_class).to receive(:probe_port_listeners).with(3000).and_return([[1234], :ok])
      allow(described_class).to receive(:probe_port_listeners).with(3001).and_return([[5678], :ok])
      allow(described_class).to receive(:working_directory_for_pid).with(1234).and_return(File.realpath(Dir.pwd))
      allow(described_class).to receive(:working_directory_for_pid).with(5678).and_return("/somewhere/else")
      allow(described_class).to receive(:process_alive?).and_return(false)

      expect(Process).to receive(:kill).with("TERM", 1234)
      expect(Process).not_to receive(:kill).with("TERM", 5678)

      output = capture_stdout { expect(described_class.kill_port_processes([3000, 3001])).to be true }
      expect(output).to include("Leaving port 3001 alone")
    end

    it "returns false when no processes found on ports" do
      allow(described_class).to receive(:probe_port_listeners).and_return([[], :ok])

      expect(described_class.kill_port_processes([3000, 3001])).to be false
    end

    it "never signals a listener it cannot attribute to this app root" do
      allow(described_class).to receive(:probe_port_listeners).with(3000).and_return([[1234], :ok])
      allow(described_class).to receive(:working_directory_for_pid).with(1234).and_return("/somewhere/else")

      expect(Process).not_to receive(:kill)

      output = capture_stdout { expect(described_class.kill_port_processes([3000])).to be false }
      expect(output).to include("not attributable to this app directory")
    end

    it "reports a listener whose owner could not be determined separately from a foreign one" do
      allow(described_class).to receive(:probe_port_listeners).with(3000).and_return([[1234], :ok])
      allow(described_class).to receive(:working_directory_for_pid).with(1234).and_return(nil)
      # Signalable, so not somebody else's - just unreadable. Signal 0 is a
      # permission probe, not a signal, so only real signals are forbidden here.
      allow(Process).to receive(:kill).and_call_original
      allow(Process).to receive(:kill).with(0, 1234).and_return(1)

      expect(Process).not_to receive(:kill).with("TERM", anything)
      expect(Process).not_to receive(:kill).with("KILL", anything)

      output = capture_stdout { expect(described_class.kill_port_processes([3000])).to be false }
      aggregate_failures do
        expect(output).to include("Could not determine who owns port 3000")
        expect(output).not_to include("not attributable to this app directory")
      end
    end

    it "reports an unavailable probe rather than silently finding nothing" do
      allow(described_class).to receive(:probe_port_listeners).with(3000).and_return([[], :unavailable])

      output = capture_stdout { expect(described_class.kill_port_processes([3000])).to be false }
      expect(output).to include("Could not check port 3000 for listeners (lsof unavailable)")
    end
  end

  describe ".classify_port_listeners" do
    # The whole point of the four-bucket scan: "somebody else's" and "could not
    # tell" must never share a bucket.
    it "keeps foreign and unattributable listeners in separate buckets" do
      allow(described_class).to receive(:probe_port_listeners).with(3000).and_return([[11, 22, 33], :ok])
      allow(described_class).to receive(:working_directory_for_pid).with(11).and_return(File.realpath(Dir.pwd))
      allow(described_class).to receive(:working_directory_for_pid).with(22).and_return("/somewhere/else")
      allow(described_class).to receive(:working_directory_for_pid).with(33).and_return(nil)
      # Signalable, so pid 33 is genuinely unattributable rather than foreign.
      allow(Process).to receive(:kill).and_call_original
      allow(Process).to receive(:kill).with(0, 33).and_return(1)

      scan = described_class.send(:classify_port_listeners, [3000])

      aggregate_failures do
        expect(scan[:owned]).to eq({ 3000 => [11] })
        expect(scan[:foreign]).to eq({ 3000 => [22] })
        expect(scan[:unattributable]).to eq({ 3000 => [33] })
        expect(scan[:unavailable]).to eq([])
      end
    end

    it "records a failed listener probe as an unavailable port" do
      allow(described_class).to receive(:probe_port_listeners).with(3000).and_return([[], :unavailable])

      scan = described_class.send(:classify_port_listeners, [3000])

      aggregate_failures do
        expect(scan[:unavailable]).to eq([3000])
        expect(scan[:owned]).to be_empty
        expect(scan[:foreign]).to be_empty
        expect(scan[:unattributable]).to be_empty
      end
    end
  end

  describe ".terminate_processes" do
    it "successfully kills processes" do
      pids = [1234, 5678]
      expect(Process).to receive(:kill).with("TERM", 1234)
      expect(Process).to receive(:kill).with("TERM", 5678)

      described_class.terminate_processes(pids)
    end

    it "handles ESRCH (process not found) silently" do
      pids = [1234]
      allow(Process).to receive(:kill).with("TERM", 1234).and_raise(Errno::ESRCH)

      # Should not raise an error and should not output anything
      expect { described_class.terminate_processes(pids) }.not_to raise_error
    end

    it "handles EPERM (permission denied) with warning" do
      pids = [1234]
      allow(Process).to receive(:kill).with("TERM", 1234).and_raise(Errno::EPERM)

      # Should not raise an error but should output a warning
      expect { described_class.terminate_processes(pids) }.to output(/permission denied/).to_stdout_from_any_process
    end

    it "handles mixed success and ESRCH" do
      pids = [1234, 5678]
      expect(Process).to receive(:kill).with("TERM", 1234)
      allow(Process).to receive(:kill).with("TERM", 5678).and_raise(Errno::ESRCH)

      expect { described_class.terminate_processes(pids) }.not_to raise_error
    end

    it "handles mixed success and EPERM" do
      pids = [1234, 5678]
      expect(Process).to receive(:kill).with("TERM", 1234)
      allow(Process).to receive(:kill).with("TERM", 5678).and_raise(Errno::EPERM)

      expect do
        described_class.terminate_processes(pids)
      end.to output(/5678.*permission denied/).to_stdout_from_any_process
    end

    it "handles ArgumentError (invalid signal)" do
      pids = [1234]
      allow(Process).to receive(:kill).with("TERM", 1234).and_raise(ArgumentError)

      # Should not raise an error
      expect { described_class.terminate_processes(pids) }.not_to raise_error
    end

    it "handles RangeError (invalid PID)" do
      pids = [999_999_999_999]
      allow(Process).to receive(:kill).with("TERM", 999_999_999_999).and_raise(RangeError)

      # Should not raise an error
      expect { described_class.terminate_processes(pids) }.not_to raise_error
    end
  end

  describe ".procfile_port" do
    around do |example|
      old_port = ENV.fetch("PORT", nil)
      ENV.delete("PORT")
      example.run
    ensure
      ENV["PORT"] = old_port
    end

    it "returns 3000 for Procfile.dev when PORT is unset" do
      expect(described_class.send(:procfile_port, "Procfile.dev")).to eq(3000)
    end

    it "returns 3001 for Procfile.dev-prod-assets when PORT is unset" do
      expect(described_class.send(:procfile_port, "Procfile.dev-prod-assets")).to eq(3001)
    end

    it "returns the auto-detected port for Procfile.dev when PORT is set" do
      ENV["PORT"] = "3001"
      expect(described_class.send(:procfile_port, "Procfile.dev")).to eq(3001)
    end

    it "returns the PORT value for Procfile.dev-prod-assets when PORT is set" do
      ENV["PORT"] = "4000"
      expect(described_class.send(:procfile_port, "Procfile.dev-prod-assets")).to eq(4000)
    end
  end

  describe ".show_help" do
    it "displays help information" do
      output = capture_stdout { described_class.show_help }

      expect(output).to match(%r{Usage: bin/dev \[command\]})
    end

    it "preserves webpack-specific mode descriptions for webpack apps" do
      allow(described_class).to receive(:configured_assets_bundler).and_return("webpack")

      output = capture_stdout { described_class.show_help }

      aggregate_failures do
        expect(output).to match(/HMR development with webpack-dev-server/)
        expect(output).to match(/Webpack dev server for fast recompilation/)
        expect(output).to match(/Webpack watch mode for auto-recompilation/)
      end
    end

    it "uses neutral/rspack mode descriptions for rspack live-reload apps" do
      allow(described_class).to receive_messages(
        configured_assets_bundler: "rspack",
        default_dev_server_mode: :live_reload,
        development_dev_server_config: { "hmr" => false, "live_reload" => true }
      )

      output = capture_stdout { described_class.show_help }

      aggregate_failures do
        expect(output).to match(/Live reload development with Rspack dev server/)
        expect(output).to match(/Full-page live reload enabled/)
        expect(output).to match(/Rspack dev server for fast recompilation/)
        expect(output).to match(%r{@rspack/plugin-react-refresh / ReactRefreshRspackPlugin})
        expect(output).to match(/Rspack watch mode for auto-recompilation/)
        expect(output).to match(/React Refresh requires HMR; current default mode is not HMR/)
        expect(output).to match(/HMR is disabled in your Shakapacker config/)
        expect(output).not_to match(/webpack-dev-server/)
        expect(output).not_to match(/Hot Module Replacement \(HMR\) enabled/)
        expect(output).not_to match(/Ensure you're running HMR mode/)
        expect(output).not_to match(/React Refresh only works in HMR mode/)
        expect(output).not_to match(/Webpack watch mode/)
        expect(output).not_to match(/Webpack compilation failed/)
      end
    end

    it "omits the bundler config-hint bullet on the webpack non-HMR path" do
      # Symmetric to the rspack live-reload case above: rspack_react_refresh_config_hint
      # returns "" for webpack, so the non-HMR troubleshooting block must not emit a
      # config/webpack/development.js bullet (that hint only belongs on the HMR path).
      allow(described_class).to receive_messages(
        configured_assets_bundler: "webpack",
        default_dev_server_mode: :live_reload,
        development_dev_server_config: { "hmr" => false, "live_reload" => true }
      )

      output = capture_stdout { described_class.show_help }

      aggregate_failures do
        expect(output).to match(/React Refresh requires HMR; current default mode is not HMR/)
        expect(output).not_to match(%r{config/webpack/development.js})
        expect(output).not_to match(/ReactRefreshWebpackPlugin/)
      end
    end

    it "uses generic React Refresh guidance for future bundlers" do
      allow(described_class).to receive_messages(
        configured_assets_bundler: "future",
        development_dev_server_config: { "hmr" => true }
      )

      output = capture_stdout { described_class.show_help }

      aggregate_failures do
        expect(output).to match(/Check your bundler's React Refresh plugin documentation/)
        expect(output).not_to match(%r{config/rspack/development.js})
      end
    end

    it "treats live_reload true without hmr as live reload" do
      allow(described_class).to receive_messages(
        configured_assets_bundler: "rspack",
        default_dev_server_mode: :live_reload,
        development_dev_server_config: { "live_reload" => true }
      )

      output = capture_stdout { described_class.show_help }

      expect(output).to match(/Live reload development with Rspack dev server/)
      expect(output).not_to match(/HMR development with Rspack dev server/)
    end

    it "documents test asset workflows" do
      output = capture_stdout { described_class.show_help }

      aggregate_failures do
        expect(output).to match(/TEST ASSET WORKFLOWS/)
        expect(output).to match(%r{bin/dev test-watch})
        expect(output).to match(%r{bin/dev static})
      end
    end

    it "documents the clean command" do
      output = capture_stdout { described_class.show_help }

      expect(output).to match(%r{clean\s+Stop dev processes, then remove generated bundles/caches})
    end

    it "links to the published documentation for dev server and testing guidance" do
      output = capture_stdout { described_class.show_help }

      aggregate_failures do
        expect(output).to match(%r{https://reactonrails.com/docs/building-features/dev-server-and-testing/})
        expect(output).to match(%r{https://reactonrails.com/docs/building-features/testing-configuration/})
        expect(output).to match(%r{https://reactonrails.com/docs/})
      end
    end

    context "when Shakapacker config uses live reload instead of HMR" do
      include_context "with clean port env"

      around do |example|
        Dir.mktmpdir do |tmpdir|
          Dir.chdir(tmpdir) { example.run }
        end
      end

      before do
        FileUtils.mkdir_p("config")
        File.write("config/shakapacker.yml", <<~YAML)
          development:
            dev_server:
              hmr: false
              live_reload: true
        YAML
      end

      it "labels the default command and mode details as live reload" do
        expected_output = satisfy do |output|
          output.match?(/\(none\)\s+Start development server with live reload \(default\)/) &&
            !output.match?(/HMR Development mode \(default\)|Hot Module Replacement \(HMR\) enabled/) &&
            !output.match?(%r{\(none\) / hmr\s+Start development server with live reload \(default\)}) &&
            !output.include?("ReactRefreshWebpackPlugin") &&
            output.include?("React Refresh requires HMR; current default mode is not HMR.")
        end

        expect { described_class.show_help }.to output(expected_output).to_stdout_from_any_process
      end

      it "detects the default dev-server mode once per help render" do
        expect(ReactOnRails::Dev::ServerMode)
          .to receive(:detect).once.with(File.expand_path("config/shakapacker.yml", Dir.pwd)).and_return(:live_reload)

        expect { described_class.show_help }
          .to output(/Live reload development mode \(default\)/).to_stdout_from_any_process
      end

      it "passes the resolved Shakapacker config path into ServerMode" do
        allow(described_class)
          .to receive(:shakapacker_config_path).and_return("/tmp/app/config/custom-shakapacker.yml")
        expect(ReactOnRails::Dev::ServerMode)
          .to receive(:detect).with("/tmp/app/config/custom-shakapacker.yml").and_return(:live_reload)

        expect { described_class.show_help }
          .to output(/Live reload development mode \(default\)/).to_stdout_from_any_process
      end
    end

    context "when Shakapacker config enables HMR explicitly" do
      include_context "with clean port env"

      around do |example|
        Dir.mktmpdir do |tmpdir|
          Dir.chdir(tmpdir) { example.run }
        end
      end

      before do
        FileUtils.mkdir_p("config")
        File.write("config/shakapacker.yml", <<~YAML)
          development:
            dev_server:
              hmr: true
        YAML
      end

      # Triangulates the config-driven :hmr path (detect_from_config returns :hmr) against the
      # baseline specs that exercise the :hmr fallback when no config file is present.
      it "labels the default command and mode details as HMR" do
        expected_output = satisfy do |output|
          output.match?(%r{\(none\) / hmr\s+Start development server with HMR \(default\)}) &&
            output.include?("HMR Development mode (default)") &&
            output.include?("Hot Module Replacement (HMR) enabled") &&
            output.include?("ReactRefreshWebpackPlugin") &&
            !output.include?("React Refresh requires HMR; current default mode is not HMR.")
        end

        expect { described_class.show_help }.to output(expected_output).to_stdout_from_any_process
      end
    end

    context "when Shakapacker config disables both HMR and live reload" do
      include_context "with clean port env"

      around do |example|
        Dir.mktmpdir do |tmpdir|
          Dir.chdir(tmpdir) { example.run }
        end
      end

      before do
        FileUtils.mkdir_p("config")
        File.write("config/shakapacker.yml", <<~YAML)
          development:
            dev_server:
              live_reload: false
        YAML
      end

      it "labels the default command and mode details as the development server" do
        expected_output = satisfy do |output|
          output.match?(/\(none\)\s+Start development server \(default\)/) &&
            output.include?("Development server mode (default)") &&
            !output.match?(/HMR Development mode \(default\)|Hot Module Replacement \(HMR\) enabled/) &&
            !output.include?("ReactRefreshWebpackPlugin") &&
            output.include?("React Refresh requires HMR; current default mode is not HMR.")
        end

        expect { described_class.show_help }.to output(expected_output).to_stdout_from_any_process
      end
    end

    context "when base-port mode is active" do
      include_context "with clean port env"

      before do
        ENV["REACT_ON_RAILS_BASE_PORT"] = "5000"
      end

      it "advertises the base-derived Rails port for HMR mode" do
        expect { described_class.show_help }
          .to output(%r{HMR Development.*Access at.*http://localhost:5000/<route>}m).to_stdout_from_any_process
      end

      it "advertises the base-derived Rails port for production-assets mode" do
        expect { described_class.show_help }
          .to output(%r{Production-assets.*Access at.*http://localhost:5000/<route>}m).to_stdout_from_any_process
      end
    end

    context "when base-port mode is not active" do
      include_context "with clean port env"

      it "advertises 3001 for production-assets mode" do
        expect { described_class.show_help }
          .to output(%r{Production-assets.*Access at.*http://localhost:3001/<route>}m).to_stdout_from_any_process
      end
    end
  end

  describe ".shakapacker_config_base_dir" do
    it "uses Rails.root when Rails is loaded" do
      rails_root = Pathname.new("/tmp/rails-root")
      allow(Rails).to receive(:root).and_return(rails_root)

      expect(described_class.send(:shakapacker_config_base_dir)).to eq(rails_root.to_s)
    end

    it "falls back to the current working directory when Rails is not loaded" do
      Dir.mktmpdir("react-on-rails-cwd") do |cwd|
        Dir.chdir(cwd) do
          hide_const("Rails")

          expect(described_class.send(:shakapacker_config_base_dir)).to eq(Dir.pwd)
        end
      end
    end
  end

  describe ".shakapacker_config_path" do
    let(:rails_root) { Pathname.new(Dir.mktmpdir("react-on-rails-root")) }

    around do |example|
      original_config_path = ENV.fetch("SHAKAPACKER_CONFIG", nil)
      original_cwd = Dir.pwd
      ENV.delete("SHAKAPACKER_CONFIG")
      example.run
    ensure
      ENV["SHAKAPACKER_CONFIG"] = original_config_path
      Dir.chdir(original_cwd)
      FileUtils.remove_entry(rails_root) if rails_root.exist?
    end

    before do
      allow(Rails).to receive(:root).and_return(rails_root)
    end

    it "defaults to config/shakapacker.yml under Rails.root" do
      expect(described_class.send(:shakapacker_config_path)).to eq(
        rails_root.join("config", "shakapacker.yml").to_s
      )
    end

    it "resolves a relative SHAKAPACKER_CONFIG path against Rails.root" do
      ENV["SHAKAPACKER_CONFIG"] = "config/custom-shakapacker.yml"

      Dir.mktmpdir("react-on-rails-cwd") do |unrelated_cwd|
        Dir.chdir(unrelated_cwd) do
          expect(described_class.send(:shakapacker_config_path)).to eq(
            rails_root.join("config", "custom-shakapacker.yml").to_s
          )
        end
      end
    end

    it "preserves an absolute SHAKAPACKER_CONFIG path" do
      config_path = "/tmp/custom-shakapacker.yml"
      ENV["SHAKAPACKER_CONFIG"] = config_path

      expect(described_class.send(:shakapacker_config_path)).to eq(config_path)
    end

    it "uses the current working directory for relative config when Rails is not loaded" do
      hide_const("Rails")
      ENV["SHAKAPACKER_CONFIG"] = "config/custom-shakapacker.yml"

      Dir.mktmpdir("react-on-rails-cwd") do |cwd|
        Dir.chdir(cwd) do
          expect(described_class.send(:shakapacker_config_path)).to eq(
            File.expand_path("config/custom-shakapacker.yml", Dir.pwd)
          )
        end
      end
    end
  end

  describe ".parsed_shakapacker_config" do
    it "returns nil for ERB syntax errors" do
      allow(described_class).to receive(:shakapacker_config_path).and_return("config/shakapacker.yml")
      allow(File).to receive(:exist?).with("config/shakapacker.yml").and_return(true)
      allow(File).to receive(:read).with("config/shakapacker.yml").and_return("<% raise SyntaxError, 'bad erb' %>")

      expect(described_class.send(:parsed_shakapacker_config)).to be_nil
    end
  end

  describe ".development_dev_server_config" do
    it "uses the development dev_server hash as a whole when development overrides it" do
      allow(described_class).to receive(:parsed_shakapacker_config).and_return(
        "default" => { "dev_server" => { "hmr" => true, "host" => "0.0.0.0" } },
        "development" => { "dev_server" => { "port" => 3035 } }
      )

      aggregate_failures do
        expect(described_class.send(:development_dev_server_config)).to eq("port" => 3035)
        expect(described_class.send(:development_hmr_enabled?)).to be(true)
      end
    end

    it "normalizes selected dev_server keys to strings" do
      allow(described_class).to receive(:parsed_shakapacker_config).and_return(
        "default" => { dev_server: { hmr: true } },
        "development" => { "dev_server" => { "hmr" => false } }
      )

      aggregate_failures do
        expect(described_class.send(:development_dev_server_config)).to include("hmr" => false)
        expect(described_class.send(:development_dev_server_config)).not_to have_key(:hmr)
        expect(described_class.send(:development_hmr_enabled?)).to be(false)
      end
    end

    it "treats hmr only mode as HMR" do
      allow(described_class).to receive(:parsed_shakapacker_config).and_return(
        "development" => { "dev_server" => { "hmr" => "only" } }
      )

      expect(described_class.send(:development_hmr_enabled?)).to be(true)
    end
  end

  describe ".run_test_watch" do
    before do
      allow(described_class).to receive(:puts)
    end

    it "uses full mode in auto mode when no watcher is running" do
      allow(described_class).to receive(:find_process_pids).and_return([])

      expect(described_class).to receive(:exec).with({ "RAILS_ENV" => "test" }, "bin/shakapacker", "--watch")

      described_class.send(:run_test_watch, test_watch_mode: "auto")
    end

    it "uses client-only mode in auto mode when watcher is already running" do
      allow(described_class).to receive(:find_process_pids)
        .with("SERVER_BUNDLE_ONLY=true bin/shakapacker --watch")
        .and_return([12_345])
      allow(described_class).to receive(:find_process_pids)
        .with("SERVER_BUNDLE_ONLY=yes bin/shakapacker --watch")
        .and_return([])
      allow(described_class).to receive(:shared_private_output_paths?).and_return(true)

      expect(described_class).to receive(:exec).with(
        { "RAILS_ENV" => "test", "CLIENT_BUNDLE_ONLY" => "true" },
        "bin/shakapacker",
        "--watch"
      )

      described_class.send(:run_test_watch, test_watch_mode: "auto")
    end

    it "uses client-only mode in auto mode when legacy =yes watcher is running" do
      allow(described_class).to receive(:find_process_pids)
        .with("SERVER_BUNDLE_ONLY=true bin/shakapacker --watch")
        .and_return([])
      allow(described_class).to receive(:find_process_pids)
        .with("SERVER_BUNDLE_ONLY=yes bin/shakapacker --watch")
        .and_return([12_345])
      allow(described_class).to receive(:shared_private_output_paths?).and_return(true)

      expect(described_class).to receive(:exec).with(
        { "RAILS_ENV" => "test", "CLIENT_BUNDLE_ONLY" => "true" },
        "bin/shakapacker",
        "--watch"
      )

      described_class.send(:run_test_watch, test_watch_mode: "auto")
    end

    it "uses full mode when only a server-bundle watcher is running but private paths differ" do
      allow(described_class).to receive(:find_process_pids)
        .with("SERVER_BUNDLE_ONLY=true bin/shakapacker --watch")
        .and_return([12_345])
      allow(described_class).to receive(:find_process_pids)
        .with("SERVER_BUNDLE_ONLY=yes bin/shakapacker --watch")
        .and_return([])
      allow(described_class).to receive(:shared_private_output_paths?).and_return(false)

      expect(described_class).to receive(:exec).with({ "RAILS_ENV" => "test" }, "bin/shakapacker", "--watch")

      described_class.send(:run_test_watch, test_watch_mode: "auto")
    end

    it "uses client-only mode when full watcher is running and private paths are shared" do
      allow(described_class).to receive(:find_process_pids)
        .with("SERVER_BUNDLE_ONLY=true bin/shakapacker --watch")
        .and_return([])
      allow(described_class).to receive(:find_process_pids)
        .with("SERVER_BUNDLE_ONLY=yes bin/shakapacker --watch")
        .and_return([])
      allow(described_class).to receive(:find_process_pids)
        .with("bin/shakapacker-dev-server")
        .and_return([])
      allow(described_class).to receive(:find_process_pids)
        .with("bin/shakapacker --watch")
        .and_return([12_345])
      allow(described_class).to receive(:shared_private_output_paths?).and_return(true)

      expect(described_class).to receive(:exec).with(
        { "RAILS_ENV" => "test", "CLIENT_BUNDLE_ONLY" => "true" },
        "bin/shakapacker",
        "--watch"
      )

      described_class.send(:run_test_watch, test_watch_mode: "auto")
    end

    it "uses full mode when full watcher is running but sharing is unclear" do
      allow(described_class).to receive(:find_process_pids)
        .with("SERVER_BUNDLE_ONLY=true bin/shakapacker --watch")
        .and_return([])
      allow(described_class).to receive(:find_process_pids)
        .with("SERVER_BUNDLE_ONLY=yes bin/shakapacker --watch")
        .and_return([])
      allow(described_class).to receive(:find_process_pids)
        .with("bin/shakapacker-dev-server")
        .and_return([])
      allow(described_class).to receive(:find_process_pids)
        .with("bin/shakapacker --watch")
        .and_return([12_345])
      allow(described_class).to receive(:shared_private_output_paths?).and_return(false)

      expect(described_class).to receive(:exec).with({ "RAILS_ENV" => "test" }, "bin/shakapacker", "--watch")

      described_class.send(:run_test_watch, test_watch_mode: "auto")
    end

    it "uses client-only mode when a dev-server/watcher pair is running" do
      allow(described_class).to receive(:find_process_pids)
        .with("SERVER_BUNDLE_ONLY=true bin/shakapacker --watch")
        .and_return([])
      allow(described_class).to receive(:find_process_pids)
        .with("SERVER_BUNDLE_ONLY=yes bin/shakapacker --watch")
        .and_return([])
      allow(described_class).to receive(:find_process_pids)
        .with("bin/shakapacker-dev-server")
        .and_return([54_321])
      allow(described_class).to receive(:find_process_pids)
        .with("bin/shakapacker --watch")
        .and_return([12_345])
      allow(described_class).to receive(:shared_private_output_paths?).and_return(true)

      expect(described_class).to receive(:exec).with(
        { "RAILS_ENV" => "test", "CLIENT_BUNDLE_ONLY" => "true" },
        "bin/shakapacker",
        "--watch"
      )

      described_class.send(:run_test_watch, test_watch_mode: "auto")
    end

    it "accepts explicit full mode" do
      allow(described_class).to receive(:find_process_pids).and_return([12_345])

      expect(described_class).to receive(:exec).with({ "RAILS_ENV" => "test" }, "bin/shakapacker", "--watch")

      described_class.send(:run_test_watch, test_watch_mode: "full")
    end
  end

  describe ".extract_command_from_args" do
    it "treats --test-watch-mode value as a flag value, not a command" do
      command = described_class.send(:extract_command_from_args, ["--test-watch-mode", "client-only", "test-watch"])
      expect(command).to eq("test-watch")
    end
  end

  describe ".run_from_command_line with precompile hook" do
    before do
      mock_system_calls
      # Clear environment variable before each test
      ENV.delete("SHAKAPACKER_SKIP_PRECOMPILE_HOOK")
    end

    after do
      # Clean up environment variable after each test to ensure test isolation
      # This ensures cleanup even if tests fail
      ENV.delete("SHAKAPACKER_SKIP_PRECOMPILE_HOOK")
    end

    context "when precompile hook is configured" do
      before do
        # Default to a version that supports the skip flag (no warning)
        allow(ReactOnRails::PackerUtils).to receive_messages(
          shakapacker_precompile_hook_value: "bundle exec rake react_on_rails:locale", shakapacker_version: "9.4.0"
        )
        allow(ReactOnRails::PackerUtils).to receive(:shakapacker_version_requirement_met?)
          .with("9.0.0").and_return(true)
        allow(ReactOnRails::PackerUtils).to receive(:shakapacker_version_requirement_met?)
          .with("9.4.0").and_return(true)
      end

      it "runs the hook and sets environment variable for development mode" do
        status_double = instance_double(Process::Status, success?: true)
        expect(Open3).to receive(:capture3)
          .with("bundle", "exec", "rake", "react_on_rails:locale")
          .and_return(["", "", status_double])

        described_class.run_from_command_line([])

        expect(ENV.fetch("SHAKAPACKER_SKIP_PRECOMPILE_HOOK", nil)).to eq("true")
      end

      it "runs the hook and sets environment variable for static mode" do
        status_double = instance_double(Process::Status, success?: true)
        expect(Open3).to receive(:capture3)
          .with("bundle", "exec", "rake", "react_on_rails:locale")
          .and_return(["", "", status_double])

        described_class.run_from_command_line(["static"])

        expect(ENV.fetch("SHAKAPACKER_SKIP_PRECOMPILE_HOOK", nil)).to eq("true")
      end

      it "runs the hook and sets environment variable for prod mode" do
        env = { "NODE_ENV" => "production" }
        argv = ["bundle", "exec", "rails", "assets:precompile"]
        assets_status_double = instance_double(Process::Status, success?: true)
        hook_status_double = instance_double(Process::Status, success?: true)

        # Expect both Open3.capture3 calls: one for the hook, one for assets:precompile
        expect(Open3).to receive(:capture3)
          .with("bundle", "exec", "rake", "react_on_rails:locale")
          .and_return(["", "", hook_status_double])
        expect(Open3).to receive(:capture3)
          .with(env, *argv)
          .and_return(["output", "", assets_status_double])

        described_class.run_from_command_line(["prod"])

        expect(ENV.fetch("SHAKAPACKER_SKIP_PRECOMPILE_HOOK", nil)).to eq("true")
      end

      it "exits when hook fails" do
        status_double = instance_double(Process::Status, success?: false)
        expect(Open3).to receive(:capture3)
          .with("bundle", "exec", "rake", "react_on_rails:locale")
          .and_return(["", "", status_double])
        expect_any_instance_of(Kernel).to receive(:exit).with(1)

        described_class.run_from_command_line([])
      end

      it "does not run hook or set environment variable for kill command" do
        expect(Open3).not_to receive(:capture3)

        described_class.run_from_command_line(["kill"])

        expect(ENV.fetch("SHAKAPACKER_SKIP_PRECOMPILE_HOOK", nil)).to be_nil
      end

      it "does not run hook or set environment variable for clean command" do
        expect(Open3).not_to receive(:capture3)
        expect(described_class).to receive(:clean_generated_assets_and_caches)

        described_class.run_from_command_line(["clean"])

        expect(ENV.fetch("SHAKAPACKER_SKIP_PRECOMPILE_HOOK", nil)).to be_nil
      end

      it "does not run hook or set environment variable for help command" do
        expect(Open3).not_to receive(:capture3)

        described_class.run_from_command_line(["help"])

        expect(ENV.fetch("SHAKAPACKER_SKIP_PRECOMPILE_HOOK", nil)).to be_nil
      end

      it "does not run hook or set environment variable for -h flag" do
        expect(Open3).not_to receive(:capture3)

        # The -h flag is handled by OptionParser and calls exit during option parsing
        # We need to mock exit to prevent the test from actually exiting
        allow_any_instance_of(Kernel).to receive(:exit)

        described_class.run_from_command_line(["-h"])

        expect(ENV.fetch("SHAKAPACKER_SKIP_PRECOMPILE_HOOK", nil)).to be_nil
      end

      context "with Shakapacker version below 9.4.0" do
        before do
          allow(ReactOnRails::PackerUtils).to receive(:shakapacker_version).and_return("9.3.0")
          allow(ReactOnRails::PackerUtils).to receive(:shakapacker_version_requirement_met?)
            .with("9.0.0").and_return(true)
          allow(ReactOnRails::PackerUtils).to receive(:shakapacker_version_requirement_met?)
            .with("9.4.0").and_return(false)
        end

        it "displays version warning for direct command hooks" do
          # Direct command hooks can't self-guard, so the version warning is shown
          allow(ReactOnRails::PackerUtils).to receive_messages(hook_script_has_self_guard?: false,
                                                               resolve_hook_script_path: nil)

          status_double = instance_double(Process::Status, success?: true)
          expect(Open3).to receive(:capture3)
            .with("bundle", "exec", "rake", "react_on_rails:locale")
            .and_return(["", "", status_double])

          expect do
            described_class.run_from_command_line([])
          end.to output(/Warning: Shakapacker 9\.3\.0 detected/).to_stdout_from_any_process

          expect(ENV.fetch("SHAKAPACKER_SKIP_PRECOMPILE_HOOK", nil)).to eq("true")
        end

        it "displays self-guard warning for script hooks missing the guard" do
          hook_path = Pathname.new("/app/bin/shakapacker-precompile-hook")
          allow(ReactOnRails::PackerUtils).to receive_messages(
            hook_script_has_self_guard?: false,
            resolve_hook_script_path: hook_path
          )

          status_double = instance_double(Process::Status, success?: true)
          expect(Open3).to receive(:capture3)
            .with("bundle", "exec", "rake", "react_on_rails:locale")
            .and_return(["", "", status_double])

          expect do
            described_class.run_from_command_line([])
          end.to output(/missing the self-guard line/).to_stdout_from_any_process
        end

        it "does not display warning for script hooks with self-guard" do
          allow(ReactOnRails::PackerUtils).to receive(:hook_script_has_self_guard?).and_return(true)

          status_double = instance_double(Process::Status, success?: true)
          expect(Open3).to receive(:capture3)
            .with("bundle", "exec", "rake", "react_on_rails:locale")
            .and_return(["", "", status_double])

          expect do
            described_class.run_from_command_line([])
          end.not_to output(/Warning/).to_stdout_from_any_process
        end
      end

      context "with Shakapacker version 9.4.0 or later" do
        before do
          allow(ReactOnRails::PackerUtils).to receive(:shakapacker_version).and_return("9.4.0")
          allow(ReactOnRails::PackerUtils).to receive(:shakapacker_version_requirement_met?)
            .with("9.0.0").and_return(true)
          allow(ReactOnRails::PackerUtils).to receive(:shakapacker_version_requirement_met?)
            .with("9.4.0").and_return(true)
        end

        it "does not display warning" do
          status_double = instance_double(Process::Status, success?: true)
          expect(Open3).to receive(:capture3)
            .with("bundle", "exec", "rake", "react_on_rails:locale")
            .and_return(["", "", status_double])

          expect do
            described_class.run_from_command_line([])
          end.not_to output(/Warning: Shakapacker/).to_stdout_from_any_process
        end
      end
    end

    context "when no precompile hook is configured" do
      before do
        allow(ReactOnRails::PackerUtils).to receive(:shakapacker_precompile_hook_value).and_return(nil)
      end

      it "sets environment variable even when no hook is configured (provides consistent signal)" do
        # The environment variable is intentionally set even when no hook exists
        # to provide a consistent signal that bin/dev is managing the precompile lifecycle
        expect_any_instance_of(Kernel).not_to receive(:system)

        described_class.run_from_command_line([])

        expect(ENV.fetch("SHAKAPACKER_SKIP_PRECOMPILE_HOOK", nil)).to eq("true")
      end

      it "does not set environment variable for kill command" do
        described_class.run_from_command_line(["kill"])

        expect(ENV.fetch("SHAKAPACKER_SKIP_PRECOMPILE_HOOK", nil)).to be_nil
      end
    end
  end

  # These tests verify argument parsing works correctly, following Rails' CLI testing pattern
  # See: https://github.com/rails/rails/blob/main/railties/test/commands/server_test.rb
  describe ".run_from_command_line argument parsing" do
    before do
      mock_system_calls
      allow(ReactOnRails::PackerUtils).to receive(:shakapacker_precompile_hook_value).and_return(nil)
      allow(ReactOnRails::Dev::ServiceChecker).to receive(:check_services).and_return(true)
    end

    context "with --route flag" do
      # This test would have caught the bug fixed in PR #2273
      # The generator creates bin/dev with: argv_with_defaults.push("--route", DEFAULT_ROUTE)
      # which passes ["--route", "hello_world"] to run_from_command_line
      it "correctly parses --route with value as separate argument (generator default)" do
        expect(described_class).to receive(:start).with(
          :development,
          "Procfile.dev",
          hash_including(route: "hello_world", verbose: false)
        )

        described_class.run_from_command_line(["--route", "hello_world"])
      end

      it "correctly parses --route=value syntax" do
        expect(described_class).to receive(:start).with(
          :development,
          "Procfile.dev",
          hash_including(route: "hello_world")
        )

        described_class.run_from_command_line(["--route=hello_world"])
      end

      it "correctly parses command before --route flag" do
        expect(described_class).to receive(:start).with(
          :static,
          "Procfile.dev-static-assets",
          hash_including(route: "myroute")
        )

        described_class.run_from_command_line(["static", "--route", "myroute"])
      end

      it "correctly parses command after --route flag" do
        expect(described_class).to receive(:start).with(
          :static,
          "Procfile.dev-static-assets",
          hash_including(route: "myroute")
        )

        described_class.run_from_command_line(["--route", "myroute", "static"])
      end

      it "does not treat route value as a command" do
        # This is the core bug test - "hello_world" should NOT be treated as a command
        expect(described_class).not_to receive(:start).with(:unknown, anything, anything)

        # Should start development mode (default), not fail with "Unknown argument: hello_world"
        expect(described_class).to receive(:start).with(
          :development,
          "Procfile.dev",
          hash_including(route: "hello_world")
        )

        described_class.run_from_command_line(["--route", "hello_world"])
      end
    end

    context "with --rails-env flag" do
      it "correctly parses --rails-env with value as separate argument" do
        env = { "NODE_ENV" => "production", "RAILS_ENV" => "staging" }
        argv = ["bundle", "exec", "rails", "assets:precompile"]
        status_double = instance_double(Process::Status, success?: true)
        expect(Open3).to receive(:capture3).with(env, *argv).and_return(["output", "", status_double])

        described_class.run_from_command_line(["prod", "--rails-env", "staging"])
      end

      it "does not treat rails-env value as a command" do
        env = { "NODE_ENV" => "production", "RAILS_ENV" => "production" }
        argv = ["bundle", "exec", "rails", "assets:precompile"]
        status_double = instance_double(Process::Status, success?: true)
        expect(Open3).to receive(:capture3).with(env, *argv).and_return(["output", "", status_double])

        # "production" after --rails-env should not be treated as a command
        described_class.run_from_command_line(["--rails-env", "production", "prod"])
      end
    end

    context "with --verbose flag" do
      it "correctly parses --verbose flag" do
        expect(described_class).to receive(:start).with(
          :development,
          "Procfile.dev",
          hash_including(verbose: true)
        )

        described_class.run_from_command_line(["--verbose"])
      end

      it "correctly parses -v short flag" do
        expect(described_class).to receive(:start).with(
          :development,
          "Procfile.dev",
          hash_including(verbose: true)
        )

        described_class.run_from_command_line(["-v"])
      end
    end

    context "with multiple flags" do
      it "correctly parses command with multiple flags" do
        expect(described_class).to receive(:start).with(
          :static,
          "Procfile.dev-static-assets",
          hash_including(route: "dashboard", verbose: true)
        )

        described_class.run_from_command_line(["static", "--route", "dashboard", "--verbose"])
      end

      it "correctly parses flags in any order" do
        expect(described_class).to receive(:start).with(
          :static,
          "Procfile.dev-static-assets",
          hash_including(route: "dashboard", verbose: true)
        )

        described_class.run_from_command_line(["--verbose", "--route", "dashboard", "static"])
      end
    end

    context "with browser flags" do
      it "passes --open-browser to start" do
        expect(described_class).to receive(:start).with(
          :development,
          "Procfile.dev",
          hash_including(open_browser: true, open_browser_once: false)
        )

        described_class.run_from_command_line(["--open-browser"])
      end

      it "passes --open-browser-once to start" do
        expect(described_class).to receive(:start).with(
          :development,
          "Procfile.dev",
          hash_including(open_browser: false, open_browser_once: true)
        )

        described_class.run_from_command_line(["--open-browser-once"])
      end

      it "lets later browser flags win when --open-browser-once comes last" do
        expect(described_class).to receive(:start).with(
          :development,
          "Procfile.dev",
          hash_including(open_browser: false, open_browser_once: true)
        )

        described_class.run_from_command_line(["--open-browser", "--open-browser-once"])
      end

      it "lets later browser flags win when --open-browser comes last" do
        expect(described_class).to receive(:start).with(
          :development,
          "Procfile.dev",
          hash_including(open_browser: true, open_browser_once: false)
        )

        described_class.run_from_command_line(["--open-browser-once", "--open-browser"])
      end

      it "lets --no-open-browser override generated auto-open flags" do
        expect(described_class).to receive(:start).with(
          :development,
          "Procfile.dev",
          hash_including(open_browser: false, open_browser_once: false)
        )

        described_class.run_from_command_line(["--open-browser-once", "--no-open-browser"])
      end
    end

    context "with no arguments (default mode)" do
      it "starts development mode with no route" do
        expect(described_class).to receive(:start).with(
          :development,
          "Procfile.dev",
          hash_including(route: nil, verbose: false)
        )

        described_class.run_from_command_line([])
      end
    end

    context "with unknown command" do
      it "rejects and shows error message" do
        expect_any_instance_of(Kernel).to receive(:exit).with(1)

        expect do
          described_class.run_from_command_line(["invalid_command"])
        end.to output("Unknown argument: invalid_command\nRun 'dev help' for usage information\n").to_stdout
      end
    end
  end

  describe ".schedule_browser_open" do
    let(:marker_dir) { Dir.mktmpdir }

    around do |example|
      example.run
    ensure
      FileUtils.remove_entry(marker_dir)
    end

    before do
      marker_path = File.join(marker_dir, "browser_opened_once")
      allow(described_class).to receive(:open_browser_once_marker).and_return(marker_path)
      allow(described_class).to receive_messages(
        browser_auto_open_allowed?: true,
        wait_for_app_route: true
      )
    end

    it "warns when automatic browser opening fails" do
      allow(described_class).to receive(:open_browser).and_return(false)
      expect(described_class).to receive(:warn).with(
        a_string_matching(
          %r{\A\[react_on_rails\] Could not open browser automatically\..* Visit http://localhost:3000 manually\.\z}
        )
      )

      described_class.send(:schedule_browser_open, 3000, route: "/", once: false).join
    end

    it "warns when the browser-open thread raises unexpectedly" do
      allow(described_class).to receive(:wait_for_app_route).and_raise(SocketError, "boom")
      expect(described_class).to receive(:warn).with("[react_on_rails] Browser auto-open failed: boom")

      described_class.send(:schedule_browser_open, 3000, route: "/", once: false).join
    end

    it "does not open the browser again after the once marker is claimed" do
      allow(described_class).to receive(:open_browser).and_return(true)

      described_class.send(:schedule_browser_open, 3000, route: "/", once: true).join
      described_class.send(:schedule_browser_open, 3000, route: "/", once: true).join

      expect(described_class).to have_received(:open_browser).once
    end

    it "removes a claimed once marker when browser opening fails" do
      allow(described_class).to receive(:open_browser).and_return(false)
      allow(described_class).to receive(:warn)

      described_class.send(:schedule_browser_open, 3000, route: "/", once: true).join

      expect(File.exist?(described_class.send(:open_browser_once_marker))).to be(false)
    end
  end

  describe ".print_server_info" do
    it "normalizes root routes without a double slash" do
      expect do
        described_class.send(:print_server_info, "Title", ["Feature"], 3000, route: "/")
      end.to output(%r{http://localhost:3000(?!/)}).to_stdout_from_any_process
    end

    it "normalizes routes passed with a leading slash" do
      expect do
        described_class.send(:print_server_info, "Title", ["Feature"], 3000, route: "/hello_world")
      end.to output(%r{http://localhost:3000/hello_world}).to_stdout_from_any_process
    end
  end
end
