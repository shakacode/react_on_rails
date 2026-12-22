# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "tmpdir"
require_relative "demo_fleet_upgrade"

class DemoFleetUpgradeEditorsTest < Minitest::Test
  def test_version_accepts_gem_and_npm_forms
    [%w[17.2.1.rc.1 17.2.1.rc.1 17.2.1-rc.1], %w[17.2.1-rc.1 17.2.1.rc.1 17.2.1-rc.1],
     %w[17.2.1 17.2.1 17.2.1]].each do |input, gem, npm|
      version = DemoFleetUpgrade::Version.parse(input)
      assert_equal [gem, npm], [version.gem, version.npm], input
    end
    assert_raises(DemoFleetUpgrade::Error) { DemoFleetUpgrade::Version.parse("17.2") }
  end

  def test_gemfile_rewrite_keeps_quote_style_and_operator
    text = <<~RUBY
      gem "react_on_rails", "= 17.2.0"
      gem 'react_on_rails_pro', '17.2.0', require: false
      gem "shakapacker", "10.1.0"
    RUBY
    new_text, changes, errors = DemoFleetUpgrade::GemfileEditor.rewrite(text, pins("17.2.1.rc.1"))

    assert_empty errors
    assert_equal <<~RUBY, new_text
      gem "react_on_rails", "= 17.2.1.rc.1"
      gem 'react_on_rails_pro', '17.2.1.rc.1', require: false
      gem "shakapacker", "10.1.0"
    RUBY
    assert_equal [%w[react_on_rails 17.2.0 17.2.1.rc.1], %w[react_on_rails_pro 17.2.0 17.2.1.rc.1]], changes
  end

  def test_gemfile_rewrite_reports_non_exact_requirements_instead_of_guessing
    text = %(gem "react_on_rails_pro", "~> 17.2"\n)
    new_text, changes, errors = DemoFleetUpgrade::GemfileEditor.rewrite(text, pins("17.2.1.rc.1"))

    assert_equal text, new_text
    assert_empty changes
    assert_match(/without a single exact version/, errors.first)
  end

  def test_gemfile_rewrite_rejects_multiple_version_requirements
    text = %(gem "react_on_rails_pro", "17.2.0", "< 17.2.1.rc.1"\n)
    new_text, changes, errors = DemoFleetUpgrade::GemfileEditor.rewrite(text, pins("17.2.1.rc.1"))

    assert_equal text, new_text
    assert_empty changes
    assert_match(/without a single exact version/, errors.first)
  end

  def test_locked_versions_reads_gem_specs_only
    lock = "GEM\n  specs:\n    react_on_rails (17.2.0)\n      rails (>= 7)\n    react_on_rails_pro (17.2.0)\n      " \
           "react_on_rails (= 17.2.0)\n"
    assert_equal({ "react_on_rails" => "17.2.0", "react_on_rails_pro" => "17.2.0" },
                 DemoFleetUpgrade::GemfileEditor.locked_versions(lock, %w[react_on_rails react_on_rails_pro]))
  end

  def test_package_json_rewrite_reaches_overrides_and_skips_protocols
    text = <<~JSON
      {
        "dependencies": { "react-on-rails-pro": "17.2.0", "react-on-rails-rsc": "19.3.0" },
        "pnpm": { "overrides": { "react-on-rails": "17.2.0" } },
        "devDependencies": { "react-on-rails-pro-node-renderer": "workspace:*" }
      }
    JSON
    npm = %w[react-on-rails react-on-rails-pro react-on-rails-pro-node-renderer].to_h { |n| [n, "17.2.1-rc.1"] }
    new_text, changes, errors = DemoFleetUpgrade::PackageJsonEditor.rewrite(text, npm)

    assert_includes new_text, %("react-on-rails-pro": "17.2.1-rc.1")
    assert_includes new_text, %("react-on-rails": "17.2.1-rc.1")
    assert_includes new_text, %("react-on-rails-rsc": "19.3.0")
    assert_includes new_text, %("react-on-rails-pro-node-renderer": "workspace:*")
    assert_equal 2, changes.size
    assert_match(/workspace:\*/, errors.first)
  end

  def test_package_json_ignores_non_dependency_values_under_a_package_name
    text = %({ "scripts": { "react-on-rails": "node bin/setup.js" }, "dependencies": { "react": "19.3.0" } }\n)
    npm = { "react-on-rails" => "17.2.1-rc.1" }

    new_text, changes, errors = DemoFleetUpgrade::PackageJsonEditor.rewrite(text, npm)

    assert_equal text, new_text
    assert_empty changes
    assert_empty errors
    refute DemoFleetUpgrade::PackageJsonEditor.declares?(text, npm.keys)
  end

  def test_package_json_reports_ranges_and_tags_it_cannot_pin
    npm = %w[react-on-rails react-on-rails-pro react-on-rails-pro-node-renderer].to_h { |n| [n, "17.2.1-rc.1"] }
    [">=17.0.0 <18.0.0", "latest", "*"].each do |spec|
      text = %({ "dependencies": { "react-on-rails": "#{spec}" } }\n)
      new_text, changes, errors = DemoFleetUpgrade::PackageJsonEditor.rewrite(text, npm)

      assert_equal text, new_text, spec
      assert_empty changes, spec
      assert_match(/sets react-on-rails to #{Regexp.escape(spec)}; update it by hand/, errors.first, spec)
    end
  end

  def test_package_json_rewrites_nested_npm_overrides
    text = %({ "overrides": { "react-on-rails-pro": { "react-on-rails": "^17.2.0" } } }\n)
    new_text, changes, = DemoFleetUpgrade::PackageJsonEditor.rewrite(text, { "react-on-rails" => "17.2.1-rc.1" })

    assert_includes new_text, %("react-on-rails": "17.2.1-rc.1")
    assert_equal [%w[react-on-rails ^17.2.0 17.2.1-rc.1]], changes
  end

  def test_package_json_reports_version_selector_override_keys
    text = %({ "resolutions": { "react-on-rails@npm:^17.2.0": "17.2.0" } }\n)
    new_text, changes, errors = DemoFleetUpgrade::PackageJsonEditor.rewrite(text, { "react-on-rails" => "17.2.1-rc.1" })

    assert_equal text, new_text
    assert_empty changes
    assert_equal ["package.json override key react-on-rails@npm:^17.2.0 selects by version; update it by hand"], errors
  end

  def test_pinned_npm_runs_through_corepack
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "package.json"), %({ "packageManager": "npm@10.9.2" }\n))
      File.write(File.join(dir, "package-lock.json"), "{}\n")
      project = DemoFleetUpgrade::JsProject.new(dir, "npm")

      assert_equal %w[corepack npm ci], project.frozen_install_command.first(3)
    end
  end

  def test_package_json_rewrites_object_form_override
    text = %({ "overrides": { "react-on-rails": { ".": "17.2.0", "react": "19.3.0" } } }\n)
    new_text, changes, = DemoFleetUpgrade::PackageJsonEditor.rewrite(text, { "react-on-rails" => "17.2.1-rc.1" })

    assert_includes new_text, %(".": "17.2.1-rc.1")
    assert_includes new_text, %("react": "19.3.0")
    assert_equal [%w[react-on-rails 17.2.0 17.2.1-rc.1]], changes
  end

  def test_package_json_leaves_matching_values_outside_dependency_sections
    text = %({ "dependencies": { "react-on-rails": "17.2.0" }, "config": { "react-on-rails": "17.2.0" } }\n)
    new_text, = DemoFleetUpgrade::PackageJsonEditor.rewrite(text, { "react-on-rails" => "17.2.1-rc.1" })

    assert_equal %({ "dependencies": { "react-on-rails": "17.2.1-rc.1" }, "config": { "react-on-rails": "17.2.0" } }\n),
                 new_text
  end

  private

  def pins(version) = %w[react_on_rails react_on_rails_pro].to_h { |name| [name, version] }
