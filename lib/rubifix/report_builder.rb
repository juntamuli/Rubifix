# frozen_string_literal: true

require "fileutils"
require "pathname"

module Rubifix
  # Writes MIGRATION_REPORT.md and migration.patch to an output directory outside the target repo.
  class ReportBuilder
    class Error < StandardError; end

    ReportResult = Data.define(:output_dir, :report_path, :patch_path)

    def self.default_output_dir
      File.expand_path(File.join("rubifix-output", Time.now.utc.strftime("%Y%m%d%H%M%S%L")))
    end

    def validate_output_dir!(output_dir, repo_path)
      expanded_out = File.expand_path(output_dir)
      expanded_repo = File.expand_path(repo_path)

      real_out = resolve_existing_realpath(expanded_out)
      real_repo = resolve_existing_realpath(expanded_repo)

      return unless real_out == real_repo || real_out.start_with?("#{real_repo}/")

      raise Error, "Output directory #{output_dir} must not be inside target repository #{repo_path}"
    end

    def write(
      output_dir:,
      repo_path:,
      status:,
      rules:,
      scanned_files:,
      skipped_files:,
      findings:,
      applied_edits:,
      review_findings:,
      diff:,
      branch:,
      baseline_result:,
      test_result:,
      warnings: [],
      unsupported: [],
      review_reasons: {},
      attempts: []
    )
      target_dir = File.expand_path(output_dir || self.class.default_output_dir)
      validate_output_dir!(target_dir, repo_path)
      FileUtils.mkdir_p(target_dir)

      report_path = File.join(target_dir, "MIGRATION_REPORT.md")
      markdown = build_markdown(
        repo_path: repo_path,
        status: status,
        rules: rules,
        scanned_files: scanned_files,
        skipped_files: skipped_files,
        findings: findings,
        applied_edits: applied_edits,
        review_findings: review_findings,
        branch: branch,
        baseline_result: baseline_result,
        test_result: test_result,
        warnings: warnings,
        unsupported: unsupported,
        review_reasons: review_reasons,
        attempts: attempts
      )
      File.write(report_path, markdown)

      patch_path = nil
      unless %w[BASELINE\ FAILED FAILED].include?(status)
        patch_path = File.join(target_dir, "migration.patch")
        File.write(patch_path, diff.to_s)
      end

      ReportResult.new(output_dir: target_dir, report_path: report_path, patch_path: patch_path)
    end

    private

    def resolve_existing_realpath(path)
      current = path
      tail = []

      until File.exist?(current)
        parent = File.dirname(current)
        break if parent == current

        tail.unshift(File.basename(current))
        current = parent
      end

      base = File.exist?(current) ? File.realpath(current) : current
      tail.empty? ? base : File.join(base, *tail)
    end

    def build_markdown(
      repo_path:,
      status:,
      rules:,
      scanned_files:,
      skipped_files:,
      findings:,
      applied_edits:,
      review_findings:,
      branch:,
      baseline_result:,
      test_result:,
      warnings: [],
      unsupported: [],
      review_reasons: {},
      attempts: []
    )
      sections = []
      sections << "# Rubifix Migration Report"
      sections << status_section(status, baseline_result, test_result)
      sections << files_section(repo_path, scanned_files, skipped_files)
      sections << deprecated_apis_section(repo_path, rules, findings, warnings, unsupported)
      sections << patches_applied_section(repo_path, branch, applied_edits)
      sections << confidence_section(repo_path, applied_edits)
      sections << snippets_section(repo_path, applied_edits)
      sections << manual_review_section(repo_path, rules, review_findings, review_reasons)
      sections << attempts_section(attempts)
      sections << test_results_section(baseline_result, test_result)
      sections << "## Disclaimer\n\nPassing tests do not prove correctness. Please review `migration.patch` and all manual-review items before merging."
      sections.join("\n\n") + "\n"
    end

    def status_section(status, baseline_result, test_result)
      lines = ["## Status", "", "**#{status}**"]
      if baseline_result&.timed_out? || test_result&.timed_out?
        lines << ""
        lines << "Test execution timed out before completion."
      end
      lines.join("\n")
    end

    def files_section(repo_path, scanned_files, skipped_files)
      lines = ["## Files Scanned", ""]
      if scanned_files.empty?
        lines << "- None"
      else
        scanned_files.each { |file| lines << "- `#{relative_path(repo_path, file)}`" }
      end

      lines << ""
      lines << "### Skipped Files"
      lines << ""
      if skipped_files.empty?
        lines << "- None"
      else
        skipped_files.each do |skipped|
          lines << "- `#{relative_path(repo_path, skipped.file)}`: #{skipped.reason}"
        end
      end
      lines.join("\n")
    end

    def deprecated_apis_section(repo_path, rules, findings, warnings = [], unsupported = [])
      lines = ["## Deprecated APIs Found", ""]
      lines << "Rules checked:"
      if rules.empty?
        lines << "- None"
      else
        rules.each do |rule|
          target = rule.new_method ? "#{rule.old_receiver}.#{rule.new_method}" : "removed (#{rule.replacement_note})"
          lines << "- `#{rule.old_receiver}.#{rule.old_method}` -> `#{target}` (#{rule.type})"
        end
      end

      if unsupported.any?
        lines << ""
        lines << "Unsupported changes (manual):"
        unsupported.each do |item|
          lines << "- `#{item.old_receiver}.#{item.old_method}` (#{item.type} — #{item.label}): #{item.replacement_note}"
        end
      end

      if warnings.any?
        lines << ""
        lines << "Changelog parser warnings:"
        warnings.each { |warning| lines << "- #{warning}" }
      end

      lines << ""
      lines << "Findings (#{findings.size}):"
      if findings.empty?
        lines << "- None"
      else
        findings.each do |finding|
          rel = relative_path(repo_path, finding.file)
          lines << "- `#{rel}:#{finding.line}` `#{finding.source_range.source}` (confidence: `#{finding.confidence}`, status: `#{finding.status}`)"
        end
      end
      lines.join("\n")
    end

    def patches_applied_section(repo_path, branch, applied_edits)
      lines = ["## Patches Applied", ""]
      lines << "- Branch: `#{branch || 'none'}`"
      files = applied_edits.map { |edit| relative_path(repo_path, edit.file) }.uniq
      lines << "- Files modified (#{files.size}): #{files.empty? ? 'none' : files.map { |f| "`#{f}`" }.join(', ')}"
      lines << "- Total edits: #{applied_edits.size}"
      lines.join("\n")
    end

    def confidence_section(repo_path, applied_edits)
      lines = ["## Confidence Per Change", ""]
      if applied_edits.empty?
        lines << "- No changes applied."
      else
        applied_edits.each do |edit|
          rel = relative_path(repo_path, edit.file)
          conf = edit.confidence || edit.finding&.confidence || :unknown
          line = edit.finding&.line || "?"
          lines << "- `#{rel}:#{line}` `#{edit.old_text}` -> `#{edit.new_text}` (`#{conf}`)"
        end
      end
      lines.join("\n")
    end

    def snippets_section(repo_path, applied_edits)
      lines = ["## Before / After Snippets", ""]
      if applied_edits.empty?
        lines << "- No applied changes."
        return lines.join("\n")
      end

      file_lines_cache = {}
      applied_edits.each do |edit|
        rel = relative_path(repo_path, edit.file)
        line_num = edit.finding&.line
        before_line = extract_before_line(file_lines_cache, edit)
        after_line = build_after_line(before_line, edit)

        lines << "### `#{rel}:#{line_num || '?'}`"
        lines << ""
        lines << "Before:"
        lines << "```ruby"
        lines << before_line
        lines << "```"
        lines << "After:"
        lines << "```ruby"
        lines << after_line
        lines << "```"
        lines << ""
      end
      lines.join("\n").rstrip
    end

    def manual_review_section(repo_path, rules, review_findings, review_reasons = {})
      lines = ["## Manual Review Needed", ""]
      if review_findings.empty?
        lines << "- None"
      else
        target_receivers = rules.map(&:old_receiver).compact.uniq.join(", ")
        review_findings.each do |finding|
          rel = relative_path(repo_path, finding.file)
          reason = review_reasons[finding] || review_reason(finding, target_receivers)
          lines << "- `#{rel}:#{finding.line}` `#{finding.source_range.source}` — #{reason}"
        end
      end
      lines.join("\n")
    end

    def attempts_section(attempts)
      lines = ["## Attempts", ""]
      if attempts.empty?
        lines << "- None"
        return lines.join("\n")
      end

      attempts.each do |attempt|
        result_label = attempt.status.to_s.upcase
        lines << "- **Attempt #{attempt.number}** (`#{result_label}`): #{attempt.what_changed}"
        if attempt.error && !attempt.error.empty?
          lines << "  - Output: #{attempt.error}"
        elsif attempt.test_result && !attempt.test_result.passed? && !attempt.test_result.raw_output.to_s.empty?
          snippet = attempt.test_result.raw_output.lines.last(5).join.strip
          lines << "  - Output: #{snippet}" unless snippet.empty?
        end
      end
      lines.join("\n")
    end

    def test_results_section(baseline_result, test_result)
      lines = ["## Test Results", ""]
      lines << "### Baseline"
      lines << format_test_result(baseline_result)
      lines << ""
      lines << "### Post-Patch"
      lines << format_test_result(test_result)
      lines.join("\n")
    end

    def format_test_result(result)
      return "- Not run" unless result

      s = result.summary
      outcome = result.passed? ? "PASSED" : "FAILED"
      timeout_note = result.timed_out? ? " (timed out)" : ""
      details = [
        "- Outcome: **#{outcome}**#{timeout_note}",
        "- Summary: #{s.examples} examples, #{s.failures} failures, #{s.pending} pending, #{s.errors_outside_examples} outside-example errors",
        "- Duration: #{format('%.3f', result.duration)}s"
      ]
      if result.failures.any?
        details << "- Failures:"
        result.failures.each do |failure|
          details << "  - `#{failure[:id]}` #{failure[:description]}: #{failure[:message]}"
        end
      end
      details.join("\n")
    end

    def extract_before_line(cache, edit)
      if edit.file && File.exist?(edit.file) && edit.finding&.line
        cache[edit.file] ||= File.binread(edit.file).force_encoding(Encoding::UTF_8).lines
        raw_line = cache[edit.file][edit.finding.line - 1]
        return raw_line.sub(/\r?\n\z/, "") if raw_line
      end

      edit.finding&.source_range&.source || edit.old_text
    end

    def build_after_line(before_line, edit)
      target_range = edit.kind == :removed ? edit.finding&.source_range : edit.finding&.selector_range
      if target_range && before_line.length >= target_range.column + edit.old_text.length &&
         before_line[target_range.column, edit.old_text.length] == edit.old_text
        after = before_line.dup
        after[target_range.column, edit.old_text.length] = edit.new_text
        return after
      end

      before_line.sub(edit.old_text, edit.new_text)
    end

    def review_reason(finding, target_receivers)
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

    def relative_path(repo_path, file_path)
      Pathname.new(File.expand_path(file_path))
        .relative_path_from(Pathname.new(File.expand_path(repo_path)))
        .to_s
    rescue ArgumentError
      file_path.to_s
    end
  end
end
