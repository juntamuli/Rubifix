# frozen_string_literal: true

require "pathname"
require "set"
require "time"

module Rubifix
  module Web
    # Thread-safe state and SSE event stream coordinator for a single migration run.
    class RunRecord
      TERMINAL_STATUSES = Set[
        "SUCCESS",
        "FAILED",
        "BASELINE FAILED",
        "NEEDS REVIEW",
        "NO CHANGES NEEDED",
        "DRY RUN",
        "CANCELLED"
      ].freeze

      attr_reader :id, :repo, :provider, :model, :dry_run, :started_at

      def initialize(
        id:,
        repo:,
        resolved_repo_path:,
        provider:,
        model:,
        dry_run:,
        output_dir:,
        confirmation_timeout: 600
      )
        @id = id
        @repo = repo
        @resolved_repo_path = resolved_repo_path
        @provider = provider
        @model = model
        @dry_run = dry_run
        @output_dir = output_dir
        @confirmation_timeout = confirmation_timeout
        @started_at = Time.now.utc.iso8601
        @finished_at = nil
        @status = "RUNNING"
        @phase = "starting"
        @error = nil

        @raw_rules = []
        @rule_entries = []
        @unsupported = []
        @warnings = []
        @findings_summary = empty_findings_summary
        @attempts = []
        @result_paths = default_result_paths

        @mutex = Mutex.new
        @cv = ConditionVariable.new
        @finished_cv = ConditionVariable.new
        @confirm_decision_ready = false
        @approved_rules = nil
        @cancel_requested = false
        @cancel_reason = nil

        @event_seq = 0
        @event_history = []
        @subscribers = []
        @closed = false
      end

      def terminal?
        @mutex.synchronize { TERMINAL_STATUSES.include?(@status) }
      end

      def summary_hash
        @mutex.synchronize do
          {
            id: @id,
            repo: @repo,
            status: @status,
            started_at: @started_at
          }
        end
      end

      def detail_hash
        @mutex.synchronize do
          {
            id: @id,
            repo: @repo,
            provider: @provider,
            model: @model,
            dry_run: @dry_run,
            started_at: @started_at,
            finished_at: @finished_at,
            status: @status,
            phase: @phase,
            error: @error,
            rules: @rule_entries.map(&:dup),
            unsupported: @unsupported.map(&:dup),
            warnings: @warnings.dup,
            findings_summary: deep_dup(@findings_summary),
            attempts: @attempts.map(&:dup),
            result_paths: @result_paths.dup
          }
        end
      end

      def report_path
        @mutex.synchronize { @result_paths[:report_path] }
      end

      def patch_path
        @mutex.synchronize { @result_paths[:patch_path] }
      end

      def handle_pipeline_event(event)
        @mutex.synchronize do
          apply_event_state(event)
          # Defer broadcasting :run_finished until finish_from_result populates final summaries.
          return if event.type == :run_finished

          broadcast_locked(event.type.to_s, serialize_event_data(event))
        end
      end

      def await_confirmation(_parse_result)
        @mutex.synchronize do
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + @confirmation_timeout
          until @confirm_decision_ready || @cancel_requested
            remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
            if remaining <= 0
              @cancel_requested = true
              @cancel_reason = "Rule confirmation timed out after #{@confirmation_timeout}s"
              break
            end

            @cv.wait(@mutex, remaining)
          end

          return false if @cancel_requested

          @approved_rules
        end
      end

      def confirm_rules!(approved_rule_ids)
        unless approved_rule_ids.is_a?(Array) && approved_rule_ids.all? { |id| id.is_a?(String) }
          raise ApiError.new("bad_request", "approved_rule_ids must be an array of rule ID strings", http_status: 400)
        end

        @mutex.synchronize do
          if @cancel_requested || TERMINAL_STATUSES.include?(@status)
            raise ApiError.new("bad_request", "Run #{@id} is no longer active (status: #{@status})", http_status: 409)
          end

          unless @status == "AWAITING CONFIRMATION"
            raise ApiError.new(
              "bad_request",
              "Run #{@id} is not awaiting confirmation (current status: #{@status})",
              http_status: 400
            )
          end

          by_id = @rule_entries.each_with_index.to_h { |entry, idx| [entry[:id], idx] }
          unknown = approved_rule_ids.reject { |rid| by_id.key?(rid) }
          unless unknown.empty?
            raise ApiError.new("bad_request", "Unknown rule id(s): #{unknown.join(', ')}", http_status: 400)
          end

          approved_set = approved_rule_ids.to_set
          @rule_entries.each { |entry| entry[:approved] = approved_set.include?(entry[:id]) }
          @approved_rules = @rule_entries.each_with_index.filter_map do |entry, idx|
            @raw_rules[idx] if entry[:approved]
          end

          @status = "RUNNING"
          @phase = "scan"
          @confirm_decision_ready = true
          @cv.broadcast
        end
      end

      def request_cancel!(reason: "Cancelled by user")
        @mutex.synchronize do
          if TERMINAL_STATUSES.include?(@status)
            raise ApiError.new(
              "bad_request",
              "Run #{@id} has already finished (status: #{@status})",
              http_status: 409
            )
          end

          @cancel_requested = true
          @cancel_reason ||= reason
          @cv.broadcast
        end
      end

      def cancel_requested?
        @mutex.synchronize { @cancel_requested }
      end

      def wait_until_finished(timeout: 15)
        @mutex.synchronize do
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
          until TERMINAL_STATUSES.include?(@status)
            remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
            break if remaining <= 0

            @finished_cv.wait(@mutex, remaining)
          end
          TERMINAL_STATUSES.include?(@status)
        end
      end

      def finish_from_result(result)
        @mutex.synchronize do
          @status = result.status
          @phase = "done"
          @finished_at = Time.now.utc.iso8601
          @findings_summary = build_findings_summary(result)
          @attempts = result.attempts.map { |attempt| serialize_attempt(attempt) }
          @result_paths = {
            output_dir: result.output_dir,
            report_path: result.report_path,
            patch_path: result.patch_path,
            report_available: !!(result.report_path && File.file?(result.report_path)),
            patch_available: !!(result.patch_path && File.file?(result.patch_path)),
            branch: result.branch
          }

          broadcast_locked(
            "run_finished",
            {
              status: @status,
              output_dir: result.output_dir,
              report_path: result.report_path,
              patch_path: result.patch_path,
              branch: result.branch
            }
          )
          close_streams_locked
          @finished_cv.broadcast
        end
      end

      def finish_cancelled!
        @mutex.synchronize do
          return if TERMINAL_STATUSES.include?(@status)

          @status = "CANCELLED"
          @phase = "done"
          @finished_at = Time.now.utc.iso8601
          if @cancel_reason && !@warnings.include?(@cancel_reason)
            @warnings << @cancel_reason
          end
          @result_paths = @result_paths.merge(patch_path: nil, patch_available: false, branch: nil)

          broadcast_locked(
            "run_finished",
            {
              status: "CANCELLED",
              reason: @cancel_reason
            }
          )
          close_streams_locked
          @finished_cv.broadcast
        end
      end

      def fail_with(code, message)
        @mutex.synchronize do
          @status = "FAILED"
          @phase = "error"
          @finished_at = Time.now.utc.iso8601
          @error = { code: code, message: message }
          broadcast_locked("run_failed", { status: "FAILED", error: @error })
          close_streams_locked
          @finished_cv.broadcast
        end
      end

      def subscribe(last_event_id: nil)
        @mutex.synchronize do
          min_id = last_event_id ? last_event_id.to_i : 0
          snapshot = @event_history.select { |ev| ev[:id] > min_id }.map(&:dup)
          if @closed
            [snapshot, nil]
          else
            queue = Queue.new
            @subscribers << queue
            [snapshot, queue]
          end
        end
      end

      def unsubscribe(queue)
        return unless queue

        @mutex.synchronize { @subscribers.delete(queue) }
      end

      private

      def empty_findings_summary
        {
          scanned_files: 0,
          skipped_files: 0,
          total_findings: 0,
          applicable: 0,
          needs_review: 0,
          applied_edits: [],
          review_items: []
        }
      end

      def default_result_paths
        {
          output_dir: @output_dir,
          report_path: nil,
          patch_path: nil,
          report_available: false,
          patch_available: false,
          branch: nil
        }
      end

      def apply_event_state(event)
        case event.type
        when :changelog_started
          @phase = "parse"
        when :changelog_parsed
          @raw_rules = Array(event.data[:rules]).dup
          @rule_entries = @raw_rules.each_with_index.map { |rule, idx| serialize_rule(rule, idx) }
          @unsupported = Array(event.data[:unsupported]).map { |item| serialize_unsupported(item) }
          @warnings = Array(event.data[:warnings]).map(&:to_s)
        when :warning
          msg = event.data[:message].to_s
          @warnings << msg unless @warnings.include?(msg)
        when :confirmation_required
          @status = "AWAITING CONFIRMATION"
          @phase = "confirm_rules"
        when :rules_confirmed
          @status = "RUNNING"
          @phase = "scan"
        when :scan_started
          @phase = "scan"
        when :scan_finished
          @findings_summary = @findings_summary.merge(
            scanned_files: Array(event.data[:scanned_files]).size,
            skipped_files: Array(event.data[:skipped_files]).size,
            total_findings: Array(event.data[:findings]).size,
            applicable: Array(event.data[:applicable_findings]).size,
            needs_review: Array(event.data[:review_findings]).size
          )
        when :baseline_started
          @phase = "baseline"
        when :baseline_finished
          # Keep phase until next transition
        when :attempt_started, :revision_requested, :patch_applied
          @phase = "apply"
        when :tests_started, :tests_finished
          @phase = "test"
        when :attempt_finished
          @attempts << {
            number: event.data[:attempt],
            what_changed: nil,
            status: event.data[:status].to_s,
            applied: nil,
            error: event.data[:error],
            examples: event.data[:result]&.summary&.examples,
            failures: event.data[:result]&.summary&.failures
          }
        when :report_written
          @phase = "report"
          @result_paths = @result_paths.merge(
            output_dir: event.data[:output_dir],
            report_path: event.data[:report_path],
            patch_path: event.data[:patch_path],
            report_available: !!(event.data[:report_path] && File.file?(event.data[:report_path])),
            patch_available: !!(event.data[:patch_path] && File.file?(event.data[:patch_path]))
          )
        end
      end

      def broadcast_locked(event_type, data)
        return if @closed

        @event_seq += 1
        payload = {
          id: @event_seq,
          type: event_type,
          status: @status,
          phase: @phase,
          timestamp: Time.now.utc.iso8601,
          data: data
        }
        @event_history << payload
        @subscribers.each { |q| q.push(payload) }
      end

      def close_streams_locked
        return if @closed

        @closed = true
        @subscribers.each { |q| q.push(:__close__) }
      end

      def serialize_rule(rule, idx)
        {
          id: "rule-#{idx}",
          type: rule.type.to_s,
          old_receiver: rule.old_receiver,
          old_method: rule.old_method,
          new_method: rule.new_method,
          replacement_note: rule.replacement_note,
          approved: true
        }
      end

      def serialize_unsupported(item)
        {
          type: item.type.to_s,
          old_receiver: item.old_receiver,
          old_method: item.old_method,
          new_method: item.new_method,
          replacement_note: item.replacement_note,
          label: item.label
        }
      end

      def serialize_attempt(attempt)
        {
          number: attempt.number,
          what_changed: attempt.what_changed,
          status: attempt.status.to_s,
          applied: attempt.applied,
          error: attempt.error,
          examples: attempt.test_result&.summary&.examples,
          failures: attempt.test_result&.summary&.failures
        }
      end

      def serialize_event_data(event)
        d = event.data
        case event.type
        when :changelog_started
          { provider: d[:provider], model: d[:model] }
        when :changelog_parsed
          {
            rules: @rule_entries.map(&:dup),
            warnings: @warnings.dup,
            unsupported: @unsupported.map(&:dup)
          }
        when :confirmation_required
          {
            rules: @rule_entries.map(&:dup),
            warnings: @warnings.dup,
            unsupported: @unsupported.map(&:dup)
          }
        when :rules_confirmed
          { approved_count: Array(d[:rules]).size }
        when :warning
          { message: d[:message].to_s }
        when :scan_started
          { rule_count: Array(d[:rules]).size }
        when :scan_finished
          {
            scanned_files: Array(d[:scanned_files]).size,
            skipped_files: Array(d[:skipped_files]).size,
            total_findings: Array(d[:findings]).size,
            applicable: Array(d[:applicable_findings]).size,
            needs_review: Array(d[:review_findings]).size
          }
        when :baseline_started
          {}
        when :baseline_finished
          serialize_test_summary(d[:result])
        when :revision_requested
          { attempt: d[:attempt], implicated_count: Array(d[:implicated_edits]).size }
        when :attempt_started
          { attempt: d[:attempt], edit_count: Array(d[:edits]).size }
        when :patch_applied
          {
            branch: d[:branch],
            applied_files: Array(d[:applied_files]).map { |path| relative_path(path) },
            edit_count: Array(d[:edits]).size
          }
        when :tests_started
          { branch: d[:branch] }
        when :tests_finished
          serialize_test_summary(d[:result])
        when :attempt_finished
          {
            attempt: d[:attempt],
            status: d[:status].to_s,
            error: d[:error],
            **serialize_test_summary(d[:result])
          }
        when :report_written
          {
            status: d[:status],
            report_available: !!(d[:report_path] && File.file?(d[:report_path])),
            patch_available: !!(d[:patch_path] && File.file?(d[:patch_path]))
          }
        else
          {}
        end
      end

      def serialize_test_summary(result)
        return {} unless result

        {
          passed: result.passed?,
          timed_out: result.timed_out?,
          examples: result.summary.examples,
          failures: result.summary.failures,
          pending: result.summary.pending,
          duration: result.duration
        }
      end

      def build_findings_summary(result)
        findings = Array(result.findings)
        applied_edits = Array(result.applied_edits)
        review_findings = Array(result.review_findings)
        target_receivers = @raw_rules.map(&:old_receiver).compact.uniq.join(", ")

        {
          scanned_files: Array(result.scanned_files).size,
          skipped_files: Array(result.skipped_files).size,
          total_findings: findings.size,
          applicable: findings.count { |f| %i[high medium].include?(f.confidence) },
          needs_review: review_findings.size,
          applied_edits: applied_edits.map { |edit| serialize_edit(edit) },
          review_items: review_findings.map { |finding| serialize_review_item(finding, target_receivers) }
        }
      end

      def serialize_edit(edit)
        {
          file: relative_path(edit.file),
          line: edit.finding&.line,
          old_text: edit.old_text,
          new_text: edit.new_text,
          confidence: (edit.confidence || edit.finding&.confidence || :unknown).to_s,
          kind: edit.kind.to_s
        }
      end

      def serialize_review_item(finding, target_receivers)
        {
          file: relative_path(finding.file),
          line: finding.line,
          source: finding.source_range&.source.to_s,
          confidence: finding.confidence.to_s,
          reason: review_reason(finding, target_receivers)
        }
      end

      def review_reason(finding, target_receivers)
        if finding.status != :needs_review
          return "Patch replacement rejected or failed validation; manual review required"
        end

        receiver = finding.receiver
        case receiver.kind
        when :local_variable
          "Local variable `#{receiver.source}` could not be proven to reference #{target_receivers} (confidence: `#{finding.confidence}`)"
        when :constant
          "Constant `#{receiver.source}` does not match #{target_receivers}"
        when :none
          "Implicit `self` receiver; target receiver unknown"
        else
          "Non-constant receiver `#{receiver.source}` (#{receiver.kind})"
        end
      end

      def relative_path(file_path)
        return file_path.to_s unless @resolved_repo_path && file_path

        Pathname.new(File.expand_path(file_path))
                .relative_path_from(Pathname.new(@resolved_repo_path))
                .to_s
      rescue ArgumentError
        file_path.to_s
      end

      def deep_dup(obj)
        case obj
        when Hash
          obj.transform_values { |v| deep_dup(v) }
        when Array
          obj.map { |v| deep_dup(v) }
        else
          obj
        end
      end
    end
  end
end