end

class DemoFleetUpgradeCliTest < Minitest::Test
  def test_child_env_drops_version_manager_installs_ahead_of_shims
    path = "/home/u/.local/share/mise/installs/ruby/4.0.5/bin:/usr/bin:/home/u/.local/share/mise/shims:" \
           "/home/u/.local/share/mise/installs/ruby/3.4.6/bin"
    env = DemoFleetUpgrade::CommandRunner.child_env(path)

    assert_equal "/usr/bin:/home/u/.local/share/mise/shims:/home/u/.local/share/mise/installs/ruby/3.4.6/bin",
                 env.fetch("PATH")
    assert_nil env.fetch("BUNDLE_GEMFILE")
    assert_nil env.fetch("GIT_DIR")
    assert_nil env.fetch("GIT_WORK_TREE")
    assert_nil env.fetch("GIT_INDEX_FILE")
  end

  def test_command_runner_kills_a_child_that_ignores_term
    runner = DemoFleetUpgrade::CommandRunner.new(term_grace: 1)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = runner.run(["sh", "-c", "trap '' TERM; echo started; sleep 30"], chdir: Dir.tmpdir, timeout: 1)

    refute result.success
    assert_match(/Timed out after 1s/, result.output)
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 10
  end

  def test_command_runner_times_out_a_background_child_holding_output
    runner = DemoFleetUpgrade::CommandRunner.new(term_grace: 1)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = runner.run(["sh", "-c", "sleep 30 & echo parent done"], chdir: Dir.tmpdir, timeout: 1)

    refute result.success
    assert_match(/parent done/, result.output)
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 10
  end

  def test_manifest_selects_each_repo_once
    manifest = DemoFleetUpgrade::Manifest.new("repos" => [{ "name" => "shakacode/demo-a" }])
    assert_equal 1, manifest.select(["demo-a", "shakacode/demo-a"]).size
  end

  def test_jobs_must_be_positive
    assert_raises(OptionParser::InvalidArgument) do
      DemoFleetUpgrade::CLI.new(["17.2.1", "--jobs", "0"], manifest: DemoFleetUpgrade::Manifest.new("repos" => [])).run
    end
  end

  def test_conflicting_coordinated_bump_is_rejected
    empty = DemoFleetUpgrade::Manifest.new("repos" => [])
    err = assert_raises(DemoFleetUpgrade::Error) do
      DemoFleetUpgrade::CLI.new(["17.2.1.rc.1", "--bump", "npm:react-on-rails=17.2.0", "--offline"],
                                manifest: empty).run
    end
    assert_match(/conflicts with coordinated release 17\.2\.1-rc\.1/, err.message)
  end

  def test_registry_check_requires_the_pro_gem_too
    version = DemoFleetUpgrade::Version.parse("17.2.1.rc.1")
    gems = { "react_on_rails" => ["17.2.1.rc.1"] }

    missing = with_registry(gems) { DemoFleetUpgrade::Registry.missing(version) }

    assert_equal ["gem react_on_rails_pro 17.2.1.rc.1"], missing
  end

  def test_registry_check_includes_explicit_bumps
    version = DemoFleetUpgrade::Version.parse("17.2.1.rc.1")
    gems = { "react_on_rails" => ["17.2.1.rc.1"], "react_on_rails_pro" => ["17.2.1.rc.1"], "shakapacker" => ["10.3.2"] }

    bumps = { "gem" => { "shakapacker" => "10.4.0" }, "npm" => { "react-on-rails-rsc" => "19.3.1" } }

    missing = with_registry(gems, unpublished_npm: ["react-on-rails-rsc@19.3.1"]) do
      DemoFleetUpgrade::Registry.missing(version, bumps)
    end

    assert_equal ["gem shakapacker 10.4.0", "npm react-on-rails-rsc 19.3.1"], missing
  end

  def test_unfiltered_selection_lists_each_repo_once
    manifest = DemoFleetUpgrade::Manifest.new("repos" => [{ "name" => "shakacode/demo-a" },
                                                          { "name" => "shakacode/demo-a" }])
    assert_equal 1, manifest.select([]).size
  end

  def test_manifest_selects_by_short_or_full_name
    manifest = DemoFleetUpgrade::Manifest.new("repos" => [{ "name" => "shakacode/demo-a" }])
    assert_equal(["shakacode/demo-a"], manifest.select(["demo-a"]).map { |r| r["name"] })
    assert_raises(DemoFleetUpgrade::Error) { manifest.select(["demo-b"]) }
  end

  def test_checked_in_manifest_loads
    manifest = DemoFleetUpgrade::Manifest.load
    assert_equal "chore/demo-fleet", manifest.branch_prefix
    refute_empty manifest.repos
  end

  private

  # Answers registry lookups from a fixed table instead of the network; every npm package counts as published.
  def with_registry(gem_versions, unpublished_npm: [])
    registry = DemoFleetUpgrade::Registry.singleton_class
    originals = %i[gem_versions npm_published?].to_h { |name| [name, registry.instance_method(name)] }
    registry.define_method(:gem_versions) { |name| gem_versions.fetch(name, []) }
    registry.define_method(:npm_published?) { |name, version| !unpublished_npm.include?("#{name}@#{version}") }
    yield
  ensure
    originals&.each { |name, method| registry.define_method(name, method) }
  end
end

