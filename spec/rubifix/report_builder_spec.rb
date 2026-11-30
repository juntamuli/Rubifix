# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "spec_helper"

RSpec.describe Rubifix::ReportBuilder do
  subject(:builder) { described_class.new }

  it "writes MIGRATION_REPORT.md with all required sections and migration.patch outside the repo" do
    Dir.mktmpdir("rubifix-report-test-") do |tmpdir|
      repo_dir = File.join(tmpdir, "repo")
      out_dir = File.join(tmpdir, "out")
      FileUtils.mkdir_p(repo_dir)
      app_file = File.join(repo_dir, "lib/app.rb")
      FileUtils.mkdir_p(File.dirname(app_file))
      source = <<~RUBY
        class App
          def run
            HTTP.fetch(url)
          end
        end
      RUBY
      File.write(app_file, source)

      rule = Rubifix::MigrationRule.new(
        type: :rename,
        old_receiver: "HTTP",
        old_method: "fetch",
        new_method: "request"
      )
      buffer = Parser::Source::Buffer.new(app_file, source: source)
      ast = Rubifix.build_parser.parse(buffer)
      send_node = ast.children[2].children[2]
      finding = Rubifix::RepoScanner::Finding.new(
        file: app_file,
        line: 3,
        column: 4,
        source_range: send_node.loc.expression,
        selector_range: send_node.loc.selector,
        receiver: Rubifix::RepoScanner::Receiver.new(source: "HTTP", kind: :constant),
        confidence: :high,
        status: :applicable
      )
      edit = Rubifix::PatchGenerator.new.generate(rule, [finding]).first
      skipped = [Rubifix::RepoScanner::SkippedFile.new(file: File.join(repo_dir, "lib/broken.rb"), reason: "unexpected token")]
      review_finding = Rubifix::RepoScanner::Finding.new(
        file: app_file,
        line: 9,
        column: 4,
        source_range: send_node.loc.expression,
        selector_range: send_node.loc.selector,
        receiver: Rubifix::RepoScanner::Receiver.new(source: "hash", kind: :local_variable),
        confidence: :low,
        status: :needs_review
      )
      summary = Rubifix::TestRunner::Summary.new(examples: 4, failures: 0, pending: 0, errors_outside_examples: 0)
      test_result = Rubifix::TestRunner::TestResult.new(
        passed?: true, no_tests?: false, summary: summary, failures: [],
        exit_status: 0, termsig: nil, duration: 0.1, stdout: "", stderr: "", raw_output: "4 examples, 0 failures", timed_out?: false
      )
      diff = "--- a/lib/app.rb\n+++ b/lib/app.rb\n@@ -3 +3 @@\n-    HTTP.fetch(url)\n+    HTTP.request(url)\n"

      written = builder.write(
        output_dir: out_dir,
        repo_path: repo_dir,
        status: "SUCCESS",
        rules: [rule],
        scanned_files: [app_file],
        skipped_files: skipped,
        findings: [finding, review_finding],
        applied_edits: [edit],
        review_findings: [review_finding],
        diff: diff,
        branch: "rubifix/migration-1",
        baseline_result: test_result,
        test_result: test_result
      )

      expect(File.exist?(written.report_path)).to be(true)
      expect(File.exist?(written.patch_path)).to be(true)
      expect(File.read(written.patch_path)).to eq(diff)

      report = File.read(written.report_path)
      [
        "## Status",
        "## Files Scanned",
        "### Skipped Files",
        "## Deprecated APIs Found",
        "## Patches Applied",
        "## Confidence Per Change",
        "## Before / After Snippets",
        "## Manual Review Needed",
        "## Attempts",
        "## Test Results"
      ].each do |header|
        expect(report).to include(header)
      end

      expect(report).to include("lib/broken.rb")
      expect(report).to include("unexpected token")
      expect(report).to include("HTTP.fetch(url)")
      expect(report).to include("HTTP.request(url)")
      expect(report.downcase).to include("passing tests do not prove correctness")
    end
  end

  it "refuses an output_dir located inside the target repository" do
    Dir.mktmpdir("rubifix-report-inside-") do |tmpdir|
      repo_dir = File.join(tmpdir, "repo")
      FileUtils.mkdir_p(repo_dir)

      expect do
        builder.write(
          output_dir: File.join(repo_dir, "rubifix-output"),
          repo_path: repo_dir,
          status: "DRY RUN",
          rules: [],
          scanned_files: [],
          skipped_files: [],
          findings: [],
          applied_edits: [],
          review_findings: [],
          diff: "",
          branch: nil,
          baseline_result: nil,
          test_result: nil
        )
      end.to raise_error(Rubifix::ReportBuilder::Error, /inside/i)
    end
  end
end
