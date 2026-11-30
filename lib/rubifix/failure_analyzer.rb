# frozen_string_literal: true

require "pathname"
require "set"

module Rubifix
  # Analyzes post-patch test failures against baseline results and requests
  # strictly validated LLM revisions for implicated edits (max 3 attempts total:
  # Attempt 1 = initial patch, Attempts 2..3 = up to 2 LLM revisions).
  class FailureAnalyzer
    MAX_ATTEMPTS = 3
    CONTEXT_RADIUS_LINES = 3

    Analysis = Data.define(:status, :pre_existing_failures, :new_failures, :implicated_edits)
    RevisionResult = Data.define(:edits, :rejected, :duplicate?, :changed_descriptions)

    def initialize(llm_client:, patch_generator: PatchGenerator.new(llm_client: llm_client))
      @llm_client = llm_client
      @patch_generator = patch_generator
    end

    def classify_failures(repo_path:, baseline_result:, test_result:, edits:)
      baseline_failures = baseline_result&.failures || []
      post_failures = test_result&.failures || []

      pre_existing, new_failures = partition_baseline_failures(baseline_failures, post_failures)

      if new_failures.empty?
        return Analysis.new(
          status: pre_existing.any? ? :pre_existing_only : :unrelated,
          pre_existing_failures: pre_existing,
          new_failures: [],
          implicated_edits: []
        )
      end

      implicated = find_implicated_edits(repo_path, edits, new_failures, test_result.raw_output)
      revisable = implicated.select { |edit| edit.kind == :removed }

      status = if implicated.empty?
                 :unrelated
               elsif revisable.empty?
                 :non_revisable
               else
                 :related
               end

      Analysis.new(
        status: status,
        pre_existing_failures: pre_existing,
        new_failures: new_failures,
        implicated_edits: revisable
      )
    end

    def revise_edits(edits:, implicated_edits:, rules_by_finding:, test_result:, previous_patch_signatures:, validation_feedback: nil)
      revised_edits = []
      changed_descriptions = []

      edits.each do |edit|
        unless implicated_edits.include?(edit)
          revised_edits << edit
          next
        end

        unless edit.kind == :removed
          reason = "Deterministic :#{edit.kind || :rename} edit is not eligible for LLM revision"
          return RevisionResult.new(
            edits: [],
            rejected: [PatchGenerator::RejectedFinding.new(finding: edit.finding, reason: reason)],
            duplicate?: false,
            changed_descriptions: [reason]
          )
        end

        rule = rules_by_finding[edit.finding]
        prompt = build_revision_prompt(edit, rule, test_result, validation_feedback)
        raw_reply = @llm_client.complete(prompt)
        candidate, error = @patch_generator.validate_candidate_replacement(rule, edit.finding, raw_reply)

        if error
          return RevisionResult.new(
            edits: [],
            rejected: [PatchGenerator::RejectedFinding.new(finding: edit.finding, reason: error)],
            duplicate?: false,
            changed_descriptions: ["Revision failed validation: #{error}"]
          )
        end

        revised_edits << candidate
        changed_descriptions << "#{File.basename(edit.file)}:#{edit.finding&.line}: #{edit.new_text} -> #{candidate.new_text}"
      end

      sig = patch_signature(revised_edits)
      if previous_patch_signatures.include?(sig)
        return RevisionResult.new(
          edits: revised_edits,
          rejected: [],
          duplicate?: true,
          changed_descriptions: ["LLM returned identical replacement to a previous attempt"]
        )
      end

      RevisionResult.new(
        edits: revised_edits,
        rejected: [],
        duplicate?: false,
        changed_descriptions: changed_descriptions
      )
    rescue StandardError => e
      RevisionResult.new(
        edits: [],
        rejected: implicated_edits.map { |ed| PatchGenerator::RejectedFinding.new(finding: ed.finding, reason: e.message) },
        duplicate?: false,
        changed_descriptions: ["Revision error: #{e.message}"]
      )
    end

    def patch_signature(edits)
      edits.map { |e| [e.file, e.byte_range.begin, e.byte_range.end, e.new_text] }
    end

    private

    def partition_baseline_failures(baseline_failures, post_failures)
      baseline_ids = baseline_failures.filter_map { |f| f[:id] }.to_set
      baseline_pairs = baseline_failures.map { |f| [f[:description], f[:message]] }.to_set

      pre_existing = []
      new_failures = []

      post_failures.each do |failure|
        matches_baseline = (failure[:id] && baseline_ids.include?(failure[:id])) ||
                           baseline_pairs.include?([failure[:description], failure[:message]])
        if matches_baseline
          pre_existing << failure
        else
          new_failures << failure
        end
      end

      [pre_existing, new_failures]
    end

    def find_implicated_edits(repo_path, edits, new_failures, raw_output)
      implicated = []

      edits.each do |edit|
        matched = new_failures.any? do |failure|
          edit_implicated_by_failure?(repo_path, edit, failure, raw_output)
        end
        implicated << edit if matched
      end

      implicated
    end

    def edit_implicated_by_failure?(repo_path, edit, failure, raw_output)
      rel_path = relative_path(repo_path, edit.file)
      line = edit.finding&.line
      backtrace = Array(failure[:backtrace])
      search_text = [failure[:message], failure[:description], *backtrace].compact.join("\n")

      # If failure carries an explicit backtrace, require matching edited file/line or edited expression
      if backtrace.any?
        return true if line && backtrace.any? { |frame| frame.include?("#{rel_path}:#{line}") }
        return true if backtrace.any? { |frame| frame.include?(rel_path) } &&
                       mentions_edited_call?(search_text, edit)

        return mentions_edited_call?(failure[:message].to_s, edit)
      end

      # Fallback when stubbed failure has no backtrace
      fallback_text = [search_text, raw_output].compact.join("\n")
      return true if line && fallback_text.include?("#{rel_path}:#{line}")
      return true if fallback_text.include?(rel_path)

      mentions_edited_call?(search_text, edit)
    end

    def mentions_edited_call?(text, edit)
      return false if text.empty?

      receiver = edit.finding&.receiver&.source
      terms = [edit.new_text, edit.old_text].compact.reject(&:empty?)
      return true if terms.any? { |term| text.include?(term) }

      if receiver && !receiver.empty? && text.include?(receiver)
        method_token = edit.new_text.split("(").first.split(".").last
        return method_token && text.include?(method_token)
      end

      false
    end

    def build_revision_prompt(edit, rule, test_result, validation_feedback)
      raw_source = File.exist?(edit.file) ? File.binread(edit.file).force_encoding(Encoding::UTF_8) : ""
      context = extract_context(raw_source, edit.finding&.line)
      failure_details = format_failures(test_result)

      <<~PROMPT
        A previous migration replacement caused a failing test.
        Provide a revised replacement for ONLY the single deprecated Ruby call expression below.
        Return ONLY a JSON object of the form {"replacement": "<single Ruby expression>"}.

        Rule note: #{rule&.replacement_note}
        Original deprecated call: #{edit.old_text}
        Previous replacement that failed: #{edit.new_text}
        #{"Previous validation error: #{validation_feedback}" if validation_feedback}

        Failing test output:
        #{failure_details}

        Surrounding context:
        ```ruby
        #{context}
        ```
      PROMPT
    end

    def extract_context(raw_source, line_num)
      return "" if raw_source.empty? || line_num.nil?

      lines = raw_source.lines
      start_idx = [line_num - 1 - CONTEXT_RADIUS_LINES, 0].max
      end_idx = [line_num - 1 + CONTEXT_RADIUS_LINES, lines.size - 1].min
      lines[start_idx..end_idx].join.rstrip
    end

    def format_failures(test_result)
      lines = test_result.failures.map do |f|
        "- #{f[:description]}: #{f[:message]}"
      end
      lines << test_result.raw_output.to_s.lines.last(15).join if lines.empty?
      lines.join("\n")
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