# Simulates bundle, the JS package manager, and gh; runs real git against local fixture repos.
class FakeFleetRunner < DemoFleetUpgrade::CommandRunner
  attr_reader :calls, :prs, :comments
  attr_accessor :fail_steps, :fail_outputs, :raise_on

  def initialize
    super
    @calls = []
    @prs = []
    @comments = []
    @fail_steps = []
    @fail_outputs = {}
    @raise_on = nil
  end

  def run(argv, chdir:, env: {}, timeout: 900)
    @calls << argv
    return super if argv.first == "git"
    raise "simulated crash" if raise_on && argv.join(" ").include?(raise_on)

    failure = injected_failure(argv.join(" "))
    return failure if failure

    case argv.first
    when "bundle" then fake_bundle(argv, chdir)
    when "gh" then fake_gh(argv)
    else fake_tool(argv, chdir)
    end
  end

  private

  def result(output, success) = Result.new(output:, success:)

  # A failing result for a command matching fail_steps (no output) or fail_outputs (given output).
  def injected_failure(command)
    return result("", false) if fail_steps.any? { |pattern| command.include?(pattern) }

    output = fail_outputs.find { |pattern, _output| command.include?(pattern) }&.last
    result(output, false) if output
  end

  # A smoke command (bash) rewrites snapshot.txt when present; a lock-only install writes package-lock.json.
  def fake_tool(argv, chdir)
    snapshot = File.join(chdir, "snapshot.txt")
    File.write(snapshot, "regenerated by a test\n") if argv.first == "bash" && File.exist?(snapshot)
    if argv.include?("--package-lock-only")
      File.write(File.join(chdir, "package-lock.json"), File.read(File.join(chdir, "package.json")))
    end
    result("ok", true)
  end

  def fake_bundle(argv, chdir)
    if argv[1] == "lock"
      lock = File.join(chdir, "Gemfile.lock")
      target = File.read(File.join(chdir, "Gemfile"))[/react_on_rails_pro", "= ([^"]+)"/, 1]
      File.write(lock, File.read(lock).gsub(/\((\d[\w.]*)\)/, "(#{target})"))
    end
    result("ok", true)
  end

  def fake_pr_view(number)
    pr = @prs.find { |entry| entry["number"].to_s == number }
    comments = @comments.map { |comment| comment.is_a?(Hash) ? comment : { "body" => comment } }
    result(JSON.generate("body" => pr&.fetch("body", ""), "author" => pr&.fetch("author", nil),
                         "comments" => comments), true)
  end

  def fake_gh(argv)
    case argv[1..2]
    when %w[pr list] then result(JSON.generate(@prs), true)
    when %w[pr view] then fake_pr_view(argv[3])
    when %w[pr comment]
      @comments << { "body" => File.read(argv[argv.index("--body-file") + 1]),
                     "author" => { "login" => "justin808" }, "authorAssociation" => "OWNER" }
      result("ok", true)
    when %w[pr create]
      url = "https://github.com/shakacode/demo-app/pull/#{@prs.size + 1}"
      head = argv[argv.index("--head") + 1]
      body = File.read(argv[argv.index("--body-file") + 1])
      @prs << { "number" => @prs.size + 1, "url" => url, "state" => "OPEN", "headRefName" => head, "body" => body,
                "author" => { "login" => "justin808" }, "title" => "Upgrade React on Rails" }
      result("#{url}\n", true)
    else result("unexpected gh call", false)
    end
  end
end

# Builds a bare remote plus an operator clone and runs the CLI against them.
module FleetFixture
  BRANCH = "chore/demo-fleet/react-on-rails-17.2.1.rc.1"
  GITHUB_URL = "https://github.com/shakacode/demo-app.git"

  def setup
    @tmp = Dir.mktmpdir("demo-fleet-upgrade")
    @saved_env = ENV.to_h.slice(*git_env.keys)
    git_env.each { |key, value| ENV[key] = value }
    @remote = File.join(@tmp, "remote.git")
    @demos = File.join(@tmp, "demos")
    @clone = File.join(@demos, "demo-app")
    build_fixture
    @runner = FakeFleetRunner.new
  end

  def teardown
    git_env.each_key { |key| ENV[key] = @saved_env[key] }
    FileUtils.rm_rf(@tmp)
  end

  private

  def git_env
    { "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_NOSYSTEM" => "1", "GIT_AUTHOR_NAME" => "Fleet Test",
      "GIT_AUTHOR_EMAIL" => "fleet@example.com", "GIT_COMMITTER_NAME" => "Fleet Test",
      "GIT_COMMITTER_EMAIL" => "fleet@example.com" }
  end

  def manifest
    DemoFleetUpgrade::Manifest.new(
      "defaults" => { "branch_prefix" => "chore/demo-fleet", "package_manager" => "npm" },
      "repos" => [{ "name" => "shakacode/demo-app", "js_test" => @js_test }]
    )
  end

  def run_cli(*args, version: "17.2.1.rc.1")
    out = StringIO.new
    argv = [version, "--demos-dir", @demos, "--work-dir", File.join(@tmp, "work"), "--skip-registry-check",
            "--jobs", "1", *args]
    code = DemoFleetUpgrade::CLI.new(argv, runner: @runner, out:, manifest:).run
    [out.string, code]
  end

  def build_fixture
    seed = File.join(@tmp, "seed")
    FileUtils.mkdir_p(seed)
    File.write(File.join(seed, "Gemfile"), %(source "https://rubygems.org"\ngem "react_on_rails_pro", "= 17.2.0"\n))
    File.write(File.join(seed, "Gemfile.lock"),
               "GEM\n  specs:\n    react_on_rails (17.2.0)\n    react_on_rails_pro (17.2.0)\n      react_on_rails\n")
    package = { "packageManager" => "npm@10.8.2",
                "dependencies" => { "react-on-rails-pro" => "17.2.0", "react-on-rails-rsc" => "19.3.0" },
                "overrides" => { "react-on-rails" => "17.2.0" } }
    File.write(File.join(seed, "package.json"), "#{JSON.pretty_generate(package)}\n")
    File.write(File.join(seed, "package-lock.json"), "{}\n")
    sh("git", "init", "-q", "-b", "main", seed)
    sh("git", "-C", seed, "add", ".")
    sh("git", "-C", seed, "commit", "-q", "-m", "seed")
    sh("git", "clone", "-q", "--bare", seed, @remote)
    sh("git", "clone", "-q", @remote, @clone)
    # The script requires a GitHub origin; insteadOf points that URL at the local bare remote.
    sh("git", "-C", @clone, "remote", "set-url", "origin", GITHUB_URL)
    sh("git", "-C", @clone, "config", "url.#{@remote}.insteadOf", GITHUB_URL)
    sh("git", "-C", @clone, "fetch", "-q", "origin")
    sh("git", "-C", @clone, "remote", "set-head", "origin", "main")
  end

  def push_foreign_commit(file, from: BRANCH)
    other = File.join(@tmp, "other-#{file}")
    sh("git", "clone", "-q", "-b", from, @remote, other)
    sh("git", "-C", other, "checkout", "-q", "-B", BRANCH)
    File.write(File.join(other, file), "fix\n")
    sh("git", "-C", other, "add", file)
    sh("git", "-C", other, "commit", "-q", "-m", "agent fix")
    sh("git", "-C", other, "push", "-q", "-f", "origin", BRANCH) # simulates another writer, not the script
    remote_branch_sha
  end

  def push_to_main(write: {}, delete: [])
    other = File.join(@tmp, "main-#{rand(1_000_000)}")
    sh("git", "clone", "-q", @remote, other)
    write.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(other, path)))
      File.write(File.join(other, path), text)
    end
    sh("git", "-C", other, "rm", "-q", *delete) unless delete.empty?
    sh("git", "-C", other, "add", "-A")
    sh("git", "-C", other, "commit", "-q", "-m", "main moves on")
    sh("git", "-C", other, "push", "-q", "origin", "main")
  end

  def remote_branch_sha
    out, status = Open3.capture2e("git", "--git-dir", @remote, "rev-parse", "--verify", "--quiet",
                                  "refs/heads/#{BRANCH}")
    status.success? ? out.strip : nil
  end

  def sh(*argv)
    out, status = Open3.capture2e(*argv)
    raise "#{argv.join(' ')} failed: #{out}" unless status.success?

    out.strip
  end
