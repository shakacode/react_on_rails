# frozen_string_literal: true

require "timeout"

module ReactOnRails
  module Dev
    class ProcessManager
      # Timeout for version check operations to prevent hanging
      VERSION_CHECK_TIMEOUT = 5

      # Env vars set after Bundler.setup that must survive with_unbundled_env.
      # with_unbundled_env restores the pre-Bundler env snapshot, so any var
      # set at runtime (e.g. PORT by PortSelector) is lost. We capture them
      # before entering the block and pass them explicitly to system().
      # This follows the same pattern used by Rails' bundle_command (railties) and
      # Spring's process spawning. PackGenerator instead passes every runtime change.
      #
      # REACT_ON_RAILS_BASE_PORT and CONDUCTOR_PORT are intentionally excluded:
      # by the time sub-processes spawn, configure_ports has already derived
      # concrete values into PORT / SHAKAPACKER_DEV_SERVER_PORT / RENDERER_PORT /
      # REACT_RENDERER_URL. Sub-processes should use those fixed ports rather
      # than re-deriving from the base.
      # SHAKAPACKER_SKIP_PRECOMPILE_HOOK is also runtime-only and must survive
      # Bundler's env reset so nested shakapacker commands don't rerun the hook.
      # RENDERER_URL is the legacy name for REACT_RENDERER_URL; preserved for
      # mid-migration users (see ServerManager#warn_if_legacy_renderer_url_env_used).
      # Inclusion here also matters when base-port mode scrubs the legacy var:
      # `preserve_runtime_env_vars` returns `nil` (not the string "nil") for unset
      # keys, which `Process.spawn`/`system` use to explicitly unset the variable
      # in the child — preventing `with_unbundled_env` from resurrecting a stale
      # pre-Bundler value. See the comment on `preserve_runtime_env_vars` below.
      ENV_KEYS_TO_PRESERVE = %w[
        PORT
        SHAKAPACKER_DEV_SERVER_PORT
        RENDERER_PORT
        REACT_RENDERER_URL
        RENDERER_URL
        SHAKAPACKER_SKIP_PRECOMPILE_HOOK
      ].freeze

      class << self
        # Check if a process is available and usable in the current execution context
        # This accounts for bundler context where system commands might be intercepted
        def installed?(process)
          installed_in_current_context?(process)
        end

        def ensure_procfile(procfile)
          return if File.exist?(procfile)

          warn <<~MSG
            ERROR:
            Please ensure `#{procfile}` exists in your project!
          MSG
          exit 1
        end

        def run_with_process_manager(procfile)
          # Validate procfile path for security
          unless valid_procfile_path?(procfile)
            warn "ERROR: Invalid procfile path: #{procfile}"
            exit 1
          end

          # Clean up stale files before starting
          FileManager.cleanup_stale_files

          # Try process managers in order of preference.
          # Once an available process manager runs, do not fall through to another
          # manager on a non-zero exit (for example, Overmind propagates exit 130
          # when a Procfile process such as the Pro node renderer exits 130 on
          # SIGINT during `bin/dev kill`, which would otherwise relaunch the app
          # under Foreman).
          # run_process_if_available returns:
          #   - true if process ran and exited with status 0
          #   - false if process ran and exited non-zero (or was terminated by a signal)
          #   - nil if process was not found/available
          result = nil
          %w[overmind foreman].each do |manager|
            result = run_process_if_available(manager, ["start", "-f", procfile])
            break unless result.nil?
          end

          return if result == true

          exit 1 if result == false

          # Neither process manager was found
          show_process_manager_installation_help
          exit 1
        end

        # Replace this process with an available executable using the same
        # Bundler-aware lookup strategy as development-process startup.
        def exec_process_if_available(process, args)
          return exec(process, *args) if installed?(process)
          return false unless process_available_in_system?(process)

          env_overrides = preserve_runtime_env_vars
          with_unbundled_context do
            exec(env_overrides, process, *args)
          end
        rescue Errno::ENOENT
          false
        end

        private

        # Check if a process is actually usable in the current execution context
        # This is important for commands that might be intercepted by bundler
        def installed_in_current_context?(process)
          # Try to execute the process with version flags to see if it works
          # Use system() because that's how we'll actually call it later
          version_flags_for(process).any? do |flag|
            # Add timeout to prevent hanging on version checks
            Timeout.timeout(VERSION_CHECK_TIMEOUT) do
              system(process, flag, out: File::NULL, err: File::NULL)
            end
          end
        rescue Errno::ENOENT, Timeout::Error
          false
        end

        # Get appropriate version flags for different processes
        def version_flags_for(process)
          case process
          when "overmind"
            ["--version"]
          when "foreman"
            ["--version", "-v"]
          else
            ["--version", "-v", "-V"]
          end
        end

        # Try to run a process if it's available, with intelligent fallback strategy
        # Returns:
        #   - true if process ran and exited successfully (exit code 0)
        #   - false if process ran but exited with error (non-zero exit code)
        #   - nil if process was not found/available
        def run_process_if_available(process, args)
          # First attempt: try in current context (works for bundled processes)
          return system(process, *args) if installed?(process)

          # Second attempt: try in system context (works for system-installed processes)
          return run_process_outside_bundle(process, args) if process_available_in_system?(process)

          # Process not available in either context
          nil
        rescue Interrupt
          # Ctrl-C during overmind/foreman shutdown should exit quietly.
          true
        end

        # Run a process outside of bundler context
        # This allows using system-installed processes even when they're not in the Gemfile
        def run_process_outside_bundle(process, args)
          if defined?(Bundler)
            env_overrides = preserve_runtime_env_vars
            with_unbundled_context do
              system(env_overrides, process, *args)
            end
          else
            # Fallback if Bundler is not available
            system(process, *args)
          end
        end

        # Check if a process is available system-wide (outside bundle context)
        def process_available_in_system?(process)
          return false unless defined?(Bundler)

          with_unbundled_context do
            # Try version flags to check if process exists outside bundler context
            version_flags_for(process).any? do |flag|
              # Add timeout to prevent hanging on version checks
              Timeout.timeout(VERSION_CHECK_TIMEOUT) do
                system(process, flag, out: File::NULL, err: File::NULL)
              end
            end
          end
        rescue Errno::ENOENT, Timeout::Error
          false
        end

        # DRY helper method for Bundler context switching with API compatibility
        # Supports both new (with_unbundled_env) and legacy (with_clean_env) Bundler APIs
        def with_unbundled_context(&)
          if Bundler.respond_to?(:with_unbundled_env)
            Bundler.with_unbundled_env(&)
          elsif Bundler.respond_to?(:with_clean_env)
            Bundler.with_clean_env(&)
          else
            # Fallback if neither method is available (very old Bundler versions)
            yield
          end
        end

        # Improved error message with helpful guidance
        def show_process_manager_installation_help
          warn <<~MSG
            ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
            ERROR: Process Manager Not Found
            ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

            To run the React on Rails development server, you need either 'overmind' or
            'foreman' installed on your system.

            RECOMMENDED INSTALLATION:

              macOS:    brew install overmind
              Linux:    gem install foreman

            IMPORTANT:
            DO NOT add foreman to your Gemfile. Install it globally on your system.

            For more information about why foreman should not be in your Gemfile, see:
            https://github.com/ddollar/foreman/wiki/Don't-Bundle-Foreman

            After installation, try running this script again.
            ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
          MSG
        end

        # Always include every key (nil when unset) so Process.spawn/system
        # explicitly unsets it in the child. A non-nil-only hash would let
        # `with_unbundled_env` restore a pre-Bundler value the parent had
        # just deleted — e.g. an invalid `RENDERER_PORT=abc` that
        # PortSelector scrubbed would resurrect in the renderer child.
        def preserve_runtime_env_vars
          ENV_KEYS_TO_PRESERVE.each_with_object({}) do |key, hash|
            hash[key] = ENV.fetch(key, nil)
          end
        end

        def valid_procfile_path?(procfile)
          # Reject paths with shell metacharacters
          return false if procfile.match?(/[;&|`$(){}\[\]<>]/)

          # Ensure it's a readable file
          File.readable?(procfile)
        rescue StandardError
          false
        end
      end
    end
  end
end
