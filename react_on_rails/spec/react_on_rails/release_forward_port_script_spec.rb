# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require_relative "spec_helper"

release_forward_port_script = File.expand_path("../../../script/release-forward-port", __dir__)
# Guard against re-loading when this spec file is required more than once. The
# helper constant is defined only by script/release-forward-port.
load release_forward_port_script unless defined?(ReleaseForwardPort)

RSpec.describe "script/release-forward-port" do
  let(:repo_root) { File.expand_path("../../..", __dir__) }
  let(:script_path) { File.join(repo_root, "script/release-forward-port") }

  def git_env
    {
      "GIT_CONFIG_COUNT" => "0",
      "GIT_CONFIG_GLOBAL" => File::NULL,
      "GIT_CONFIG_NOSYSTEM" => "1"
    }
  end

  def git(repo, *args)
    stdout, stderr, status = Open3.capture3(git_env, "git", *args, chdir: repo)
    raise "git #{args.join(' ')} failed: #{stderr}#{stdout}" unless status.success?

    stdout
  end

  def write_file(repo, path, contents)
    full_path = File.join(repo, path)
    FileUtils.mkdir_p(File.dirname(full_path))
    File.write(full_path, contents)
  end

  def write_binary_file(repo, path, contents)
    full_path = File.join(repo, path)
    FileUtils.mkdir_p(File.dirname(full_path))
    File.binwrite(full_path, contents)
  end

  def executable_file?(repo, path)
    (File.stat(File.join(repo, path)).mode & 0o111).positive?
  end

  def commit_all(repo, message)
    git(repo, "add", ".")
    git(repo, "commit", "--no-gpg-sign", "-m", message)
    git(repo, "rev-parse", "HEAD").strip
  end

  def run_script(repo, *args, env: {})
    Open3.capture3(git_env.merge(env), RbConfig.ruby, script_path, *args, chdir: repo)
  end

  def run_script_from_repo_root(*args)
    Open3.capture3(git_env, RbConfig.ruby, script_path, *args, chdir: repo_root)
  end

  def documented_bash_snippet(marker)
    runbook = File.read(File.join(repo_root, "internal/contributor-info/release-train-runbook.md"))
    snippets = runbook.to_enum(:scan, /```bash\n(.*?)\n[ \t]*```/m).map { Regexp.last_match(1) }
    snippet = snippets.find { |candidate| candidate.lstrip.start_with?(marker) }
    raise "documented bash snippet starting with #{marker.inspect} is missing" unless snippet

    indent = snippet[/\A[ \t]*/]
    snippet.lines.map { |line| line.delete_prefix(indent) }.join
  end

  def documented_bash_snippet_containing(fragment)
    runbook = File.read(File.join(repo_root, "internal/contributor-info/release-train-runbook.md"))
    snippets = runbook.to_enum(:scan, /```bash\n(.*?)\n[ \t]*```/m).map { Regexp.last_match(1) }
    snippet = snippets.find { |candidate| candidate.include?(fragment) }
    raise "documented bash snippet containing #{fragment.inspect} is missing" unless snippet

    indent = snippet[/\A[ \t]*/]
    snippet.lines.map { |line| line.delete_prefix(indent) }.join
  end

  def documented_closeout_merge_snippet
    documented_bash_snippet('CLOSEOUT_PR="${CLOSEOUT_PR:?set the closeout PR number or URL}"')
  end

  def documented_release_line_variables_snippet
    documented_bash_snippet('if [ "${RELEASE_VERSION+x}" = x ] || [ "${RELEASE_BRANCH+x}" = x ]; then')
  end

  def documented_backport_merge_snippet
    documented_bash_snippet('BACKPORT_PR="${BACKPORT_PR:?set the backport PR number or URL}"')
  end

  def documented_release_branch_creation_snippet
    documented_bash_snippet('git fetch --prune origin "+refs/heads/main:refs/remotes/origin/main"')
  end

  def documented_manual_closeout_snippet
    documented_bash_snippet("# After v17.0.0 is published and the GitHub release exists:")
  end

  def documented_release_start_preview_snippet
    documented_bash_snippet_containing("release:start[")
  end

  def documented_release_finish_promote_preview_snippet
    documented_bash_snippet_containing("script/release-finish promote")
  end

  def documented_release_finish_closeout_preview_snippet
    documented_bash_snippet_containing("script/release-finish close-out")
  end

  def write_release_lifecycle_stubs(tmpdir)
    script_dir = File.join(tmpdir, "script")
    FileUtils.mkdir_p(script_dir)
    forward_port_path = File.join(script_dir, "release-forward-port")
    File.write(
      forward_port_path,
      <<~BASH
        #!/bin/bash
        printf 'release-forward-port\\0' >>"${LIFECYCLE_TEST_CALLS}"
        printf '%s\\0' "$@" >>"${LIFECYCLE_TEST_CALLS}"
        printf '%s\n' "${LIFECYCLE_TEST_FORWARD_PORT_PLAN}"
      BASH
    )
    FileUtils.chmod(0o755, forward_port_path)

    write_release_finish_lifecycle_stub(script_dir)
  end

  def write_release_finish_lifecycle_stub(script_dir)
    release_finish_path = File.join(script_dir, "release-finish")
    File.write(
      release_finish_path,
      <<~BASH
        #!/bin/bash
        printf 'release-finish\\0' >>"${LIFECYCLE_TEST_CALLS}"
        printf '%s\\0' "$@" >>"${LIFECYCLE_TEST_CALLS}"
      BASH
    )
    FileUtils.chmod(0o755, release_finish_path)
  end

  def release_lifecycle_command_stubs
    <<~BASH
      record_call() {
        printf '%s\\0' "$1" >>"${LIFECYCLE_TEST_CALLS}"
        shift
        printf '%s\\0' "$@" >>"${LIFECYCLE_TEST_CALLS}"
      }

      bundle() {
        record_call bundle "$@"
      }

      gh() {
        record_call gh "$@"
        case "$1 $2" in
          "pr view") printf '%s\n' "${LIFECYCLE_TEST_PR_JSON}" ;;
          "api graphql")
            printf '%s\\0' "$@" >"${LIFECYCLE_TEST_MUTATION_ARGS}"
            printf '%s\n' '{"data":{"mergePullRequest":{"pullRequest":{"merged":true}}}}'
            ;;
          *) printf 'unexpected gh invocation: %s\n' "$*" >&2; return 64 ;;
        esac
      }
    BASH
  end

  def release_lifecycle_git_stub
    <<~BASH
      git() {
        record_call git "$@"
        case "$1 $2" in
          "fetch --prune"|"fetch origin"|"switch main"|"switch -c"|"checkout main"|"checkout -b"|\
          "pull --rebase"|"push --atomic"|"push --force-with-lease="*|"push -u"|"diff --check"|\
          "add CHANGELOG.md"|"commit -m") return 0 ;;
          "status --porcelain") return 0 ;;
          "rev-parse origin/main"|"rev-parse refs/remotes/origin/main^{commit}"|"rev-parse HEAD")
            printf '%s\n' "${LIFECYCLE_TEST_BASE_OID}" ;;
          "rev-parse origin/release/"*|"rev-parse refs/remotes/origin/release/"*)
            printf '%s\n' "${LIFECYCLE_TEST_RELEASE_OID}" ;;
          "cat-file -e") test "${LIFECYCLE_TEST_SOURCE_EXISTS}" = true ;;
          "merge-base --is-ancestor") test "${LIFECYCLE_TEST_SOURCE_ANCESTOR}" = true ;;
          "log -1") printf '%s\n' "${LIFECYCLE_TEST_CHANGELOG_OID}" ;;
          "ls-remote --exit-code") return 2 ;;
          *) printf 'unexpected git invocation: %s\n' "$*" >&2; return 64 ;;
        esac
      }
    BASH
  end

  def release_lifecycle_harness(operation_snippet)
    indented_bootstrap = documented_release_line_variables_snippet.lines.map { |line| "  #{line}" }.join
    indented_operation = operation_snippet.lines.map { |line| "  #{line}" }.join
    <<~BASH
      set -u

      #{release_lifecycle_command_stubs}
      #{release_lifecycle_git_stub}

      bootstrap_release_line() {
      #{indented_bootstrap}
      }

      run_operation() {
      #{indented_operation}
      }

      bootstrap_release_line
      bootstrap_status=$?
      test "${bootstrap_status}" -eq 0 || exit "${bootstrap_status}"
      run_operation
    BASH
  end

  def run_documented_release_lifecycle(operation_snippet, environment = {})
    Dir.mktmpdir("release-lifecycle-runbook") do |tmpdir|
      write_release_lifecycle_stubs(tmpdir)
      calls_path = File.join(tmpdir, "calls")
      mutation_arguments_path = File.join(tmpdir, "mutation-arguments")
      defaults = {
        "BUNDLE_GEMFILE" => nil,
        "RELEASE_BRANCH" => nil,
        "RELEASE_BRANCH_INPUT" => nil,
        "RELEASE_VERSION" => nil,
        "RELEASE_VERSION_INPUT" => "17.0.0",
        "RUBYLIB" => nil,
        "RUBYOPT" => nil,
        "LIFECYCLE_TEST_BASE_OID" => "b" * 40,
        "LIFECYCLE_TEST_RELEASE_OID" => "e" * 40,
        "LIFECYCLE_TEST_CHANGELOG_OID" => "c" * 40,
        "LIFECYCLE_TEST_SOURCE_EXISTS" => "true",
        "LIFECYCLE_TEST_SOURCE_ANCESTOR" => "true",
        "LIFECYCLE_TEST_FORWARD_PORT_PLAN" => "PICK #{'d' * 12} Forward-port release fix (#123)",
        "LIFECYCLE_TEST_PR_JSON" => "{}",
        "MANUAL_CLOSEOUT_ACK_SHA" => "d" * 40,
        "MANUAL_CLOSEOUT_CHANGELOG_SOURCE_SHA" => "c" * 40,
        "LIFECYCLE_TEST_CALLS" => calls_path,
        "LIFECYCLE_TEST_MUTATION_ARGS" => mutation_arguments_path
      }
      stdout, stderr, status = Open3.capture3(
        defaults.merge(environment),
        "/bin/bash",
        stdin_data: release_lifecycle_harness(operation_snippet),
        chdir: tmpdir
      )
      mutation_arguments =
        File.exist?(mutation_arguments_path) ? File.binread(mutation_arguments_path).split("\0") : []
      calls = File.exist?(calls_path) ? File.binread(calls_path).split("\0") : []

      [stdout, stderr, status, mutation_arguments, calls]
    end
  end

  def run_documented_release_line_variables(extra_script, release_version: "17.0.0", environment: {})
    run_documented_release_lifecycle(
      extra_script,
      { "RELEASE_VERSION_INPUT" => release_version }.merge(environment)
    ).first(3)
  end

  def run_documented_closeout_merge(
    method:,
    release_version: "17.0.0",
    source_changelog_oid: nil,
    source_release_sha: "d" * 40,
    pr_number: 999,
    lease_version: "17.0.0",
    latest_changelog_oid: source_changelog_oid || ("c" * 40),
    forward_port_plan: "PICK #{source_release_sha[0, 12]} Forward-port release fix (#123)",
    source_exists: true,
    source_ancestor: true,
    pr_commits: nil
  )
    head_oid = "a" * 40
    base_oid = "b" * 40
    pr_json = JSON.generate(
      id: "PR_node_id",
      number: pr_number,
      baseRefName: "main",
      baseRefOid: base_oid,
      headRefOid: head_oid,
      commits: pr_commits || [
        {
          oid: head_oid,
          messageBody: "(cherry picked from commit #{source_release_sha})"
        }
      ]
    )
    run_documented_release_lifecycle(
      documented_closeout_merge_snippet,
      {
        "CLOSEOUT_PR" => "https://github.com/shakacode/react_on_rails/pull/#{pr_number}",
        "CLOSEOUT_MERGE_METHOD" => method,
        "RELEASE_VERSION_INPUT" => lease_version,
        "CLOSEOUT_SOURCE_RELEASE_SHA" => source_release_sha,
        "CLOSEOUT_VALIDATED_HEAD_OID" => head_oid,
        "CLOSEOUT_VALIDATED_BASE_OID" => base_oid,
        "LIFECYCLE_TEST_BASE_OID" => base_oid,
        "LIFECYCLE_TEST_RELEASE_OID" => "e" * 40,
        "LIFECYCLE_TEST_CHANGELOG_OID" => latest_changelog_oid,
        "LIFECYCLE_TEST_FORWARD_PORT_PLAN" => forward_port_plan,
        "LIFECYCLE_TEST_SOURCE_EXISTS" => source_exists.to_s,
        "LIFECYCLE_TEST_SOURCE_ANCESTOR" => source_ancestor.to_s,
        "LIFECYCLE_TEST_PR_JSON" => pr_json
      }.tap do |environment|
        environment["CLOSEOUT_RELEASE_VERSION"] = release_version if release_version
        environment["CLOSEOUT_SOURCE_CHANGELOG_OID"] = source_changelog_oid if source_changelog_oid
      end
    )
  end

  def run_documented_backport_merge(
    release_version:,
    release_branch:,
    lease_version: release_version
  )
    head_oid = "a" * 40
    base_oid = "b" * 40
    main_oid = "c" * 40
    source_sha = "d" * 40
    run_documented_release_lifecycle(
      documented_backport_merge_snippet,
      {
        "RELEASE_VERSION_INPUT" => lease_version,
        "BACKPORT_RELEASE_VERSION" => release_version,
        "BACKPORT_PR" => "999",
        "BACKPORT_RELEASE_BRANCH" => release_branch,
        "BACKPORT_VALIDATED_HEAD_OID" => head_oid,
        "BACKPORT_VALIDATED_BASE_OID" => base_oid,
        "BACKPORT_VALIDATED_MAIN_OID" => main_oid,
        "BACKPORT_SOURCE_SHA" => source_sha,
        "BACKPORT_SOURCE_AUDIT_RESULT" => "live-not-reverted-not-superseded:#{main_oid}",
        "BACKPORT_COMMIT_HEADLINE" => "Backport release fix (#999)",
        "BACKPORT_COMMIT_BODY" => "(cherry picked from commit #{source_sha})",
        "LIFECYCLE_TEST_BASE_OID" => main_oid,
        "LIFECYCLE_TEST_RELEASE_OID" => base_oid,
        "LIFECYCLE_TEST_PR_JSON" => JSON.generate(
          number: 999,
          id: "PR_node_id",
          baseRefName: release_branch,
          baseRefOid: base_oid,
          headRefOid: head_oid
        )
      }
    )
  end

  def documented_selective_closeout_validator
    runbook = File.read(File.join(repo_root, "internal/contributor-info/release-train-runbook.md"))
    match = runbook.match(/ruby -rjson -ropen3 -e '\n(?<program>.*?)\n\s+' "\$\{FINAL_PLAN_FILE\}"/m)
    raise "documented selective closeout validator is missing" unless match

    match[:program]
  end

  def documented_selective_closeout_setup_snippet
    runbook = File.read(File.join(repo_root, "internal/contributor-info/release-train-runbook.md"))
    snippets = runbook.to_enum(:scan, /```bash\n(.*?)\n[ \t]*```/m).map { Regexp.last_match(1) }
    snippet = snippets.find do |candidate|
      candidate.include?('PLAN_FILE="${PLAN_FILE:?set a durable path for release-tracker plan evidence}"')
    end
    raise "documented selective closeout setup snippet is missing" unless snippet

    indent = snippet[/\A[ \t]*/]
    snippet.lines.map { |line| line.delete_prefix(indent) }.join
  end

  def run_documented_selective_closeout_setup(lease_version:, closeout_version:)
    Dir.mktmpdir("selective-closeout-evidence") do |evidence_dir|
      plan_path = File.join(evidence_dir, "plan.txt")
      result = run_documented_release_lifecycle(
        documented_selective_closeout_setup_snippet,
        {
          "RELEASE_VERSION_INPUT" => lease_version,
          "SELECTIVE_CLOSEOUT_RELEASE_VERSION" => closeout_version,
          "PLAN_FILE" => plan_path,
          "OMITTED_PICKS_FILE" => File.join(evidence_dir, "omitted-picks.json"),
          "LIFECYCLE_TEST_BASE_OID" => "0" * 40,
          "LIFECYCLE_TEST_RELEASE_OID" => "1" * 40,
          "LIFECYCLE_TEST_FORWARD_PORT_PLAN" => "PICK plan"
        }
      )
      stdout, stderr, status, mutation_arguments, calls = result
      git_arguments = calls.drop_while { |argument| argument != "git" }.drop(1)
      [stdout, stderr, status, mutation_arguments.empty? ? git_arguments : mutation_arguments, calls]
    end
  end

  def write_selective_closeout_inputs(repo, fixture)
    write_file(repo, fixture.fetch(:plan_path), fixture.fetch(:plan))
    write_file(repo, fixture.fetch(:manifest_path), "#{JSON.pretty_generate(fixture.fetch(:manifest))}\n")
    write_file(repo, fixture.fetch(:manual_acks_path), fixture.fetch(:manual_acks))
  end

  def run_documented_selective_closeout_validator(repo, fixture)
    Open3.capture3(
      git_env,
      RbConfig.ruby,
      "-rjson",
      "-ropen3",
      "-e",
      documented_selective_closeout_validator,
      File.join(repo, fixture.fetch(:plan_path)),
      File.join(repo, fixture.fetch(:manifest_path)),
      fixture.fetch(:release_tip),
      fixture.fetch(:main_tip),
      File.join(repo, fixture.fetch(:manual_acks_path)),
      chdir: repo
    )
  end

  def selective_closeout_manifest(origin_sha:, replacement_sha:, release_sha:)
    {
      "version" => 1,
      "omitted_picks" => [
        {
          "release_sha" => release_sha,
          "origin_sha" => origin_sha,
          "replacement_sha" => replacement_sha,
          "replacement_disposition" => {
            "replacement_sha" => replacement_sha,
            "audited_main_sha" => replacement_sha,
            "approved_by" => "maintainer",
            "approval_record" => "https://github.com/shakacode/react_on_rails/issues/123#issuecomment-456"
          },
          "proof" => "original source was reverted on main",
          "approval" => "maintainer approved the exact omission"
        }
      ]
    }
  end

  def with_selective_closeout_validator_fixture
    Dir.mktmpdir("selective-closeout-validator") do |repo|
      git(repo, "init")
      git(repo, "checkout", "-b", "main")
      git(repo, "config", "user.email", "test@example.com")
      git(repo, "config", "user.name", "Release Test")
      git(repo, "config", "commit.gpgsign", "false")

      write_file(repo, "origin.txt", "source behavior\n")
      origin_sha = commit_all(repo, "Original main change")
      write_file(repo, "replacement.txt", "replacement behavior\n")
      replacement_sha = commit_all(repo, "Replacement main change")
      git(repo, "checkout", "-b", "release/1.0.0", origin_sha)
      write_file(repo, "version.txt", "1.0.0\n")
      manual_sha = commit_all(repo, "Set stable release version")
      write_file(repo, "release-fix.txt", "release fix\n")
      release_sha = commit_all(repo, "Release fix\n\n(cherry picked from commit #{origin_sha})")

      fixture = {
        plan_path: "final-plan.txt",
        manifest_path: "omitted-picks.json",
        manual_acks_path: "manual-acks.txt",
        release_tip: release_sha,
        main_tip: replacement_sha,
        origin_sha:,
        replacement_sha:,
        manual_sha:,
        release_sha:,
        plan: <<~PLAN,
          ACK-MANUAL #{manual_sha[0, 12]} Set stable release version
               stable version change inspected
               acknowledged by --ack-manual; skipping after operator inspection
          PICK #{release_sha[0, 12]} Release fix
        PLAN
        manual_acks: "#{manual_sha}\n",
        manifest: selective_closeout_manifest(origin_sha:, replacement_sha:, release_sha:)
      }
      write_selective_closeout_inputs(repo, fixture)
      yield repo, fixture
    end
  end

  # Adds a release-first commit (no -x footer) as a final-plan PICK and its omitted-pick manifest row.
  def add_release_first_omission(repo, fixture, subject, replacement_sha: "NONE", omission_class: nil,
                                 tracking_issue: nil)
    git(repo, "checkout", "release/1.0.0")
    write_file(repo, "#{subject.downcase.gsub(/[^a-z0-9]+/, '-')}.txt", "#{subject}\n")
    release_sha = commit_all(repo, subject)
    fixture[:release_tip] = release_sha
    fixture[:plan] += "PICK #{release_sha[0, 12]} #{subject}\n"
    row = {
      "release_sha" => release_sha,
      "origin_sha" => "NONE",
      "replacement_sha" => replacement_sha,
      "replacement_disposition" => "NONE",
      "proof" => "main already carries an equivalent change",
      "approval" => "maintainer approved the exact omission"
    }
    if replacement_sha == "NONE"
      row["omission_class"] = omission_class
      row["tracking_issue"] = tracking_issue if tracking_issue
    else
      row["replacement_disposition"] = {
        "replacement_sha" => replacement_sha,
        "audited_main_sha" => fixture.fetch(:main_tip),
        "approved_by" => "maintainer",
        "approval_record" => "https://github.com/shakacode/react_on_rails/issues/123#issuecomment-789"
      }
    end
    fixture.fetch(:manifest).fetch("omitted_picks") << row
    write_selective_closeout_inputs(repo, fixture)
    row
  end

  def version_file(version)
    <<~RUBY
      # frozen_string_literal: true

      module ReactOnRails
        VERSION = "#{version}"
      end
    RUBY
  end

  def with_release_repo
    Dir.mktmpdir("release-forward-port") do |repo|
      git(repo, "init")
      git(repo, "checkout", "-b", "main")
      git(repo, "config", "user.email", "test@example.com")
      git(repo, "config", "user.name", "Release Test")
      git(repo, "config", "commit.gpgsign", "false")

      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.0"))
      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [Unreleased]\n")
      write_file(repo, "app.txt", "base\n")
      commit_all(repo, "Initial commit")

      yield repo
    end
  end

  def add_rc_bump_and_fix(repo)
    git(repo, "checkout", "-b", "release/1.0.1")
    write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.rc.1"))
    write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [1.0.1.rc.1]\n- RC notes\n")
    rc_bump_sha = commit_all(repo, "Bump version to 1.0.1.rc.1")

    write_file(repo, "app.txt", "base\nrelease fix\n")
    fix_sha = commit_all(repo, "Fix release regression")
    git(repo, "checkout", "main")

    [rc_bump_sha, fix_sha]
  end

  def add_reverted_feature_merge(repo)
    base_sha = git(repo, "rev-parse", "HEAD").strip
    git(repo, "checkout", "-b", "feature")
    write_file(repo, "app.txt", "base\nmain merge fix\n")
    feature_sha = commit_all(repo, "Fix regression through feature branch")

    git(repo, "checkout", "main")
    git(repo, "merge", "--no-ff", "feature", "-m", "Merge feature fix")
    merge_sha = git(repo, "rev-parse", "HEAD").strip
    git(repo, "revert", "-m", "1", "--no-edit", merge_sha)
    merge_revert_body = git(repo, "log", "-1", "--format=%B")
    expect(merge_revert_body).to include("This reverts commit #{merge_sha}, reversing")

    [base_sha, feature_sha, merge_sha]
  end

  def configure_external_diff(repo)
    external_diff_path = File.join(repo, "external-diff.sh")
    File.write(external_diff_path, "#!/bin/sh\nprintf '%s --- Text\\n' \"$1\"\n")
    File.chmod(0o755, external_diff_path)
    git(repo, "add", "external-diff.sh")
    git(repo, "commit", "--no-gpg-sign", "-m", "Configure external diff helper")
    git(repo, "config", "diff.external", external_diff_path)
  end

  describe "documented release-line variables" do
    it "rejects a non-stable canonical version before any release command" do
      _stdout, stderr, status, _mutations, calls = run_documented_release_lifecycle(
        "git fetch --prune origin main",
        { "RELEASE_VERSION_INPUT" => "17.0.0.rc.1" }
      )

      expect(status).not_to be_success
      expect(stderr).to include("release version must be X.Y.Z; stop")
      expect(calls).to be_empty
    end

    it "keeps the canonical release version and branch immutable for the shell lifecycle" do
      stdout, stderr, status = run_documented_release_line_variables(<<~BASH)
        ( RELEASE_VERSION=17.0.1 ) >/dev/null 2>&1 && exit 70
        ( RELEASE_BRANCH=release/17.0.1 ) >/dev/null 2>&1 && exit 72
        printf '%s %s\n' "${RELEASE_VERSION}" "${RELEASE_BRANCH}"
      BASH

      expect(status).to be_success, stderr
      expect(stdout).to include("17.0.0 release/17.0.0")
    end

    it "refuses either pre-existing canonical variable before any release command" do
      [{ "RELEASE_VERSION" => "17.0.0" }, { "RELEASE_BRANCH" => "release/17.0.0" }].each do |preexisting|
        _stdout, stderr, status, _mutations, calls = run_documented_release_lifecycle("exit 72", preexisting)

        expect(status).not_to be_success
        expect(stderr).to include("canonical release variables are already set; start a fresh shell")
        expect(calls).to be_empty
      end
    end

    it "refuses re-pasting the release variables in the same shell" do
      _stdout, stderr, status, _mutations, calls = run_documented_release_lifecycle(
        documented_release_line_variables_snippet
      )

      expect(status).not_to be_success
      expect(stderr).to include("canonical release variables are already set; start a fresh shell")
      expect(calls).to be_empty
    end

    it "documents one canonical release version and branch assignment" do
      runbook = File.read(File.join(repo_root, "internal/contributor-info/release-train-runbook.md"))
      snippets = runbook.to_enum(:scan, /```bash\n(.*?)\n[ \t]*```/m).map { Regexp.last_match(1) }
      executable_lines = snippets.flat_map(&:lines).map(&:strip)

      expect(executable_lines.grep(/\ARELEASE_VERSION=/)).to eq(
        ['RELEASE_VERSION="${RELEASE_VERSION_INPUT:?set the exact X.Y.Z release version}"']
      )
      expect(executable_lines.grep(/\ARELEASE_LINE_TARGET=/)).to be_empty
      expect(executable_lines.grep(/\ARELEASE_BRANCH=/)).to eq(['RELEASE_BRANCH="release/${RELEASE_VERSION}"'])
    end

    it "uses the canonical version in every executable release-ref command" do
      runbook = File.read(File.join(repo_root, "internal/contributor-info/release-train-runbook.md"))
      snippets = runbook.to_enum(:scan, /```bash\n(.*?)\n[ \t]*```/m).map { Regexp.last_match(1) }
      executable_lines = snippets.flat_map(&:lines).map(&:strip).reject do |line|
        line.empty? || line.start_with?("#")
      end

      expect(executable_lines.grep(/17\.0\.0/)).to be_empty
    end

    it "passes the canonical version to every executable release helper preview" do
      previews = {
        documented_release_start_preview_snippet => ["bundle", "exec", "rake", "release:start[17.0.1,true]"],
        documented_release_finish_promote_preview_snippet => ["release-finish", "promote", "17.0.1", "--dry-run"],
        documented_release_finish_closeout_preview_snippet => ["release-finish", "close-out", "17.0.1", "--dry-run"]
      }

      previews.each do |snippet, expected_call|
        _stdout, stderr, status, _mutations, calls = run_documented_release_lifecycle(
          snippet,
          { "RELEASE_VERSION_INPUT" => "17.0.1" }
        )

        expect(status).to be_success, stderr
        expect(calls.each_cons(expected_call.length).to_a).to include(expected_call)
        expect(calls).not_to include(a_string_including("17.0.0"))
      end
    end

    it "runs exact branch creation and manual closeout snippets through the canonical lifecycle" do
      [documented_release_branch_creation_snippet, documented_manual_closeout_snippet].each do |snippet|
        environment = { "RELEASE_VERSION_INPUT" => "17.0.1" }
        if snippet == documented_manual_closeout_snippet
          environment["MANUAL_CLOSEOUT_ACK_SHA"] = nil
          environment["MANUAL_CLOSEOUT_CHANGELOG_SOURCE_SHA"] = nil
        end
        _stdout, stderr, status, _mutations, calls = run_documented_release_lifecycle(
          snippet,
          environment
        )

        expect(status).to be_success, stderr
        expect(calls).to include("release/17.0.1")
        expect(calls).not_to include(a_string_including("release/17.0.0"))
      end
    end
  end

  describe "documented synchronous closeout merge" do
    it "passes authoritative final-changelog metadata for a squash merge" do
      source_changelog_oid = "c" * 40
      _stdout, stderr, status, arguments = run_documented_closeout_merge(
        method: "SQUASH",
        release_version: "17.0.0",
        source_changelog_oid:
      )

      expect(status).to be_success, stderr
      expect(arguments).to include(
        "commitHeadline=Record the final React on Rails 17.0.0 changelog (#999)",
        "commitBody=The final changelog records source CHANGELOG.md commit `#{source_changelog_oid}`."
      )
      query = arguments.find { |argument| argument.start_with?("query=") }
      expect(query).to include(
        "$commitHeadline: String!",
        "$commitBody: String!",
        "commitHeadline: $commitHeadline",
        "commitBody: $commitBody"
      )
    end

    it "refuses malformed squash metadata before attempting the merge" do
      source_changelog_oid = "c" * 40
      _stdout, stderr, status, arguments = run_documented_closeout_merge(
        method: "SQUASH",
        release_version: "17.0.0.rc.1",
        source_changelog_oid:
      )

      expect(status).not_to be_success
      expect(stderr).to include("closeout release version must be X.Y.Z")
      expect(arguments).to be_empty

      _stdout, stderr, status, arguments = run_documented_closeout_merge(
        method: "SQUASH",
        release_version: "17.0.0",
        source_changelog_oid: "C" * 40
      )

      expect(status).not_to be_success
      expect(stderr).to include("source CHANGELOG.md OID must be a lowercase 40-character SHA")
      expect(arguments).to be_empty

      _stdout, stderr, status, arguments = run_documented_closeout_merge(
        method: "SQUASH",
        release_version: "17.0.0",
        source_changelog_oid:,
        pr_number: 0
      )

      expect(status).not_to be_success
      expect(stderr).to include("closeout PR number is missing or invalid")
      expect(arguments).to be_empty
    end

    it "refuses a squash version that differs from the coordinator version before attempting the merge" do
      source_changelog_oid = "c" * 40
      _stdout, stderr, status, arguments = run_documented_closeout_merge(
        method: "SQUASH",
        lease_version: "17.0.0",
        release_version: "17.0.1",
        source_changelog_oid:
      )

      expect(status).not_to be_success
      expect(stderr).to include("closeout release version must equal coordinator release version 17.0.0")
      expect(arguments).to be_empty
    end

    it "requires and validates the canonical closeout version for rebase before any gh or git call" do
      _stdout, stderr, status, arguments, calls = run_documented_closeout_merge(
        method: "REBASE",
        release_version: nil
      )

      expect(status).not_to be_success
      expect(stderr).to include("CLOSEOUT_RELEASE_VERSION")
      expect(arguments).to be_empty
      expect(calls).to be_empty

      _stdout, stderr, status, arguments, calls = run_documented_closeout_merge(
        method: "REBASE",
        release_version: "17.0.0.rc.1"
      )

      expect(status).not_to be_success
      expect(stderr).to include("closeout release version must be X.Y.Z")
      expect(arguments).to be_empty
      expect(calls).to be_empty
    end

    it "binds a rebase closeout to the exact fetched release source and real PICK plan" do
      source_release_sha = "d" * 40

      _stdout, stderr, status, arguments = run_documented_closeout_merge(
        method: "REBASE",
        source_release_sha: "D" * 40
      )

      expect(status).not_to be_success
      expect(stderr).to include("source release SHA must be a lowercase 40-character SHA")
      expect(arguments).to be_empty

      _stdout, stderr, status, arguments = run_documented_closeout_merge(
        method: "REBASE",
        source_ancestor: false
      )

      expect(status).not_to be_success
      expect(stderr).to include("source release commit is not on the fetched canonical release ref")
      expect(arguments).to be_empty

      _stdout, stderr, status, arguments = run_documented_closeout_merge(
        method: "REBASE",
        forward_port_plan: "SKIP #{'d' * 12} already present"
      )

      expect(status).not_to be_success
      expect(stderr).to include("source release commit is not exactly one PICK in the current forward-port plan")
      expect(arguments).to be_empty

      _stdout, stderr, status, arguments = run_documented_closeout_merge(
        method: "REBASE",
        source_release_sha:,
        forward_port_plan: <<~PLAN
          PICK #{source_release_sha[0, 12]} Forward-port release fix (#123)
          PICK #{'e' * 12} Unexpected extra release fix (#124)
        PLAN
      )

      expect(status).not_to be_success
      expect(stderr).to include("source release commit is not exactly one PICK in the current forward-port plan")
      expect(arguments).to be_empty

      _stdout, stderr, status, _arguments, calls = run_documented_closeout_merge(
        method: "REBASE",
        source_release_sha:
      )

      expect(status).to be_success, stderr
      expected_call = [
        "release-forward-port",
        "--source",
        "origin/release/17.0.0",
        "--target",
        "origin/main",
        "--only",
        source_release_sha,
        "--dry-run"
      ]
      expect(calls.each_cons(expected_call.length).to_a).to include(expected_call)
    end

    it "requires one validated rebase commit with one exact direct source footer" do
      head_oid = "a" * 40
      source_sha = "d" * 40
      invalid_commits = [
        [],
        [
          {
            oid: head_oid,
            messageBody: "(cherry picked from commit #{source_sha})\n(cherry picked from commit #{source_sha})"
          }
        ],
        [{ oid: "f" * 40, messageBody: "(cherry picked from commit #{source_sha})" }]
      ]

      invalid_commits.each do |commits|
        _stdout, stderr, status, arguments = run_documented_closeout_merge(
          method: "REBASE",
          pr_commits: commits
        )

        expect(status).not_to be_success
        expect(stderr).to include(
          "rebase closeout PR must contain exactly the validated head with one direct source footer"
        )
        expect(arguments).to be_empty
      end
    end

    it "binds squash metadata to the latest changelog commit on the canonical release ref" do
      _stdout, stderr, status, arguments = run_documented_closeout_merge(
        method: "SQUASH",
        source_changelog_oid: "c" * 40,
        latest_changelog_oid: "e" * 40
      )

      expect(status).not_to be_success
      expect(stderr).to include("source CHANGELOG.md OID is not the latest commit on the fetched canonical release ref")
      expect(arguments).to be_empty
    end

    it "preserves the rebase merge path without squash-only metadata" do
      _stdout, stderr, status, arguments = run_documented_closeout_merge(method: "REBASE")

      expect(status).to be_success, stderr
      expect(arguments).to include("mergeMethod=REBASE")
      expect(arguments).not_to include(a_string_starting_with("commitHeadline="))
      expect(arguments).not_to include(a_string_starting_with("commitBody="))
      query = arguments.find { |argument| argument.start_with?("query=") }
      expect(query).not_to include("commitHeadline")
      expect(query).not_to include("commitBody")
    end
  end

  describe "documented one-source backport merge" do
    it "merges only when the target matches the validated release version" do
      _stdout, stderr, status, arguments = run_documented_backport_merge(
        release_version: "17.0.0",
        release_branch: "release/17.0.0"
      )

      expect(status).to be_success, stderr
      expect(arguments).to include("commitHeadline=Backport release fix (#999)")
    end

    it "accepts a matching backport input without retargeting the canonical release variables" do
      _stdout, stderr, status, arguments = run_documented_backport_merge(
        lease_version: "17.0.0",
        release_version: "17.0.0",
        release_branch: "release/17.0.0"
      )

      expect(status).to be_success, stderr
      expect(arguments).to include("commitHeadline=Backport release fix (#999)")
    end

    it "refuses a release branch that does not match the held release version before mutation" do
      _stdout, stderr, status, arguments = run_documented_backport_merge(
        release_version: "17.0.0",
        release_branch: "release/17.0.1"
      )

      expect(status).not_to be_success
      expect(stderr).to include("backport target must equal release/17.0.0; stop backport")
      expect(arguments).to be_empty
    end

    it "refuses a backport version that retargets the coordinator version before mutation" do
      _stdout, stderr, status, arguments = run_documented_backport_merge(
        lease_version: "17.0.0",
        release_version: "17.0.1",
        release_branch: "release/17.0.1"
      )

      expect(status).not_to be_success
      expect(stderr).to include("backport release version must equal coordinator release version 17.0.0")
      expect(arguments).to be_empty
    end

    it "refuses a non-stable release version before mutation" do
      _stdout, stderr, status, arguments = run_documented_backport_merge(
        release_version: "17.0.0.rc.1",
        release_branch: "release/17.0.0.rc.1"
      )

      expect(status).not_to be_success
      expect(stderr).to include("release version must be X.Y.Z; stop")
      expect(arguments).to be_empty
    end
  end

  describe "documented selective manual closeout validator" do
    it "accepts a selective-closeout version that matches the canonical release version" do
      stdout, stderr, status, arguments = run_documented_selective_closeout_setup(
        lease_version: "17.0.0",
        closeout_version: "17.0.0"
      )

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK plan")
      expect(arguments).to include("fetch", "--prune", "switch", "main")
    end

    it "refuses a later selective-closeout version that differs from the coordinator version before mutation" do
      _stdout, stderr, status, arguments = run_documented_selective_closeout_setup(
        lease_version: "17.0.0",
        closeout_version: "17.0.1"
      )

      expect(status).not_to be_success
      expect(stderr).to include("selective closeout version must equal coordinator release version 17.0.0")
      expect(arguments).to be_empty
    end

    it "accepts a bound final plan, manifest, replacement, provenance footer, and manual acknowledgement" do
      with_selective_closeout_validator_fixture do |repo, fixture|
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).to be_success, stderr
      end
    end

    it "rejects an unknown plan action and manifest schema drift" do
      with_selective_closeout_validator_fixture do |repo, fixture|
        fixture[:plan] = fixture.fetch(:plan).sub("PICK ", "DROP ")
        write_selective_closeout_inputs(repo, fixture)
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("malformed or unrecognized plan action row")

        fixture[:plan] = fixture.fetch(:plan).sub("DROP ", "PICK ")
        fixture[:manifest]["unexpected"] = true
        write_selective_closeout_inputs(repo, fixture)
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("top-level object or keys are invalid")
      end
    end

    it "rejects direct-source provenance and replacement-disposition drift" do
      with_selective_closeout_validator_fixture do |repo, fixture|
        row = fixture.fetch(:manifest).fetch("omitted_picks").fetch(0)
        row["origin_sha"] = fixture.fetch(:manual_sha)
        write_selective_closeout_inputs(repo, fixture)
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("origin does not match one direct -x footer")

        row["origin_sha"] = fixture.fetch(:origin_sha)
        row.fetch("replacement_disposition")["audited_main_sha"] = fixture.fetch(:origin_sha)
        write_selective_closeout_inputs(repo, fixture)
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("replacement disposition is stale or main-tip-mismatched")
      end
    end

    it "accepts release-first omissions that have a main replacement or an explicit omission class" do
      with_selective_closeout_validator_fixture do |repo, fixture|
        add_release_first_omission(repo, fixture, "Fix renderer timeout (#4845)",
                                   replacement_sha: fixture.fetch(:replacement_sha))
        add_release_first_omission(repo, fixture, "Fix test-only flake (#5087)",
                                   replacement_sha: fixture.fetch(:replacement_sha))
        add_release_first_omission(repo, fixture, "Release: set package versions for 1.0.0.rc.2 (#4997)",
                                   omission_class: "version-only")
        add_release_first_omission(repo, fixture, "Revert live main patch (#5070)", omission_class: "revert-of-live")
        add_release_first_omission(repo, fixture, "Qualify Rspack support (#5026)",
                                   omission_class: "deferred",
                                   tracking_issue: "https://github.com/shakacode/react_on_rails/issues/5120")
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).to be_success, stderr
      end
    end

    it "rejects a release-first omission without a replacement unless it names a known omission class" do
      with_selective_closeout_validator_fixture do |repo, fixture|
        row = add_release_first_omission(repo, fixture, "Qualify Rspack support (#5066)", omission_class: "later")
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("release-first omission without a replacement needs omission_class")

        row.delete("omission_class")
        write_selective_closeout_inputs(repo, fixture)
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("row 1 shape is invalid")
      end
    end

    it "rejects a deferred release-first omission without its own bare tracking issue" do
      with_selective_closeout_validator_fixture do |repo, fixture|
        row = add_release_first_omission(repo, fixture, "Qualify Rspack support (#5066)", omission_class: "deferred")
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("row 1 shape is invalid")

        row["tracking_issue"] = "https://github.com/shakacode/react_on_rails/issues/123#issuecomment-789"
        write_selective_closeout_inputs(repo, fixture)
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("row 1 tracking_issue must be a bare issue URL")

        row["tracking_issue"] = "https://github.com/shakacode/react_on_rails/issues/5066"
        write_selective_closeout_inputs(repo, fixture)
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("row 1 tracking_issue names the omitted change itself")
      end
    end

    it "rejects an omission class on rows that are not unreplaced release-first omissions" do
      with_selective_closeout_validator_fixture do |repo, fixture|
        row = add_release_first_omission(repo, fixture, "Fix renderer timeout (#4845)",
                                         replacement_sha: fixture.fetch(:replacement_sha))
        row["omission_class"] = "deferred"
        write_selective_closeout_inputs(repo, fixture)
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("row 1 shape is invalid")

        row.delete("omission_class")
        main_origin_row = fixture.fetch(:manifest).fetch("omitted_picks").fetch(0)
        main_origin_row["omission_class"] = "deferred"
        write_selective_closeout_inputs(repo, fixture)
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("row 0 shape is invalid")
      end
    end

    it "rejects a release-first row whose release commit has a -x footer" do
      with_selective_closeout_validator_fixture do |repo, fixture|
        main_origin_row = fixture.fetch(:manifest).fetch("omitted_picks").fetch(0)
        main_origin_row["origin_sha"] = "NONE"
        write_selective_closeout_inputs(repo, fixture)
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("row 0 release-first commit has a -x footer")
      end
    end

    it "rejects a release-first replacement that is not on audited main" do
      with_selective_closeout_validator_fixture do |repo, fixture|
        add_release_first_omission(repo, fixture, "Fix renderer timeout (#4928)",
                                   replacement_sha: fixture.fetch(:manual_sha))
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("row 1 replacement is not an ancestor of audited main")
      end
    end

    it "rejects manual acknowledgement drift from ACK-MANUAL plan rows" do
      with_selective_closeout_validator_fixture do |repo, fixture|
        fixture[:manual_acks] = ""
        write_selective_closeout_inputs(repo, fixture)
        _stdout, stderr, status = run_documented_selective_closeout_validator(repo, fixture)

        expect(status).not_to be_success
        expect(stderr).to include("manual acknowledgement file does not exactly match ACK-MANUAL rows")
      end
    end
  end

  it "dry-runs the forward-port plan without changing the target branch" do
    with_release_repo do |repo|
      rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stderr).to eq("")
      expect(stdout).to include("DRY RUN")
      expect(stdout).to include("SKIP #{rc_bump_sha[0, 12]} Bump version to 1.0.1.rc.1")
      expect(stdout).to include("rc version bump commit")
      expect(stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(git(repo, "rev-parse", "--abbrev-ref", "HEAD").strip).to eq("main")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\n")
      expect(File.read(File.join(repo, "react_on_rails/lib/react_on_rails/version.rb"))).to include("1.0.0")
    end
  end

  it "applies only the selected source commit for a one-change forward-port PR" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "first.txt", "first release fix\n")
      first_sha = commit_all(repo, "Fix first release regression (#101)")
      write_file(repo, "second.txt", "second release fix\n")
      second_sha = commit_all(repo, "Fix second release regression (#102)")
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--only", first_sha)

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{first_sha[0, 12]} Fix first release regression (#101)")
      expect(stdout).not_to include(second_sha[0, 12])
      expect(File.read(File.join(repo, "first.txt"))).to eq("first release fix\n")
      expect(File).not_to exist(File.join(repo, "second.txt"))
    end
  end

  it "refuses to batch multiple source commits unless --all is explicit" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "first.txt", "first release fix\n")
      first_sha = commit_all(repo, "Fix first release regression (#101)")
      write_file(repo, "second.txt", "second release fix\n")
      second_sha = commit_all(repo, "Fix second release regression (#102)")
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status.exitstatus).to eq(2)
      expect(stdout).to include("PICK #{first_sha[0, 12]}")
      expect(stdout).to include("PICK #{second_sha[0, 12]}")
      expect(stderr).to include("normal mode found 2 actionable commits")
      expect(stderr).to include("--only SHA")
      expect(File).not_to exist(File.join(repo, "first.txt"))
      expect(File).not_to exist(File.join(repo, "second.txt"))

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--all")

      expect(status).to be_success, stderr
      expect(File.read(File.join(repo, "first.txt"))).to eq("first release fix\n")
      expect(File.read(File.join(repo, "second.txt"))).to eq("second release fix\n")
    end
  end

  it "rejects code selection flags in changelog mode" do
    with_release_repo do |repo|
      _stdout, stderr, status =
        run_script(repo, "--source", "main", "--target", "main", "--changelog", "--only", "HEAD")

      expect(status.exitstatus).to eq(2)
      expect(stderr).to include("--only/--all select code commits and cannot be combined with --changelog")
    end
  end

  it "checks whether the complete code forward-port plan is satisfied without changing the target" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")

      expect(status.exitstatus).to eq(1)
      expect(stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(stderr).to include("CHECK FAILED")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\n")

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--only", fix_sha)
      expect(status).to be_success, stderr

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")

      expect(status).to be_success, stderr
      expect(stdout).to include("CHECK PASSED")
    end
  end

  it "distinguishes check verifier errors from an incomplete plan" do
    with_release_repo do |repo|
      _stdout, stderr, status =
        run_script(repo, "--source", "release/missing", "--target", "main", "--check")

      expect(status.exitstatus).to eq(3)
      expect(stderr).to include("source ref")
      expect(stderr).not_to include("CHECK FAILED")
    end
  end

  it "accepts inspected manual items while checking the complete code plan" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1"))
      stable_bump_sha = commit_all(repo, "Bump version to 1.0.1")
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(
          repo,
          "--source",
          "release/1.0.1",
          "--target",
          "main",
          "--check",
          "--ack-manual",
          stable_bump_sha
        )

      expect(status).to be_success, stderr
      expect(stdout).to include("ACK-MANUAL #{stable_bump_sha[0, 12]} Bump version to 1.0.1")
      expect(stdout).to include("CHECK PASSED")
    end
  end

  it "checks whether release changelog reconciliation is complete" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n#### Fixed\n\n- Release fix.\n"
      )
      commit_all(repo, "Stamp final changelog")
      git(repo, "checkout", "main")

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--check")

      expect(status.exitstatus).to eq(1)
      expect(stderr).to include("CHECK FAILED")

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog")
      expect(status).to be_success, stderr
      commit_all(repo, "Reconcile release changelog")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--check")

      expect(status).to be_success, stderr
      expect(stdout).to include("CHECK PASSED")
    end
  end

  it "accepts an unchanged dedicated final changelog PR as authoritative" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n" \
        "#### Changed\n\n- Intermediate prerelease behavior. (PR #100)\n" \
        "- Final shipped behavior. (PR #101)\n"
      )
      source_changelog_sha = commit_all(repo, "Stamp final changelog")
      git(repo, "checkout", "main")

      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n" \
        "#### Changed\n\n- Final shipped behavior, consolidated after review. (PR #101)\n"
      )
      git(repo, "add", "CHANGELOG.md")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Record the final React on Rails 1.0.1 changelog (#999)",
        "-m",
        "The final changelog records source CHANGELOG.md commit `#{source_changelog_sha}`."
      )
      authoritative_sha = git(repo, "rev-parse", "HEAD").strip

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--check")

      expect(status).to be_success, stderr
      expect(stdout).to include("Authoritative final 1.0.1 changelog is unchanged")
      expect(stdout).to include(authoritative_sha[0, 12])

      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n#### Changed\n\n- Corrupted.\n"
      )
      commit_all(repo, "Rewrite final release notes")

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--check")

      expect(status.exitstatus).to eq(1)
      expect(stderr).to include("CHECK FAILED")
    end
  end

  it "binds a final changelog whose provenance sentence the merge queue wrapped" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n#### Fixed\n\n- Final release fix. (PR #101)\n"
      )
      source_changelog_sha = commit_all(repo, "Stamp final changelog")
      git(repo, "checkout", "main")

      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n#### Fixed\n\n- Final release fix. (PR #101)\n"
      )
      git(repo, "add", "CHANGELOG.md")
      record_final = lambda do |provenance, *amend|
        git(repo, "commit", "--no-gpg-sign", *amend, "-m",
            "Record the final React on Rails 1.0.1 changelog (#999)", "-m", provenance)
      end

      record_final.call("Not yet: The final changelog records source CHANGELOG.md commit `#{source_changelog_sha}`.")
      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--check")
      expect(status.exitstatus).to eq(1), stderr

      record_final.call("The final changelog records source CHANGELOG.md commit\n`#{source_changelog_sha}`.", "--amend")
      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--check")

      expect(status).to be_success, stderr
      expect(stdout).to include("Authoritative final 1.0.1 changelog is unchanged")

      own_line = "Fixes #123.\nThe final changelog records source CHANGELOG.md commit `#{source_changelog_sha}`."
      record_final.call(own_line, "--amend")
      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--check")
      expect(status).to be_success, stderr
    end
  end

  it "binds a final changelog whose provenance sentence was folded at 72 columns into a paragraph" do
    with_release_repo do |repo|
      changelog = "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n#### Fixed\n\n" \
                  "- Final release fix. (PR #101)\n"
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "CHANGELOG.md", changelog)
      source_changelog_sha = commit_all(repo, "Stamp final changelog")
      git(repo, "checkout", "main")
      write_file(repo, "CHANGELOG.md", changelog)
      git(repo, "add", "CHANGELOG.md")

      fold = lambda do |paragraph|
        paragraph.split.each_with_object([+""]) do |word, lines|
          lines << +"" if !lines.last.empty? && lines.last.length + word.length + 1 > 72
          lines.last << (lines.last.empty? ? word : " #{word}")
        end.join("\n")
      end
      record_final = lambda do |paragraph|
        body = fold.call(paragraph)
        expect(body.lines).to all(satisfy { |line| line.chomp.length <= 72 })
        git(repo, "commit", "--no-gpg-sign", "--allow-empty", "--amend", "-m",
            "Record the final React on Rails 1.0.1 changelog (#999)", "-m", body)
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--check")
      end
      git(repo, "commit", "--no-gpg-sign", "-m", "Record the final React on Rails 1.0.1 changelog (#999)")
      sentence = "The final changelog records source CHANGELOG.md commit `#{source_changelog_sha}`."

      stdout, stderr, status = record_final.call("Records the final 1.0.1 changelog on main. #{sentence} Thanks.")
      expect(status).to be_success, stderr
      expect(stdout).to include("Authoritative final 1.0.1 changelog is unchanged")

      _stdout, stderr, status = record_final.call("Records the final 1.0.1 changelog on main, not yet: #{sentence}")
      expect(status.exitstatus).to eq(1), stderr
    end
  end

  it "rejects authoritative final changelog state when a later RC section is reintroduced" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n" \
        "#### Fixed\n\n- Final release fix. (PR #101)\n"
      )
      source_changelog_sha = commit_all(repo, "Stamp final changelog")
      git(repo, "checkout", "main")

      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n" \
        "#### Fixed\n\n- Consolidated final release fix. (PR #101)\n"
      )
      git(repo, "add", "CHANGELOG.md")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Record the final React on Rails 1.0.1 changelog (#999)",
        "-m",
        "The final changelog records source CHANGELOG.md commit `#{source_changelog_sha}`."
      )

      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1.rc.1] - 2026-07-23\n\n" \
        "#### Fixed\n\n- Reintroduced RC residue. (PR #101)\n\n" \
        "### [1.0.1] - 2026-07-24\n\n#### Fixed\n\n- Consolidated final release fix. (PR #101)\n"
      )
      commit_all(repo, "Reintroduce RC changelog residue")

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--check")

      expect(status.exitstatus).to eq(1)
      expect(stderr).to include("CHECK FAILED")
    end
  end

  it "removes stale release entries reintroduced after an authoritative final changelog" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n" \
        "#### Changed\n\n- Intermediate prerelease behavior. (PR #100)\n" \
        "- Final shipped behavior. (PR #101)\n"
      )
      source_changelog_sha = commit_all(repo, "Stamp final changelog")
      git(repo, "checkout", "main")

      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n" \
        "#### Changed\n\n- Final shipped behavior, consolidated after review. (PR #101)\n"
      )
      git(repo, "add", "CHANGELOG.md")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Record the final React on Rails 1.0.1 changelog (#999)",
        "-m",
        "The final changelog records source CHANGELOG.md commit `#{source_changelog_sha}`."
      )

      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n#### Changed\n\n" \
        "- Intermediate prerelease behavior. (PR #100)\n\n" \
        "### [1.0.1] - 2026-07-24\n\n#### Changed\n\n" \
        "- Final shipped behavior, consolidated after review. (PR #101)\n"
      )
      commit_all(repo, "Reintroduce stale release entry")

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--check")
      expect(status.exitstatus).to eq(1)
      expect(stderr).to include("CHECK FAILED")

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog")
      expect(status).to be_success, stderr
      expect(File.read(File.join(repo, "CHANGELOG.md"))).not_to include("Intermediate prerelease behavior")
      expect(File.read(File.join(repo, "CHANGELOG.md"))).to include("consolidated after review")
    end
  end

  it "requires source-SHA provenance for a dedicated final changelog PR" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n#### Fixed\n\n- Release fix.\n"
      )
      source_changelog_sha = commit_all(repo, "Stamp final changelog")
      git(repo, "checkout", "main")

      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n#### Fixed\n\n- Consolidated fix.\n"
      )
      commit_all(repo, "Record the final React on Rails 1.0.1 changelog (#999)")

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--check")
      expect(status.exitstatus).to eq(1)
      expect(stderr).to include("CHECK FAILED")

      stdout, stderr, status =
        run_script(
          repo,
          "--source",
          "release/1.0.1",
          "--target",
          "main",
          "--changelog",
          "--check",
          "--ack-final-changelog-source",
          source_changelog_sha
        )
      expect(status).to be_success, stderr
      expect(stdout).to include("Authoritative final 1.0.1 changelog is unchanged")

      git(repo, "checkout", "release/1.0.1")
      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n#### Fixed\n\n- Corrected release fix.\n"
      )
      commit_all(repo, "Correct final changelog")
      git(repo, "checkout", "main")

      _stdout, stderr, status =
        run_script(
          repo,
          "--source",
          "release/1.0.1",
          "--target",
          "main",
          "--changelog",
          "--check",
          "--ack-final-changelog-source",
          source_changelog_sha
        )
      expect(status.exitstatus).to eq(2)
      expect(stderr).to include("current source CHANGELOG.md commit")
    end
  end

  it "does not dedupe against an unbound active final section" do
    with_release_repo do |repo|
      final_changelog =
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n" \
        "#### Fixed\n\n- Final release fix. (PR #101)\n"
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "CHANGELOG.md", final_changelog)
      source_changelog_sha = commit_all(repo, "Stamp final changelog")
      git(repo, "checkout", "main")

      write_file(repo, "CHANGELOG.md", final_changelog)
      commit_all(repo, "Record the final React on Rails 1.0.1 changelog (#999)")

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--check")

      expect(status.exitstatus).to eq(1)
      expect(stderr).to include("CHECK FAILED")

      stdout, stderr, status =
        run_script(
          repo,
          "--source",
          "release/1.0.1",
          "--target",
          "main",
          "--changelog",
          "--check",
          "--ack-final-changelog-source",
          source_changelog_sha
        )

      expect(status).to be_success, stderr
      expect(stdout).to include("Authoritative final 1.0.1 changelog is unchanged")
    end
  end

  it "does not accept an authoritative changelog commit without the final version section" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(
        repo,
        "CHANGELOG.md",
        "# Change Log\n\n### [Unreleased]\n\n### [1.0.1] - 2026-07-24\n\n#### Fixed\n\n- Release fix.\n"
      )
      commit_all(repo, "Stamp final changelog")
      git(repo, "checkout", "main")

      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [Unreleased]\n\n- Main-only note.\n")
      commit_all(repo, "Record the final React on Rails 1.0.1 changelog (#999)")

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--check")

      expect(status.exitstatus).to eq(1)
      expect(stderr).to include("CHECK FAILED")
    end
  end

  it "dry-runs release and target branches with unrelated root histories" do
    with_release_repo do |repo|
      git(repo, "checkout", "--orphan", "release/1.0.1")
      write_file(repo, "release-seed-only.txt", "rewritten release root\n")
      release_root_sha = commit_all(repo, "Seed rewritten release history")
      write_file(repo, "app.txt", "base\nrelease fix\n")
      fix_sha = commit_all(repo, "Fix release regression after history rewrite")
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stderr).to eq("")
      expect(stdout).to include("MANUAL #{release_root_sha[0, 12]} Seed rewritten release history")
      expect(stdout).to include("root commit from unrelated history")
      expect(stdout).not_to include("PICK #{release_root_sha[0, 12]} Seed rewritten release history")
      expect(stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression after history rewrite")
      expect(stdout).to include("DRY RUN")

      stdout, stderr, status = run_script(
        repo,
        "--source",
        "release/1.0.1",
        "--target",
        "main",
        "--ack-manual",
        release_root_sha
      )

      expect(status).to be_success, stderr
      expect(stdout).to include("Cherry-picking #{fix_sha[0, 12]} Fix release regression after history rewrite")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")
      expect(File).not_to exist(File.join(repo, "release-seed-only.txt"))
    end
  end

  it "fails closed when shallow history prevents finding a merge base" do
    with_release_repo do |repo|
      main_sha = git(repo, "rev-parse", "main").strip
      git(repo, "checkout", "--orphan", "release/1.0.1")
      release_root_sha = commit_all(repo, "Seed shallow release history")
      write_file(repo, "app.txt", "base\nrelease fix\n")
      commit_all(repo, "Fix release regression after shallow boundary")
      git(repo, "checkout", "main")

      git_dir = git(repo, "rev-parse", "--git-dir").strip
      shallow_boundaries = [main_sha, release_root_sha].sort.join("\n")
      File.write(File.join(repo, git_dir, "shallow"), "#{shallow_boundaries}\n")

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).not_to be_success
      expect(stderr).to include("repository history is shallow")
      expect(stderr).to include("git fetch --unshallow")
    end
  end

  it "skips bare rc version bump subjects before version-drift checks" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.rc"))
      bare_rc_bump_sha = commit_all(repo, "Bump version to 1.0.1.rc")
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{bare_rc_bump_sha[0, 12]} Bump version to 1.0.1.rc")
      expect(stdout).to include("rc version bump commit")
      expect(stdout).to include("Summary: 0 commits to cherry-pick, 1 commit skipped.")
    end
  end

  it "skips prerelease package pins superseded by a live stable forward-port" do
    with_release_repo do |repo|
      base_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "package.txt", "widget=2.0.0-rc.1\n")
      prerelease_sha = commit_all(repo, "Update Widget package pin to 2.0.0-rc.1 (#10)")
      write_file(repo, "package.txt", "widget=2.0.0\n")
      commit_all(repo, "Adopt stable Widget 2.0.0 (#11)")

      git(repo, "checkout", "main")
      write_file(repo, "package.txt", "widget=2.0.0\n")
      git(repo, "add", "package.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Forward-port stable Widget (#12)",
        "-m",
        "- cherry-picked the merged #11 squash commit with `git cherry-pick -x`"
      )
      expect(git(repo, "merge-base", "release/1.0.1", "main").strip).to eq(base_sha)

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{prerelease_sha[0, 12]} Update Widget package pin to 2.0.0-rc.1 (#10)")
      expect(stdout).to include("prerelease package pin is superseded by later stable source commit")
      expect(stdout).not_to include("PICK #{prerelease_sha[0, 12]}")
    end
  end

  it "requires manual inspection when a stable forward-port lacks cumulative prerelease state" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "package.txt", "widget=2.0.0-rc.1\nmode=new\n")
      prerelease_sha = commit_all(repo, "Update Widget package pin to 2.0.0-rc.1 (#10)")
      write_file(repo, "package.txt", "widget=2.0.0\nmode=new\n")
      stable_sha = commit_all(repo, "Adopt stable Widget 2.0.0 (#11)")

      git(repo, "checkout", "main")
      write_file(repo, "package.txt", "widget=2.0.0\nmode=old\n")
      git(repo, "add", "package.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Forward-port stable Widget (#12)",
        "-m",
        "- cherry-picked the merged #11 squash commit with `git cherry-pick -x`\n\n" \
        "(cherry picked from commit #{stable_sha})"
      )

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")

      expect(status.exitstatus).to eq(1)
      expect(stderr).to include("CHECK FAILED")
      expect(stdout).to include("MANUAL #{prerelease_sha[0, 12]}")
      expect(stdout).to include("cumulative state of the prerelease commit's paths differs")
      expect(stdout).not_to include("SKIP #{prerelease_sha[0, 12]}")
    end
  end

  it "preserves a scoped package name when a stable forward-port supersedes its prerelease pin" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "package.txt", "@scope/widget=2.0.0-rc.1\n")
      prerelease_sha = commit_all(repo, "Update @scope/widget package pin to 2.0.0-rc.1 (#10)")
      write_file(repo, "package.txt", "@scope/widget=2.0.0\n")
      commit_all(repo, "Adopt stable @scope/widget 2.0.0 (#11)")

      git(repo, "checkout", "main")
      write_file(repo, "package.txt", "@scope/widget=2.0.0\n")
      git(repo, "add", "package.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Forward-port stable @scope/widget (#12)",
        "-m",
        "- cherry-picked the merged #11 squash commit with `git cherry-pick -x`"
      )

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{prerelease_sha[0, 12]} Update @scope/widget package pin")
      expect(stdout).to include("prerelease package pin is superseded by later stable source commit")
      expect(stdout).not_to include("PICK #{prerelease_sha[0, 12]}")
    end
  end

  it "does not treat a different dependency at the same stable version as superseding a prerelease pin" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "package.txt", "widget=2.0.0-rc.1\ngadget=1.0.0\n")
      prerelease_sha = commit_all(repo, "Update Widget package pin to 2.0.0-rc.1 (#10)")
      write_file(repo, "package.txt", "widget=2.0.0-rc.1\ngadget=2.0.0\n")
      stable_sha = commit_all(repo, "Adopt stable Gadget 2.0.0 (#11)")

      git(repo, "checkout", "main")
      write_file(repo, "package.txt", "widget=1.0.0\ngadget=2.0.0\n")
      git(repo, "add", "package.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Forward-port stable Gadget (#12)",
        "-m",
        "- cherry-picked the merged #11 squash commit with `git cherry-pick -x`\n\n" \
        "(cherry picked from commit #{stable_sha})"
      )

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{prerelease_sha[0, 12]} Update Widget package pin to 2.0.0-rc.1 (#10)")
      expect(stdout).not_to include("prerelease package pin is superseded")
    end
  end

  it "skips reverts of skipped rc version bump commits" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.rc.1"))
      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [1.0.1.rc.1]\n- RC notes\n")
      rc_bump_sha = commit_all(repo, "Bump version to 1.0.1.rc.1")
      git(repo, "revert", "--no-edit", "HEAD")
      rc_revert_sha = git(repo, "rev-parse", "HEAD").strip

      git(repo, "checkout", "main")
      commit_count = git(repo, "rev-list", "--count", "main").strip

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{rc_bump_sha[0, 12]} Bump version to 1.0.1.rc.1")
      expect(stdout).to include("SKIP #{rc_revert_sha[0, 12]} Revert \"Bump version to 1.0.1.rc.1\"")
      expect(stdout).to include("reverts a release-only version bump that is skipped for main")
      expect(stdout).to include("Nothing to cherry-pick")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
      expect(File.read(File.join(repo, "react_on_rails/lib/react_on_rails/version.rb"))).to include("1.0.0")
    end
  end

  it "reports no commits when the source has nothing ahead of the target" do
    with_release_repo do |repo|
      stdout, stderr, status = run_script(repo, "--source", "main", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("No commits found in main..main.")
      expect(stdout).to include("DRY RUN")
    end
  end

  it "does not require a clean worktree or checkout target for a no-op normal run" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "feature-work")
      write_file(repo, "scratch.txt", "local notes\n")

      stdout, stderr, status = run_script(repo, "--source", "main", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("No commits found in main..main.")
      expect(stdout).to include("Nothing to cherry-pick")
      expect(git(repo, "rev-parse", "--abbrev-ref", "HEAD").strip).to eq("feature-work")
      expect(File.read(File.join(repo, "scratch.txt"))).to eq("local notes\n")
    end
  end

  it "rejects no-op normal runs while a cherry-pick is in progress" do
    with_release_repo do |repo|
      git_dir = git(repo, "rev-parse", "--git-dir").strip
      File.write(File.join(repo, git_dir, "CHERRY_PICK_HEAD"), git(repo, "rev-parse", "HEAD"))

      stdout, stderr, status = run_script(repo, "--source", "main", "--target", "main")

      expect(status).not_to be_success
      expect(stdout).to include("No commits found in main..main.")
      expect(stdout).not_to include("Nothing to cherry-pick")
      expect(stderr).to include("a cherry-pick is already in progress")
    end
  end

  it "rejects check mode while a real empty cherry-pick is in progress" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "duplicate-source")
      write_file(repo, "app.txt", "base\nduplicate change\n")
      duplicate_sha = commit_all(repo, "Apply duplicate change from source")

      git(repo, "checkout", "main")
      write_file(repo, "app.txt", "base\nduplicate change\n")
      commit_all(repo, "Apply duplicate change independently")

      _stdout, _stderr, cherry_pick_status =
        Open3.capture3(git_env, "git", "cherry-pick", duplicate_sha, chdir: repo)
      expect(cherry_pick_status.exitstatus).to eq(1)
      git_dir = git(repo, "rev-parse", "--git-dir").strip
      expect(File).to exist(File.join(repo, git_dir, "CHERRY_PICK_HEAD"))
      expect(git(repo, "status", "--porcelain")).to eq("")

      stdout, stderr, status = run_script(repo, "--source", "main", "--target", "main", "--check")

      expect(status.exitstatus).to eq(3)
      expect(stdout).not_to include("CHECK PASSED")
      expect(stderr).to include("a cherry-pick is already in progress")

      stdout, stderr, status =
        run_script(repo, "--source", "main", "--target", "main", "--changelog", "--check")

      expect(status.exitstatus).to eq(3)
      expect(stdout).not_to include("CHECK PASSED")
      expect(stderr).to include("a cherry-pick is already in progress")
    end
  end

  it "skips initially empty release commits before cherry-picking" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      git(repo, "commit", "--allow-empty", "--no-gpg-sign", "-m", "Record release-only marker")
      empty_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")
      commit_count = git(repo, "rev-list", "--count", "main").strip

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{empty_sha[0, 12]} Record release-only marker")
      expect(stdout).to include("empty commit; cherry-picking would only create a no-op commit on main")
      expect(stdout).to include("Nothing to cherry-pick")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
    end
  end

  it "defers changelog-only commits to the reconciliation pass" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [1.0.1.rc.1]\n- Release fix\n")
      changelog_sha = commit_all(repo, "Update changelog for 1.0.1.rc.1")
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{changelog_sha[0, 12]} Update changelog for 1.0.1.rc.1")
      expect(stdout).to include("changelog-only commit; use --changelog reconciliation")
    end
  end

  it "prints usage without a stack trace for argument errors" do
    _stdout, stderr, status = run_script_from_repo_root("--bogus")

    expect(status.exitstatus).to eq(2)
    expect(stderr).to include("ERROR: invalid option: --bogus")
    expect(stderr).to include("Usage: script/release-forward-port")
    expect(stderr).not_to include("script/release-forward-port:")
  end

  it "rejects an extra positional arg when --target is already set" do
    with_release_repo do |repo|
      add_rc_bump_and_fix(repo)

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "typo", "--dry-run")

      expect(status.exitstatus).to eq(2)
      expect(stderr).to include("ERROR: too many arguments: typo")
      expect(stderr).to include("Usage: script/release-forward-port")
    end
  end

  it "uses a leftover positional as the target when only --source is set" do
    with_release_repo do |repo|
      add_rc_bump_and_fix(repo)

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("target: main")
      expect(stdout).to include("PICK")
    end
  end

  it "accepts positional source and target refs" do
    with_release_repo do |repo|
      add_rc_bump_and_fix(repo)

      stdout, stderr, status = run_script(repo, "release/1.0.1", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("source: release/1.0.1")
      expect(stdout).to include("target: main")
      expect(stdout).to include("PICK")
    end
  end

  it "skips commits already applied without an -x footer when the patch is still in the target tree" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      # Apply the fix onto main WITHOUT -x so there is no
      # "(cherry picked from commit ...)" footer; the helper must confirm the
      # equivalent target patch is still present in history before skipping it.
      git(repo, "cherry-pick", fix_sha)
      latest_body = git(repo, "log", "-1", "--format=%B")
      expect(latest_body).not_to include("cherry picked from commit")
      commit_count = git(repo, "rev-list", "--count", "main").strip

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("patch already exists on main according to target history")
      expect(stdout).to include("Nothing to cherry-pick")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
    end
  end

  it "requires manual inspection for adapted release backports whose narrated upstream PR is live on target" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\nnewer main fix\n")
      commit_all(repo, "Fix release regression on main (#123)")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~1")
      write_file(repo, "app.txt", "base\nrelease-adapted fix\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Backport release regression (#456)",
        "-m",
        "Backport the fix from #123 to the release train after the release-only prerequisite in #789.",
        "-m",
        "This is equivalent to main PR #123 with release-specific behavior preserved."
      )
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("MANUAL #{release_fix_sha[0, 12]} Backport release regression (#456)")
      expect(stdout).to include("does not prove whole-commit equivalence")
      expect(stdout).not_to include("PICK #{release_fix_sha[0, 12]} Backport release regression (#456)")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nnewer main fix\n")
    end
  end

  it "does not let generic backport narration hide release-only changes" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\nmain fix\n")
      commit_all(repo, "Fix release regression on main (#123)")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~1")
      write_file(repo, "app.txt", "base\nrelease-adapted fix\n")
      write_file(repo, "release-only.txt", "release-only follow-up\n")
      git(repo, "add", "app.txt", "release-only.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Backport release regression (#456)",
        "-m",
        "Backports #123 to the release train."
      )
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")

      expect(status.exitstatus).to eq(1), stderr
      expect(stdout).to include("MANUAL #{release_fix_sha[0, 12]} Backport release regression (#456)")
      expect(stdout).not_to include("source commit identifies a live upstream PR already present on main")
    end
  end

  it "does not trust an equivalence sentence when the source commit changes an uncovered path" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\nmain fix\n")
      commit_all(repo, "Fix release regression on main (#123)")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~1")
      write_file(repo, "app.txt", "base\nrelease-adapted fix\n")
      write_file(repo, "release-only.txt", "release-only follow-up\n")
      git(repo, "add", "app.txt", "release-only.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Backport release regression (#456)",
        "-m",
        "Backports #123 to the release train.",
        "-m",
        "This is equivalent to main PR #123 with release-specific behavior preserved."
      )
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")

      expect(status.exitstatus).to eq(1), stderr
      expect(stdout).to include("MANUAL #{release_fix_sha[0, 12]} Backport release regression (#456)")
      expect(stdout).not_to include("source commit identifies a live upstream PR already present on main")
    end
  end

  it "recognizes a backport action that replaces code with an already-merged implementation" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\nmain scanner fix\n")
      target_sha = commit_all(repo, "Forward-port scanner fix to main (#4668)")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~1")
      write_file(repo, "app.txt", "base\nrelease-adapted scanner fix\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Backport safe scanner fix (#4671)",
        "-m",
        "During the forward-port in #4668, review found the unsafe release implementation.",
        "-m",
        "- replaces the release regex with the deterministic scanner already reviewed and merged in #4668"
      )
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("MANUAL #{release_fix_sha[0, 12]} Backport safe scanner fix (#4671)")
      expect(stdout).to include("does not prove whole-commit equivalence")
      expect(stdout).not_to include("PICK #{release_fix_sha[0, 12]} Backport safe scanner fix (#4671)")

      git(repo, "revert", "--no-edit", target_sha)
      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{release_fix_sha[0, 12]} Backport safe scanner fix (#4671)")
    end
  end

  it "requires both the upstream PR and the separately forward-ported review fix for a composite backport" do
    with_release_repo do |repo|
      write_file(repo, "base-fix.txt", "main implementation\n")
      upstream_sha = commit_all(repo, "Fix prerelease retry ambiguity (#123)")
      write_file(repo, "second-fix.txt", "second main implementation\n")
      second_upstream_sha = commit_all(repo, "Fix follow-up retry ambiguity (#124)")
      write_file(repo, "review-fix.txt", "main review guard\n")
      git(repo, "add", "review-fix.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Release: forward-port post-review guard (#999)",
        "-m",
        "Forward-port the review fix from release PR #456 so main has the same fail-closed behavior."
      )
      review_fix_sha = git(repo, "rev-parse", "HEAD").strip

      git(repo, "checkout", "-b", "release/1.0.1", "#{upstream_sha}^")
      write_file(repo, "base-fix.txt", "release-adapted implementation\n")
      write_file(repo, "second-fix.txt", "second release-adapted implementation\n")
      write_file(repo, "review-fix.txt", "release review guard\n")
      git(repo, "add", "base-fix.txt", "second-fix.txt", "review-fix.txt")
      release_sha = commit_all(
        repo,
        "Backport fail-closed prerelease retry (#456)\n\n" \
        "Backports #123 and includes the reviewed post-pull downgrade guard.\n\n" \
        "Backports #124 to the release train."
      )
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("MANUAL #{release_sha[0, 12]} Backport fail-closed prerelease retry (#456)")
      expect(stdout).to include("does not prove whole-commit equivalence")
      expect(stdout).not_to include("PICK #{release_sha[0, 12]} Backport fail-closed prerelease retry (#456)")

      [upstream_sha, second_upstream_sha, review_fix_sha].each do |required_sha|
        git(repo, "revert", "--no-edit", required_sha)
        revert_sha = git(repo, "rev-parse", "HEAD").strip
        stdout, stderr, status =
          run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

        expect(status).to be_success, stderr
        expect(stdout).to include("PICK #{release_sha[0, 12]} Backport fail-closed prerelease retry (#456)")
        git(repo, "revert", "--no-edit", revert_sha)
      end
    end
  end

  it "does not mistake an upstream title reference for the composite backport's release PR" do
    with_release_repo do |repo|
      shared_base_sha = git(repo, "rev-parse", "HEAD").strip
      write_file(repo, "base-fix.txt", "main implementation\n")
      commit_all(repo, "Fix prerelease retry ambiguity (#789)")
      write_file(repo, "unrelated-review.txt", "unrelated review change\n")
      git(repo, "add", "unrelated-review.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Forward-port an unrelated review guard (#999)",
        "-m",
        "Forward-port the review fix from release PR #123."
      )

      git(repo, "checkout", "-b", "release/1.0.1", shared_base_sha)
      write_file(repo, "base-fix.txt", "release-adapted implementation\n")
      write_file(repo, "release-review.txt", "required release review guard\n")
      git(repo, "add", "base-fix.txt", "release-review.txt")
      release_sha = commit_all(
        repo,
        "Backport upstream #123 with reviewed guard (#456)\n\n" \
        "Backports #789 and includes the reviewed release-only guard."
      )
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")

      expect(status.exitstatus).to eq(1)
      expect(stderr).to include("CHECK FAILED")
      expect(stdout).to include("PICK #{release_sha[0, 12]} Backport upstream #123 with reviewed guard (#456)")
      expect(stdout).not_to include("source commit identifies a live upstream PR already present on main")
    end
  end

  it "does not trust negated or contrastive backport prose as provenance" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\nunrelated main change\n")
      commit_all(repo, "Unrelated main feature (#123)")
      write_file(repo, "other.txt", "other unrelated main change\n")
      commit_all(repo, "Other unrelated main feature (#456)")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~2")
      negative_segments = [
        "Backport the fix not from #123.",
        "Backport this behavior, not from #123 but from #456.",
        "- replaces the regex with code not already reviewed and merged in #456",
        "Backport the fix that doesn't come from #123 to the release train.",
        "Backport this behavior that isn’t from #123 to the release train.",
        "- replaces the regex with code that wasn't already reviewed and merged in #456"
      ]
      write_file(repo, "release-fix.txt", "unique release fix\n")
      git(repo, "add", "release-fix.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Fix separate release regression (#900)",
        "-m",
        negative_segments.join("\n\n")
      )
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(
        repo,
        "--source",
        "release/1.0.1",
        "--target",
        "main",
        "--dry-run",
        env: { "LANG" => "C", "LC_ALL" => "C", "RUBYOPT" => "-EUS-ASCII" }
      )

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{release_fix_sha[0, 12]} Fix separate release regression (#900)")
      expect(stdout).not_to include("source commit identifies a live upstream PR")
    end
  end

  it "does not treat incidental merged-in references as forward-port provenance" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\noriginal main feature\n")
      commit_all(repo, "Original feature (#123)")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~1")
      write_file(repo, "app.txt", "base\nseparate release fix\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Fix separate release regression (#456)",
        "-m",
        "Follow-up to behavior merged in #123; this adds a separate release fix."
      )
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{release_fix_sha[0, 12]} Fix separate release regression (#456)")
      expect(stdout).not_to include("source commit identifies a live upstream PR")
    end
  end

  it "does not skip composite backports until every narrated upstream PR is live on target" do
    with_release_repo do |repo|
      write_file(repo, "first.txt", "first main fix\n")
      commit_all(repo, "Fix first release regression on main (#123)")
      write_file(repo, "second.txt", "second main fix\n")
      commit_all(repo, "Fix second release regression on main (#124)")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~2")
      write_file(repo, "first.txt", "first release-adapted fix\n")
      write_file(repo, "third.txt", "third release-only fix\n")
      git(repo, "add", "first.txt", "third.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Backport release regressions (#456)",
        "-m",
        "Backports #123, #124, and #125 to the release train."
      )
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{release_fix_sha[0, 12]} Backport release regressions (#456)")
      expect(stdout).not_to include("source commit identifies a live upstream PR")
    end
  end

  it "does not skip a narrated upstream PR after its target commit is reverted" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\nmain fix\n")
      commit_all(repo, "Fix release regression on main (#123)")
      git(repo, "revert", "--no-edit", "HEAD")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~2")
      write_file(repo, "app.txt", "base\nrelease fix\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Backport release regression (#456)",
        "-m",
        "Backports #123 to the release train."
      )
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{release_fix_sha[0, 12]} Backport release regression (#456)")
      expect(stdout).not_to include("source commit identifies a live upstream PR")
    end
  end

  it "skips generated LLM artifact-only commits" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "llms-full.txt", "generated OSS docs\n")
      write_file(repo, "llms-full-pro.txt", "generated Pro docs\n")
      artifact_sha = commit_all(repo, "Regenerate release-branch llms artifacts")
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{artifact_sha[0, 12]} Regenerate release-branch llms artifacts")
      expect(stdout).to include("generated LLM artifact-only commit")
    end
  end

  it "defers commits containing only changelog and generated LLM artifacts" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [1.0.1.rc.1]\n- RC notes\n")
      write_file(repo, "llms-full.txt", "generated release docs\n")
      artifact_sha = commit_all(repo, "Stamp release docs and changelog")
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{artifact_sha[0, 12]} Stamp release docs and changelog")
      expect(stdout).to include("changelog/generated artifact-only commit")
    end
  end

  it "ignores regenerated LLM artifacts when matching an independently applied code patch" do
    with_release_repo do |repo|
      base_sha = git(repo, "rev-parse", "HEAD").strip

      write_file(repo, "app.txt", "base\nshared fix\n")
      write_file(repo, "llms-full.txt", "generated from current main docs\n")
      commit_all(repo, "Apply the equivalent fix independently")

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      write_file(repo, "app.txt", "base\nshared fix\n")
      write_file(repo, "llms-full.txt", "stale release-branch generation\n")
      release_fix_sha = commit_all(repo, "Fix release regression and regenerate docs")
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{release_fix_sha[0, 12]} Fix release regression and regenerate docs")
      expect(stdout).to include("patch already exists on main")
    end
  end

  it "skips no-footer cherry-picks after later target context changes" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      git(repo, "cherry-pick", fix_sha)
      write_file(repo, "app.txt", "base updated on main\nrelease fix\n")
      commit_all(repo, "Adjust target context around release fix")
      commit_count = git(repo, "rev-list", "--count", "main").strip

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("patch already exists on main according to target history")
      expect(stdout).to include("Nothing to cherry-pick")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
      expect(File.read(File.join(repo, "app.txt"))).to eq("base updated on main\nrelease fix\n")
    end
  end

  it "skips source patches embedded in combined target commits that mention the source subject" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      write_file(repo, "app.txt", "base\nrelease fix\n")
      write_file(repo, "main-only.txt", "combined target work\n")
      commit_all(repo, "Forward-port release fixes\n\nIncludes: Fix release regression")
      commit_count = git(repo, "rev-list", "--count", "main").strip

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("patch already exists on main according to target history")
      expect(stdout).to include("DRY RUN")
      expect(stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
    end
  end

  it "skips source patches embedded in combined target commits that mention the source PR" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "app.txt", "base\nrelease fix\n")
      fix_sha = commit_all(repo, "Fix release regression (#123)")
      git(repo, "checkout", "main")

      write_file(repo, "app.txt", "base\nrelease fix\n")
      write_file(repo, "main-only.txt", "combined target work\n")
      commit_all(repo, "Forward-port release fixes\n\nIncludes #123 with other release work")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("patch already exists on main according to target history")
      expect(stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression (#123)")
    end
  end

  it "ignores changelog differences when matching mixed commits to combined forward-ports" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "app.txt", "base\nrelease fix\n")
      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [1.0.1.rc.1]\n- Release wording\n")
      fix_sha = commit_all(repo, "Fix release regression (#123)")
      git(repo, "checkout", "main")

      write_file(repo, "app.txt", "base\nrelease fix\n")
      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [Unreleased]\n- Mainline wording\n")
      commit_all(repo, "Forward-port release fixes\n\nIncludes #123 with reconciled changelog wording")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("patch already exists on main according to target history")
      expect(stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression (#123)")
    end
  end

  it "does not trust a source-subject mention when the target patch differs" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      write_file(repo, "app.txt", "base\ndifferent target fix\n")
      write_file(repo, "main-only.txt", "combined target work\n")
      commit_all(repo, "Discuss release forward-port\n\nCandidate: Fix release regression")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(stdout).not_to include("patch already exists on main according to target history")
    end
  end

  it "trusts a live target commit that narrates its conflict-resolved forward-port" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "app.txt", "base\nrelease-adapted fix\n")
      fix_sha = commit_all(repo, "Fix release regression (#123)")
      git(repo, "checkout", "main")

      write_file(repo, "app.txt", "base\nnewer main fix\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Forward-port release regression (#999)",
        "-m",
        "- cherry-picked release PR #123 with `git cherry-pick -x`\n\n" \
        "The conflict resolution preserves newer main behavior."
      )

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("source-bound forward-port narration")
      expect(stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression (#123)")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nnewer main fix\n")
    end
  end

  it "recognizes wrapped exact-source provenance from a focused forward-port PR" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "app.txt", "base\nrelease-adapted fix\n")
      fix_sha = commit_all(repo, "Fix release regression (#123)")
      git(repo, "checkout", "main")

      write_file(repo, "app.txt", "base\nnewer main-compatible fix\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Integrate release regression (#999)",
        "-m",
        "The commit retains `cherry-pick -x` provenance from source squash commit\n`#{fix_sha}`."
      )
      forward_port_sha = git(repo, "rev-parse", "HEAD").strip

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("source-bound forward-port narration")
      expect(stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression (#123)")

      git(repo, "revert", "--no-edit", forward_port_sha)
      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression (#123)")
    end
  end

  it "trusts a Forward-port commit whose action line names the release PR" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "license.txt", "release license behavior\n")
      fix_sha = commit_all(repo, "Publish accurate license metadata (#4660)")
      git(repo, "checkout", "main")

      write_file(repo, "license.txt", "conflict-adapted main license behavior\n")
      git(repo, "add", "license.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Forward-port license metadata to main (#4668)",
        "-m",
        "- forward-ports the complete reviewed licensing change from release\n" \
        "PR #4660\n" \
        "- preserves newer mainline token handling"
      )

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("source-bound forward-port narration")
      expect(stdout).not_to include("PICK #{fix_sha[0, 12]} Publish accurate license metadata (#4660)")
    end
  end

  it "does not trust negated target forward-port narration" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "license.txt", "release-only license behavior\n")
      fix_sha = commit_all(repo, "Publish accurate license metadata (#4660)")
      git(repo, "checkout", "main")

      write_file(repo, "other.txt", "unrelated main behavior\n")
      git(repo, "add", "other.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Forward-port unrelated license work (#4668)",
        "-m",
        "- forward-ports no code from release PR #4660\n" \
        "- forward-ports nothing from release PR #4660\n" \
        "- forward-ports the reviewed change that wasn't from release PR #4660"
      )

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{fix_sha[0, 12]} Publish accurate license metadata (#4660)")
      expect(stdout).not_to include("source-bound forward-port narration")
    end
  end

  it "does not trust a narrated forward-port unless the narration names this source PR" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "app.txt", "base\nrelease fix\n")
      fix_sha = commit_all(repo, "Fix release regression (#11)")
      git(repo, "checkout", "main")

      write_file(repo, "other.txt", "different forward-port\n")
      git(repo, "add", "other.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Forward-port a different regression (#999)",
        "-m",
        "This commit discusses release PR #11, but did not apply it.\n\n" \
        "- cherry-picked release PR #12 with `git cherry-pick -x`"
      )

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression (#11)")
      expect(stdout).not_to include("source-bound forward-port narration")
    end
  end

  it "uses only the terminal squash trailer as the source PR identity" do
    with_release_repo do |repo|
      shared_base_sha = git(repo, "rev-parse", "HEAD").strip
      write_file(repo, "other.txt", "unrelated main behavior\n")
      git(repo, "add", "other.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Forward-port unrelated upstream work (#999)",
        "-m",
        "- cherry-picked release PR #123 with `git cherry-pick -x`"
      )

      git(repo, "checkout", "-b", "release/1.0.1", shared_base_sha)
      write_file(repo, "needed.txt", "required release behavior\n")
      fix_sha = commit_all(repo, "Backport upstream #123 for release (#456)")
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")

      expect(status.exitstatus).to eq(1)
      expect(stderr).to include("CHECK FAILED")
      expect(stdout).to include("PICK #{fix_sha[0, 12]} Backport upstream #123 for release (#456)")
      expect(stdout).not_to include("source-bound forward-port narration")
    end
  end

  it "uses source-body backport PR references to find exact target patches" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "top\nanchor\nbottom\n")
      shared_base_sha = commit_all(repo, "Prepare shared source context")

      write_file(repo, "app.txt", "top\nanchor\nmain bottom\n")
      commit_all(repo, "Change adjacent target context")
      write_file(repo, "app.txt", "top\nanchor\nmain fix\nmain bottom\n")
      commit_all(repo, "Fix release regression on main (#123)")

      git(repo, "checkout", "-b", "release/1.0.1", shared_base_sha)
      write_file(repo, "app.txt", "top\nanchor\nmain fix\nbottom\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Backport release regression (#456)",
        "-m",
        "Source PR: #123"
      )
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("patch already exists on main according to target history")
      expect(stdout).not_to include("PICK #{release_fix_sha[0, 12]} Backport release regression (#456)")
    end
  end

  it "does not trust zero-context provenance when the target patch differs" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "top\nanchor\nbottom\n")
      shared_base_sha = commit_all(repo, "Prepare shared source context")

      write_file(repo, "app.txt", "top\nanchor\ndifferent main fix\nbottom\n")
      commit_all(repo, "Fix a different regression on main (#123)")

      git(repo, "checkout", "-b", "release/1.0.1", shared_base_sha)
      write_file(repo, "app.txt", "top\nanchor\nrelease fix\nbottom\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Backport release regression (#456)",
        "-m",
        "Source PR: #123"
      )
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{release_fix_sha[0, 12]} Backport release regression (#456)")
      expect(stdout).not_to include("patch already exists on main according to target history")
    end
  end

  it "skips no-footer target patches that rename the source path" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      git(repo, "mv", "app.txt", "renamed file.txt")
      write_file(repo, "renamed file.txt", "base\nrelease fix\n")
      commit_all(repo, "Rename and apply release fix manually")
      commit_count = git(repo, "rev-list", "--count", "main").strip

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("patch already exists on main according to target history")
      expect(stdout).to include("Nothing to cherry-pick")
      expect(stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
      expect(File.read(File.join(repo, "renamed file.txt"))).to eq("base\nrelease fix\n")
    end
  end

  it "does not skip a no-footer cherry-pick that was later reverted" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      git(repo, "cherry-pick", fix_sha)
      git(repo, "revert", "--no-edit", "HEAD")
      reverted_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\n")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(stdout).not_to include("patch already exists on main according to target history")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")
      expect(git(repo, "rev-list", "--count", "main").strip.to_i).to eq(reverted_count.to_i + 1)

      latest_commit_body = git(repo, "log", "-1", "--format=%B")
      expect(latest_commit_body).to include("(cherry picked from commit #{fix_sha})")
    end
  end

  it "skips no-footer manual reapplications after source-sha reverts" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      git(repo, "cherry-pick", fix_sha)
      git(repo, "revert", "--no-edit", fix_sha)
      write_file(repo, "app.txt", "base\nrelease fix\n")
      commit_all(repo, "Reapply release fix manually")
      reapplied_count = git(repo, "rev-list", "--count", "main").strip

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("patch already exists on main according to target history")
      expect(stdout).to include("Nothing to cherry-pick")
      expect(stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(reapplied_count)
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")
    end
  end

  it "skips no-footer manual reapplications after source-sha reverts and target renames" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      git(repo, "cherry-pick", fix_sha)
      git(repo, "mv", "app.txt", "renamed file.txt")
      commit_all(repo, "Rename target file")
      write_file(repo, "renamed file.txt", "base\n")
      git(repo, "add", "renamed file.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Undo release regression manually after rename",
        "-m",
        "This reverts commit #{fix_sha}."
      )
      write_file(repo, "renamed file.txt", "base\nrelease fix\n")
      commit_all(repo, "Reapply release fix manually after rename")
      reapplied_count = git(repo, "rev-list", "--count", "main").strip

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("patch already exists on main according to target history")
      expect(stdout).to include("Nothing to cherry-pick")
      expect(stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(reapplied_count)
      expect(File.read(File.join(repo, "renamed file.txt"))).to eq("base\nrelease fix\n")
    end
  end

  it "skips live patches after empty source-sha reverts" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      git(repo, "cherry-pick", fix_sha)
      git(
        repo,
        "commit",
        "--allow-empty",
        "--no-gpg-sign",
        "-m",
        "Record empty source revert",
        "-m",
        "This reverts commit #{fix_sha}."
      )
      commit_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("patch already exists on main according to target history")
      expect(stdout).to include("Nothing to cherry-pick")
      expect(stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")
    end
  end

  it "cherry-picks fixes with -x while excluding rc version bump commits" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("Forward-port complete")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")
      expect(File.read(File.join(repo, "react_on_rails/lib/react_on_rails/version.rb"))).to include("1.0.0")

      latest_commit_body = git(repo, "log", "-1", "--format=%B")
      expect(latest_commit_body).to include("Fix release regression")
      expect(latest_commit_body).to include("(cherry picked from commit #{fix_sha})")
      expect(git(repo, "log", "--format=%s", "main")).not_to include("Bump version to 1.0.1.rc.1")
    end
  end

  it "reports release branch merge commits for manual handling" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.rc.1"))
      rc_bump_sha = commit_all(repo, "Bump version to 1.0.1.rc.1")

      git(repo, "checkout", "-b", "release-fix")
      write_file(repo, "app.txt", "base\nrelease fix\n")
      fix_sha = commit_all(repo, "Fix release regression")

      git(repo, "checkout", "release/1.0.1")
      git(repo, "merge", "--no-ff", "release-fix", "-m", "Merge release fix branch")
      merge_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{rc_bump_sha[0, 12]} Bump version to 1.0.1.rc.1")
      expect(stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(stdout).to include("MANUAL #{merge_sha[0, 12]} Merge release fix branch")
      expect(stdout).to include("merge commit; inspect manually for conflict-resolution hunks")
    end
  end

  it "blocks normal mode when release branch merge commits need manual inspection" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "app.txt", "base\nrelease base\n")
      base_fix_sha = commit_all(repo, "Fix release regression")

      git(repo, "checkout", "-b", "release-fix")
      write_file(repo, "merge-only.txt", "merge-only fix\n")
      commit_all(repo, "Fix merge-only regression")

      git(repo, "checkout", "release/1.0.1")
      git(repo, "merge", "--no-ff", "release-fix", "-m", "Merge release fix branch")
      merge_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--all")

      expect(status).not_to be_success
      expect(stdout).to include("PICK #{base_fix_sha[0, 12]} Fix release regression")
      expect(stdout).to include("MANUAL #{merge_sha[0, 12]} Merge release fix branch")
      expect(stdout).not_to include("Forward-port complete")
      expect(stderr).to include("Manual inspection required for #{merge_sha}")
      expect(stderr).to include("Earlier successful picks from this run are already committed and safe")
    end
  end

  it "routes reverts of release-branch merge commits to manual handling" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\nmain fix\n")
      main_fix_sha = commit_all(repo, "Fix release regression")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~1")
      git(repo, "checkout", "-b", "release-fix", main_fix_sha)
      git(repo, "checkout", "release/1.0.1")
      git(repo, "merge", "--no-ff", "release-fix", "-m", "Merge release fix branch")
      merge_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "revert", "-m", "1", "--no-edit", merge_sha)
      merge_revert_sha = git(repo, "rev-parse", "HEAD").strip
      merge_revert_body = git(repo, "log", "-1", "--format=%B")
      expect(merge_revert_body).to include("This reverts commit #{merge_sha}, reversing")
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--ack-manual", merge_sha)

      expect(status).not_to be_success
      expect(stdout).to include("ACK-MANUAL #{merge_sha[0, 12]} Merge release fix branch")
      expect(stdout).to include("MANUAL #{merge_revert_sha[0, 12]} Revert \"Merge release fix branch\"")
      expect(stdout).to include("reverts a release-branch merge commit")
      expect(stderr).to include("Manual inspection required for #{merge_revert_sha}")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nmain fix\n")
    end
  end

  it "keeps earlier picks when a later cherry-pick is aborted" do
    with_release_repo do |repo|
      add_rc_bump_and_fix(repo)
      git(repo, "checkout", "release/1.0.1")
      write_file(repo, "conflict.txt", "release branch\n")
      commit_all(repo, "Fix release conflict")

      git(repo, "checkout", "main")
      write_file(repo, "conflict.txt", "main branch\n")
      commit_all(repo, "Change conflict on main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--all")

      expect(status).not_to be_success
      expect(stdout).to include("Cherry-picking")
      expect(stderr).to include("only the current conflicting commit is abandoned")
      expect(git(repo, "log", "--format=%s", "main")).to include("Fix release regression")

      git(repo, "cherry-pick", "--abort")

      expect(git(repo, "log", "--format=%s", "main")).to include("Fix release regression")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")
    end
  end

  it "is idempotent when release commits were already forward-ported with -x" do
    with_release_repo do |repo|
      add_rc_bump_and_fix(repo)

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).to be_success, first_stderr
      expect(first_stdout).to include("Forward-port complete")
      commit_count = git(repo, "rev-list", "--count", "main").strip

      second_stdout, second_stderr, second_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(second_stdout).to include("Nothing to cherry-pick")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
    end
  end

  it "skips -x cherry-picks after later target context changes" do
    with_release_repo do |repo|
      add_rc_bump_and_fix(repo)

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).to be_success, first_stderr
      expect(first_stdout).to include("Forward-port complete")

      write_file(repo, "app.txt", "base updated on main\nrelease fix\n")
      commit_all(repo, "Adjust target context around release fix")
      commit_count = git(repo, "rev-list", "--count", "main").strip

      second_stdout, second_stderr, second_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(second_stdout).to include("Nothing to cherry-pick")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
      expect(File.read(File.join(repo, "app.txt"))).to eq("base updated on main\nrelease fix\n")
    end
  end

  it "skips -x cherry-picks after unrelated target merges are reverted" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).to be_success, first_stderr
      expect(first_stdout).to include("Forward-port complete")

      git(repo, "checkout", "-b", "unrelated-main-work")
      write_file(repo, "notes.txt", "unrelated target work\n")
      commit_all(repo, "Add unrelated target notes")
      git(repo, "checkout", "main")
      git(repo, "merge", "--no-ff", "unrelated-main-work", "-m", "Merge unrelated target work")
      unrelated_merge_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "revert", "-m", "1", "--no-edit", unrelated_merge_sha)
      commit_count = git(repo, "rev-list", "--count", "main").strip

      second_stdout, second_stderr, second_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(second_stdout).to include("Nothing to cherry-pick")
      expect(second_stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")
    end
  end

  it "skips conflict-resolved -x cherry-picks on rerun" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "app.txt", "release branch\n")
      fix_sha = commit_all(repo, "Fix release regression")

      git(repo, "checkout", "main")
      write_file(repo, "app.txt", "main branch\n")
      commit_all(repo, "Change same line on main")

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(first_status).not_to be_success
      expect(first_stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(first_stderr).to include("Cherry-pick failed for #{fix_sha}")

      write_file(repo, "app.txt", "main branch\nrelease branch\n")
      git(repo, "add", "app.txt")
      git(repo, "-c", "core.editor=true", "cherry-pick", "--continue")
      commit_count = git(repo, "rev-list", "--count", "main").strip
      latest_commit_body = git(repo, "log", "-1", "--format=%B")
      expect(latest_commit_body).to include("(cherry picked from commit #{fix_sha})")

      second_stdout, second_stderr, second_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(second_stdout).to include("Nothing to cherry-pick")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
      expect(File.read(File.join(repo, "app.txt"))).to eq("main branch\nrelease branch\n")
    end
  end

  it "skips release commits cherry-picked from a live target commit" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\nmain fix\n")
      main_fix_sha = commit_all(repo, "Fix release regression")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~1")
      write_file(repo, "app.txt", "base\nrelease-specific fix\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Fix release regression",
        "-m",
        "(cherry picked from commit #{main_fix_sha})"
      )
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{release_fix_sha[0, 12]} Fix release regression")
      expect(stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(stdout).to include("Nothing to cherry-pick")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nmain fix\n")
    end
  end

  it "skips adapted backports that narrate their live target cherry-pick origin" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\nmain fix\n")
      main_fix_sha = commit_all(repo, "Fix release regression on main")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~1")
      write_file(repo, "app.txt", "base\nrelease-adapted fix\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Backport release regression fix",
        "-m",
        "- Cherry-picked main squash commit\n`#{main_fix_sha}` with `-x`.\n" \
        "- Preserves the release-specific conflict resolution."
      )
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{release_fix_sha[0, 12]} Backport release regression fix")
      expect(stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(stdout).to include("Nothing to cherry-pick")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nmain fix\n")
    end
  end

  it "does not trust negated narrated cherry-pick origins" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\nmain fix\n")
      main_fix_sha = commit_all(repo, "Fix release regression on main")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~1")
      write_file(repo, "app.txt", "base\nunique release fix\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Fix separate release regression",
        "-m",
        "We never cherry-picked main squash commit `#{main_fix_sha}` with `-x`.\n\n" \
        "This wasn't cherry-picked main commit `#{main_fix_sha}` with `-x`."
      )
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{release_fix_sha[0, 12]} Fix separate release regression")
      expect(stdout).not_to include("already forward-ported to main via cherry-pick -x evidence")
    end
  end

  it "picks release commits cherry-picked from target merge commits that were later reverted" do
    with_release_repo do |repo|
      base_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "-b", "feature")
      write_file(repo, "app.txt", "base\nmain merge fix\n")
      commit_all(repo, "Fix regression through feature branch")

      git(repo, "checkout", "main")
      git(repo, "merge", "--no-ff", "feature", "-m", "Merge feature fix")
      merge_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "revert", "-m", "1", "--no-edit", merge_sha)
      merge_revert_body = git(repo, "log", "-1", "--format=%B")
      expect(merge_revert_body).to include("This reverts commit #{merge_sha}, reversing")

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      git(repo, "cherry-pick", "-x", "-m", "1", merge_sha)
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{release_fix_sha[0, 12]} Merge feature fix")
      expect(stdout).to include("Forward-port complete")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nmain merge fix\n")
    end
  end

  it "picks release commits cherry-picked from target feature commits whose merge was later reverted" do
    with_release_repo do |repo|
      base_sha, feature_sha = add_reverted_feature_merge(repo)

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      git(repo, "cherry-pick", "-x", feature_sha)
      release_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{release_fix_sha[0, 12]} Fix regression through feature branch")
      expect(stdout).to include("Forward-port complete")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nmain merge fix\n")
    end
  end

  it "picks no-footer release commits when the matching target merge was later reverted" do
    with_release_repo do |repo|
      base_sha, = add_reverted_feature_merge(repo)

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      write_file(repo, "app.txt", "base\nmain merge fix\n")
      release_fix_sha = commit_all(repo, "Fix release regression")
      release_fix_body = git(repo, "log", "-1", "--format=%B")
      expect(release_fix_body).not_to include("cherry picked from commit")
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{release_fix_sha[0, 12]} Fix release regression")
      expect(stdout).to include("Forward-port complete")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nmain merge fix\n")
    end
  end

  it "routes release-only reverts of reverse cherry-picks to manual handling" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\nmain fix\n")
      main_fix_sha = commit_all(repo, "Fix release regression")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~1")
      git(repo, "cherry-pick", "-x", main_fix_sha)
      release_pick_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "revert", "--no-edit", "HEAD")
      release_revert_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")
      commit_count = git(repo, "rev-list", "--count", "main").strip

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).not_to be_success
      expect(stdout).to include("SKIP #{release_pick_sha[0, 12]} Fix release regression")
      expect(stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(stdout).to include("MANUAL #{release_revert_sha[0, 12]} Revert \"Fix release regression\"")
      expect(stdout).to include("reverts a release-only application of a commit already live on main")
      expect(stderr).to include("Manual inspection required for #{release_revert_sha}")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nmain fix\n")
    end
  end

  it "routes release-only reverts of no-footer reverse picks to manual handling" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\nmain fix\n")
      main_fix_sha = commit_all(repo, "Fix release regression")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~1")
      git(repo, "cherry-pick", main_fix_sha)
      release_pick_body = git(repo, "log", "-1", "--format=%B")
      expect(release_pick_body).not_to include("cherry picked from commit")
      git(repo, "revert", "--no-edit", "HEAD")
      release_revert_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")
      commit_count = git(repo, "rev-list", "--count", "main").strip

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).not_to be_success
      expect(stdout).to include("MANUAL #{release_revert_sha[0, 12]} Revert \"Fix release regression\"")
      expect(stdout).to include("reverts a release-only application of a commit already live on main")
      expect(stderr).to include("Manual inspection required for #{release_revert_sha}")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nmain fix\n")
    end
  end

  it "allows acknowledged manual items to be skipped so later eligible commits can continue" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\nmain fix\n")
      main_fix_sha = commit_all(repo, "Fix release regression")

      git(repo, "checkout", "-b", "release/1.0.1", "HEAD~1")
      git(repo, "cherry-pick", "-x", main_fix_sha)
      git(repo, "revert", "--no-edit", "HEAD")
      release_revert_sha = git(repo, "rev-parse", "HEAD").strip
      write_file(repo, "later.txt", "later release fix\n")
      later_fix_sha = commit_all(repo, "Fix later release regression")
      git(repo, "checkout", "main")

      first_stdout, first_stderr, first_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--all")

      expect(first_status).not_to be_success
      expect(first_stdout).to include("MANUAL #{release_revert_sha[0, 12]} Revert \"Fix release regression\"")
      expect(first_stdout).to include("PICK #{later_fix_sha[0, 12]} Fix later release regression")
      expect(first_stderr).to include("Manual inspection required for #{release_revert_sha}")
      expect(first_stderr).to include("--ack-manual #{release_revert_sha}")
      expect(first_stderr).to include("Note: 1 later eligible commit in this plan is not attempted after this failure")
      expect(File).not_to exist(File.join(repo, "later.txt"))

      second_stdout, second_stderr, second_status =
        run_script(
          repo,
          "--source",
          "release/1.0.1",
          "--target",
          "main",
          "--all",
          "--ack-manual",
          release_revert_sha
        )

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("ACK-MANUAL #{release_revert_sha[0, 12]} Revert \"Fix release regression\"")
      expect(second_stdout).to include("PICK #{later_fix_sha[0, 12]} Fix later release regression")
      expect(second_stdout).to include("Forward-port complete")
      expect(File.read(File.join(repo, "later.txt"))).to eq("later release fix\n")

      latest_commit_body = git(repo, "log", "-1", "--format=%B")
      expect(latest_commit_body).to include("(cherry picked from commit #{later_fix_sha})")
    end
  end

  it "rejects acknowledged commits that are not manual items in the current plan" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run", "--ack-manual", fix_sha)

      expect(status.exitstatus).to eq(2)
      expect(stderr).to include("--ack-manual only accepts commits currently marked MANUAL")
      expect(stderr).to include(fix_sha)
    end
  end

  it "reports invalid acknowledged commits as usage errors" do
    with_release_repo do |repo|
      _stdout, stderr, status =
        run_script(repo, "--source", "main", "--target", "main", "--dry-run", "--ack-manual", "not-a-sha")

      expect(status.exitstatus).to eq(2)
      expect(stderr).to include("Usage: script/release-forward-port")
      expect(stderr).to include("--ack-manual \"not-a-sha\" is not a commit")
    end
  end

  it "does not skip an -x cherry-pick that was later reverted" do
    with_release_repo do |repo|
      add_rc_bump_and_fix(repo)

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).to be_success, first_stderr
      expect(first_stdout).to include("Forward-port complete")
      git(repo, "revert", "--no-edit", "HEAD")
      reverted_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\n")

      second_stdout, second_stderr, second_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("PICK")
      expect(second_stdout).not_to include("already forward-ported to main via cherry-pick -x evidence")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")
      expect(git(repo, "rev-list", "--count", "main").strip.to_i).to eq(reverted_count.to_i + 1)
    end
  end

  it "does not skip an -x cherry-pick when the source commit was later reverted on target" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).to be_success, first_stderr
      expect(first_stdout).to include("Forward-port complete")

      git(repo, "revert", "--no-commit", fix_sha)
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Undo release regression manually",
        "-m",
        "This reverts commit #{fix_sha}."
      )
      source_revert_body = git(repo, "log", "-1", "--format=%B")
      expect(source_revert_body).to include("Undo release regression manually")
      expect(source_revert_body).to include("This reverts commit #{fix_sha}.")
      reverted_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\n")

      second_stdout, second_stderr, second_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(second_stdout).not_to include("already forward-ported to main via cherry-pick -x evidence")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")
      expect(git(repo, "rev-list", "--count", "main").strip.to_i).to eq(reverted_count.to_i + 1)

      repicked_count = git(repo, "rev-list", "--count", "main").strip
      third_stdout, third_stderr, third_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(third_status).to be_success, third_stderr
      expect(third_stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(third_stdout).to include("Nothing to cherry-pick")
      expect(third_stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(repicked_count)
    end
  end

  it "does not trust -x evidence after conflict-resolved source-sha reverts" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).to be_success, first_stderr
      expect(first_stdout).to include("Forward-port complete")

      write_file(repo, "app.txt", "base updated on main\nrelease fix\n")
      commit_all(repo, "Adjust target context around release fix")

      _stdout, _stderr, revert_status =
        Open3.capture3(git_env, "git", "revert", "--no-commit", fix_sha, chdir: repo)
      expect(revert_status).not_to be_success
      write_file(repo, "app.txt", "base updated on main\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Undo release regression after context update",
        "-m",
        "This reverts commit #{fix_sha}."
      )

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(stdout).not_to include("already forward-ported to main via cherry-pick -x evidence")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base updated on main\n")
    end
  end

  it "skips source-sha reverts superseded by merged no-footer reapplications" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).to be_success, first_stderr
      expect(first_stdout).to include("Forward-port complete")

      base_sha = git(repo, "rev-list", "--max-parents=0", "HEAD").strip
      git(repo, "checkout", "-b", "side-reapply", base_sha)
      write_file(repo, "app.txt", "base\nrelease fix\n")
      commit_all(repo, "Independently reapply release fix")

      git(repo, "checkout", "main")
      git(repo, "revert", "--no-commit", fix_sha)
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Undo release regression manually",
        "-m",
        "This reverts commit #{fix_sha}."
      )
      git(repo, "merge", "--no-ff", "side-reapply", "-m", "Merge independent reapply")
      restored_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")

      second_stdout, second_stderr, second_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("Nothing to cherry-pick")
      expect(second_stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(restored_count)
    end
  end

  it "skips source-sha reverts superseded by merged conflict-resolved -x reapplications" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "app.txt", "release branch\n")
      fix_sha = commit_all(repo, "Fix release regression")

      git(repo, "checkout", "main")
      write_file(repo, "app.txt", "main branch\n")
      commit_all(repo, "Change same line on main")

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).not_to be_success
      expect(first_stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(first_stderr).to include("Cherry-pick failed for #{fix_sha}")
      write_file(repo, "app.txt", "main branch\nrelease branch\n")
      git(repo, "add", "app.txt")
      git(repo, "-c", "core.editor=true", "cherry-pick", "--continue")

      git(repo, "checkout", "-b", "side-reapply", "main~1")
      write_file(repo, "side.txt", "side branch marker\n")
      commit_all(repo, "Prepare side branch")
      _stdout, _stderr, side_status =
        Open3.capture3(git_env, "git", "cherry-pick", "-x", fix_sha, chdir: repo)
      expect(side_status).not_to be_success
      write_file(repo, "app.txt", "main branch\nrelease branch\n")
      git(repo, "add", "app.txt")
      git(repo, "-c", "core.editor=true", "cherry-pick", "--continue")

      git(repo, "checkout", "main")
      _stdout, _stderr, revert_status =
        Open3.capture3(git_env, "git", "revert", "--no-commit", fix_sha, chdir: repo)
      expect(revert_status).not_to be_success
      write_file(repo, "app.txt", "main branch\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Undo release regression manually",
        "-m",
        "This reverts commit #{fix_sha}."
      )

      _stdout, _stderr, merge_status =
        Open3.capture3(git_env, "git", "merge", "--no-ff", "side-reapply", "-m", "Merge side reapply", chdir: repo)
      unless merge_status.success?
        write_file(repo, "app.txt", "main branch\nrelease branch\n")
        git(repo, "add", "app.txt")
        git(repo, "commit", "--no-gpg-sign", "-m", "Merge side reapply")
      end
      restored_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "app.txt"))).to eq("main branch\nrelease branch\n")

      second_stdout, second_stderr, second_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(second_stdout).to include("Nothing to cherry-pick")
      expect(second_stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(restored_count)
    end
  end

  it "skips source-sha reverts superseded by merge-only reapplications" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).to be_success, first_stderr
      expect(first_stdout).to include("Forward-port complete")

      git(repo, "checkout", "-b", "side-reapply")
      write_file(repo, "side.txt", "side branch marker\n")
      commit_all(repo, "Prepare side branch")

      git(repo, "checkout", "main")
      git(repo, "revert", "--no-commit", fix_sha)
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Undo release regression manually",
        "-m",
        "This reverts commit #{fix_sha}."
      )
      git(repo, "merge", "--no-ff", "--no-commit", "side-reapply")
      write_file(repo, "app.txt", "base\nrelease fix\n")
      git(repo, "add", "app.txt")
      git(repo, "commit", "--no-gpg-sign", "-m", "Merge side reapply with manual fix")
      restored_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")

      second_stdout, second_stderr, second_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(second_stdout).to include("Nothing to cherry-pick")
      expect(second_stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(restored_count)
    end
  end

  it "picks source-sha reverts that remove a renamed target path" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).to be_success, first_stderr
      expect(first_stdout).to include("Forward-port complete")

      git(repo, "mv", "app.txt", "renamed.txt")
      commit_all(repo, "Rename target file")
      write_file(repo, "renamed.txt", "base\n")
      git(repo, "add", "renamed.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Undo release regression manually after rename",
        "-m",
        "This reverts commit #{fix_sha}."
      )
      reverted_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "renamed.txt"))).to eq("base\n")

      second_stdout, second_stderr, second_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(second_stdout).not_to include("already forward-ported to main via cherry-pick -x evidence")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(reverted_count)
    end
  end

  it "skips source-sha reverts superseded by merge-only reapplications after target renames" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).to be_success, first_stderr
      expect(first_stdout).to include("Forward-port complete")

      git(repo, "checkout", "-b", "side-reapply")
      write_file(repo, "side.txt", "side branch marker\n")
      commit_all(repo, "Prepare side branch")

      git(repo, "checkout", "main")
      write_file(repo, "app.txt", "base\n")
      git(repo, "add", "app.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Undo release regression manually",
        "-m",
        "This reverts commit #{fix_sha}."
      )
      git(repo, "mv", "app.txt", "renamed file.txt")
      commit_all(repo, "Rename target file")
      git(repo, "merge", "--no-ff", "--no-commit", "side-reapply")
      write_file(repo, "renamed file.txt", "base\nrelease fix\n")
      git(repo, "add", "renamed file.txt")
      git(repo, "commit", "--no-gpg-sign", "-m", "Merge side reapply with renamed manual fix")
      configure_external_diff(repo)
      restored_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "renamed file.txt"))).to eq("base\nrelease fix\n")

      second_stdout, second_stderr, second_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(second_stdout).to include("Nothing to cherry-pick")
      expect(second_stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(restored_count)
    end
  end

  it "skips side-merged -x reapplications when the target renamed the changed file before merge" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      git(repo, "checkout", "-b", "side-reapply", "main")
      git(repo, "cherry-pick", "-x", fix_sha)

      git(repo, "checkout", "main")
      git(repo, "mv", "app.txt", "renamed.txt")
      commit_all(repo, "Rename target file")
      git(repo, "merge", "--no-ff", "side-reapply", "-m", "Merge side reapply after rename")
      merged_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "renamed.txt"))).to eq("base\nrelease fix\n")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(stdout).to include("Nothing to cherry-pick")
      expect(stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(File.read(File.join(repo, "renamed.txt"))).to eq("base\nrelease fix\n")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(merged_count)
    end
  end

  it "does not treat -x side commits merged with ours as source-revert supersession" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).to be_success, first_stderr
      expect(first_stdout).to include("Forward-port complete")

      base_sha = git(repo, "rev-parse", "main~1").strip
      git(repo, "checkout", "-b", "side-reapply", base_sha)
      write_file(repo, "side.txt", "side branch marker\n")
      commit_all(repo, "Prepare side branch")
      git(repo, "cherry-pick", "-x", fix_sha)

      git(repo, "checkout", "main")
      git(repo, "revert", "--no-commit", fix_sha)
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Undo release regression manually",
        "-m",
        "This reverts commit #{fix_sha}."
      )
      git(repo, "merge", "--no-ff", "-s", "ours", "side-reapply", "-m", "Merge side but keep reverted content")
      reverted_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\n")

      second_stdout, second_stderr, second_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(second_stdout).not_to include("already forward-ported to main via cherry-pick -x evidence")
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")
      expect(git(repo, "rev-list", "--count", "main").strip.to_i).to eq(reverted_count.to_i + 1)
    end
  end

  it "ignores source-sha reverts merged with ours when the target kept the fix" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).to be_success, first_stderr
      expect(first_stdout).to include("Forward-port complete")

      git(repo, "checkout", "-b", "side-revert")
      git(repo, "revert", "--no-edit", fix_sha)
      git(repo, "checkout", "main")
      git(repo, "merge", "--no-ff", "-s", "ours", "side-revert", "-m", "Merge side revert but keep fix")
      kept_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")

      second_stdout, second_stderr, second_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(second_stdout).to include("Nothing to cherry-pick")
      expect(second_stdout).not_to include("PICK #{fix_sha[0, 12]} Fix release regression")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(kept_count)
    end
  end

  it "keeps stable version bumps manual after source-sha reverts" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1"))
      stable_bump_sha = commit_all(repo, "Bump version to 1.0.1")

      git(repo, "checkout", "main")
      write_file(repo, "target.txt", "target-only work\n")
      commit_all(repo, "Advance target branch")
      git(repo, "cherry-pick", stable_bump_sha)
      git(repo, "revert", "--no-edit", stable_bump_sha)
      restored_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "react_on_rails/lib/react_on_rails/version.rb"))).to include("1.0.0")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("MANUAL #{stable_bump_sha[0, 12]} Bump version to 1.0.1")
      expect(stdout).to include("stable release version bump commit")
      expect(stdout).not_to include("PICK #{stable_bump_sha[0, 12]} Bump version to 1.0.1")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(restored_count)
      expect(File.read(File.join(repo, "react_on_rails/lib/react_on_rails/version.rb"))).to include("1.0.0")
    end
  end

  it "classifies the `Release: bump versions to` subject form like `Bump version to`" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.rc.2"))
      rc_bump_sha = commit_all(repo, "Release: bump versions to 1.0.1.rc.2")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.rc.3"))
      bare_plural_rc_bump_sha = commit_all(repo, "Bump versions to 1.0.1.rc.3")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1"))
      stable_bump_sha = commit_all(repo, "Release: bump version to 1.0.1")
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{rc_bump_sha[0, 12]} Release: bump versions to 1.0.1.rc.2")
      expect(stdout).to include("rc version bump commit")
      expect(stdout).to include("SKIP #{bare_plural_rc_bump_sha[0, 12]} Bump versions to 1.0.1.rc.3")
      expect(stdout).to include("MANUAL #{stable_bump_sha[0, 12]} Release: bump version to 1.0.1")
      expect(stdout).to include("stable release version bump commit")
      expect(stdout).not_to include("PICK ")
    end
  end

  it "keeps empty stable version bump commits manual" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      git(repo, "commit", "--allow-empty", "--no-gpg-sign", "-m", "Bump version to 1.0.1")
      stable_bump_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("MANUAL #{stable_bump_sha[0, 12]} Bump version to 1.0.1")
      expect(stdout).to include("stable release version bump commit")
      expect(stdout).not_to include("empty commit; cherry-picking would only create a no-op commit")
    end
  end

  it "skips an -x cherry-pick restored by reverting its revert" do
    with_release_repo do |repo|
      add_rc_bump_and_fix(repo)

      first_stdout, first_stderr, first_status = run_script(repo, "--source", "release/1.0.1", "--target", "main")
      expect(first_status).to be_success, first_stderr
      expect(first_stdout).to include("Forward-port complete")

      git(repo, "revert", "--no-edit", "HEAD")
      git(repo, "revert", "--no-edit", "HEAD")
      restored_count = git(repo, "rev-list", "--count", "main").strip
      expect(File.read(File.join(repo, "app.txt"))).to eq("base\nrelease fix\n")

      second_stdout, second_stderr, second_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(second_status).to be_success, second_stderr
      expect(second_stdout).to include("already forward-ported to main via cherry-pick -x evidence")
      expect(second_stdout).to include("Nothing to cherry-pick")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(restored_count)
    end
  end

  it "marks stable version bump commits as manual when the target branch has already advanced" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1"))
      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [1.0.1]\n- Final notes\n")
      stable_bump_sha = commit_all(repo, "Bump version to 1.0.1")

      git(repo, "checkout", "main")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.1.0.dev"))
      commit_all(repo, "Start 1.1.0 development")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("MANUAL #{stable_bump_sha[0, 12]} Bump version to 1.0.1")
      expect(stdout).to include("stable release version bump commit")
      expect(stdout).to include("manual fallback to take only the CHANGELOG hunks")
    end
  end

  it "marks stable final version bumps as manual when the target is still pre-release-cut" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.rc.1"))
      rc_bump_sha = commit_all(repo, "Bump version to 1.0.1.rc.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1"))
      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [1.0.1]\n- Final notes\n")
      stable_bump_sha = commit_all(repo, "Bump version to 1.0.1")
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("target version: 1.0.0")
      expect(stdout).to include("SKIP #{rc_bump_sha[0, 12]} Bump version to 1.0.1.rc.1")
      expect(stdout).to include("MANUAL #{stable_bump_sha[0, 12]} Bump version to 1.0.1")
      expect(stdout).to include("stable release version bump commit")
      expect(stdout).to include("manual fallback to take only the CHANGELOG hunks")
    end
  end

  it "blocks normal mode on stable final version bumps so changelog extraction is explicit" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1"))
      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [1.0.1]\n- Final notes\n")
      stable_bump_sha = commit_all(repo, "Bump version to 1.0.1")
      git(repo, "checkout", "main")
      commit_count = git(repo, "rev-list", "--count", "main").strip

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).not_to be_success
      expect(stdout).to include("MANUAL #{stable_bump_sha[0, 12]} Bump version to 1.0.1")
      expect(stderr).to include("Manual inspection required for #{stable_bump_sha}")
      expect(stderr).to include("--ack-manual #{stable_bump_sha}")
      expect(stdout).not_to include("Forward-port complete")
      expect(git(repo, "rev-list", "--count", "main").strip).to eq(commit_count)
    end
  end

  it "requires a clean worktree before completing acknowledged manual-only plans" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1"))
      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [1.0.1]\n- Final notes\n")
      stable_bump_sha = commit_all(repo, "Bump version to 1.0.1")

      git(repo, "checkout", "main")
      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [1.0.1]\n- Manually copied final notes\n")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--ack-manual", stable_bump_sha)

      expect(status).not_to be_success
      expect(stdout).to include("ACK-MANUAL #{stable_bump_sha[0, 12]} Bump version to 1.0.1")
      expect(stdout).not_to include("Nothing to cherry-pick")
      expect(stderr).to include("working tree is not clean")
    end
  end

  it "checks out the target branch before completing acknowledged manual-only plans" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1"))
      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [1.0.1]\n- Final notes\n")
      stable_bump_sha = commit_all(repo, "Bump version to 1.0.1")

      git(repo, "checkout", "main")
      git(repo, "checkout", "-b", "operator-notes")

      stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--ack-manual", stable_bump_sha)

      expect(status).to be_success, stderr
      expect(stdout).to include("ACK-MANUAL #{stable_bump_sha[0, 12]} Bump version to 1.0.1")
      expect(stdout).to include("Checking out main")
      expect(stdout).to include("Nothing to cherry-pick")
      expect(git(repo, "rev-parse", "--abbrev-ref", "HEAD").strip).to eq("main")
    end
  end

  it "picks version bumps when the target prerelease label is unknown" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.beta.1"))
      beta_bump_sha = commit_all(repo, "Bump version to 1.0.1.beta.1")

      git(repo, "checkout", "main")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.canary.1"))
      commit_all(repo, "Start canary prerelease")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("target version: 1.0.1.canary.1")
      expect(stdout).to include("PICK #{beta_bump_sha[0, 12]} Bump version to 1.0.1.beta.1")
      expect(stdout).not_to include("target main is already at 1.0.1.canary.1")
    end
  end

  it "warns when the target version file cannot be parsed" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1"))
      stable_bump_sha = commit_all(repo, "Bump version to 1.0.1")

      git(repo, "checkout", "main")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", "# version constant intentionally missing\n")
      commit_all(repo, "Break target version file")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stderr).to include("WARNING: VERSION constant not found")
      expect(stdout).to include("target version: UNKNOWN")
      expect(stdout).to include("MANUAL #{stable_bump_sha[0, 12]} Bump version to 1.0.1")
      expect(stdout).to include("stable release version bump commit")
    end
  end

  it "skips prerelease version bumps when the target version file cannot be parsed" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.beta.1"))
      beta_bump_sha = commit_all(repo, "Bump version to 1.0.1.beta.1")

      git(repo, "checkout", "main")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", "# version constant intentionally missing\n")
      commit_all(repo, "Break target version file")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stderr).to include("WARNING: VERSION constant not found")
      expect(stdout).to include("target version: UNKNOWN")
      expect(stdout).to include("SKIP #{beta_bump_sha[0, 12]} Bump version to 1.0.1.beta.1")
      expect(stdout).to include("prerelease version bump commit with target version UNKNOWN")
    end
  end

  it "skips test prerelease version bumps when the target has advanced to a later prerelease" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.test.1"))
      test_bump_sha = commit_all(repo, "Bump version to 1.0.1.test.1")

      git(repo, "checkout", "main")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.beta.1"))
      commit_all(repo, "Start 1.0.1 beta")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{test_bump_sha[0, 12]} Bump version to 1.0.1.test.1")
      expect(stdout).to include("target main is already at 1.0.1.beta.1")
    end
  end

  it "does not recurse forever when target revert messages reference each other" do
    helper = ReleaseForwardPort.new([])
    first_sha = "a" * 40
    second_sha = "b" * 40

    allow(helper).to receive(:standard_revert_shas_on_target) do |sha, target|
      case [sha, target]
      when [first_sha, "main"]
        [second_sha]
      when [second_sha, "main"]
        [first_sha]
      else
        raise "unexpected standard_revert_shas_on_target call: #{[sha, target].inspect}"
      end
    end
    allow(helper).to receive(:commit_descends_from?).and_return(true)

    result = nil
    expect { result = helper.send(:standard_revert_on_target?, first_sha, "main") }.not_to raise_error
    expect(result).to be(false)
  end

  it "does not crash when a standard revert footer references a missing commit" do
    with_release_repo do |repo|
      missing_sha = "a" * 40
      git(repo, "checkout", "-b", "release/1.0.1")
      git(
        repo,
        "commit",
        "--allow-empty",
        "--no-gpg-sign",
        "-m",
        "Revert \"Missing release commit\"",
        "-m",
        "This reverts commit #{missing_sha}."
      )
      revert_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stderr).not_to include("ERROR")
      expect(stdout).to include("SKIP #{revert_sha[0, 12]} Revert \"Missing release commit\"")
      expect(stdout).to include("empty commit; cherry-picking would only create a no-op commit on main")
    end
  end

  it "handles invalid byte patches without encoding errors during patch-id checks" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_binary_file(repo, "invalid-bytes.txt", "\xffrelease bytes\n".b)
      binary_fix_sha = commit_all(repo, "Fix release binary payload")
      git(repo, "checkout", "main")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stderr).not_to include("ERROR")
      expect(stdout).to include("PICK #{binary_fix_sha[0, 12]} Fix release binary payload")
    end
  end

  it "picks mode-only commits instead of treating hunkless patch-id output as empty" do
    with_release_repo do |repo|
      write_file(repo, "script.sh", "#!/bin/sh\necho base\n")
      commit_all(repo, "Add script")
      expect(executable_file?(repo, "script.sh")).to be(false)

      git(repo, "checkout", "-b", "release/1.0.1")
      git(repo, "update-index", "--chmod=+x", "script.sh")
      FileUtils.chmod(0o755, File.join(repo, "script.sh"))
      git(repo, "commit", "--no-gpg-sign", "-m", "Make script executable")
      mode_fix_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")
      expect(executable_file?(repo, "script.sh")).to be(false)

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main")

      expect(status).to be_success, stderr
      expect(stdout).to include("PICK #{mode_fix_sha[0, 12]} Make script executable")
      expect(stdout).to include("Forward-port complete")
      expect(executable_file?(repo, "script.sh")).to be(true)
    end
  end

  it "does not suggest cherry-pick --continue when Git did not start a cherry-pick" do
    helper = ReleaseForwardPort.new([])
    entry = ReleaseForwardPort::PlanEntry.new(sha: "a" * 40, subject: "Fix release regression", action: :pick)

    allow(helper).to receive(:cherry_pick_in_progress?).and_return(false)

    expect do
      helper.send(:warn_cherry_pick_failure, entry, completed: 0, remaining: 1)
    end.to output(/\A(?=.*Git did not leave a cherry-pick in progress)(?!.*--continue).*\z/m).to_stderr
  end

  it "rejects a pre-existing cherry-pick before checking worktree cleanliness" do
    helper = ReleaseForwardPort.new([])

    allow(helper).to receive(:cherry_pick_in_progress?).and_return(true)
    expect(helper).not_to receive(:git).with("status", "--porcelain")

    expect do
      helper.send(:ensure_clean_worktree!)
    end.to raise_error(
      ReleaseForwardPort::GitError,
      "a cherry-pick is already in progress; run git cherry-pick --continue, --skip, or --abort first"
    )
  end

  def run_helper_with_git_trace(repo, *args)
    git_calls = []
    classified_shas = []
    helper = ReleaseForwardPort.new(args)
    install_git_trace_spies(helper, git_calls, classified_shas)

    stdout_io = StringIO.new
    stderr_io = StringIO.new
    exit_code = capture_helper_run(repo, helper, stdout_io, stderr_io)

    {
      exit_code:,
      stdout: stdout_io.string,
      stderr: stderr_io.string,
      git_calls:,
      classified_shas:
    }
  end

  def install_git_trace_spies(helper, git_calls, classified_shas)
    %i[capture_git stream_git].each do |method_name|
      allow(helper).to receive(method_name).and_wrap_original do |original, *git_args, **kwargs, &block|
        git_calls << git_args
        original.call(*git_args, **kwargs, &block)
      end
    end
    allow(helper).to receive(:skip_reason).and_wrap_original do |original, sha, *rest|
      classified_shas << sha
      original.call(sha, *rest)
    end
  end

  def capture_helper_run(repo, helper, stdout_io, stderr_io)
    original_stdout = $stdout
    original_stderr = $stderr
    Dir.chdir(repo) do
      $stdout = stdout_io
      $stderr = stderr_io
      helper.run
    ensure
      $stdout = original_stdout
      $stderr = original_stderr
    end
  end

  it "classifies only the selected commit with --only while preserving later-commit supersession context" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      release_shas = Array.new(8) do |index|
        write_file(repo, "feature_#{index}.txt", "release fix #{index}\n")
        commit_all(repo, "Fix release issue #{index} (##{200 + index})")
      end
      write_file(repo, "package.txt", "widget=2.0.0-rc.1\n")
      prerelease_sha = commit_all(repo, "Update Widget package pin to 2.0.0-rc.1 (#300)")
      write_file(repo, "package.txt", "widget=2.0.0\n")
      commit_all(repo, "Adopt stable Widget 2.0.0 (#301)")

      git(repo, "checkout", "main")
      write_file(repo, "package.txt", "widget=2.0.0\n")
      git(repo, "add", "package.txt")
      git(
        repo,
        "commit",
        "--no-gpg-sign",
        "-m",
        "Forward-port stable Widget (#302)",
        "-m",
        "- cherry-picked the merged #301 squash commit with `git cherry-pick -x`"
      )

      selected_trace = run_helper_with_git_trace(
        repo, "--source", "release/1.0.1", "--target", "main", "--only", release_shas.first, "--dry-run"
      )

      expect(selected_trace[:exit_code]).to eq(0), selected_trace[:stderr]
      expect(selected_trace[:stderr]).to eq("")
      expect(selected_trace[:classified_shas]).to eq([release_shas.first])
      expect(selected_trace[:stdout]).to include("PICK #{release_shas.first[0, 12]}")
      expect(selected_trace[:git_calls].count { |args| args.first == "log" && args.include?("--grep") }).to eq(0)

      superseded_trace = run_helper_with_git_trace(
        repo, "--source", "release/1.0.1", "--target", "main", "--only", prerelease_sha, "--dry-run"
      )

      expect(superseded_trace[:exit_code]).to eq(0), superseded_trace[:stderr]
      expect(superseded_trace[:classified_shas]).to eq([prerelease_sha])
      expect(superseded_trace[:stdout]).to include("SKIP #{prerelease_sha[0, 12]}")
      expect(superseded_trace[:stdout]).to include("prerelease package pin is superseded")
    end
  end

  it "avoids per-history rename diffs when an unported commit touches CHANGELOG.md and llms-full.txt" do
    with_release_repo do |repo|
      base_sha = git(repo, "rev-parse", "HEAD").strip

      25.times do |index|
        write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [Unreleased]\n- Entry #{index}\n")
        write_file(repo, "llms-full.txt", "generated snapshot #{index}\n")
        commit_all(repo, "Main changelog update #{index} (##{400 + index})")
      end

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      write_file(repo, "CHANGELOG.md", "# Change Log\n\n### [1.0.1]\n- Release notes\n")
      write_file(repo, "llms-full.txt", "release generated snapshot\n")
      write_file(repo, "docs/release-notes/1.0.1.md", "# Release 1.0.1\n")
      release_notes_sha = commit_all(repo, "Add 1.0.1 release notes (#500)")
      git(repo, "checkout", "main")

      trace = run_helper_with_git_trace(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(trace[:exit_code]).to eq(0), trace[:stderr]
      expect(trace[:stderr]).to eq("")
      expect(trace[:stdout]).to include("PICK #{release_notes_sha[0, 12]} Add 1.0.1 release notes (#500)")
      rename_diffs = trace[:git_calls].count { |args| args.first == "diff" && args.include?("--find-renames=20%") }
      grep_scans = trace[:git_calls].count { |args| args.first == "log" && args.include?("--grep") }
      expect(rename_diffs).to be <= 2
      expect(grep_scans).to eq(0)
      expect(trace[:git_calls].length).to be <= 25
    end
  end

  it "batches target-history lookups across multi-commit plans without per-commit git log --grep scans" do
    with_release_repo do |repo|
      base_sha = git(repo, "rev-parse", "HEAD").strip

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      ported_shas = Array.new(6) do |index|
        write_file(repo, "ported_#{index}.txt", "ported fix #{index}\n")
        commit_all(repo, "Fix ported bug #{index} (##{600 + index})")
      end
      unported_shas = Array.new(4) do |index|
        write_file(repo, "unported_#{index}.txt", "unported fix #{index}\n")
        commit_all(repo, "Fix unported bug #{index} (##{700 + index})")
      end

      git(repo, "checkout", "main")
      ported_shas.each { |sha| git(repo, "cherry-pick", "-x", sha) }
      10.times do |index|
        write_file(repo, "main_#{index}.txt", "main work #{index}\n")
        commit_all(repo, "Main change #{index} (##{800 + index})")
      end

      trace = run_helper_with_git_trace(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(trace[:exit_code]).to eq(0), trace[:stderr]
      expect(trace[:stderr]).to eq("")
      ported_shas.each { |sha| expect(trace[:stdout]).to include("SKIP #{sha[0, 12]}") }
      unported_shas.each { |sha| expect(trace[:stdout]).to include("PICK #{sha[0, 12]}") }
      grep_scans = trace[:git_calls].count { |args| args.first == "log" && args.include?("--grep") }
      expect(grep_scans).to eq(0)
      expect(trace[:git_calls].length).to be <= 30
    end
  end

  it "prints a timing line on stdout for code-plan and changelog runs while keeping stderr clean" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      code_stdout, code_stderr, code_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(code_status).to be_success, code_stderr
      expect(code_stderr).to eq("")
      expect(code_stdout).to include("PICK #{fix_sha[0, 12]}")
      expect(code_stdout).to match(/^Timing: \d+\.\d{2}s \(\d+ git calls?\)\.$/)

      only_stdout, only_stderr, only_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--only", fix_sha, "--dry-run")

      expect(only_status).to be_success, only_stderr
      expect(only_stderr).to eq("")
      expect(only_stdout).to match(/^Timing: \d+\.\d{2}s \(\d+ git calls?\)\.$/)

      changelog_stdout, changelog_stderr, changelog_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--changelog", "--dry-run")

      expect(changelog_status).to be_success, changelog_stderr
      expect(changelog_stderr).to eq("")
      expect(changelog_stdout).to match(/^Timing: \d+\.\d{2}s \(\d+ git calls?\)\.$/)
    end
  end

  it "preserves first-parent liveness when target commits have out-of-order committer dates" do
    with_release_repo do |repo|
      _rc_bump_sha, fix_sha = add_rc_bump_and_fix(repo)

      git(repo, "checkout", "main")
      old_date_env = { "GIT_AUTHOR_DATE" => "2020-01-01T00:00:00Z", "GIT_COMMITTER_DATE" => "2020-01-01T00:00:00Z" }
      Open3.capture3(git_env.merge(old_date_env), "git", "cherry-pick", "-x", fix_sha, chdir: repo).tap do |_, err, st|
        raise err unless st.success?
      end

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{fix_sha[0, 12]}")
      expect(stdout).to include("already forward-ported to main via cherry-pick -x evidence")
    end
  end

  it "detects transient target renames even when the renamed file was later deleted on target" do
    with_release_repo do |repo|
      base_content = "line1\nline2\nline3\nline4\nline5\n"
      write_file(repo, "app.txt", base_content)
      commit_all(repo, "Seed multi-line app file")

      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "app.txt", "#{base_content}release fix\n")
      write_file(repo, "llms-full.txt", "release generated snapshot\n")
      fix_sha = commit_all(repo, "Fix release regression and regenerate docs")
      git(repo, "checkout", "main")

      git(repo, "mv", "app.txt", "transient-name.txt")
      write_file(repo, "transient-name.txt", "#{base_content}release fix\n")
      commit_all(repo, "Rename and apply release fix manually")
      git(repo, "rm", "transient-name.txt")
      commit_all(repo, "Remove retired transient file")

      stdout, stderr, status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(status).to be_success, stderr
      expect(stdout).to include("SKIP #{fix_sha[0, 12]} Fix release regression and regenerate docs")
      expect(stdout).to include("patch already exists on main according to target history")
    end
  end

  it "does not mistake a target rename for a release deletion (single or chained rename)" do
    with_release_repo do |repo|
      base_content = "line1\nline2\nline3\nline4\nline5\n"
      write_file(repo, "app.txt", base_content)
      base_sha = commit_all(repo, "Seed multi-line app file")

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      git(repo, "rm", "app.txt")
      delete_sha = commit_all(repo, "Remove app file (#200)")

      # Path 1: target commit mentions #200 (identity candidate) and renames app.txt -> retained.txt.
      git(repo, "checkout", "main")
      git(repo, "mv", "app.txt", "retained.txt")
      commit_all(repo, "Keep app file under retained name (ref #200)")

      dry_out, dry_err, dry_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")
      expect(dry_status).to be_success, dry_err
      expect(dry_out).to include("PICK #{delete_sha[0, 12]} Remove app file (#200)")

      only_out, only_err, only_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--only", delete_sha, "--dry-run")
      expect(only_status).to be_success, only_err
      expect(only_out).to include("PICK #{delete_sha[0, 12]} Remove app file (#200)")

      check_out, check_err, check_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")
      expect(check_status.exitstatus).to eq(1)
      expect(check_out).to include("PICK #{delete_sha[0, 12]}")
      expect(check_err).to include("CHECK FAILED")

      # Path 2: chained rename (app.txt -> mid.txt -> final.txt) without PR mention.
      git(repo, "checkout", "-b", "chained-main", base_sha)
      git(repo, "mv", "app.txt", "mid.txt")
      commit_all(repo, "First rename")
      git(repo, "mv", "mid.txt", "final.txt")
      commit_all(repo, "Second rename")

      chain_out, chain_err, chain_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "chained-main", "--check")
      expect(chain_status.exitstatus).to eq(1)
      expect(chain_out).to include("PICK #{delete_sha[0, 12]}")
      expect(chain_err).to include("CHECK FAILED")

      # Control: genuine deletion in a combined target commit mentioning #200 still skips.
      git(repo, "checkout", "-b", "deleted-main", base_sha)
      git(repo, "rm", "app.txt")
      write_file(repo, "other.txt", "unrelated change\n")
      commit_all(repo, "Combined cleanup including #200")

      ctrl_out, ctrl_err, ctrl_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "deleted-main", "--check")
      expect(ctrl_status).to be_success, ctrl_err
      expect(ctrl_out).to include("SKIP #{delete_sha[0, 12]}")
      expect(ctrl_out).to include("CHECK PASSED")
    end
  end

  it "does not match an unrelated earlier edit when a renamed target path reuses its old name" do
    with_release_repo do |repo|
      base_content = "line1\nline2\nline3\nline4\nline5\n"
      write_file(repo, "app.txt", base_content)
      base_sha = commit_all(repo, "Seed app file")

      # On target: unrelated temporary.txt gets the same edit and is deleted; then app.txt is renamed to temporary.txt.
      write_file(repo, "temporary.txt", base_content)
      commit_all(repo, "Create unrelated temporary file")
      write_file(repo, "temporary.txt", "#{base_content}release fix\n")
      commit_all(repo, "Edit unrelated temporary file")
      git(repo, "rm", "temporary.txt")
      commit_all(repo, "Delete unrelated temporary file")
      git(repo, "mv", "app.txt", "temporary.txt")
      commit_all(repo, "Rename untouched app file to temporary name")

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      write_file(repo, "app.txt", "#{base_content}release fix\n")
      fix_sha = commit_all(repo, "Apply fix to app file")
      git(repo, "checkout", "main")

      dry_out, dry_err, dry_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")
      expect(dry_status).to be_success, dry_err
      expect(dry_out).to include("PICK #{fix_sha[0, 12]} Apply fix to app file")

      check_out, check_err, check_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")
      expect(check_status.exitstatus).to eq(1)
      expect(check_out).to include("PICK #{fix_sha[0, 12]}")
      expect(check_err).to include("CHECK FAILED")
    end
  end

  it "keeps the shallow-history guard active even when an identity candidate has an identical patch" do
    with_release_repo do |repo|
      base_sha = git(repo, "rev-parse", "main").strip
      write_file(repo, "app.txt", "base\nshared fix\n")
      commit_all(repo, "Fix release regression (#300)")

      git(repo, "checkout", "--orphan", "release/1.0.1")
      release_root_sha = commit_all(repo, "Seed shallow release history")
      write_file(repo, "app.txt", "base\n")
      commit_all(repo, "Reset app before release fix")
      write_file(repo, "app.txt", "base\nshared fix\n")
      fix_sha = commit_all(repo, "Fix release regression (#300)")
      git(repo, "checkout", "main")

      git_dir = git(repo, "rev-parse", "--git-dir").strip
      shallow_path = File.join(repo, git_dir, "shallow")
      File.write(shallow_path, "#{[base_sha, release_root_sha].sort.join("\n")}\n")

      _stdout, stderr, status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--only", fix_sha, "--dry-run")
      expect(status).not_to be_success
      expect(stderr).to include("repository history is shallow")
      expect(stderr).to include("git fetch --unshallow")

      # With complete (non-shallow) history, legitimate patch equivalence still skips.
      File.delete(shallow_path)
      full_out, full_err, full_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--only", fix_sha, "--dry-run")
      expect(full_status).to be_success, full_err
      expect(full_out).to include("SKIP #{fix_sha[0, 12]}")
      expect(full_out).to include("patch already exists on main according to target history")
    end
  end

  it "preserves version-bump safeguards when commit subjects have leading whitespace" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")

      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.rc.1"))
      git(repo, "add", "-A")
      git(repo, "commit", "--no-gpg-sign", "--cleanup=verbatim", "-m", " Bump version to 1.0.1.rc.1\n")
      rc_sha = git(repo, "rev-parse", "HEAD").strip

      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1"))
      git(repo, "add", "-A")
      git(repo, "commit", "--no-gpg-sign", "--cleanup=verbatim", "-m", " Bump version to 1.0.1\n")
      stable_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      dry_out, dry_err, dry_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")
      expect(dry_status).to be_success, dry_err
      expect(dry_out).to include("SKIP #{rc_sha[0, 12]} Bump version to 1.0.1.rc.1")
      expect(dry_out).to include("rc version bump commit")
      expect(dry_out).to include("MANUAL #{stable_sha[0, 12]} Bump version to 1.0.1")

      rc_only_out, rc_only_err, rc_only_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--only", rc_sha, "--dry-run")
      expect(rc_only_status).to be_success, rc_only_err
      expect(rc_only_out).to include("SKIP #{rc_sha[0, 12]} Bump version to 1.0.1.rc.1")

      stable_only_out, stable_only_err, stable_only_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--only", stable_sha, "--dry-run")
      expect(stable_only_status).to be_success, stable_only_err
      expect(stable_only_out).to include("MANUAL #{stable_sha[0, 12]} Bump version to 1.0.1")
    end
  end

  it "matches multi-file historical fixes across chained renames on the target branch" do
    with_release_repo do |repo|
      base_a = "a1\na2\na3\na4\na5\n"
      base_b = "b1\nb2\nb3\nb4\nb5\n"
      write_file(repo, "a.txt", base_a)
      write_file(repo, "b.txt", base_b)
      base_sha = commit_all(repo, "Seed multi-file fixtures")

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      write_file(repo, "a.txt", "#{base_a}fix a\n")
      write_file(repo, "b.txt", "#{base_b}fix b\n")
      fix_sha = commit_all(repo, "Apply multi-file release fix")

      git(repo, "checkout", "main")
      git(repo, "mv", "a.txt", "a2.txt")
      commit_all(repo, "First rename of a.txt")
      write_file(repo, "a2.txt", "#{base_a}fix a\n")
      write_file(repo, "b.txt", "#{base_b}fix b\n")
      commit_all(repo, "Independently apply multi-file fix")
      git(repo, "mv", "a2.txt", "a3.txt")
      commit_all(repo, "Second rename of a.txt")

      check_out, check_err, check_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")
      expect(check_status).to be_success, check_err
      expect(check_out).to include("SKIP #{fix_sha[0, 12]} Apply multi-file release fix")
      expect(check_out).to include("patch already exists on main according to target history")
      expect(check_out).to include("CHECK PASSED")
    end
  end

  it "matches historical fixes when a later rename reuses or replaces a coexisting path" do
    with_release_repo do |repo|
      base_content = "line1\nline2\nline3\nline4\nline5\n"
      write_file(repo, "app.txt", base_content)
      base_sha = commit_all(repo, "Seed app file")

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      write_file(repo, "app.txt", "#{base_content}release fix\n")
      fix_sha = commit_all(repo, "Apply fix to app file")

      # Variant 1: fix + unrelated temporary.txt in one commit, then delete
      # temporary.txt and rename app.txt -> temporary.txt.
      git(repo, "checkout", "main")
      write_file(repo, "app.txt", "#{base_content}release fix\n")
      write_file(repo, "temporary.txt", "unrelated file content\n")
      commit_all(repo, "Apply app fix alongside unrelated temporary file")
      git(repo, "rm", "temporary.txt")
      commit_all(repo, "Delete temporary file")
      git(repo, "mv", "app.txt", "temporary.txt")
      commit_all(repo, "Rename app file onto retired temporary name")

      check_out, check_err, check_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")
      expect(check_status).to be_success, check_err
      expect(check_out).to include("SKIP #{fix_sha[0, 12]} Apply fix to app file")
      expect(check_out).to include("patch already exists on main according to target history")
      expect(check_out).to include("CHECK PASSED")

      # Variant 2: fix + similar final.txt in same commit, then remove app.txt so tip diff reports app.txt -> final.txt.
      git(repo, "checkout", "-b", "coexisting-main", base_sha)
      write_file(repo, "app.txt", "#{base_content}release fix\n")
      write_file(repo, "final.txt", "#{base_content}extra copy\n")
      commit_all(repo, "Apply app fix and seed similar final file")
      git(repo, "rm", "app.txt")
      commit_all(repo, "Drop old app path in favor of final file")

      coexist_out, coexist_err, coexist_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "coexisting-main", "--check")
      expect(coexist_status).to be_success, coexist_err
      expect(coexist_out).to include("SKIP #{fix_sha[0, 12]} Apply fix to app file")
      expect(coexist_out).to include("patch already exists on coexisting-main according to target history")
      expect(coexist_out).to include("CHECK PASSED")
    end
  end

  it "runs the rename fallback when a metadata file such as CHANGELOG.md is renamed on target" do
    with_release_repo do |repo|
      base_app = "line1\nline2\nline3\nline4\nline5\n"
      write_file(repo, "app.txt", base_app)
      write_file(repo, "CHANGELOG.md", "# Changelog\n\n### [Unreleased]\n\n- Entry 1\n- Entry 2\n- Entry 3\n")
      base_sha = commit_all(repo, "Seed app and changelog")

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      write_file(repo, "app.txt", "#{base_app}release fix\n")
      write_file(
        repo,
        "CHANGELOG.md",
        "# Changelog\n\n### [Unreleased]\n\n- Entry 1\n- Entry 2\n- Entry 3\n- Release note\n"
      )
      fix_sha = commit_all(repo, "Fix app and update changelog")

      git(repo, "checkout", "main")
      write_file(repo, "app.txt", "#{base_app}release fix\n")
      commit_all(repo, "Independently apply app fix without changelog")
      git(repo, "mv", "CHANGELOG.md", "HISTORY.md")
      commit_all(repo, "Rename changelog on target")

      check_out, check_err, check_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")
      expect(check_status).to be_success, check_err
      expect(check_out).to include("SKIP #{fix_sha[0, 12]} Fix app and update changelog")
      expect(check_out).to include("patch already exists on main according to target history")
      expect(check_out).to include("CHECK PASSED")
    end
  end

  it "keeps rename diffs bounded when a short PR token matches many unrelated target commits" do
    with_release_repo do |repo|
      base_content = "header0\nline1\nline2\nline3\nline4\nline5\n"
      write_file(repo, "app.txt", base_content)
      base_sha = commit_all(repo, "Seed app file")

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      write_file(repo, "app.txt", "#{base_content}release fix\n")
      fix_sha = commit_all(repo, "Fix release regression (#40)")

      git(repo, "checkout", "main")
      git(repo, "mv", "app.txt", "renamed.txt")
      commit_all(repo, "Rename app file on target")

      latest_renamed_content = base_content
      20.times do |index|
        if index.even?
          latest_renamed_content = "header#{index + 1}\nline1\nline2\nline3\nline4\nline5\n"
          write_file(repo, "renamed.txt", latest_renamed_content)
        else
          write_file(repo, "other_#{index}.txt", "unrelated file #{index}\n")
        end
        commit_all(repo, "Unrelated target change (##{400 + index})")
      end

      unported_trace = run_helper_with_git_trace(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")
      expect(unported_trace[:exit_code]).to eq(0), unported_trace[:stderr]
      expect(unported_trace[:stdout]).to include("PICK #{fix_sha[0, 12]} Fix release regression (#40)")
      unported_rename_diffs =
        unported_trace[:git_calls].count { |args| args.first == "diff" && args.include?("--find-renames=20%") }
      expect(unported_rename_diffs).to be <= 6
      expect(unported_trace[:git_calls].length).to be <= 35

      # Positive control: when one matching commit exists among the broad #40x matches, it still skips cleanly.
      write_file(repo, "renamed.txt", "#{latest_renamed_content}release fix\n")
      commit_all(repo, "Apply renamed fix (#4099)")

      ported_trace = run_helper_with_git_trace(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")
      expect(ported_trace[:exit_code]).to eq(0), ported_trace[:stderr]
      expect(ported_trace[:stdout]).to include("SKIP #{fix_sha[0, 12]} Fix release regression (#40)")
      expect(ported_trace[:stdout]).to include("patch already exists on main according to target history")
      ported_rename_diffs =
        ported_trace[:git_calls].count { |args| args.first == "diff" && args.include?("--find-renames=20%") }
      expect(ported_rename_diffs).to be <= 6
    end
  end

  it "discovers chained-rename historical fixes via CHANGELOG.md and generated LLM artifacts" do
    [
      ["CHANGELOG.md", "# Changelog\n\n### [Unreleased]\n", "- Release entry\n"],
      ["llms-full.txt", "snapshot v1\n", "snapshot v2\n"]
    ].each do |metadata_file, base_metadata, updated_metadata|
      with_release_repo do |repo|
        base_app = "line1\nline2\nline3\nline4\nline5\n"
        write_file(repo, "app.txt", base_app)
        write_file(repo, metadata_file, base_metadata)
        base_sha = commit_all(repo, "Seed app and #{metadata_file}")

        git(repo, "checkout", "-b", "release/1.0.1", base_sha)
        write_file(repo, "app.txt", "#{base_app}release fix\n")
        write_file(repo, metadata_file, "#{base_metadata}#{updated_metadata}")
        fix_sha = commit_all(repo, "Fix app and update #{metadata_file}")

        git(repo, "checkout", "main")
        git(repo, "mv", "app.txt", "intermediate.txt")
        commit_all(repo, "First rename of app.txt")
        write_file(repo, "intermediate.txt", "#{base_app}release fix\n")
        write_file(repo, metadata_file, "#{base_metadata}main metadata edit\n")
        commit_all(repo, "Independently apply app fix on intermediate path")
        git(repo, "mv", "intermediate.txt", "final.txt")
        commit_all(repo, "Second rename of app.txt")

        dry_out, dry_err, dry_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")
        expect(dry_status).to be_success, dry_err
        expect(dry_out).to include("SKIP #{fix_sha[0, 12]} Fix app and update #{metadata_file}")

        only_out, only_err, only_status =
          run_script(repo, "--source", "release/1.0.1", "--target", "main", "--only", fix_sha, "--dry-run")
        expect(only_status).to be_success, only_err
        expect(only_out).to include("SKIP #{fix_sha[0, 12]} Fix app and update #{metadata_file}")

        check_out, check_err, check_status =
          run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")
        expect(check_status).to be_success, check_err
        expect(check_out).to include("CHECK PASSED")
      end
    end
  end

  it "honors repository diff.algorithm settings when prefiltering broad candidate sets" do
    with_release_repo do |repo|
      git(repo, "config", "diff.algorithm", "histogram")
      base_content = "1\n2\n3\n4\nA\n1\n2\n3\n4\nB\n"
      updated_content = "A\n1\n2\n3\n4\nB\n1\n2\n3\n4\n"
      write_file(repo, "app.txt", base_content)
      base_sha = commit_all(repo, "Seed algorithm-sensitive fixture")

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      write_file(repo, "app.txt", updated_content)
      fix_sha = commit_all(repo, "Reorder blocks (#40)")

      git(repo, "checkout", "main")
      6.times do |index|
        write_file(repo, "unrelated_#{index}.txt", "noise #{index}\n")
        commit_all(repo, "Unrelated change (##{400 + index})")
      end
      write_file(repo, "app.txt", updated_content)
      write_file(repo, "extra.txt", "extra main change preventing git cherry match\n")
      commit_all(repo, "Independently reorder blocks (#409)")

      check_out, check_err, check_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")
      expect(check_status).to be_success, check_err
      expect(check_out).to include("SKIP #{fix_sha[0, 12]} Reorder blocks (#40)")
      expect(check_out).to include("CHECK PASSED")
    end
  end

  it "keeps rename diffs bounded when broad identity matches contain unrelated renames or delete+add pairs" do
    with_release_repo do |repo|
      base_content = "header0\nline1\nline2\nline3\nline4\nline5\n"
      write_file(repo, "app.txt", base_content)
      20.times do |index|
        write_file(repo, "rename_src_#{index}.txt", "alpha #{index}\nbeta\ngamma\ndelta\n")
        write_file(repo, "delete_src_#{index}.txt", "old unique content #{index}\n")
      end
      base_sha = commit_all(repo, "Seed app and unrelated files")

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      write_file(repo, "app.txt", "#{base_content}release fix\n")
      fix_sha = commit_all(repo, "Fix release regression (#40)")

      git(repo, "checkout", "main")
      git(repo, "mv", "app.txt", "renamed.txt")
      commit_all(repo, "Rename app file on target")

      20.times do |index|
        git(repo, "mv", "rename_src_#{index}.txt", "rename_dst_#{index}.txt")
        commit_all(repo, "Unrelated rename (##{4000 + index})")
      end
      20.times do |index|
        git(repo, "rm", "delete_src_#{index}.txt")
        write_file(repo, "added_dst_#{index}.txt", "brand new unrelated content #{index}\n")
        commit_all(repo, "Unrelated delete and add (##{4020 + index})")
      end

      unported_trace = run_helper_with_git_trace(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")
      expect(unported_trace[:exit_code]).to eq(0), unported_trace[:stderr]
      expect(unported_trace[:stdout]).to include("PICK #{fix_sha[0, 12]} Fix release regression (#40)")
      unported_rename_diffs =
        unported_trace[:git_calls].count { |args| args.first == "diff" && args.include?("--find-renames=20%") }
      expect(unported_rename_diffs).to be <= 6

      write_file(repo, "renamed.txt", "#{base_content}release fix\n")
      commit_all(repo, "Apply renamed fix (#4099)")

      ported_trace = run_helper_with_git_trace(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")
      expect(ported_trace[:exit_code]).to eq(0), ported_trace[:stderr]
      expect(ported_trace[:stdout]).to include("SKIP #{fix_sha[0, 12]} Fix release regression (#40)")
      ported_rename_diffs =
        ported_trace[:git_calls].count { |args| args.first == "diff" && args.include?("--find-renames=20%") }
      expect(ported_rename_diffs).to be <= 6
    end
  end

  it "preserves full-SHA before PR-token candidate order so shallow history fails closed" do
    with_release_repo do |repo|
      base_sha = git(repo, "rev-parse", "main").strip
      write_file(repo, "app.txt", "base\nline2\n")
      shared_base = commit_all(repo, "Seed shared base")

      git(repo, "checkout", "-b", "release/1.0.1", shared_base)
      write_file(repo, "app.txt", "base\nline2\nshared fix\n")
      fix_sha = commit_all(repo, "Fix release regression (#310)")

      # Older non-root commit on a merged side branch mentioning the full release SHA,
      # whose ancestry is cut off by the shallow boundary.
      git(repo, "checkout", "--orphan", "side-branch")
      git(repo, "rm", "-rf", "--quiet", ".")
      write_file(repo, "side.txt", "seed\n")
      side_root_sha = commit_all(repo, "Seed unrelated side branch")
      write_file(repo, "side.txt", "seed\nmention\n")
      commit_all(repo, "Mention #{fix_sha} on side branch")

      git(repo, "checkout", "main")
      git(repo, "merge", "--allow-unrelated-histories", "--no-ff", "-m", "Merge side branch", "side-branch")

      # Newer live first-parent commit mentioning only #310 with an identical patch and valid merge base.
      write_file(repo, "app.txt", "base\nline2\nshared fix\n")
      commit_all(repo, "Apply shared fix (#310)")

      git_dir = git(repo, "rev-parse", "--git-dir").strip
      shallow_path = File.join(repo, git_dir, "shallow")
      File.write(shallow_path, "#{[base_sha, side_root_sha].sort.join("\n")}\n")

      _only_out, only_err, only_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--only", fix_sha, "--dry-run")
      expect(only_status.exitstatus).to eq(2)
      expect(only_err).to include("repository history is shallow")

      _check_out, check_err, check_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")
      expect(check_status.exitstatus).to eq(2)
      expect(check_err).to include("repository history is shallow")

      File.delete(shallow_path)
      full_out, full_err, full_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")
      expect(full_status).to be_success, full_err
      expect(full_out).to include("SKIP #{fix_sha[0, 12]}")
      expect(full_out).to include("CHECK PASSED")
    end
  end

  it "does not classify commits touching whitespace-only filenames as empty commits" do
    with_release_repo do |repo|
      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, " ", "nonempty space-named file\n")
      space_sha = commit_all(repo, "Add space-named file (#311)")
      git(repo, "commit", "--no-gpg-sign", "--allow-empty", "-m", "Genuine empty commit")
      empty_sha = git(repo, "rev-parse", "HEAD").strip
      git(repo, "checkout", "main")

      # Multi-commit plan (exercises preload_changed_paths).
      dry_out, dry_err, dry_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")
      expect(dry_status).to be_success, dry_err
      expect(dry_out).to include("PICK #{space_sha[0, 12]} Add space-named file (#311)")
      expect(dry_out).to include("SKIP #{empty_sha[0, 12]} Genuine empty commit")
      expect(dry_out).to include("empty commit")

      # Single-commit --only plan (exercises changed_paths_for_commit).
      only_out, only_err, only_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--only", space_sha, "--dry-run")
      expect(only_status).to be_success, only_err
      expect(only_out).to include("PICK #{space_sha[0, 12]} Add space-named file (#311)")

      check_out, check_err, check_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")
      expect(check_status.exitstatus).to eq(1)
      expect(check_out).to include("PICK #{space_sha[0, 12]}")
      expect(check_err).to include("CHECK FAILED")
    end
  end

  it "does not treat a partial ASCII-only reapplication as superseding a revert of mixed ASCII and UTF-8 files" do
    with_release_repo do |repo|
      write_file(repo, "app.txt", "base\n")
      write_file(repo, "café.txt", "base\n")
      base_sha = commit_all(repo, "Seed ASCII and UTF-8 files")

      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      write_file(repo, "app.txt", "base\nfix\n")
      write_file(repo, "café.txt", "base\nfix\n")
      fix_sha = commit_all(repo, "Fix ASCII and UTF-8 files (#312)")

      git(repo, "checkout", "main")
      git(repo, "cherry-pick", "-x", fix_sha)
      write_file(repo, "app.txt", "base\n")
      write_file(repo, "café.txt", "base\n")
      git(repo, "add", "app.txt", "café.txt")
      git(
        repo, "commit", "--no-gpg-sign",
        "-m", "Revert release fix",
        "-m", "This reverts commit #{fix_sha}."
      )

      # Reapply ONLY app.txt (missing café.txt!).
      write_file(repo, "app.txt", "base\nfix\n")
      commit_all(repo, "Partially reapply ASCII file only")

      check_out, check_err, check_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")
      expect(check_status.exitstatus).to eq(1)
      expect(check_out).to include("PICK #{fix_sha[0, 12]} Fix ASCII and UTF-8 files (#312)")
      expect(check_err).to include("CHECK FAILED")
    end
  end

  it "detects target renames of non-ASCII paths for both release deletions and patch matches" do
    with_release_repo do |repo|
      base_content = "line1\nline2\nline3\nline4\nline5\n"
      write_file(repo, "café.txt", base_content)
      write_file(repo, "app.txt", base_content)
      base_sha = commit_all(repo, "Seed UTF-8 and ASCII files")

      # Case 1 (F1): release deletes café.txt; target renames café.txt -> retained.txt under #200.
      git(repo, "checkout", "-b", "release/1.0.1", base_sha)
      git(repo, "rm", "café.txt")
      delete_sha = commit_all(repo, "Remove obsolete UTF-8 file (#200)")

      git(repo, "checkout", "main")
      git(repo, "mv", "café.txt", "retained.txt")
      commit_all(repo, "Rename UTF-8 file instead of deleting (#200)")

      dry_out, dry_err, dry_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")
      expect(dry_status).to be_success, dry_err
      expect(dry_out).to include("PICK #{delete_sha[0, 12]} Remove obsolete UTF-8 file (#200)")

      only_out, only_err, only_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "main", "--only", delete_sha, "--dry-run")
      expect(only_status).to be_success, only_err
      expect(only_out).to include("PICK #{delete_sha[0, 12]} Remove obsolete UTF-8 file (#200)")

      check_out, check_err, check_status = run_script(repo, "--source", "release/1.0.1", "--target", "main", "--check")
      expect(check_status.exitstatus).to eq(1)
      expect(check_out).to include("PICK #{delete_sha[0, 12]}")
      expect(check_err).to include("CHECK FAILED")

      # Genuine deletion control on another target branch still skips.
      git(repo, "checkout", "-b", "deleted-utf8", base_sha)
      git(repo, "rm", "café.txt")
      commit_all(repo, "Actually delete UTF-8 file (#200)")

      del_out, del_err, del_status =
        run_script(repo, "--source", "release/1.0.1", "--target", "deleted-utf8", "--check")
      expect(del_status).to be_success, del_err
      expect(del_out).to include("SKIP #{delete_sha[0, 12]}")
      expect(del_out).to include("CHECK PASSED")

      # Case 2: release edits app.txt and café.txt; target renames café.txt -> cafe.txt and applies same fix.
      git(repo, "checkout", "-b", "release/1.0.2", base_sha)
      write_file(repo, "app.txt", "#{base_content}fix\n")
      write_file(repo, "café.txt", "#{base_content}fix\n")
      edit_sha = commit_all(repo, "Fix app and UTF-8 file (#201)")

      git(repo, "checkout", "-b", "renamed-utf8-fix", base_sha)
      git(repo, "mv", "café.txt", "cafe.txt")
      commit_all(repo, "Rename café.txt to ASCII cafe.txt")
      write_file(repo, "app.txt", "#{base_content}fix\n")
      write_file(repo, "cafe.txt", "#{base_content}fix\n")
      commit_all(repo, "Apply identical fix after UTF-8 rename (#201)")

      fix_out, fix_err, fix_status =
        run_script(repo, "--source", "release/1.0.2", "--target", "renamed-utf8-fix", "--check")
      expect(fix_status).to be_success, fix_err
      expect(fix_out).to include("SKIP #{edit_sha[0, 12]} Fix app and UTF-8 file (#201)")
      expect(fix_out).to include("CHECK PASSED")
    end
  end

  it "fails fast with exit status 2 when --only names a commit outside target..source" do
    with_release_repo do |repo|
      _rc_bump_sha, _fix_sha = add_rc_bump_and_fix(repo)
      main_sha = git(repo, "rev-parse", "main").strip

      trace = run_helper_with_git_trace(
        repo, "--source", "release/1.0.1", "--target", "main", "--only", main_sha, "--dry-run"
      )

      expect(trace[:exit_code]).to eq(2)
      expect(trace[:stderr]).to include("is not in the current main..release/1.0.1 plan")
      expect(trace[:git_calls].length).to be <= 6
    end
  end

  it "keeps subprocess and rename-diff counts bounded on revert-heavy high-churn histories" do
    with_release_repo do |repo|
      base_content = "line1\nline2\nline3\nline4\nline5\n"
      write_file(repo, "app.txt", base_content)
      commit_all(repo, "Seed app file")

      git(repo, "checkout", "-b", "release/1.0.1")
      write_file(repo, "react_on_rails/lib/react_on_rails/version.rb", version_file("1.0.1.rc.1"))
      commit_all(repo, "Bump version to 1.0.1.rc.1")
      write_file(repo, "app.txt", "#{base_content}release fix\n")
      fix_sha = commit_all(repo, "Fix release regression (#400)")

      git(repo, "checkout", "main")
      git(repo, "cherry-pick", fix_sha)
      git(repo, "mv", "app.txt", "renamed.txt")
      commit_all(repo, "Rename app file on target")
      write_file(repo, "renamed.txt", base_content)
      git(repo, "add", "renamed.txt")
      git(
        repo, "commit", "--no-gpg-sign",
        "-m", "Revert release fix after rename",
        "-m", "This reverts commit #{fix_sha}."
      )

      20.times do |index|
        write_file(repo, "renamed.txt", "#{base_content}unrelated edit #{index}\n")
        commit_all(repo, "Unrelated target edit #{index}")
      end

      trace = run_helper_with_git_trace(repo, "--source", "release/1.0.1", "--target", "main", "--dry-run")

      expect(trace[:exit_code]).to eq(0), trace[:stderr]
      expect(trace[:stdout]).to include("PICK #{fix_sha[0, 12]} Fix release regression (#400)")
      rename_diffs = trace[:git_calls].count { |args| args.first == "diff" && args.include?("--find-renames=20%") }
      expect(rename_diffs).to be <= 6
      expect(trace[:git_calls].length).to be <= 35
    end
  end
end