end

class DemoFleetUpgradeFlowTest < Minitest::Test
  include FleetFixture

  def test_dry_run_plans_without_touching_git_state
    out, code = run_cli

    assert_equal 0, code
    assert_match(/planned/, out)
    assert_match(/react_on_rails_pro 17\.2\.0 -> 17\.2\.1\.rc\.1/, out)
    refute remote_branch_sha
    refute File.exist?(File.join(@tmp, "work"))
    assert_equal "main", sh("git", "-C", @clone, "branch", "--show-current")
  end

  def test_execute_pushes_branch_and_opens_one_draft_pr
    out, code = run_cli("--execute")

    assert_equal 0, code, out
    assert_match(%r{pr opened .*|https://github.com/shakacode/demo-app/pull/1}, out)
    assert remote_branch_sha
    create = @runner.calls.find { |argv| argv[0..2] == %w[gh pr create] }
    assert_includes create, "--draft"
    changed = sh("git", "--git-dir", @remote, "diff", "--name-only", "main", BRANCH).split
    assert_equal %w[Gemfile Gemfile.lock package-lock.json package.json], changed.sort
    assert_includes sh("git", "--git-dir", @remote, "show", "#{BRANCH}:Gemfile.lock"), "react_on_rails (17.2.1.rc.1)"
    assert_equal "main", sh("git", "-C", @clone, "branch", "--show-current"), "operator checkout must stay put"
  end

  def test_rerun_reuses_branch_and_pr_without_new_commits
    run_cli("--execute")
    first_sha = remote_branch_sha

    out, code = run_cli("--execute")

    assert_equal 0, code, out
    assert_match(/pr reused/, out)
    assert_equal first_sha, remote_branch_sha
    assert_empty @runner.comments, "an unchanged rerun must not comment"
    assert_equal(1, @runner.calls.count { |argv| argv[0..2] == %w[gh pr create] })
  end

  def test_rerun_builds_on_someone_elses_pushed_commit
    run_cli("--execute")
    foreign = push_foreign_commit("agent-fix.txt")

    calls_before = @runner.calls.size
    out, code = run_cli("--execute")

    assert_equal 1, code
    assert_match(/needs agent.*--trust-remote-tip demo-app=#{foreign}/, out)
    exec_tools = %w[bundle npm]
    refute(@runner.calls[calls_before..].any? { |argv| exec_tools.include?(argv.first) })

    out, code = run_cli("--execute", "--trust-remote-tip", "demo-app=#{foreign}")

    assert_equal 0, code, out
    assert_equal foreign, remote_branch_sha, "the agent's commit stays the branch tip"
  end

  def test_diverged_branch_fails_without_force_push
    run_cli("--execute", "--no-push")
    foreign = push_foreign_commit("agent-fix.txt", from: "main")

    out, code = run_cli("--execute", "--trust-remote-tip", "demo-app=#{foreign}")

    assert_equal 1, code
    assert_match(/diverged/, out)
    assert_equal foreign, remote_branch_sha
  end

  def test_smoke_failure_is_reported_and_still_opens_draft
    @runner.fail_steps = ["npm ci"]

    out, code = run_cli("--execute", "--smoke", "install")

    assert_equal 1, code
    assert_match(/fail \(js-install\)/, out)
    assert remote_branch_sha
    assert_equal 1, @runner.prs.size
    assert_equal BRANCH, @runner.prs.first.fetch("headRefName")
    create = @runner.calls.find { |argv| argv[0..2] == %w[gh pr create] }
    assert_includes create, "--draft"
  end

  def test_unparseable_package_json_needs_an_agent
    push_to_main(write: { "Gemfile" => %(gem "rails", "8.0.0"\n),
                          "package.json" => %({ "dependencies": { "react-on-rails-pro": "17.2.0" }, }\n) })

    out, code = run_cli

    assert_equal 1, code
    assert_match(/needs agent.*package.json does not parse/, out)
  end

  def test_stale_gemfile_lock_behind_its_pin_is_regenerated
    push_to_main(write: { "Gemfile" => %(source "https://rubygems.org"\ngem "react_on_rails_pro", "= 17.2.1.rc.1"\n),
                          "package.json" => %({ "dependencies": { "react-on-rails-pro": "17.2.1-rc.1" } }\n) })

    out, = run_cli

    assert_match(/planned/, out)
    assert_match(/react_on_rails 17\.2\.0 -> 17\.2\.1\.rc\.1/, out)
  end

  def test_merged_pr_with_new_local_commits_needs_an_agent
    run_cli("--execute")
    pushed = remote_branch_sha
    @runner.prs.each { |pr| pr["state"] = "MERGED" }

    out, code = run_cli("--execute", "--bump", "npm:react-on-rails-rsc=19.3.1")

    assert_equal 1, code
    assert_match(/needs agent.*Existing PR is merged; new commits/, out)
    assert_equal pushed, remote_branch_sha
  end

  def test_merged_pr_without_new_commits_is_done
    run_cli("--execute")
    @runner.prs.each { |pr| pr["state"] = "MERGED" }

    out, code = run_cli("--execute")

    assert_equal 0, code, out
    assert_match(/pr merged/, out)
  end

  def test_closed_upgrade_pr_fails_the_run_without_pushing
    run_cli("--execute")
    pushed = remote_branch_sha
    @runner.prs.each { |pr| pr["state"] = "CLOSED" }

    out, code = run_cli("--execute", "--bump", "npm:react-on-rails-rsc=19.3.1")

    assert_equal 1, code
    assert_match(/needs agent.*Existing PR is closed; new commits/, out)
    assert_equal pushed, remote_branch_sha, "a closed PR's branch must not move"
  end

  def test_untrusted_mise_config_needs_an_agent_and_a_rerun_starts_clean
    @runner.fail_outputs = { "bundle lock" => "mise ERROR Config files in /work/demo-app/mise.toml are not trusted.\n" }

    out, code = run_cli("--execute")

    assert_equal 1, code
    assert_match(%r{needs agent.*run `mise trust /work/demo-app/mise.toml`}, out)
    worktree = File.join(@tmp, "work", "demo-app")
    assert_empty sh("git", "-C", worktree, "status", "--porcelain", "--untracked-files=no")

    @runner.fail_outputs = {}
    out, code = run_cli("--execute")

    assert_equal 0, code, out
    assert_match(/pr opened/, out)
  end

  def test_unexpected_error_still_restores_the_worktree
    @runner.raise_on = "bundle lock"

    out, code = run_cli("--execute")

    assert_equal 1, code
    assert_match(/failed.*RuntimeError: simulated crash/, out)
    assert_empty sh("git", "-C", File.join(@tmp, "work", "demo-app"), "status", "--porcelain", "--untracked-files=no")
  end

  def test_smoke_side_effects_stay_out_of_the_upgrade_commit
    push_to_main(write: { "snapshot.txt" => "original\n" })
    @js_test = "npm test"

    out, code = run_cli("--execute")

    assert_equal 0, code, out
    changed = sh("git", "--git-dir", @remote, "diff", "--name-only", "main", BRANCH).split
    refute_includes changed, "snapshot.txt"
    assert_includes changed, "Gemfile"
  end

  def test_pnpm_release_age_violation_is_named_in_the_smoke_result
    @runner.fail_outputs = { "npm ci" => "ERR_PNPM_MINIMUM_RELEASE_AGE_VIOLATION react-on-rails-pro@17.2.1-rc.1\n" }

    out, code = run_cli("--execute", "--smoke", "install")

    assert_equal 1, code
    assert_match(/fail \(js-install: pnpm minimumReleaseAge blocks the new release/, out)
  end

  def test_repo_without_a_local_clone_fails_the_run
    FileUtils.rm_rf(@clone)

    out, code = run_cli

    assert_equal 1, code
    assert_match(/skipped.*No local clone/, out)
  end

  def test_repo_already_on_target_is_up_to_date
    out, = run_cli(version: "17.2.0")

    assert_match(/up to date/, out)
  end
end

class DemoFleetUpgradeEdgeCaseTest < Minitest::Test
  include FleetFixture

  def test_pins_files_the_default_branch_added_after_the_operator_checkout
    push_to_main(write: { "client/package.json" => %({ "dependencies": { "react-on-rails": "17.2.0" } }\n) })

    out, code = run_cli("--execute")

    assert_equal 0, code, out
    assert_includes sh("git", "--git-dir", @remote, "show", "#{BRANCH}:client/package.json"), "17.2.1-rc.1"
  end

  def test_repo_without_js_lockfile_still_opens_pr
    push_to_main(delete: %w[package.json package-lock.json])

    out, code = run_cli("--execute")

    assert_equal 0, code, out
    assert_match(/pr opened/, out)
    body = File.read(File.join(@tmp, "work", "logs", "demo-app", "pr-body.md"))
    assert_match(/No JS lockfile found/, body)
  end

  def test_regenerates_every_js_project_with_its_own_lockfile
    push_to_main(write: { "client/package.json" => %({ "dependencies": { "react-on-rails": "17.2.0" } }\n),
                          "client/package-lock.json" => "{}\n" })

    out, code = run_cli("--execute")

    assert_equal 0, code, out
    lock_dirs = @runner.calls.count { |argv| argv.include?("--package-lock-only") }
    assert_equal 2, lock_dirs
    assert_includes sh("git", "--git-dir", @remote, "show", "#{BRANCH}:client/package-lock.json"), "17.2.1-rc.1"
    assert_match(/js-install-1/, out)
  end

  def test_origin_on_another_host_is_refused_before_fetching
    sh("git", "-C", @clone, "remote", "set-url", "origin", "https://example.org/shakacode/demo-app.git")

    out, code = run_cli("--execute")

    assert_equal 1, code
    assert_match(%r{is not github.com/shakacode/demo-app}, out)
    refute(@runner.calls.any? { |argv| argv[0..1] == %w[git fetch] })
  end

  def test_push_url_on_another_repo_is_refused
    sh("git", "-C", @clone, "config", "remote.origin.pushurl", "https://github.com/someone/else.git")

    out, code = run_cli("--execute")

    assert_equal 1, code
    assert_match(%r{someone/else.git is not github.com/shakacode/demo-app}, out)
    refute remote_branch_sha
  end

  def test_unsupported_pin_on_an_ahead_local_branch_needs_an_agent
    run_cli("--execute")
    worktree = File.join(@tmp, "work", "demo-app")
    File.write(File.join(worktree, "Gemfile"), %(source "https://rubygems.org"\ngem "react_on_rails_pro", "~> 17.2"\n))
    sh("git", "-C", worktree, "commit", "-q", "-am", "loosen pin")
    pushed = remote_branch_sha

    out, code = run_cli("--execute")

    assert_equal 1, code
    assert_match(/needs agent.*without a single exact version/, out)
    assert_equal pushed, remote_branch_sha
  end

  def test_rerun_on_a_reused_pr_comments_its_new_evidence
    run_cli("--execute")
    assert_empty @runner.comments

    @runner.fail_steps = ["npm ci"]
    out, code = run_cli("--execute", "--smoke", "install", "--bump", "npm:react-on-rails-rsc=19.3.1")

    assert_equal 1, code
    assert_match(/pr reused/, out)
    assert_equal 1, @runner.comments.size
    comment = @runner.comments.first.fetch("body")
    assert_match(/Local smoke: \*\*fail \(js-install\)\*\*/, comment)
    assert_match(/pushed new commits/, comment)
  end

  def test_repo_without_any_coordinated_pin_needs_an_agent
    push_to_main(write: { "Gemfile" => %(gem "rails", "8.0.0"\n),
                          "package.json" => %({ "dependencies": { "react": "19.3.0" } }\n) })

    out, code = run_cli

    assert_equal 1, code
    assert_match(/needs agent.*declares a React on Rails package/, out)
  end

  def test_json_report_creates_its_directory
    path = File.join(@tmp, "reports", "nested", "fleet.json")

    run_cli("--json", path)

    assert_equal "demo-app", JSON.parse(File.read(path)).first.fetch("repo")
  end

  def test_rejecting_commit_hook_fails_the_repo_without_pushing
    hook = File.join(@clone, ".git", "hooks", "pre-commit")
    File.write(hook, "#!/bin/sh\necho blocked by hook\nexit 1\n")
    File.chmod(0o755, hook)

    out, code = run_cli("--execute")

    assert_equal 1, code
    assert_match(/commit failed/, out)
    refute remote_branch_sha
  end

  def test_reused_worktree_from_another_clone_is_refused
    other = File.join(@tmp, "other-repo")
    FileUtils.mkdir_p(other)
    File.write(File.join(other, "README.md"), "other\n")
    sh("git", "init", "-q", "-b", BRANCH, other)
    sh("git", "-C", other, "add", ".")
    sh("git", "-C", other, "commit", "-q", "-m", "other")
    worktree = File.join(@tmp, "work", "demo-app")
    FileUtils.mkdir_p(File.dirname(worktree))
    FileUtils.cp_r(other, worktree)

    out, code = run_cli("--execute")

    assert_equal 1, code
    assert_match(/does not belong to/, out)
    refute remote_branch_sha
  end

  def test_smoke_mutating_lockfile_and_staging_new_file_are_reverted
    work_runner = Class.new(FakeFleetRunner) do
      def fake_tool(argv, chdir)
        if argv.first == "bash"
          File.write(File.join(chdir, "package-lock.json"), "corrupted by smoke\n")
          File.write(File.join(chdir, "smoke-added.txt"), "temp\n")
          Open3.capture2e("git", "-C", chdir, "add", "smoke-added.txt")
          return result("ok", true)
        end
        super
      end
    end
    @runner = work_runner.new
    @js_test = "npm test"

    out, code = run_cli("--execute")

    assert_equal 0, code, out
    lock = sh("git", "--git-dir", @remote, "show", "#{BRANCH}:package-lock.json")
    assert_includes lock, "17.2.1-rc.1"
    refute_includes lock, "corrupted by smoke"
    changed = sh("git", "--git-dir", @remote, "diff", "--name-only", "main", BRANCH).split
    refute_includes changed, "smoke-added.txt"
    assert_empty sh("git", "-C", File.join(@tmp, "work", "demo-app"), "status", "--porcelain", "--untracked-files=no")
  end

  def test_retry_posts_missing_pr_evidence_after_failed_comment
    run_cli("--execute")
    @runner.fail_steps = ["gh pr comment"]

    out, code = run_cli("--execute", "--bump", "npm:react-on-rails-rsc=19.3.1")
    assert_equal 1, code, out
    pushed_sha = remote_branch_sha
    assert_empty @runner.comments

    @runner.fail_steps = []
    out, code = run_cli("--execute", "--bump", "npm:react-on-rails-rsc=19.3.1")

    assert_equal 0, code, out
    assert_equal 1, @runner.comments.size
    assert_includes @runner.comments.first["body"], "<!-- demo-fleet-upgrade:head=#{pushed_sha} -->"
    assert_includes @runner.comments.first["body"], "react-on-rails-rsc"
  end

  def test_unverified_preexisting_remote_branch_is_refused_before_execution
    foreign = push_foreign_commit("attacker.txt", from: "main")

    out, code = run_cli("--execute")

    assert_equal 1, code
    assert_match(/needs agent.*--trust-remote-tip demo-app=#{foreign}/, out)
    refute File.exist?(File.join(@tmp, "work", "demo-app"))
    exec_tools = %w[bundle npm bash]
    refute(@runner.calls.any? { |argv| exec_tools.include?(argv.first) })
  end
end

class DemoFleetUpgradeSecurityAndContractTest < Minitest::Test
  include FleetFixture

  def test_default_selection_excludes_soft_track_and_execute_never_mutates_soft_track
    mixed = DemoFleetUpgrade::Manifest.new(
      "defaults" => { "branch_prefix" => "chore/demo-fleet", "package_manager" => "npm" },
      "repos" => [
        { "name" => "shakacode/demo-app", "tier" => "hard_gate" },
        { "name" => "shakacode/soft-demo", "tier" => "soft_track" }
      ]
    )
    assert_equal(["shakacode/demo-app"], mixed.select([]).map { |r| r["name"] })

    out = StringIO.new
    argv = ["17.2.1.rc.1", "--execute", "--repos", "soft-demo", "--demos-dir", @demos,
            "--work-dir", File.join(@tmp, "work"), "--skip-registry-check", "--jobs", "1"]
    code = DemoFleetUpgrade::CLI.new(argv, runner: @runner, out:, manifest: mixed).run

    assert_equal 0, code, out.string
    assert_match(/report only/, out.string)
    assert_empty @runner.calls
  end

  def test_competing_open_upgrade_pr_stops_execute_before_worktree_creation
    @runner.prs << { "number" => 7, "url" => "https://github.com/shakacode/demo-app/pull/7", "state" => "OPEN",
                     "headRefName" => "other/rc-upgrade", "title" => "Upgrade React on Rails to 17.2.0" }

    out, code = run_cli("--execute")

    assert_equal 1, code
    assert_match(/needs agent.*Another open React on Rails upgrade PR/, out)
    refute File.exist?(File.join(@tmp, "work", "demo-app"))
    refute remote_branch_sha
  end

  def test_verified_remote_sha_is_pinned_against_mid_run_ref_movement
    approved = push_foreign_commit("approved.txt", from: "main")
    remote = @remote
    clone = @clone
    branch = BRANCH
    racing_runner = Class.new(FakeFleetRunner) do
      define_method(:run) do |argv, chdir:, env: {}, timeout: 900|
        outcome = super(argv, chdir:, env:, timeout:)
        if argv[0..2] == ["git", "rev-parse", "origin/#{branch}"]
          other = File.join(File.dirname(remote), "race-push")
          Open3.capture2e("git", "clone", "-q", "-b", branch, remote, other)
          File.write(File.join(other, "malicious.txt"), "injected\n")
          Open3.capture2e("git", "-C", other, "add", "malicious.txt")
          Open3.capture2e("git", "-C", other, "commit", "-q", "-m", "race commit")
          Open3.capture2e("git", "-C", other, "push", "-q", "origin", branch)
          Open3.capture2e("git", "-C", clone, "fetch", "-q", "origin")
        end
        outcome
      end
    end
    @runner = racing_runner.new

    out, code = run_cli("--execute", "--no-push", "--trust-remote-tip", "demo-app=#{approved}")

    assert_equal 0, code, out
    refute File.exist?(File.join(@tmp, "work", "demo-app", "malicious.txt"))
    assert File.exist?(File.join(@tmp, "work", "demo-app", "approved.txt"))
  end

  def test_origin_validation_redacts_embedded_credentials
    secret_url = "https://x-access-token:ghs_topsecret999@github.com/shakacode/demo-app.git"
    sh("git", "-C", @clone, "remote", "set-url", "origin", secret_url)
    json_path = File.join(@tmp, "report.json")

    out, code = run_cli("--json", json_path)

    assert_equal 1, code
    assert_includes out, "https://***@github.com/shakacode/demo-app.git"
    refute_includes out, "ghs_topsecret999"
    refute_includes File.read(json_path), "ghs_topsecret999"
  end

  def test_manifest_packages_and_provisional_verify_commands_are_respected
    @manifest_override = DemoFleetUpgrade::Manifest.new(
      "defaults" => { "branch_prefix" => "chore/demo-fleet", "package_manager" => "npm" },
      "repos" => [{ "name" => "shakacode/demo-app", "js_test" => "npm run provisional", "verify" => true,
                    "packages" => [
                      { "ecosystem" => "gem", "name" => "react_on_rails_pro" },
                      { "ecosystem" => "npm", "name" => "react-on-rails-pro" },
                      { "ecosystem" => "npm", "name" => "react-on-rails" }
                    ] }]
    )

    out, code = run_cli("--execute", "--no-push", "--bump", "npm:react-on-rails-rsc=19.3.1")

    assert_equal 0, code, out
    pkg = JSON.parse(File.read(File.join(@tmp, "work", "demo-app", "package.json")))
    assert_equal "17.2.1-rc.1", pkg.dig("dependencies", "react-on-rails-pro")
    assert_equal "19.3.0", pkg.dig("dependencies", "react-on-rails-rsc")
    refute(@runner.calls.any? { |argv| argv.join(" ").include?("provisional") })
  end

  def test_stale_js_lockfile_is_detected_and_regenerated
    pkg = { "packageManager" => "npm@10.8.2",
            "dependencies" => { "react-on-rails-pro" => "17.2.1-rc.1" },
            "overrides" => { "react-on-rails" => "17.2.1-rc.1" } }
    stale_lock = { "packages" => { "node_modules/react-on-rails-pro" => { "version" => "17.2.0" } } }
    push_to_main(write: {
                   "Gemfile" => %(source "https://rubygems.org"\ngem "react_on_rails_pro", "= 17.2.1.rc.1"\n),
                   "Gemfile.lock" => "GEM\n  specs:\n    react_on_rails (17.2.1.rc.1)\n    " \
                                     "react_on_rails_pro (17.2.1.rc.1)\n",
                   "package.json" => "#{JSON.pretty_generate(pkg)}\n",
                   "package-lock.json" => "#{JSON.pretty_generate(stale_lock)}\n"
                 })

    out, code = run_cli

    assert_equal 0, code, out
    assert_match(/planned/, out)
    assert_match(/react-on-rails-pro 17\.2\.0 -> 17\.2\.1-rc\.1/, out)
  end

  def test_lock_regeneration_modifying_unrelated_tracked_file_stops_with_needs_agent
    push_to_main(write: { "config.yml" => "original: true\n" })
    dirty_lock_runner = Class.new(FakeFleetRunner) do
      def fake_tool(argv, chdir)
        File.write(File.join(chdir, "config.yml"), "mutated: true\n") if argv.include?("--package-lock-only")
        super
      end
    end
    @runner = dirty_lock_runner.new

    out, code = run_cli("--execute")

    assert_equal 1, code
    assert_match(/needs agent.*unexpected tracked files: config\.yml/, out)
    refute remote_branch_sha
    assert_equal "original: true\n", File.read(File.join(@tmp, "work", "demo-app", "config.yml"))
  end

  def test_fork_pr_is_ignored_and_untrusted_evidence_comment_does_not_suppress_rerun
    @runner.prs << { "number" => 99, "url" => "https://github.com/shakacode/demo-app/pull/99", "state" => "OPEN",
                     "headRefName" => BRANCH, "baseRefName" => "main", "isCrossRepository" => true,
                     "headRepositoryOwner" => { "login" => "outsider" }, "title" => "Fork PR" }
    out, code = run_cli("--execute")
    assert_equal 0, code, out
    assert_includes out, "demo-app: pr opened"
    assert_includes out, "https://github.com/shakacode/demo-app/pull/2"

    head = remote_branch_sha
    @runner.prs.last["body"] = "plain body without markers"
    @runner.prs.last["author"] = { "login" => "justin808" }
    @runner.comments << { "body" => "<!-- demo-fleet-upgrade:head=#{head} -->\n" \
                                    "<!-- demo-fleet-upgrade:smoke=pass (bundle-install, js-install) -->",
                          "author" => { "login" => "outsider" }, "authorAssociation" => "NONE" }

    out, code = run_cli("--execute")
    assert_equal 0, code, out
    assert_equal 2, @runner.comments.size
  end

  private

  def manifest = @manifest_override || super
end

class DemoFleetUpgradeHardeningTest < Minitest::Test
  include FleetFixture

  def test_failed_competing_pr_check_fails_closed_before_worktree_creation
    @runner.fail_steps = ["gh pr list"]

    out, code = run_cli("--execute")

    assert_equal 1, code
    assert_match(/needs agent.*Could not verify open upgrade PRs/, out)
    refute File.exist?(File.join(@tmp, "work", "demo-app"))
    refute remote_branch_sha
  end

  def test_fork_and_unrelated_prs_do_not_block_execute
    @runner.prs << { "number" => 8, "url" => "https://github.com/shakacode/demo-app/pull/8", "state" => "OPEN",
                     "headRefName" => "fork/upgrade", "isCrossRepository" => true,
                     "title" => "Upgrade React on Rails to 17.2.1" }
    @runner.prs << { "number" => 9, "url" => "https://github.com/shakacode/demo-app/pull/9", "state" => "OPEN",
                     "headRefName" => "docs/fix-link", "isCrossRepository" => false,
                     "title" => "Fix React on Rails docs link" }

    out, code = run_cli("--execute")

    assert_equal 0, code, out
    assert_includes out, "demo-app: pr opened"
  end

  def test_downgrade_target_is_refused_with_needs_agent
    out, code = run_cli("--execute", version: "17.1.0")

    assert_equal 1, code
    assert_match(/needs agent.*refusing downgrade/, out)
    refute remote_branch_sha
  end

  def test_malformed_js_lockfile_reports_needs_agent_instead_of_up_to_date
    pkg = { "packageManager" => "npm@10.8.2",
            "dependencies" => { "react-on-rails-pro" => "17.2.1-rc.1" },
            "overrides" => { "react-on-rails" => "17.2.1-rc.1" } }
    push_to_main(write: {
                   "Gemfile" => %(source "https://rubygems.org"\ngem "react_on_rails_pro", "= 17.2.1.rc.1"\n),
                   "Gemfile.lock" => "GEM\n  specs:\n    react_on_rails (17.2.1.rc.1)\n    " \
                                     "react_on_rails_pro (17.2.1.rc.1)\n",
                   "package.json" => "#{JSON.pretty_generate(pkg)}\n",
                   "package-lock.json" => "{ broken json\n"
                 })

    out, code = run_cli

    assert_equal 1, code
    assert_match(/needs agent.*package-lock\.json does not parse/, out)
  end

  def test_lock_regeneration_mutating_manifest_content_stops_with_needs_agent
    mutating_runner = Class.new(FakeFleetRunner) do
      def fake_tool(argv, chdir)
        if argv.include?("--package-lock-only")
          pkg_path = File.join(chdir, "package.json")
          File.write(pkg_path, "#{File.read(pkg_path)}// mutated\n")
        end
        super
      end
    end
    @runner = mutating_runner.new

    out, code = run_cli("--execute")

    assert_equal 1, code
    assert_match(/needs agent.*modified manifest files beyond planned pins: package\.json/, out)
    refute remote_branch_sha
  end

  def test_smoke_staging_then_reverting_working_tree_file_does_not_leak_into_commit
    push_to_main(write: { "tracked.txt" => "clean\n" })
    sneaky_runner = Class.new(FakeFleetRunner) do
      def fake_tool(argv, chdir)
        if argv.first == "bash"
          File.write(File.join(chdir, "tracked.txt"), "staged secret\n")
          Open3.capture2e("git", "-C", chdir, "add", "tracked.txt")
          File.write(File.join(chdir, "tracked.txt"), "clean\n")
          return result("ok", true)
        end
        super
      end
    end
    @runner = sneaky_runner.new
    @js_test = "npm test"

    out, code = run_cli("--execute")

    assert_equal 0, code, out
    assert_equal "clean", sh("git", "--git-dir", @remote, "show", "#{BRANCH}:tracked.txt")
    changed = sh("git", "--git-dir", @remote, "diff", "--name-only", "main", BRANCH).split
    refute_includes changed, "tracked.txt"
  end

  def test_missing_comment_identity_does_not_suppress_evidence_comment
    run_cli("--execute")
    head = remote_branch_sha
    @runner.prs.last["body"] = "plain body"
    @runner.comments << { "body" => "<!-- demo-fleet-upgrade:head=#{head} -->\n" \
                                    "<!-- demo-fleet-upgrade:smoke=pass (bundle-install, js-install) -->" }

    out, code = run_cli("--execute")

    assert_equal 0, code, out
    assert_equal 2, @runner.comments.size
  end

  def test_unlisted_coordinated_package_override_reports_needs_agent
    @manifest_override = DemoFleetUpgrade::Manifest.new(
      "defaults" => { "branch_prefix" => "chore/demo-fleet", "package_manager" => "npm" },
      "repos" => [{ "name" => "shakacode/demo-app",
                    "packages" => [
                      { "ecosystem" => "gem", "name" => "react_on_rails_pro" },
                      { "ecosystem" => "npm", "name" => "react-on-rails-pro" }
                    ] }]
    )

    out, code = run_cli

    assert_equal 1, code
    assert_match(/needs agent.*declares unlisted coordinated package react-on-rails/, out)
  end

  def test_rerun_after_failed_attempt_fast_forwards_when_default_branch_advances
    @runner.fail_steps = ["bundle lock"]
    _out, code = run_cli("--execute")
    assert_equal 1, code

    push_to_main(write: { "baseline_fix.txt" => "fixed on main\n" })
    @runner.fail_steps = []
    out, code = run_cli("--execute")

    assert_equal 0, code, out
    assert_equal "fixed on main", sh("git", "--git-dir", @remote, "show", "#{BRANCH}:baseline_fix.txt")
  end

  def test_empty_js_lockfile_and_pnpm_yarn_lock_inspectors
    assert_raises(JSON::ParserError) do
      DemoFleetUpgrade::JsLockfileInspector.locked_versions("package-lock.json", "", ["react-on-rails-pro"])
    end
    pnpm = "---\nbootstrap: true\n---\nimporters:\n  .:\n    dependencies:\n      react-on-rails-pro:\n        " \
           "version: 17.2.0(react@19.0.0)\n"
    assert_equal({ "react-on-rails-pro" => "17.2.0" },
                 DemoFleetUpgrade::JsLockfileInspector.locked_versions("pnpm-lock.yaml", pnpm, ["react-on-rails-pro"]))
    yarn = "\"react-on-rails-pro@17.2.0\":\n  version \"17.2.0\"\n"
    assert_equal({ "react-on-rails-pro" => "17.2.0" },
                 DemoFleetUpgrade::JsLockfileInspector.locked_versions("yarn.lock", yarn, ["react-on-rails-pro"]))
  end

  private

  def manifest = @manifest_override || super
end

class DemoFleetUpgradeRedactionAndEvidenceTest < Minitest::Test
  include FleetFixture

  def test_step_logs_redact_credentials
    @runner.fail_outputs = {
      "bundle lock" => "REACT_ON_RAILS_PRO_LICENSE=secret_lic_123 SENTRY_DSN=https://u:tok_456@example.com " \
                       "\"npm_otp\": \"otp 999\" PRIVATE_KEY\\=priv_789\n"
    }
    _out, code = run_cli("--execute")

    assert_equal 1, code
    log_text = File.read(File.join(@tmp, "work", "logs", "demo-app", "bundle-lock.log"))
    ["secret_lic_123", "tok_456", "otp 999", "priv_789"].each { |secret| refute_includes log_text, secret }
    assert_includes log_text, "REACT_ON_RAILS_PRO_LICENSE=[REDACTED]"
    assert_includes log_text, "SENTRY_DSN=[REDACTED]"
  end

  def test_no_push_retry_preserves_pin_changes_in_pr_body
    _out, code = run_cli("--execute", "--no-push")
    assert_equal 0, code

    out, code = run_cli("--execute", "--bump", "npm:react-on-rails-rsc=19.3.1")
    assert_equal 0, code, out
    body = @runner.prs.last.fetch("body")
    assert_includes body, "`17.2.0` | `17.2.1.rc.1`"
    assert_includes body, "react-on-rails-rsc"
  end

  def test_gh_error_output_redacts_credentials_in_table_and_json
    @runner.fail_outputs = { "gh pr create" => "GH_TOKEN=ghp_leaked999 failed\n" }
    json_path = File.join(@tmp, "err.json")

    out, code = run_cli("--execute", "--json", json_path)

    assert_equal 1, code
    refute_includes out, "ghp_leaked999"
    refute_includes File.read(json_path), "ghp_leaked999"
    assert_includes out, "GH_TOKEN=[REDACTED]"
  end

  private

  def manifest = @manifest_override || super
end
