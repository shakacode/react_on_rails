# frozen_string_literal: true

require "fileutils"
require "json"
require "rubygems/version"
require "time"
require "uri"
require "yaml"
require_relative "fleet_lifecycle"

module FleetValidation
  class MissingPublicContentError < ManifestError; end
  class NonPublicRepositoryError < ManifestError; end

  module ProductVersion
    module_function

    def normalize(release, ecosystem)
      version = release.delete_prefix("v")
      ecosystem == "npm" ? version.gsub(/\.((?:rc|beta))\.(\d+)\z/, '-\\1.\\2') : version
    end
  end

  class PublicRegistryResolver
    RUBYGEMS = "https://rubygems.org"
    NPM = "https://registry.npmjs.org"
    PRODUCT_GEMS = %w[react_on_rails react_on_rails_pro].freeze
    PRODUCT_NPM = %w[
      react-on-rails
      react-on-rails-pro
      react-on-rails-pro-node-renderer
      create-react-on-rails-app
    ].freeze
    RSC_NPM = "react-on-rails-rsc"
    LATEST_STABLE_SOURCE = "#{RUBYGEMS}/api/v1/versions/react_on_rails.json".freeze

    def initialize(fetcher:)
      @fetcher = fetcher
    end

    def resolve(release:, rsc_version:)
      gem_version = ProductVersion.normalize(release, "gem")
      npm_version = ProductVersion.normalize(release, "npm")
      gem_artifacts = PRODUCT_GEMS.map do |name|
        unless Array(gem_versions(name)).any? { |entry| entry["number"] == gem_version && entry["yanked"] != true }
          raise ManifestError, "#{name} #{gem_version} is not a public non-yanked RubyGems artifact"
        end

        registry_artifact("gem", name, gem_version, RUBYGEMS)
      end
      npm_artifacts = PRODUCT_NPM.map do |name|
        document = @fetcher.call("#{NPM}/#{name}")
        unless document.fetch("versions", {}).key?(npm_version)
          raise ManifestError, "#{name} #{npm_version} is not a public npm artifact"
        end

        registry_artifact("npm", name, npm_version, NPM)
      end
      npm_rsc = @fetcher.call("#{NPM}/#{RSC_NPM}")
      unless npm_rsc.fetch("versions", {}).key?(rsc_version)
        raise ManifestError, "#{RSC_NPM} #{rsc_version} is not a public npm artifact"
      end

      gem_artifacts + npm_artifacts + [registry_artifact("npm", RSC_NPM, rsc_version, NPM)]
    end

    # The newest non-yanked, non-prerelease react_on_rails on RubyGems. The
    # standing-health pin should never be older than this release. It shares
    # the release list that resolve verifies, so the list is fetched once.
    def latest_stable_release
      stable = Array(gem_versions("react_on_rails")).filter_map do |entry|
        number = entry["number"].to_s
        next if entry["yanked"] == true || !Gem::Version.correct?(number)

        version = Gem::Version.new(number)
        version unless version.prerelease?
      end
      raise ManifestError, "react_on_rails has no public non-yanked stable RubyGems release" if stable.empty?

      stable.max.to_s
    end

    private

    def gem_versions(name)
      @gem_versions ||= {}
      @gem_versions[name] ||= @fetcher.call("#{RUBYGEMS}/api/v1/versions/#{name}.json")
    end

    def registry_artifact(ecosystem, name, version, source)
      {
        "ecosystem" => ecosystem,
        "name" => name,
        "version" => version,
        "source" => source
      }
    end
  end

  module PublicSBOM
    module_function

    def package_versions(document)
      sbom = document["sbom"]
      return [] unless sbom.is_a?(Hash)

      direct_ids = direct_dependency_ids(sbom)
      return [] if direct_ids.empty?

      versions = Array(sbom["packages"]).filter_map do |package|
        next unless direct_ids.include?(package["SPDXID"])

        purl = Array(package["externalRefs"]).find { |reference| reference["referenceType"] == "purl" }
        parse_purl(purl && purl["referenceLocator"])
      end
      versions.uniq { |package| [package["ecosystem"], package["name"], package["version"]] }
    end

    def direct_dependency_ids(sbom)
      document_id = sbom["SPDXID"]
      return [] if document_id.to_s.empty?

      relationships = Array(sbom["relationships"])
      root_ids = relationships.filter_map do |relationship|
        relationship["relatedSpdxElement"] if relationship["spdxElementId"] == document_id &&
                                              relationship["relationshipType"] == "DESCRIBES"
      end
      return [] if root_ids.empty?

      relationships.filter_map do |relationship|
        relationship["relatedSpdxElement"] if root_ids.include?(relationship["spdxElementId"]) &&
                                              relationship["relationshipType"] == "DEPENDS_ON"
      end.uniq
    end

    def parse_purl(value)
      match = value.to_s.match(%r{\Apkg:(gem|npm)/(.+)@([^?]+)})
      return unless match

      {
        "ecosystem" => match[1],
        "name" => URI.decode_www_form_component(match[2]),
        "version" => URI.decode_www_form_component(match[3]),
        "source" => "github-sbom"
      }
    end
  end

  module DependabotV1
    module_function

    ECOSYSTEMS = {
      "gem" => "bundler",
      "npm" => "npm"
    }.freeze

    def evaluate(config, packages)
      findings = []
      unless config.is_a?(Hash) && config["version"] == 2 && config["updates"].is_a?(Array)
        return { "status" => "blocked", "findings" => ["invalid-config"] }
      end

      required = Array(packages).filter_map { |package| ECOSYSTEMS[package["ecosystem"]] }.uniq
      required << "github-actions"
      required.each do |ecosystem|
        entries = config.fetch("updates").select { |entry| entry["package-ecosystem"] == ecosystem }
        if entries.empty?
          findings << "#{ecosystem}:missing"
          next
        end

        root_entries = entries.select { |entry| root_directory?(entry) }
        if root_entries.empty?
          findings << "#{ecosystem}:root-missing"
          next
        end

        enabled_root_entries = root_entries.reject { |entry| entry.fetch("open-pull-requests-limit", 1).zero? }
        if enabled_root_entries.empty?
          findings << "#{ecosystem}:version-updates-disabled"
          next
        end

        weekly_root_entries = enabled_root_entries.select do |entry|
          entry.dig("schedule", "interval") == "weekly"
        end
        if weekly_root_entries.empty?
          findings << "#{ecosystem}:not-weekly"
          next
        end

        next if ecosystem == "github-actions"

        patterns = weekly_root_entries.flat_map do |entry|
          entry.fetch("groups", {}).values.flat_map { |group| Array(group["patterns"]) }
        end
        expected_prefix = ecosystem == "bundler" ? "react_on_rails" : "react-on-rails"
        unless patterns.any? { |pattern| pattern.start_with?(expected_prefix) }
          findings << "#{ecosystem}:product-group-missing"
        end
      end

      {
        "status" => findings.empty? ? "passed" : "blocked",
        "findings" => findings
      }
    end

    def root_directory?(entry)
      entry["directory"] == "/" || Array(entry["directories"]).include?("/")
    end
  end

  class PublicGitHubProbe
    SHARED_SMOKE_REFERENCE = "shakacode/react_on_rails/.github/workflows/demo-fleet-smoke.yml@"
    PASSING_CONCLUSIONS = %w[success neutral skipped].freeze
    DEPENDABOT_PATHS = %w[.github/dependabot.yml .github/dependabot.yaml].freeze
    REPOSITORY_WORKFLOW_PATH = %r{\A\.github/workflows/[^/]+\.ya?ml\z}
    MAX_PAGES = 20
    # Distinct head SHAs looked up per review-app workflow before selection stops as incomplete.
    MAX_PULL_REQUEST_LOOKUPS = 20
    COMMIT_PULLS_PAGE_SIZE = 100

    def initialize(client:, max_default_age_days:)
      @client = client
      @max_default_age_days = max_default_age_days
    end

    def observe(target, observed_at:)
      repo = target.fetch("name")
      metadata = @client.get("/repos/#{repo}")
      unless metadata["visibility"] == "public"
        raise NonPublicRepositoryError, "Standing-health target is not publicly visible"
      end

      default_branch = metadata.fetch("default_branch")
      encoded_branch = URI.encode_www_form_component(default_branch)
      commit = @client.get("/repos/#{repo}/commits/#{encoded_branch}")
      head = commit.fetch("sha")
      checks = paginated_collection(
        "/repos/#{repo}/commits/#{head}/check-runs?per_page=100",
        "check_runs"
      )
      workflows = paginated_collection(
        "/repos/#{repo}/actions/workflows?per_page=100",
        "workflows"
      )

      {
        "default_branch" => default_branch,
        "default_commit" => head,
        "default_commit_at" => commit.dig("commit", "committer", "date"),
        "repository_archived" => metadata["archived"] == true,
        "observed_at" => observed_at,
        "package_versions" => package_versions(repo),
        "default_ci" => check_status(checks),
        "smoke" => smoke_status(repo, head, checks, workflows, default_branch:),
        "review_app" => review_app_status(repo, target, workflows, default_branch:, observed_at:),
        "dependabot" => dependabot_status(repo, head, target.fetch("packages"))
      }
    rescue NonPublicRepositoryError
      raise
    rescue StandardError => e
      unknown_observation(observed_at, "#{e.class}: #{e.message}")
    end

    private

    def paginated_collection(path, key)
      items = []
      1.upto(MAX_PAGES) do |page|
        separator = path.include?("?") ? "&" : "?"
        page_path = page == 1 ? path : "#{path}#{separator}page=#{page}"
        batch = @client.get(page_path).fetch(key, [])
        raise ManifestError, "#{key} page #{page} is not an array" unless batch.is_a?(Array)

        items.concat(batch)
        return items if batch.length < 100
      end

      raise ManifestError, "#{key} pagination remained full after #{MAX_PAGES} pages"
    end

    def package_versions(repo)
      PublicSBOM.package_versions(@client.get("/repos/#{repo}/dependency-graph/sbom"))
    end

    def check_status(checks)
      return evidence_status("unknown", "No current-head check runs found") if checks.empty?

      pending = checks.any? { |check| check["status"] != "completed" }
      failures = checks.select do |check|
        check["status"] == "completed" && !PASSING_CONCLUSIONS.include?(check["conclusion"])
      end
      successes = checks.count do |check|
        check["status"] == "completed" && check["conclusion"] == "success"
      end
      status = if pending
                 "unknown"
               elsif failures.any?
                 "blocked"
               elsif successes.positive?
                 "passed"
               else
                 "unknown"
               end
      evidence_status(status, evidence_urls(checks))
    end

    def smoke_status(repo, head, _checks, workflows, default_branch:)
      discovery_errors = []
      repository_workflows = workflows.select do |workflow|
        workflow["path"].to_s.match?(REPOSITORY_WORKFLOW_PATH)
      end
      shared_callers = repository_workflows.flat_map do |workflow|
        content = @client.content(repo, workflow.fetch("path"), ref: head)
        shared_smoke_callers(content).map { |caller| [workflow, caller] }
      rescue MissingPublicContentError
        []
      rescue StandardError => e
        discovery_errors << "#{workflow['path'] || 'unknown workflow'}: #{e.class}: #{e.message}"
        []
      end
      unless discovery_errors.empty?
        return evidence_status(
          "unknown",
          "Reusable fleet-smoke caller discovery was incomplete: #{discovery_errors.join('; ')}"
        ).merge("shared_contract" => shared_callers.any?)
      end
      if shared_callers.empty?
        return evidence_status("unknown", "No reusable fleet-smoke caller was found at the default head")
               .merge("shared_contract" => false)
      end

      caller_identities = shared_callers.map do |workflow, caller|
        [workflow["path"], caller.fetch("name")]
      end
      duplicate_identities = caller_identities.tally.select { |_identity, count| count > 1 }.keys
      unless duplicate_identities.empty?
        evidence = duplicate_identities.map do |path, name|
          "#{path}: ambiguous reusable caller name #{name.inspect}"
        end.join("; ")
        return evidence_status("unknown", evidence).merge("shared_contract" => true)
      end

      name_collisions = shared_callers.select { |_workflow, caller| caller.fetch("name_collision") }
      unless name_collisions.empty?
        evidence = name_collisions.map do |workflow, caller|
          "#{workflow['path']}: caller_job=#{caller.fetch('key')} expected job name " \
            "#{called_smoke_job_name(caller).inspect} collides with a non-reusable job"
        end.join("; ")
        return evidence_status("unknown", evidence).merge("shared_contract" => true)
      end

      statuses = shared_callers.map do |workflow, caller|
        shared_smoke_workflow_status(repo, head, default_branch, workflow, caller)
      end
      status = if statuses.all? { |candidate| candidate["status"] == "passed" }
                 "passed"
               elsif statuses.any? { |candidate| candidate["status"] == "blocked" }
                 "blocked"
               else
                 "unknown"
               end
      evidence_status(status, statuses.filter_map { |candidate| candidate["evidence"] }.join("; "))
        .merge("shared_contract" => true)
    end

    def shared_smoke_workflow_status(repo, head, default_branch, workflow, caller)
      workflow_evidence = workflow["html_url"] || workflow["path"]
      workflow_id = workflow.fetch("id")
      branch = URI.encode_www_form_component(default_branch)
      runs = paginated_collection(
        "/repos/#{repo}/actions/workflows/#{workflow_id}/runs?branch=#{branch}&per_page=100",
        "workflow_runs"
      )
      run = runs.find { |candidate| candidate["head_sha"] == head }
      return evidence_status("unknown", "#{workflow_evidence}; no exact-head public workflow run") unless run

      evidence = [
        workflow_evidence,
        run["html_url"],
        "head_sha=#{run['head_sha']}",
        ("updated_at=#{run['updated_at']}" if run["updated_at"])
      ].compact.join("; ")
      return evidence_status("unknown", evidence) unless run["status"] == "completed"

      smoke_job = shared_smoke_job_status(repo, run, caller)
      status = if run["conclusion"] == "success" && smoke_job["status"] == "passed"
                 "passed"
               elsif smoke_job["status"] == "unknown"
                 "unknown"
               else
                 "blocked"
               end
      evidence_status(status, [evidence, smoke_job["evidence"]].compact.join("; "))
    rescue StandardError => e
      evidence_status("unknown", "#{workflow_evidence}; workflow run unavailable: #{e.class}")
    end

    def shared_smoke_job_status(repo, run, caller)
      jobs = paginated_collection(
        "/repos/#{repo}/actions/runs/#{run.fetch('id')}/jobs?per_page=100",
        "jobs"
      )
      expected_name = called_smoke_job_name(caller)
      identity = "caller_job=#{caller.fetch('key')}; caller_name=#{caller.fetch('name')}; expected_job=#{expected_name}"
      smoke_jobs = jobs.select { |job| job["name"] == expected_name }
      return evidence_status("unknown", "#{identity}; called reusable smoke job was not found") if smoke_jobs.empty?
      if smoke_jobs.length > 1
        return evidence_status("unknown", "#{identity}; called reusable smoke job identity is ambiguous")
      end

      smoke_job = smoke_jobs.fetch(0)
      evidence = [identity, smoke_job["html_url"]].compact.join("; ")
      return evidence_status("unknown", evidence) unless smoke_job["status"] == "completed"
      return evidence_status("unknown", evidence) if smoke_job["conclusion"] == "skipped"

      status = smoke_job["conclusion"] == "success" ? "passed" : "blocked"
      evidence_status(status, evidence)
    end

    def shared_smoke_callers(content)
      document = YAML.safe_load(content, permitted_classes: [], permitted_symbols: [], aliases: false)
      jobs = document.is_a?(Hash) ? document["jobs"] : nil
      return [] unless jobs.is_a?(Hash)

      callers = jobs.filter_map do |key, job|
        next unless job.is_a?(Hash) && job["uses"].to_s.start_with?(SHARED_SMOKE_REFERENCE)

        name = present_string?(job["name"]) ? job.fetch("name") : key.to_s
        { "key" => key.to_s, "name" => name }
      end
      local_job_names = jobs.values.filter_map do |job|
        next unless job.is_a?(Hash)
        next if job["uses"].to_s.start_with?(SHARED_SMOKE_REFERENCE)

        job["name"] if present_string?(job["name"])
      end
      callers.each do |caller|
        caller["name_collision"] = local_job_names.include?(called_smoke_job_name(caller))
      end
    end

    def called_smoke_job_name(caller)
      "#{caller.fetch('name')} / Demo fleet smoke"
    end

    def review_app_status(repo, target, workflows, default_branch:, observed_at:)
      if target.fetch("review_app") == "not_required"
        return evidence_status("not_applicable", "Review app is not required by public fleet policy")
      end

      workflow_path = target["review_app_workflow"]
      unless workflow_path.is_a?(String) && !workflow_path.empty?
        return evidence_status("unknown", "Required review-app workflow path is not configured")
      end

      workflow = workflows.find { |candidate| candidate["path"] == workflow_path }
      return evidence_status("unknown", "Configured review-app workflow was not found: #{workflow_path}") unless workflow

      review_workflow_status(repo, workflow, default_branch:, observed_at:)
    end

    def review_workflow_status(repo, workflow, default_branch:, observed_at:)
      workflow_evidence = workflow["html_url"] || workflow["path"]
      unless workflow["state"] == "active"
        return evidence_status("blocked", "#{workflow_evidence}; state=#{workflow['state'] || 'unknown'}")
      end

      workflow_id = workflow.fetch("id")
      runs = paginated_collection(
        "/repos/#{repo}/actions/workflows/#{workflow_id}/runs?event=pull_request&per_page=100",
        "workflow_runs"
      )
      run = nil
      pull_request_evidence = nil
      incomplete = false
      rejections = []
      lookups = {}
      runs.each_with_index do |candidate, index|
        identity_error = review_run_identity_error(candidate, observed_at:)
        unless identity_error
          pull_request_evidence, identity_error, incomplete = review_run_pull_request(
            repo, candidate, default_branch:, lookups:
          )
        end
        if identity_error
          rejections << "run[#{index}]: #{identity_error}"
          break if incomplete

          next
        end

        run = candidate
        break
      end
      unless run
        evidence = if incomplete
                     "#{workflow_evidence}; review-app run selection is incomplete; " \
                       "rejected candidates: #{rejections.join(', ')}"
                   elsif rejections.empty?
                     "#{workflow_evidence}; no public workflow run targeting #{default_branch}"
                   else
                     "#{workflow_evidence}; no identity-valid public workflow run targeting #{default_branch}; " \
                       "rejected candidates: #{rejections.join(', ')}"
                   end
        return evidence_status("unknown", evidence)
      end

      evidence = [
        workflow_evidence,
        run["html_url"],
        ("event=#{run['event']}" if run["event"]),
        ("actor=#{run.dig('actor', 'login')}" if run.dig("actor", "login")),
        pull_request_evidence,
        ("head_branch=#{run['head_branch']}" if run["head_branch"]),
        ("head_sha=#{run['head_sha']}" if run["head_sha"]),
        ("run_started_at=#{run['run_started_at']}" if run["run_started_at"]),
        ("updated_at=#{run['updated_at']}" if run["updated_at"])
      ].compact.join("; ")
      return evidence_status("unknown", evidence) unless run["status"] == "completed"

      status = run["conclusion"] == "success" ? "passed" : "blocked"
      evidence_status(status, evidence)
    rescue StandardError => e
      evidence_status("unknown", "#{workflow_evidence}; workflow run unavailable: #{e.class}")
    end

    # Checks that need no request. Binding a run to its pull request comes after these pass,
    # so bot, non-PR, malformed, and stale runs never cost a commit lookup.
    def review_run_identity_error(run, observed_at:)
      actor = run["actor"]
      unless actor.is_a?(Hash) && present_string?(actor["login"]) && present_string?(actor["type"])
        return "run actor identity is unavailable"
      end
      return "run actor is a bot" if actor["type"] == "Bot" || actor["login"].end_with?("[bot]")

      return "event is not pull_request" unless run["event"] == "pull_request"
      return "run head branch is unavailable" unless present_string?(run["head_branch"])
      return "run head SHA is invalid" unless run["head_sha"].to_s.match?(/\A[0-9a-f]{40}\z/)

      started_at = Time.iso8601(run["run_started_at"].to_s)
      age_seconds = Time.iso8601(observed_at) - started_at
      return "run age exceeds #{@max_default_age_days} days" unless age_seconds.between?(
        0,
        @max_default_age_days * 86_400
      )

      nil
    rescue ArgumentError
      "run start or observation time is invalid"
    end

    # Returns [evidence, rejection, incomplete]. GitHub empties a run's pull_requests once its
    # pull request closes, so a run without a listed default-branch pull request is bound through
    # the public commit-to-pull-request lookup. That binding needs a same-repository pull request
    # into the default branch that is open or merged and whose head branch and SHA equal the run's.
    # A malformed listed entry, an ambiguous binding, or a failed, exhausted, truncated, or
    # malformed lookup marks selection incomplete so an older run cannot stand in.
    def review_run_pull_request(repo, run, default_branch:, lookups:)
      # A pull_requests value that is not a list cannot show which pull requests the run names.
      if run.key?("pull_requests") && !run["pull_requests"].is_a?(Array)
        return [nil, "run pull_requests is not a list", true]
      end

      listed = run.fetch("pull_requests", [])
      # An entry that cannot show its base branch can neither bind nor rule out this run.
      return [nil, "run lists a malformed pull request entry", true] unless listed.all? { |entry| base_ref(entry) }

      embedded = listed.find { |candidate| base_ref(candidate) == default_branch }
      return embedded_pull_request_binding(repo, run, embedded) if embedded

      head_repository = repository_name(run, "head_repository")
      return [nil, "run head repository is unavailable", true] if head_repository == :malformed
      return [nil, "run head repository is not #{repo}", false] unless same_repository?(head_repository, repo)

      evidence, rejection, incomplete = commit_lookup_binding(repo, run, default_branch, lookups)
      return [evidence, rejection, incomplete] if listed.empty? || incomplete
      return [nil, "run is not bound to a pull request targeting #{default_branch}", false] unless evidence

      # The run lists only pull requests into other branches, yet its commit also matches a
      # default-branch pull request. It cannot show which one triggered it, so it decides nothing.
      [nil, "run lists only pull requests into other branches but its commit matches #{evidence}", true]
    end

    def embedded_pull_request_binding(repo, run, embedded)
      head = embedded["head"]
      unless head.is_a?(Hash) && present_string?(head["ref"]) && head["sha"].to_s.match?(/\A[0-9a-f]{40}\z/)
        return [nil, "run lists a malformed pull request entry", true]
      end

      # GitHub omits fork pull requests from this list, but a run that names another repository is
      # still rejected as a fork.
      if run.key?("head_repository")
        head_repository = repository_name(run, "head_repository")
        return [nil, "run head repository is unavailable", true] if head_repository == :malformed
        return [nil, "run head repository is not #{repo}", false] unless same_repository?(head_repository, repo)
      end

      error = pull_request_head_error(run, embedded, "the pull request")
      return [nil, error, false] if error

      [("pull_request=##{embedded['number']}" if embedded["number"]), nil, false]
    end

    def commit_lookup_binding(repo, run, default_branch, lookups)
      result = commit_pull_requests(repo, run.fetch("head_sha"), lookups)
      return [nil, result.fetch("error"), true] if result.key?("error")

      pulls = result.fetch("pulls")
      verdicts = pulls.map { |pull| commit_pull_request_verdict(repo, run, default_branch, pull) }
      match = verdicts.find { |verdict| verdict.first == :match }
      return ["pull_request=##{match[1]} (#{match[2]}; bound by commit lookup)", nil, false] if match

      malformed = verdicts.find { |verdict| verdict.first == :malformed }
      return [nil, "pull request lookup returned a malformed entry: #{malformed[1]}", true] if malformed
      # The lookup reads one page, so a full page without a match may hide the matching pull request.
      if pulls.length >= COMMIT_PULLS_PAGE_SIZE
        return [nil, "pull request lookup filled one page of #{COMMIT_PULLS_PAGE_SIZE} without a match", true]
      end

      mismatch = verdicts.find { |verdict| verdict.first == :mismatch }
      return [nil, mismatch[1], false] if mismatch

      [nil, "commit lookup found no pull request into #{default_branch}", false]
    end

    def commit_pull_requests(repo, sha, lookups)
      return lookups.fetch(sha) if lookups.key?(sha)
      if lookups.length >= MAX_PULL_REQUEST_LOOKUPS
        return { "error" => "pull request lookup limit of #{MAX_PULL_REQUEST_LOOKUPS} reached" }
      end

      pulls = @client.get("/repos/#{repo}/commits/#{sha}/pulls?per_page=#{COMMIT_PULLS_PAGE_SIZE}")
      lookups[sha] = if pulls.is_a?(Array)
                       { "pulls" => pulls }
                     else
                       { "error" => "pull request lookup returned #{pulls.class}" }
                     end
    rescue StandardError => e
      status = " (HTTP #{e.status})" if e.respond_to?(:status)
      lookups[sha] = { "error" => "pull request lookup failed: #{e.class}#{status}" }
    end

    # Returns [:match, number, state], [:mismatch, reason], [:other_base], or [:malformed, fields].
    # Any present, well-typed field that differs from the run rules the entry out as a mismatch.
    # Only when nothing rules it out does a missing or mistyped field make it malformed, because
    # that entry might still be the run's pull request.
    def commit_pull_request_verdict(repo, run, default_branch, pull)
      return [:malformed, "entry"] unless pull.is_a?(Hash)

      ref = base_ref(pull)
      return [:other_base] if ref && ref != default_branch

      base = pull["base"].is_a?(Hash) ? pull["base"] : {}
      head = pull["head"].is_a?(Hash) ? pull["head"] : {}
      number = pull["number"]
      label = "commit-lookup pull request ##{number.is_a?(Integer) ? number : 'unknown'}"
      mismatches = []
      malformed = []
      malformed << "base.ref" unless ref
      malformed << "number" unless number.is_a?(Integer)

      base_repository = repository_name(base, "repo")
      if !present_string?(base_repository)
        malformed << "base.repo"
      elsif !same_repository?(base_repository, repo)
        mismatches << "#{label} base is not in #{repo}"
      end

      head_repository = repository_name(head, "repo")
      if head_repository == :malformed
        malformed << "head.repo"
      elsif !same_repository?(head_repository, repo)
        mismatches << "#{label} head is not in #{repo}"
      end

      state = pull_request_state(pull)
      if state.nil?
        malformed << "state or merged_at"
      elsif state == "closed"
        mismatches << "#{label} was closed without merging"
      end

      head_ref = head["ref"]
      if !present_string?(head_ref)
        malformed << "head.ref"
      elsif run["head_branch"] != head_ref
        mismatches << "head branch does not match #{label}"
      end

      head_sha = head["sha"]
      if !(head_sha.is_a?(String) && head_sha.match?(/\A[0-9a-f]{40}\z/))
        malformed << "head.sha"
      elsif run["head_sha"] != head_sha
        mismatches << "head SHA does not match #{label}"
      end

      return [:mismatch, mismatches.first] if mismatches.any?
      return [:malformed, malformed.join(", ")] if malformed.any?

      [:match, number, state]
    end

    # The base branch name of a pull request entry, or nil when the entry cannot show one.
    def base_ref(pull)
      base = pull["base"] if pull.is_a?(Hash)
      ref = base["ref"] if base.is_a?(Hash)
      ref if present_string?(ref)
    end

    # "open", "merged", or "closed" (closed without merging); nil when the fields cannot say which.
    def pull_request_state(pull)
      return nil unless %w[open closed].include?(pull["state"]) && pull.key?("merged_at")

      merged_at = pull["merged_at"]
      return pull["state"] if merged_at.nil?
      return nil unless merged_at.is_a?(String)

      Time.iso8601(merged_at)
      "merged"
    rescue ArgumentError
      nil
    end

    # The full_name under container[key], nil when the key holds null (a deleted fork), or
    # :malformed when the key is missing or holds anything else.
    def repository_name(container, key)
      return :malformed unless container.key?(key)

      repository = container[key]
      return nil if repository.nil?
      return :malformed unless repository.is_a?(Hash) && present_string?(repository["full_name"])

      repository["full_name"]
    end

    def pull_request_head_error(run, pull_request, label)
      return "head branch does not match #{label}" unless run["head_branch"] == pull_request.dig("head", "ref")
      return "head SHA does not match #{label}" unless run["head_sha"] == pull_request.dig("head", "sha")

      nil
    end

    def same_repository?(name, repo)
      present_string?(name) && name.casecmp?(repo)
    end

    def dependabot_status(repo, head, packages)
      content, path = dependabot_content(repo, head)
      config = YAML.safe_load(content, permitted_classes: [], permitted_symbols: [], aliases: false)
      result = DependabotV1.evaluate(config, packages)
      {
        "status" => result.fetch("status"),
        "policy" => "v1",
        "evidence" => result.fetch("findings").empty? ? path : result.fetch("findings").join(", ")
      }
    rescue StandardError => e
      {
        "status" => "blocked",
        "policy" => "v1",
        "evidence" => "Dependabot v1 config unavailable: #{e.class}"
      }
    end

    def dependabot_content(repo, head)
      DEPENDABOT_PATHS.each do |path|
        return [@client.content(repo, path, ref: head), path]
      rescue MissingPublicContentError
        next
      end

      raise MissingPublicContentError, "No supported Dependabot config path is readable"
    end

    def unknown_observation(observed_at, reason)
      {
        "default_branch" => nil,
        "default_commit" => nil,
        "default_commit_at" => nil,
        "repository_archived" => nil,
        "observed_at" => observed_at,
        "package_versions" => [],
        "default_ci" => evidence_status("unknown", reason),
        "smoke" => evidence_status("unknown", reason).merge("shared_contract" => false),
        "review_app" => evidence_status("unknown", reason),
        "dependabot" => { "status" => "blocked", "policy" => "v1", "evidence" => reason }
      }
    end

    def evidence_status(status, evidence)
      { "status" => status, "evidence" => evidence }
    end

    def evidence_urls(checks)
      checks.filter_map { |check| check["html_url"] }.uniq.join(", ")
    end

    def present_string?(value)
      value.is_a?(String) && !value.empty?
    end
  end

  class FleetHealth
    # Version 2 added the required top-level pin section.
    EVIDENCE_SCHEMA_VERSION = 2
    PRODUCT_PACKAGES = {
      "gem" => %w[react_on_rails react_on_rails_pro],
      "npm" => %w[
        react-on-rails react-on-rails-pro react-on-rails-pro-node-renderer create-react-on-rails-app
      ]
    }.freeze
    ALLOWED_PACKAGES = {
      "gem" => (PRODUCT_PACKAGES.fetch("gem") + %w[shakapacker cpflow]).freeze,
      "npm" => (PRODUCT_PACKAGES.fetch("npm") + %w[react-on-rails-rsc shakapacker shakapacker-rspack]).freeze
    }.freeze
    PUBLIC_REGISTRY_ARTIFACTS = [
      %w[gem react_on_rails],
      %w[gem react_on_rails_pro],
      %w[npm react-on-rails],
      %w[npm react-on-rails-pro],
      %w[npm react-on-rails-pro-node-renderer],
      %w[npm create-react-on-rails-app],
      %w[npm react-on-rails-rsc]
    ].freeze

    attr_reader :max_default_age_days, :targets

    def initialize(manifest:, pack_id:, release:, rsc_version:, policy_commit:, generated_at:)
      @manifest = manifest
      @pack_id = require_nonempty(pack_id, "pack ID")
      @release = require_nonempty(release, "release")
      @rsc_version = require_nonempty(rsc_version, "RSC version")
      @policy_commit = require_commit(policy_commit, "policy commit")
      @generated_at = require_timestamp(generated_at, "generated_at")
      validate_manifest!
      @max_minor_lag = @manifest.dig("standing_health", "max_minor_lag")
      @max_default_age_days = @manifest.dig("standing_health", "max_default_age_days")
      @targets = build_targets
    end

    # latest_stable_release comes from the live RubyGems release list. Offline
    # evidence has no such list, so the pin is reported as not_checked.
    def evaluate(observations:, registry_artifacts:, latest_stable_release: nil)
      registry = evaluate_registry(registry_artifacts)
      pin = pin_currency(latest_stable_release)
      evaluated_targets = targets.map do |target|
        evaluate_target(target, observations.fetch(target.fetch("id"), {}))
      end
      blocking_targets = evaluated_targets.filter_map do |target|
        target.fetch("id") if target.fetch("status") == "blocked" && target.fetch("disposition") == "active"
      end
      aggregate_findings = []
      aggregate_findings << "registry" unless registry.fetch("status") == "passed"
      aggregate_findings << "stale_pin" if pin.fetch("status") == "stale"
      aggregate_findings << "active_targets" unless blocking_targets.empty?

      {
        "schema_version" => EVIDENCE_SCHEMA_VERSION,
        "pack" => {
          "pack_id" => @pack_id,
          "release" => @release,
          "rsc_version" => @rsc_version,
          "policy_commit" => @policy_commit,
          "generated_at" => @generated_at
        },
        "registry" => registry,
        "pin" => pin,
        "targets" => evaluated_targets,
        "aggregate" => {
          "status" => aggregate_findings.empty? ? "passed" : "blocked",
          "blocking_targets" => blocking_targets,
          "findings" => aggregate_findings
        }
      }
    end

    # Compares the release under check with the newest stable react_on_rails.
    # rsc_version is versioned independently, so it is only named in the
    # message for review alongside stable_release, never compared.
    def pin_currency(latest_stable_release)
      release = normalized_release("gem")
      status = if latest_stable_release.nil?
                 "not_checked"
               elsif parse_version(release, "release") < parse_version(latest_stable_release, "latest stable release")
                 "stale"
               else
                 "current"
               end
      {
        "status" => status,
        "release" => release,
        "latest_stable_release" => latest_stable_release,
        "source" => latest_stable_release && PublicRegistryResolver::LATEST_STABLE_SOURCE,
        "message" => status == "stale" ? stale_pin_message(release, latest_stable_release) : nil
      }
    end

    def schema
      {
        "$schema" => "https://json-schema.org/draft/2020-12/schema",
        "title" => "React on Rails public demo fleet standing-health evidence",
        "type" => "object",
        "additionalProperties" => false,
        "required" => %w[schema_version pack registry pin targets aggregate],
        "properties" => {
          "schema_version" => { "const" => EVIDENCE_SCHEMA_VERSION },
          "pack" => object_schema(
            %w[pack_id release rsc_version policy_commit generated_at],
            {
              "pack_id" => nonempty_string,
              "release" => nonempty_string,
              "rsc_version" => nonempty_string,
              "policy_commit" => commit_string,
              "generated_at" => nonempty_string
            }
          ),
          "registry" => object_schema(
            %w[status artifacts findings],
            {
              "status" => { "enum" => %w[passed blocked] },
              "artifacts" => {
                "type" => "array",
                "minItems" => PUBLIC_REGISTRY_ARTIFACTS.length,
                "items" => registry_artifact_schema
              },
              "findings" => string_array
            }
          ),
          "pin" => object_schema(
            %w[status release latest_stable_release source message],
            {
              "status" => { "enum" => %w[current stale not_checked] },
              "release" => nonempty_string,
              "latest_stable_release" => nullable_string,
              "source" => nullable_string,
              "message" => nullable_string
            }
          ),
          "targets" => { "type" => "array", "items" => target_schema },
          "aggregate" => object_schema(
            %w[status blocking_targets findings],
            {
              "status" => { "enum" => %w[passed blocked] },
              "blocking_targets" => string_array,
              "findings" => string_array
            }
          )
        }
      }
    end

    def write_pack(output_dir, evidence)
      errors = SchemaValidator.new(schema).errors(evidence)
      raise ManifestError, "fleet health evidence is invalid: #{errors.join('; ')}" unless errors.empty?

      FileUtils.mkdir_p(output_dir)
      File.write(File.join(output_dir, "fleet-health.json"), "#{JSON.pretty_generate(evidence)}\n")
      File.write(File.join(output_dir, "fleet-health.schema.json"), "#{JSON.pretty_generate(schema)}\n")
      File.write(File.join(output_dir, "fleet-health.md"), render_summary(evidence))
    end

    private

    def validate_manifest!
      raise ManifestError, "schema_version must be 1" unless @manifest["schema_version"] == 1

      standing_health = @manifest["standing_health"]
      raise ManifestError, "standing_health must be a mapping" unless standing_health.is_a?(Hash)
      unless standing_health["schema_version"] == 1
        raise ManifestError, "standing_health.schema_version must be 1"
      end
      unless standing_health["dependabot_policy"] == "v1"
        raise ManifestError, "standing_health.dependabot_policy must be v1"
      end

      %w[max_minor_lag max_default_age_days].each do |field|
        value = standing_health[field]
        unless value.is_a?(Integer) && value >= 0
          raise ManifestError, "standing_health.#{field} must be a nonnegative integer"
        end
      end
      repos = @manifest["repos"]
      raise ManifestError, "repos must be an array" unless repos.is_a?(Array)
    end

    def build_targets
      selected = @manifest.fetch("repos").filter_map do |repo|
        health = repo["standing_health"]
        next unless health.is_a?(Hash) && health["public"] == true

        disposition = health["disposition"]
        unless %w[active report_only archived].include?(disposition)
          raise ManifestError, "#{repo['name']} standing_health.disposition is invalid"
        end
        if repo["tier"] == "soft_track" && disposition == "active"
          raise ManifestError, "#{repo['name']} soft_track cannot be active standing health"
        end

        review_app = health.fetch("review_app", "not_required")
        unless %w[required not_required].include?(review_app)
          raise ManifestError, "#{repo['name']} standing_health.review_app is invalid"
        end

        review_app_workflow = health["review_app_workflow"]
        if review_app == "required" && !exact_workflow_path?(review_app_workflow)
          raise ManifestError,
                "#{repo['name']} standing_health.review_app_workflow must be an exact .github/workflows YAML path"
        end

        {
          "id" => slug(repo.fetch("name")),
          "name" => repo.fetch("name"),
          "tier" => repo.fetch("tier"),
          "disposition" => disposition,
          "review_app" => review_app,
          "review_app_workflow" => review_app_workflow,
          "packages" => validated_packages(repo)
        }
      end
      archived = Array(@manifest.dig("standing_health", "archived_targets")).map do |repo|
        unless repo.is_a?(Hash) && present?(repo["name"]) && present?(repo["headline"])
          raise ManifestError, "standing_health.archived_targets entries must name a repo and headline"
        end

        {
          "id" => slug(repo.fetch("name")),
          "name" => repo.fetch("name"),
          "tier" => "soft_track",
          "disposition" => "archived",
          "review_app" => "not_required",
          "review_app_workflow" => nil,
          "packages" => validated_packages(repo)
        }
      end
      selected.concat(archived)
      duplicates = selected.map { |target| target.fetch("id") }.tally.select { |_id, count| count > 1 }.keys
      raise ManifestError, "standing health target IDs collide: #{duplicates.join(', ')}" unless duplicates.empty?
      raise ManifestError, "standing health has no public targets" if selected.empty?

      selected
    end

    def exact_workflow_path?(value)
      value.is_a?(String) && value.match?(%r{\A\.github/workflows/[A-Za-z0-9][A-Za-z0-9._-]*\.ya?ml\z})
    end

    def validated_packages(repo)
      Array(repo["packages"]).map do |package|
        ecosystem = package["ecosystem"] if package.is_a?(Hash)
        name = package["name"] if package.is_a?(Hash)
        unless present?(ecosystem) && present?(name) && ALLOWED_PACKAGES.fetch(ecosystem, []).include?(name)
          raise ManifestError, "#{repo['name']} has unsupported package #{ecosystem}:#{name}"
        end

        { "ecosystem" => ecosystem, "name" => name }
      end
    end

    def evaluate_registry(artifacts)
      indexed = Array(artifacts).to_h do |artifact|
        [[artifact["ecosystem"], artifact["name"]], artifact]
      end
      findings = PUBLIC_REGISTRY_ARTIFACTS.filter_map do |ecosystem, name|
        artifact = indexed[[ecosystem, name]]
        expected = name == "react-on-rails-rsc" ? @rsc_version : normalized_release(ecosystem)
        "#{ecosystem}:#{name}" unless artifact && artifact["version"] == expected && present?(artifact["source"])
      end

      {
        "status" => findings.empty? ? "passed" : "blocked",
        "artifacts" => Array(artifacts),
        "findings" => findings
      }
    end

    def evaluate_target(target, observation)
      findings = []
      currency = evaluate_currency(target, observation)
      findings << "currency" unless currency.fetch("status") == "passed"

      default_ci = normalize_evidence_status(observation["default_ci"])
      smoke = normalize_smoke_status(observation["smoke"])
      review_app = normalize_evidence_status(observation["review_app"])
      dependabot = normalize_dependabot_status(observation["dependabot"])
      staleness = evaluate_staleness(observation["default_commit_at"])
      repository_archived = boolean_or_nil(observation["repository_archived"])

      findings << "repository_archived" if target.fetch("disposition") == "active" && repository_archived
      findings << "default_ci" unless default_ci.fetch("status") == "passed"
      findings << "smoke" unless smoke.fetch("status") == "passed" && smoke.fetch("shared_contract")
      if target.fetch("review_app") == "required" && review_app.fetch("status") != "passed"
        findings << "review_app"
      end
      findings << "dependabot" unless dependabot.fetch("status") == "passed"
      findings << "staleness" unless staleness.fetch("status") == "passed"

      {
        "id" => target.fetch("id"),
        "name" => target.fetch("name"),
        "tier" => target.fetch("tier"),
        "disposition" => target.fetch("disposition"),
        "default_branch" => nullable_string_value(observation["default_branch"]),
        "default_commit" => nullable_string_value(observation["default_commit"]),
        "default_commit_at" => nullable_string_value(observation["default_commit_at"]),
        "repository_archived" => repository_archived,
        "observed_at" => nullable_string_value(observation["observed_at"]),
        "currency" => currency,
        "default_ci" => default_ci,
        "smoke" => smoke,
        "review_app" => review_app,
        "dependabot" => dependabot,
        "staleness" => staleness,
        "status" => if target.fetch("disposition") == "active"
                      findings.empty? ? "passed" : "blocked"
                    else
                      "reported"
                    end,
        "findings" => findings
      }
    end

    def evaluate_currency(target, observation)
      expected_packages = target.fetch("packages").filter_map do |package|
        expected = expected_version(package["ecosystem"], package["name"])
        package.merge("expected" => expected) if expected
      end
      expected_keys = expected_packages.map { |package| [package["ecosystem"], package["name"]] }
      observed = Array(observation["package_versions"]).select do |package|
        expected_keys.include?([package["ecosystem"], package["name"]])
      end
      findings = expected_packages.filter_map do |package|
        key = [package["ecosystem"], package["name"]]
        actual_versions = observed.filter_map do |actual|
          actual["version"] if key == [actual["ecosystem"], actual["name"]]
        end
        all_acceptable = actual_versions.any? && actual_versions.all? do |actual|
          acceptable_version?(package["ecosystem"], package["name"], actual, package["expected"])
        end
        package["name"] unless all_acceptable
      end

      {
        "status" => findings.empty? ? "passed" : "blocked",
        "expected" => expected_packages,
        "observed" => observed,
        "findings" => findings
      }
    end

    def expected_version(ecosystem, name)
      if name == "react-on-rails-rsc"
        @rsc_version
      elsif PRODUCT_PACKAGES.fetch(ecosystem, []).include?(name)
        normalized_release(ecosystem)
      end
    end

    def acceptable_version?(_ecosystem, name, actual, expected)
      return actual == expected if name == "react-on-rails-rsc"

      actual_version = Gem::Version.new(actual)
      expected_version = Gem::Version.new(expected)
      return false if actual_version.prerelease? || expected_version.prerelease?

      actual_segments = actual_version.segments
      expected_segments = expected_version.segments
      same_major = actual_segments.fetch(0, 0) == expected_segments.fetch(0, 0)
      minor_lag = expected_segments.fetch(1, 0) - actual_segments.fetch(1, 0)
      same_major && minor_lag.between?(0, @max_minor_lag)
    rescue ArgumentError
      false
    end

    def normalized_release(ecosystem)
      ProductVersion.normalize(@release, ecosystem)
    end

    def parse_version(value, label)
      raise ManifestError, "#{label} #{value.inspect} is not a valid version" unless Gem::Version.correct?(value)

      Gem::Version.new(value)
    end

    def stale_pin_message(release, latest_stable_release)
      "Checked release #{release} is older than the newest stable react_on_rails #{latest_stable_release} " \
        "on RubyGems. Update standing_health.stable_release in internal/contributor-info/demo-fleet.yml " \
        "and review standing_health.rsc_version with it."
    end

    def normalize_evidence_status(value)
      value = {} unless value.is_a?(Hash)
      status = value["status"]
      status = "unknown" unless %w[passed blocked unknown not_applicable].include?(status)
      {
        "status" => status,
        "evidence" => nullable_string_value(value["evidence"])
      }
    end

    def normalize_smoke_status(value)
      normalized = normalize_evidence_status(value)
      normalized["shared_contract"] = value.is_a?(Hash) && value["shared_contract"] == true
      normalized
    end

    def normalize_dependabot_status(value)
      normalized = normalize_evidence_status(value)
      normalized["policy"] = value.is_a?(Hash) && value["policy"] == "v1" ? "v1" : "unknown"
      normalized
    end

    def evaluate_staleness(default_commit_at)
      commit_time = Time.iso8601(default_commit_at.to_s)
      age_days = ((Time.iso8601(@generated_at) - commit_time) / 86_400).floor
      if age_days.negative?
        return {
          "status" => "unknown",
          "age_days" => age_days,
          "max_age_days" => @max_default_age_days,
          "evidence" => "#{default_commit_at}; generated_at=#{@generated_at}; future default commit timestamp"
        }
      end

      {
        "status" => age_days <= @max_default_age_days ? "passed" : "blocked",
        "age_days" => age_days,
        "max_age_days" => @max_default_age_days,
        "evidence" => default_commit_at
      }
    rescue ArgumentError
      {
        "status" => "unknown",
        "age_days" => nil,
        "max_age_days" => @max_default_age_days,
        "evidence" => nullable_string_value(default_commit_at)
      }
    end

    def render_summary(evidence)
      rows = evidence.fetch("targets").map do |target|
        findings = target.fetch("findings")
        archived = target["repository_archived"].nil? ? "unknown" : target["repository_archived"]
        "| `#{escape(target.fetch('id'))}` | #{target.fetch('disposition')} | #{archived} | #{target.fetch('status')} | " \
          "#{findings.empty? ? 'none' : findings.join(', ')} |"
      end
      <<~MARKDOWN
        # Public demo fleet standing health

        Pack: `#{escape(evidence.dig('pack', 'pack_id'))}`
        Release: `#{escape(evidence.dig('pack', 'release'))}`
        RSC: `#{escape(evidence.dig('pack', 'rsc_version'))}`
        Aggregate: **#{escape(evidence.dig('aggregate', 'status').upcase)}**
        #{render_pin_summary(evidence.fetch('pin'))}

        | Target | Disposition | GitHub archived | Status | Findings |
        | --- | --- | --- | --- | --- |
        #{rows.join("\n")}
      MARKDOWN
    end

    def render_pin_summary(pin)
      status = pin.fetch("status")
      return "Pin check: not checked (offline evidence has no RubyGems release list)" if status == "not_checked"

      latest = "newest stable react_on_rails on RubyGems is `#{escape(pin.fetch('latest_stable_release'))}`"
      return "Pin check: **CURRENT** (#{latest})" if status == "current"

      "Pin check: **STALE** (#{latest}). #{escape(pin.fetch('message'))}"
    end

    def target_schema
      object_schema(
        %w[
          id name tier disposition default_branch default_commit default_commit_at repository_archived observed_at currency
          default_ci smoke review_app dependabot staleness status findings
        ],
        {
          "id" => nonempty_string,
          "name" => nonempty_string,
          "tier" => { "enum" => %w[hard_gate soft_track] },
          "disposition" => { "enum" => %w[active report_only archived] },
          "default_branch" => nullable_string,
          "default_commit" => nullable_string,
          "default_commit_at" => nullable_string,
          "repository_archived" => { "type" => %w[boolean null] },
          "observed_at" => nullable_string,
          "currency" => currency_schema,
          "default_ci" => evidence_status_schema,
          "smoke" => smoke_status_schema,
          "review_app" => evidence_status_schema,
          "dependabot" => dependabot_status_schema,
          "staleness" => staleness_schema,
          "status" => { "enum" => %w[passed blocked reported] },
          "findings" => string_array
        }
      )
    end

    def currency_schema
      object_schema(
        %w[status expected observed findings],
        {
          "status" => { "enum" => %w[passed blocked] },
          "expected" => {
            "type" => "array",
            "items" => object_schema(
              %w[ecosystem name expected],
              {
                "ecosystem" => { "enum" => %w[gem npm] },
                "name" => nonempty_string,
                "expected" => nonempty_string
              }
            )
          },
          "observed" => { "type" => "array", "items" => package_version_schema },
          "findings" => string_array
        }
      )
    end

    def registry_artifact_schema
      object_schema(
        %w[ecosystem name version source],
        {
          "ecosystem" => { "enum" => %w[gem npm] },
          "name" => nonempty_string,
          "version" => nonempty_string,
          "source" => nonempty_string
        }
      )
    end

    def package_version_schema
      object_schema(
        %w[ecosystem name version source],
        {
          "ecosystem" => { "enum" => %w[gem npm] },
          "name" => nonempty_string,
          "version" => nonempty_string,
          "source" => nonempty_string
        }
      )
    end

    def evidence_status_schema
      object_schema(
        %w[status evidence],
        {
          "status" => { "enum" => %w[passed blocked unknown not_applicable] },
          "evidence" => nullable_string
        }
      )
    end

    def smoke_status_schema
      object_schema(
        %w[status evidence shared_contract],
        evidence_status_schema.fetch("properties").merge("shared_contract" => { "type" => "boolean" })
      )
    end

    def dependabot_status_schema
      object_schema(
        %w[status evidence policy],
        evidence_status_schema.fetch("properties").merge("policy" => { "enum" => %w[v1 unknown] })
      )
    end

    def staleness_schema
      object_schema(
        %w[status age_days max_age_days evidence],
        {
          "status" => { "enum" => %w[passed blocked unknown] },
          "age_days" => { "type" => %w[integer null] },
          "max_age_days" => { "type" => "integer" },
          "evidence" => nullable_string
        }
      )
    end

    def object_schema(required, properties)
      {
        "type" => "object",
        "additionalProperties" => false,
        "required" => required,
        "properties" => properties
      }
    end

    def nonempty_string
      { "type" => "string", "minLength" => 1 }
    end

    def commit_string
      { "type" => "string", "pattern" => "^[0-9a-f]{40}$" }
    end

    def nullable_string
      { "type" => %w[string null] }
    end

    def string_array
      { "type" => "array", "items" => nonempty_string }
    end

    def nullable_string_value(value)
      present?(value) ? value : nil
    end

    def boolean_or_nil(value)
      value if [true, false].include?(value)
    end

    def present?(value)
      !value.nil? && (!value.respond_to?(:empty?) || !value.empty?)
    end

    def require_nonempty(value, label)
      raise ManifestError, "#{label} must be nonempty" unless present?(value)

      value
    end

    def require_commit(value, label)
      raise ManifestError, "#{label} must be a 40-character commit" unless value.to_s.match?(/\A[0-9a-f]{40}\z/)

      value
    end

    def require_timestamp(value, label)
      Time.iso8601(value)
      value
    rescue ArgumentError
      raise ManifestError, "#{label} must be an ISO-8601 timestamp"
    end

    def slug(value)
      value.downcase.gsub(/[^a-z0-9]+/, "-").gsub(/\A-|-\z/, "")
    end

    def escape(value)
      value.to_s.gsub("\\") { "\\\\" }
           .gsub(/[\r\n]+/, " ")
           .gsub("`") { "\\`" }
           .gsub("|", "\\|")
           .gsub("<!--", "&lt;!--")
           .gsub("-->", "--&gt;")
    end
  end
end
