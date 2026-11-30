# frozen_string_literal: true

require "set"

module Rubifix
  # Orchestrates changelog parsing, confirmation, scanning, baseline testing,
  # isolated patching with up-to-3-attempt failure analysis retries, and reporting.
  class Pipeline
    class Error < StandardError; end
    class AbortedError < Error; end
    class CancelledError < Error; end

    Event = Data.define(:type, :data)
    Attempt = Data.define(:number, :what_changed, :status, :applied, :test_result, :error)
    Result = Struct.new(
      :status,
      :output_dir,
      :report_path,
      :patch_path,
      :branch,
      :diff,
      :scanned_files,
      :skipped_files,
      :findings,
      :applied_edits,
      :review_findings,
      :baseline_result,
      :test_result,
      :attempts,
      keyword_init: true
    ) do
      def initialize(**kwargs)
        super(attempts: [], **kwargs)
      end
    end

    def self.run(**kwargs)
      new(**kwargs).run
    end

    def initialize(
      repo:,
      changelog:,
      provider: "ollama",
      model: LLMClient::DEFAULT_MODEL,
      base_url: nil,
      dry_run: false,
      allow_dirty: false,
      yes: false,
      confirm: nil,
      output_dir: nil,
      runner_options: {},
      on_event: nil,
      cancel_check: nil,
      rules: nil,
      llm_client: nil,
      changelog_parser: nil,
      test_runner: TestRunner.new,
      patch_generator: nil,
      failure_analyzer: nil,
      report_builder: ReportBuilder.new
    )
      @repo = repo
      @changelog = changelog
      @provider = provider
      @model = model
      @base_url = base_url
      @dry_run = dry_run
      @allow_dirty = allow_dirty
      @yes = yes
      @confirm = confirm
      @output_dir = output_dir || ReportBuilder.default_output_dir
      @runner_options = runner_options
      @on_event = on_event
      @cancel_check = cancel_check
      @explicit_rules = rules
      @llm_client = llm_client
      @changelog_parser = changelog_parser
      @test_runner = test_runner
      @patch_generator = patch_generator
      @failure_analyzer = failure_analyzer
      @report_builder = report_builder
    end

    def run
      @report_builder.validate_output_dir!(@output_dir, File.expand_path(@repo)) if Dir.exist?(File.expand_path(@repo))
      scanner = RepoScanner.new(@repo, allow_dirty: @allow_dirty)
      scanner.validate_clean_working_tree!

      check_cancelled!
      parse_result = extract_rules
      check_cancelled!
      rules = parse_result.rules
      @patch_generator ||= PatchGenerator.new(llm_client: resolved_llm_client)

      if rules.empty?
        if parse_result.unsupported.any?
          return finish_with_report(
            status: "NEEDS REVIEW",
            parse_result: parse_result,
            scan_data: empty_scan_data
          )
        end

        if parse_result.warnings.empty? && non_empty_changelog?
          warning = "Non-empty changelog yielded zero rules and zero unsupported changes; verify changelog manually."
          parse_result = ChangelogParser::ParseResult.new(
            rules: parse_result.rules,
            warnings: [warning],
            unsupported: parse_result.unsupported
          )
          emit(:warning, message: warning)
        end

        return finish_with_report(
          status: "NO CHANGES NEEDED",
          parse_result: parse_result,
          scan_data: empty_scan_data
        )
      end

      if !@yes && @confirm
        emit(
          :confirmation_required,
          rules: rules,
          warnings: parse_result.warnings,
          unsupported: parse_result.unsupported
        )
        decision = @confirm.call(parse_result)
        check_cancelled!
        raise AbortedError, "Migration aborted before scanning." unless decision

        if decision.is_a?(Array)
          rules = decision
          parse_result = ChangelogParser::ParseResult.new(
            rules: rules,
            warnings: parse_result.warnings,
            unsupported: parse_result.unsupported
          )
          emit(:rules_confirmed, rules: rules)

          if rules.empty?
            return finish_with_report(
              status: parse_result.unsupported.any? ? "NEEDS REVIEW" : "NO CHANGES NEEDED",
              parse_result: parse_result,
              scan_data: empty_scan_data
            )
          end
        else
          emit(:rules_confirmed, rules: rules)
        end
      end

      check_cancelled!
      scan_data = run_scan(scanner, rules)
      if @dry_run
        return finish_with_report(status: "DRY RUN", parse_result: parse_result, scan_data: scan_data)
      end

      check_cancelled!
      applier = PatchApplier.new(@repo, patch_generator: @patch_generator)
      baseline_result = run_baseline(applier)
      check_cancelled!

      unless baseline_result.passed?
        return finish_with_report(
          status: "BASELINE FAILED",
          parse_result: parse_result,
          scan_data: scan_data,
          baseline_result: baseline_result
        )
      end

      if scan_data[:findings].empty?
        return finish_with_report(
          status: "NO CHANGES NEEDED",
          parse_result: parse_result,
          scan_data: scan_data,
          baseline_result: baseline_result
        )
      end

      check_cancelled!
      edits, rejected, rules_by_finding = generate_edits(scan_data[:findings_by_rule])
      check_cancelled!
      merged_review_data = merge_rejected_into_review(scan_data, rejected)

      if edits.empty?
        return finish_with_report(
          status: "NEEDS REVIEW",
          parse_result: parse_result,
          scan_data: merged_review_data,
          baseline_result: baseline_result
        )
      end

      apply_and_test(applier, edits, rules_by_finding, parse_result, merged_review_data, baseline_result)
    end

    private

    def resolved_llm_client
      @llm_client ||= LLMClient.new(provider: @provider, model: @model, base_url: @base_url)
    end

    def resolved_failure_analyzer
      @failure_analyzer ||= FailureAnalyzer.new(
        llm_client: resolved_llm_client,
        patch_generator: @patch_generator
      )
    end

    def extract_rules
      if @explicit_rules
        emit(:changelog_started, changelog: @changelog, provider: @provider, model: @model)
        result = ChangelogParser::ParseResult.new(rules: @explicit_rules, warnings: [], unsupported: [])
        emit(:changelog_parsed, rules: result.rules, warnings: result.warnings, unsupported: result.unsupported)
        return result
      end

      emit(:changelog_started, changelog: @changelog, provider: @provider, model: @model)
      parser = @changelog_parser || ChangelogParser.new(llm_client: resolved_llm_client)
      result = parser.parse(@changelog)
      emit(:changelog_parsed, rules: result.rules, warnings: result.warnings, unsupported: result.unsupported)
      result
    end

    def non_empty_changelog?
      @changelog && File.file?(@changelog) && !File.read(@changelog).strip.empty?
    end

    def empty_scan_data
      {
        scanned_files: [],
        skipped_files: [],
        findings_by_rule: [],
        findings: [],
        applicable_findings: [],
        review_findings: []
      }
    end

    def run_scan(scanner, rules)
      emit(:scan_started, repo: @repo, rules: rules)

      findings_by_rule = rules.map { |rule| [rule, scanner.scan(rule)] }
      findings = findings_by_rule.flat_map { |_rule, rule_findings| rule_findings }
      applicable_findings = findings.select { |f| %i[high medium].include?(f.confidence) }
      review_findings = findings.select { |f| f.status == :needs_review }

      scan_data = {
        scanned_files: scanner.scanned_files,
        skipped_files: scanner.skipped_files,
        findings_by_rule: findings_by_rule,
        findings: findings,
        applicable_findings: applicable_findings,
        review_findings: review_findings
      }

      emit(
        :scan_finished,
        scanned_files: scanner.scanned_files,
        skipped_files: scanner.skipped_files,
        findings: findings,
        applicable_findings: applicable_findings,
        review_findings: review_findings
      )

      scan_data
    end

    def run_baseline(applier)
      emit(:baseline_started, repo: @repo)
      baseline_result = applier.run_baseline(test_runner: @test_runner, **@runner_options)
      emit(:baseline_finished, result: baseline_result)
      baseline_result
    end

    def generate_edits(findings_by_rule)
      all_edits = []
      all_rejected = []
      rules_by_finding = {}

      findings_by_rule.each do |rule, rule_findings|
        rule_findings.each { |finding| rules_by_finding[finding] = rule }
        gen_result = @patch_generator.generate_with_review(rule, rule_findings)
        all_edits.concat(gen_result.edits)
        all_rejected.concat(gen_result.rejected)
      end

      [all_edits, all_rejected, rules_by_finding]
    end

    def merge_rejected_into_review(scan_data, rejected)
      return scan_data if rejected.empty?

      existing = scan_data[:review_findings]
      extra_findings = rejected.map(&:finding).reject { |f| existing.include?(f) }
      reasons = rejected.each_with_object({}) { |r, map| map[r.finding] = r.reason }

      scan_data.merge(
        review_findings: existing + extra_findings,
        review_reasons: reasons
      )
    end

    def apply_and_test(applier, edits, rules_by_finding, parse_result, scan_data, baseline_result)
      attempts = []
      current_edits = edits
      final_status = "FAILED"
      final_diff = ""
      final_test_result = nil
      final_branch = nil

      applier.with_retry_session do |session|
        final_branch = session.branch
        analyzer = resolved_failure_analyzer
        seen_signatures = Set[analyzer.patch_signature(current_edits)]
        what_changed = "Initial patch (#{current_edits.size} edit#{'s' if current_edits.size != 1})"
        last_failed_result = nil
        last_failed_edits = current_edits
        last_implicated_edits = current_edits
        last_validation_feedback = nil

        (1..FailureAnalyzer::MAX_ATTEMPTS).each do |attempt_num|
          check_cancelled!
          if attempt_num > 1
            emit(:revision_requested, attempt: attempt_num, implicated_edits: last_implicated_edits)
            revision = analyzer.revise_edits(
              edits: last_failed_edits,
              implicated_edits: last_implicated_edits,
              rules_by_finding: rules_by_finding,
              test_result: last_failed_result,
              previous_patch_signatures: seen_signatures,
              validation_feedback: last_validation_feedback
            )
            check_cancelled!

            if revision.duplicate?
              reason = revision.changed_descriptions.join("; ")
              attempts << record_attempt(attempt_num, reason, :duplicate, false, nil, reason)
              final_status = "FAILED"
              break
            end

            if revision.rejected.any?
              reason = revision.rejected.map(&:reason).join("; ")
              last_validation_feedback = reason
              attempts << record_attempt(attempt_num, revision.changed_descriptions.join("; "), :validation_failed, false, nil, reason)
              if attempt_num >= FailureAnalyzer::MAX_ATTEMPTS
                final_status = "FAILED"
                break
              end
              next
            end

            current_edits = revision.edits
            seen_signatures << analyzer.patch_signature(current_edits)
            what_changed = revision.changed_descriptions.join("; ")
            last_validation_feedback = nil
          end

          emit(:attempt_started, attempt: attempt_num, edits: current_edits)
          applied_files, final_diff = session.apply_edits(current_edits)
          emit(
            :patch_applied,
            branch: session.branch,
            applied_files: current_edits.map(&:file).uniq,
            diff: final_diff,
            edits: current_edits
          )
          emit(:tests_started, worktree_path: session.worktree_path, branch: session.branch)
          final_test_result = @test_runner.run(session.worktree_path, **@runner_options)
          check_cancelled!
          emit(:tests_finished, result: final_test_result)

          if final_test_result.timed_out?
            attempts << record_attempt(attempt_num, what_changed, :timed_out, true, final_test_result, "Test run timed out")
            final_status = "FAILED"
            break
          end

          if attempt_passed?(baseline_result, final_test_result)
            check_cancelled!
            session.commit!(applied_files)
            attempts << record_attempt(attempt_num, what_changed, :passed, true, final_test_result, nil)
            final_status = "SUCCESS"
            break
          end

          attempts << record_attempt(attempt_num, what_changed, :failed, true, final_test_result, failure_summary_text(final_test_result))
          last_failed_result = final_test_result
          last_failed_edits = current_edits

          if attempt_num >= FailureAnalyzer::MAX_ATTEMPTS ||
             final_test_result.no_tests? ||
             final_test_result.summary.examples < baseline_result.summary.examples
            final_status = "FAILED"
            break
          end

          analysis = analyzer.classify_failures(
            repo_path: @repo,
            baseline_result: baseline_result,
            test_result: final_test_result,
            edits: current_edits
          )

          case analysis.status
          when :pre_existing_only
            attempts[-1] = append_attempt_note(attempts.last, "pre-existing baseline failures only; retries skipped")
            final_status = "FAILED"
            break
          when :non_revisable
            attempts[-1] = append_attempt_note(attempts.last, "failure is not revisable (deterministic rename edits only); retries skipped")
            final_status = "FAILED"
            break
          when :unrelated
            attempts[-1] = append_attempt_note(attempts.last, "failure unrelated to edited lines; marked needs review")
            final_status = "NEEDS REVIEW"
            break
          else
            last_implicated_edits = analysis.implicated_edits
          end
        end
      end

      finish_with_report(
        status: final_status,
        parse_result: parse_result,
        scan_data: scan_data,
        applied_edits: final_status == "SUCCESS" ? current_edits : [],
        branch: final_status == "SUCCESS" ? final_branch : nil,
        diff: final_status == "SUCCESS" ? final_diff : "",
        baseline_result: baseline_result,
        test_result: final_test_result,
        attempts: attempts
      )
    end

    def append_attempt_note(attempt, note)
      combined_error = [attempt.error, note].compact.reject(&:empty?).join(" — ")
      Attempt.new(
        number: attempt.number,
        what_changed: attempt.what_changed,
        status: attempt.status,
        applied: attempt.applied,
        test_result: attempt.test_result,
        error: combined_error
      )
    end

    def record_attempt(number, what_changed, status, applied, test_result, error)
      emit(:attempt_started, attempt: number, edits: []) unless applied
      emit(:attempt_finished, attempt: number, status: status, result: test_result, error: error)
      Attempt.new(
        number: number,
        what_changed: what_changed,
        status: status,
        applied: applied,
        test_result: test_result,
        error: error
      )
    end

    def failure_summary_text(result)
      return "Test suite failed" unless result

      if result.failures.any?
        result.failures.map { |f| "#{f[:description]}: #{f[:message]}" }.join(" | ")
      else
        result.raw_output.to_s.lines.last(5).join.strip
      end
    end

    def attempt_passed?(baseline_result, test_result)
      return false unless test_result&.passed?
      return false if test_result.summary.examples <= 0
      return false if test_result.summary.examples < baseline_result.summary.examples

      true
    end

    def finish_with_report(
      status:,
      parse_result:,
      scan_data:,
      applied_edits: [],
      branch: nil,
      diff: "",
      baseline_result: nil,
      test_result: nil,
      attempts: []
    )
      written = @report_builder.write(
        output_dir: @output_dir,
        repo_path: @repo,
        status: status,
        rules: parse_result.rules,
        scanned_files: scan_data[:scanned_files],
        skipped_files: scan_data[:skipped_files],
        findings: scan_data[:findings],
        applied_edits: applied_edits,
        review_findings: scan_data[:review_findings],
        diff: diff,
        branch: branch,
        baseline_result: baseline_result,
        test_result: test_result,
        warnings: parse_result.warnings,
        unsupported: parse_result.unsupported,
        review_reasons: scan_data.fetch(:review_reasons, {}),
        attempts: attempts
      )

      emit(
        :report_written,
        output_dir: written.output_dir,
        report_path: written.report_path,
        patch_path: written.patch_path,
        status: status
      )
      emit(
        :run_finished,
        status: status,
        output_dir: written.output_dir,
        branch: branch,
        report_path: written.report_path,
        patch_path: written.patch_path
      )

      Result.new(
        status: status,
        output_dir: written.output_dir,
        report_path: written.report_path,
        patch_path: written.patch_path,
        branch: branch,
        diff: diff,
        scanned_files: scan_data[:scanned_files],
        skipped_files: scan_data[:skipped_files],
        findings: scan_data[:findings],
        applied_edits: applied_edits,
        review_findings: scan_data[:review_findings],
        baseline_result: baseline_result,
        test_result: test_result,
        attempts: attempts
      )
    end

    def check_cancelled!
      raise CancelledError, "Migration run was cancelled." if @cancel_check&.call
    end

    def emit(type, **data)
      @on_event&.call(Event.new(type: type, data: data))
    end
  end
end
