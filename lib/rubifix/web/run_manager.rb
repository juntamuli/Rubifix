# frozen_string_literal: true

require "fileutils"
require "securerandom"
require "tmpdir"

module Rubifix
  module Web
    # Coordinates single-run locking, background Pipeline execution, and session run history.
    class RunManager
      CONFIRMATION_TIMEOUT_SECONDS = 600

      def initialize(
        repo_resolver: RepoResolver.new,
        health_checker: HealthChecker.new,
        llm_client_factory: nil,
        skip_health_check: false,
        pipeline_runner: nil,
        confirmation_timeout: CONFIRMATION_TIMEOUT_SECONDS
      )
        @repo_resolver = repo_resolver
        @health_checker = health_checker
        @llm_client_factory = llm_client_factory
        @skip_health_check = skip_health_check
        @pipeline_runner = pipeline_runner || ->(**kwargs) { Pipeline.run(**kwargs) }
        @confirmation_timeout = confirmation_timeout

        @mutex = Mutex.new
        @runs = {}
        @active_run_id = nil
      end

      def list_runs
        @mutex.synchronize do
          @runs.values.reverse.map(&:summary_hash)
        end
      end

      def find_run!(id)
        run = @mutex.synchronize { @runs[id] }
        return run if run

        raise ApiError.new("run_not_found", "Run '#{id}' was not found", http_status: 404)
      end

      def start_run(params)
        opts = validate_run_params!(params)

        reserve_active_slot!
        resolved_repo = nil
        output_dir = nil
        changelog_dir = nil

        begin
          resolved_repo = @repo_resolver.resolve(opts[:repo], allow_dirty: opts[:allow_dirty])
          unless @skip_health_check
            @health_checker.ensure_ready!(
              provider: opts[:provider],
              model: opts[:model],
              base_url: opts[:base_url]
            )
          end

          output_dir = Dir.mktmpdir("rubifix-web-run-")
          changelog_dir = Dir.mktmpdir("rubifix-web-changelog-")
          changelog_path = File.join(changelog_dir, "CHANGELOG.md")
          File.write(changelog_path, opts[:changelog_text])

          run_id = SecureRandom.hex(8)
          record = nil
          @mutex.synchronize do
            record = RunRecord.new(
              id: run_id,
              repo: resolved_repo.display_name,
              resolved_repo_path: resolved_repo.path,
              provider: opts[:provider],
              model: opts[:model],
              dry_run: opts[:dry_run],
              output_dir: output_dir,
              confirmation_timeout: @confirmation_timeout
            )
            @runs[run_id] = record
            @active_run_id = run_id
          end

          spawn_pipeline_thread(record, resolved_repo, changelog_path, changelog_dir, output_dir, opts)
          record
        rescue StandardError
          release_active_slot(record&.id)
          release_active_slot_if_pending
          cleanup_dir(resolved_repo&.cloned_root)
          cleanup_dir(changelog_dir)
          cleanup_dir(output_dir)
          raise
        end
      end

      def confirm_rules!(id, approved_rule_ids)
        run = find_run!(id)
        run.confirm_rules!(approved_rule_ids)
        run
      end

      def cancel_run!(id)
        run = find_run!(id)
        run.request_cancel!
        run.wait_until_finished(timeout: 15)
        run
      end

      private

      def validate_run_params!(params)
        raise ApiError.new("bad_request", "Request body must be a JSON object", http_status: 400) unless params.is_a?(Hash)

        unless params["trust_repo_code"] == true
          raise ApiError.new(
            "bad_request",
            "trust_repo_code must be true (running tests executes this repository's code)",
            http_status: 400
          )
        end

        repo = params["repo"]
        changelog_text = params["changelog_text"]
        unless changelog_text.is_a?(String) && !changelog_text.strip.empty?
          raise ApiError.new("bad_request", "changelog_text must be a non-empty string", http_status: 400)
        end

        provider = (params["provider"] || "ollama").to_s.strip.downcase
        unless LLMClient::SUPPORTED_PROVIDERS.include?(provider)
          raise ApiError.new(
            "bad_request",
            "Unsupported provider #{provider.inspect}. Supported: #{LLMClient::SUPPORTED_PROVIDERS.join(', ')}",
            http_status: 400
          )
        end

        model = (params["model"] || LLMClient::DEFAULT_MODEL).to_s.strip
        if model.empty?
          raise ApiError.new("bad_request", "model must be a non-empty string", http_status: 400)
        end

        base_url = params["base_url"]
        if base_url && !base_url.to_s.strip.empty?
          validate_http_url!(base_url.to_s.strip)
        else
          base_url = nil
        end

        dry_run = validate_boolean!(params.fetch("dry_run", false), "dry_run")
        allow_dirty = validate_boolean!(params.fetch("allow_dirty", false), "allow_dirty")

        {
          repo: repo,
          changelog_text: changelog_text,
          provider: provider,
          model: model,
          base_url: base_url,
          dry_run: dry_run,
          allow_dirty: allow_dirty
        }
      end

      def validate_boolean!(value, field)
        return value if value == true || value == false

        raise ApiError.new("bad_request", "#{field} must be a boolean", http_status: 400)
      end

      def validate_http_url!(url)
        uri = URI.parse(url)
        return if uri.is_a?(URI::HTTP) && uri.host && !uri.host.empty?

        raise ApiError.new("bad_request", "base_url must be a valid http(s) URL", http_status: 400)
      rescue URI::InvalidURIError
        raise ApiError.new("bad_request", "base_url must be a valid http(s) URL", http_status: 400)
      end

      def reserve_active_slot!
        @mutex.synchronize do
          if @active_run_id
            raise ApiError.new(
              "run_in_progress",
              "Another migration run (#{@active_run_id}) is already in progress",
              http_status: 409
            )
          end

          @active_run_id = :reserving
        end
      end

      def release_active_slot_if_pending
        @mutex.synchronize do
          @active_run_id = nil if @active_run_id == :reserving
        end
      end

      def release_active_slot(run_id)
        @mutex.synchronize do
          @active_run_id = nil if @active_run_id == run_id
        end
      end

      def spawn_pipeline_thread(record, resolved_repo, changelog_path, changelog_dir, output_dir, opts)
        Thread.new do
          cancel_check = -> { record.cancel_requested? }
          pipeline_kwargs = {
            repo: resolved_repo.path,
            changelog: changelog_path,
            provider: opts[:provider],
            model: opts[:model],
            base_url: opts[:base_url],
            dry_run: opts[:dry_run],
            allow_dirty: opts[:allow_dirty],
            yes: false,
            output_dir: output_dir,
            test_runner: TestRunner.new(cancel_check: cancel_check),
            cancel_check: cancel_check,
            confirm: ->(parse_result) { record.await_confirmation(parse_result) },
            on_event: ->(event) { record.handle_pipeline_event(event) }
          }

          if @llm_client_factory
            pipeline_kwargs[:llm_client] = @llm_client_factory.call(
              provider: opts[:provider],
              model: opts[:model],
              base_url: opts[:base_url]
            )
          end

          result = @pipeline_runner.call(**pipeline_kwargs)
          release_active_slot(record.id)
          if record.cancel_requested?
            record.finish_cancelled!
          else
            record.finish_from_result(result)
          end
        rescue Pipeline::CancelledError, Pipeline::AbortedError => e
          release_active_slot(record.id)
          if record.cancel_requested?
            record.finish_cancelled!
          else
            record.fail_with("run_failed", e.message)
          end
        rescue StandardError => e
          release_active_slot(record.id)
          code, http_error = map_pipeline_exception(e)
          record.fail_with(code, http_error)
        ensure
          release_active_slot(record.id)
          cleanup_dir(resolved_repo.cloned_root)
          cleanup_dir(changelog_dir)
        end
      end

      def map_pipeline_exception(error)
        case error
        when LLMClient::ConnectionError
          ["provider_unreachable", error.message]
        when LLMClient::ModelNotFoundError
          ["model_not_found", error.message]
        when RepoScanner::Error
          if error.message.include?("is dirty")
            ["dirty_tree", error.message]
          else
            ["not_git", error.message]
          end
        else
          ["run_failed", error.message]
        end
      end

      def cleanup_dir(dir)
        FileUtils.rm_rf(dir) if dir && Dir.exist?(dir)
      end
    end
  end
end
