# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "spec_helper"

RSpec.describe Rubifix::FailureAnalyzer do
  let(:rule) do
    Rubifix::MigrationRule.new(
      type: :removed,
      old_receiver: "HTTP",
      old_method: "get_json",
      new_method: nil,
      replacement_note: "Use HTTP.request(url, format: :json) or HTTP.request(url, format: :text)."
    )
  end

  def make_edit(file:, line:, old_text:, new_text:)
    finding = Rubifix::RepoScanner::Finding.new(
      file: file,
      line: line,
      column: 4,
      source_range: nil,
      selector_range: nil,
      receiver: Rubifix::RepoScanner::Receiver.new(source: "HTTP", kind: :constant),
      confidence: :high,
      status: :applicable
    )
    Rubifix::PatchGenerator::Edit.new(
      file: file,
      byte_range: 0...old_text.bytesize,
      old_text: old_text,
      new_text: new_text,
      finding: finding,
      kind: :removed,
      confidence: :medium
    )
  end

  def make_test_result(passed:, failures: [], raw_output: "", timed_out: false)
    summary = Rubifix::TestRunner::Summary.new(
      examples: 4,
      failures: failures.size,
      pending: 0,
      errors_outside_examples: 0
    )
    Rubifix::TestRunner::TestResult.new(
      passed?: passed,
      no_tests?: false,
      summary: summary,
      failures: failures,
      exit_status: passed ? 0 : 1,
      termsig: nil,
      duration: 0.1,
      stdout: raw_output,
      stderr: "",
      raw_output: raw_output,
      timed_out?: timed_out
    )
  end

  it "4. treats failures identical to baseline failures as pre-existing without retrying" do
    baseline_failure = {
      id: "./spec/other_spec.rb[1:1]",
      description: "Other works",
      message: "expected 1, got 2",
      backtrace: ["lib/other.rb:5:in 'work'"]
    }
    baseline = make_test_result(passed: false, failures: [baseline_failure], raw_output: "Other works")
    post_patch = make_test_result(passed: false, failures: [baseline_failure], raw_output: "Other works")
    edit = make_edit(file: "/repo/lib/app.rb", line: 8, old_text: "HTTP.get_json(url)", new_text: "HTTP.request(url, format: :text)")

    analyzer = described_class.new(llm_client: instance_double(Rubifix::LLMClient))
    analysis = analyzer.classify_failures(
      repo_path: "/repo",
      baseline_result: baseline,
      test_result: post_patch,
      edits: [edit]
    )

    expect(analysis.status).to eq(:pre_existing_only)
    expect(analysis.pre_existing_failures).to eq([baseline_failure])
    expect(analysis.new_failures).to be_empty
    expect(analysis.implicated_edits).to be_empty
  end

  it "5. separates baseline and new failures so only new implicated edits drive revisions" do
    baseline_failure = {
      id: "./spec/other_spec.rb[1:1]",
      description: "Other works",
      message: "pre-existing failure",
      backtrace: ["lib/other.rb:5:in 'work'"]
    }
    new_failure = {
      id: "./spec/app_spec.rb[1:1]",
      description: "App#fetch_json works",
      message: "expected json format",
      backtrace: ["lib/app.rb:8:in 'fetch_json'"]
    }
    baseline = make_test_result(passed: false, failures: [baseline_failure])
    post_patch = make_test_result(passed: false, failures: [baseline_failure, new_failure])

    implicated_edit = make_edit(
      file: "/repo/lib/app.rb",
      line: 8,
      old_text: "HTTP.get_json(url)",
      new_text: "HTTP.request(url, format: :text)"
    )
    untouched_edit = make_edit(
      file: "/repo/lib/other_client.rb",
      line: 20,
      old_text: "HTTP.get_json(url)",
      new_text: "HTTP.request(url, format: :json)"
    )

    analyzer = described_class.new(llm_client: instance_double(Rubifix::LLMClient))
    analysis = analyzer.classify_failures(
      repo_path: "/repo",
      baseline_result: baseline,
      test_result: post_patch,
      edits: [implicated_edit, untouched_edit]
    )

    expect(analysis.status).to eq(:related)
    expect(analysis.pre_existing_failures).to eq([baseline_failure])
    expect(analysis.new_failures).to eq([new_failure])
    expect(analysis.implicated_edits).to eq([implicated_edit])
  end

  it "10. classifies failures unrelated to any edited file or line as :unrelated" do
    unrelated_failure = {
      id: "./spec/billing_spec.rb[1:1]",
      description: "Billing#charge",
      message: "gateway timeout",
      backtrace: ["lib/billing.rb:42:in 'charge'"]
    }
    baseline = make_test_result(passed: true)
    post_patch = make_test_result(
      passed: false,
      failures: [unrelated_failure],
      raw_output: "Failures:\n  1) Billing#charge\n     gateway timeout\n     # ./lib/billing.rb:42"
    )
    edit = make_edit(
      file: "/repo/lib/app.rb",
      line: 8,
      old_text: "HTTP.get_json(url)",
      new_text: "HTTP.request(url, format: :json)"
    )

    analyzer = described_class.new(llm_client: instance_double(Rubifix::LLMClient))
    analysis = analyzer.classify_failures(
      repo_path: "/repo",
      baseline_result: baseline,
      test_result: post_patch,
      edits: [edit]
    )

    expect(analysis.status).to eq(:unrelated)
    expect(analysis.implicated_edits).to be_empty
  end

  it "never sends deterministic :rename edits to the LLM for revision" do
    rename_finding = Rubifix::RepoScanner::Finding.new(
      file: "/repo/lib/app.rb",
      line: 8,
      column: 4,
      source_range: nil,
      selector_range: nil,
      receiver: Rubifix::RepoScanner::Receiver.new(source: "HTTP", kind: :constant),
      confidence: :high,
      status: :applicable
    )
    rename_edit = Rubifix::PatchGenerator::Edit.new(
      file: "/repo/lib/app.rb",
      byte_range: 0...5,
      old_text: "fetch",
      new_text: "request",
      finding: rename_finding,
      kind: :rename,
      confidence: :high
    )
    failure = {
      id: "./spec/app_spec.rb[1:1]",
      description: "App#fetch_direct",
      message: "HTTP.request failed",
      backtrace: ["lib/app.rb:8:in 'fetch_direct'"]
    }
    baseline = make_test_result(passed: true)
    post_patch = make_test_result(passed: false, failures: [failure])

    fake_llm = instance_double(Rubifix::LLMClient)
    expect(fake_llm).not_to receive(:complete)
    analyzer = described_class.new(llm_client: fake_llm)

    analysis = analyzer.classify_failures(
      repo_path: "/repo",
      baseline_result: baseline,
      test_result: post_patch,
      edits: [rename_edit]
    )
    expect(analysis.status).to eq(:non_revisable)
    expect(analysis.implicated_edits).to be_empty

    revision = analyzer.revise_edits(
      edits: [rename_edit],
      implicated_edits: [rename_edit],
      rules_by_finding: { rename_finding => rule },
      test_result: post_patch,
      previous_patch_signatures: Set.new
    )
    expect(revision.rejected.size).to eq(1)
    expect(revision.edits).to be_empty
  end
end
