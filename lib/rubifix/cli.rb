# frozen_string_literal: true

require "thor"

module Rubifix
  # Command-line interface for Rubifix.
  class CLI < Thor
    SUCCESS_STATUSES = ["SUCCESS", "NO CHANGES NEEDED", "DRY RUN"].freeze

    def self.exit_on_failure?
      true
    end

    desc "migrate", "Migrate deprecated API calls in a repository based on a changelog"
    option :repo, type: :string, required: true, desc: "Path to the target git repository"
    option :changelog, type: :string, required: true, desc: "Path to the changelog file"
    option :provider, type: :string, default: "ollama", desc: "LLM provider name (ollama, lmstudio)"
    option :model, type: :string, default: "qwen2.5-coder:7b", desc: "LLM model name"
    option :base_url, type: :string, default: nil, desc: "Override provider base URL"
    option :dry_run, type: :boolean, default: false, desc: "Scan and write report without patching or running tests"
    option :allow_dirty, type: :boolean, default: false, desc: "Allow scanning a dirty working tree"
    option :yes, type: :boolean, default: false, desc: "Skip interactive rule confirmation prompt"
    option :output_dir, type: :string, default: nil, desc: "Directory for MIGRATION_REPORT.md and migration.patch"
    def migrate
      result = Pipeline.run(
        repo: options[:repo],
        changelog: options[:changelog],
        provider: options[:provider],
        model: options[:model],
        base_url: options[:base_url],
        dry_run: options[:dry_run],
        allow_dirty: options[:allow_dirty],
        yes: options[:yes],
        confirm: method(:confirm_rules),
        output_dir: options[:output_dir],
        on_event: method(:print_event)
      )

      puts "Status: #{result.status}"
      puts "Report: #{result.report_path}"
      puts "Patch: #{result.patch_path}" if result.patch_path
      puts "Branch: #{result.branch}" if result.branch

      exit(1) unless SUCCESS_STATUSES.include?(result.status)
    rescue LLMClient::Error, ChangelogParser::Error, RepoScanner::Error,
           PatchApplier::Error, ReportBuilder::Error, Pipeline::Error => e
      warn "Error: #{e.message}"
      exit(1)
    end

    default_task :migrate

    no_commands do
      def confirm_rules(_parse_result)
        unless $stdin.tty?
          warn "Non-interactive stdin without --yes; aborting before scan."
          return false
        end

        print "Proceed with scanning and migration? [y/N]: "
        $stdout.flush
        answer = $stdin.gets
        answer.to_s.strip.match?(/\Ay(?:es)?\z/i)
      end

      def print_event(event)
        case event.type
        when :changelog_started
          puts "Parsing changelog #{event.data[:changelog]} via #{event.data[:provider]} (#{event.data[:model]})..."
        when :changelog_parsed
          print_extracted_rules(event.data)
        when :scan_started
          puts "Scanning #{event.data[:repo]}..."
        when :scan_finished
          puts "Scanned #{event.data[:scanned_files].size} files (#{event.data[:findings].size} findings)"
        when :baseline_started
          puts "Running baseline tests..."
        when :baseline_finished
          res = event.data[:result]
          puts "Baseline #{res.passed? ? 'passed' : 'failed'} (#{res.summary.examples} examples, #{res.summary.failures} failures)"
        when :patch_applied
          puts "Applied #{event.data[:edits].size} edits on branch #{event.data[:branch]}"
        when :tests_started
          puts "Running post-patch tests..."
        when :tests_finished
          res = event.data[:result]
          puts "Post-patch tests #{res.passed? ? 'passed' : 'failed'} (#{res.summary.examples} examples, #{res.summary.failures} failures)"
        when :warning
          warn "Warning: #{event.data[:message]}"
        end
      end

      def print_extracted_rules(data)
        rules = data[:rules]
        warnings = data[:warnings]
        unsupported = data[:unsupported]

        puts "Extracted #{rules.size} rule(s):"
        rules.each do |rule|
          target = rule.new_method ? "#{rule.old_receiver}.#{rule.new_method}" : "removed (#{rule.replacement_note})"
          puts "  - [#{rule.type}] #{rule.old_receiver}.#{rule.old_method} -> #{target}"
        end

        unsupported.each do |item|
          puts "  - [#{item.label}] #{item.old_receiver}.#{item.old_method} (#{item.type}): #{item.replacement_note}"
        end

        warnings.each do |warning|
          warn "Warning: #{warning}"
        end
      end
    end
  end
end
