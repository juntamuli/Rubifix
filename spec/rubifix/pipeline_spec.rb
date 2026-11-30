# frozen_string_literal: true

require "fileutils"
require "open3"
require "stringio"
require "tmpdir"
require "spec_helper"

RSpec.describe Rubifix::Pipeline do
  let(:demo_repo_source) { File.expand_path("../../demo_repo", __dir__) }
  let(:example_changelog) { File.expand_path("../../examples/changelog.md", __dir__) }
  let(:default_llm_json) do
    '[{"type":"rename","old_receiver":"HTTP","old_method":"fetch","new_method":"request","replacement_note":null}]'
  end
  let(:fake_llm_client) do
    client = instance_double(Rubifix::LLMClient)
    allow(client).to receive(:complete).and_return(default_llm_json)
    client
  end

  around do |example|
    Dir.mktmpdir("rubifix-pipeline-") do |tmpdir|
      @tmpdir = tmpdir
      @repo_copy = File.join(tmpdir, "demo_repo")
      @output_dir = File.join(tmpdir, "output")
      create_fresh_demo_repo(@repo_copy)
      example.run
    end
  end

  def git(*args)
    stdout, stderr, status = Open3.capture3("git", *args, chdir: @repo_copy)
    raise "git #{args.join(' ')} failed: #{stderr}" unless status.success?

    stdout
  end

  def commit_file(rel_path, content)
    full_path = File.join(@repo_copy, rel_path)
    FileUtils.mkdir_p(File.dirname(full_path))
    File.write(full_path, content)
    git("add", rel_path)
    git("commit", "-m", "Update #{rel_path}")
  end

  def capture_stdout
    original_stdout = $stdout
    buffer = StringIO.new
    $stdout = buffer
    result = yield
    [result, buffer.string]
  ensure
    $stdout = original_stdout
  end

  it "runs happy path on demo_repo -> SUCCESS, emits ordered events with no stdout, keeps repo clean" do
    original_head = git("rev-parse", "HEAD").strip
    events = []

    result, stdout_text = capture_stdout do
      described_class.run(
        repo: @repo_copy,
        changelog: example_changelog,
        output_dir: @output_dir,
        llm_client: fake_llm_client,
        yes: true,
        on_event: ->(event) { events << event }
      )
    end

    expect(stdout_text).to eq("")
    expect(result.status).to eq("SUCCESS")
    expect(fake_llm_client).to have_received(:complete).once
    expect(events.map(&:type)).to eq(
      %i[
        changelog_started
        changelog_parsed
        scan_started
        scan_finished
        baseline_started
        baseline_finished
        attempt_started
        patch_applied
        tests_started
        tests_finished
        attempt_finished
        report_written
        run_finished
      ]
    )

    patch = File.read(result.patch_path)
    expect(patch).to include("-    HTTP.fetch(url)")
    expect(patch).to include("+    HTTP.request(url)")
    expect(patch).to include("-    client.fetch(url)")
    expect(patch).to include("+    client.request(url)")
    expect(patch).not_to include("hash.fetch")
    expect(patch).not_to include("http.fetch")

    report = File.read(result.report_path)
    [
      "## Status",
      "## Files Scanned",
      "## Deprecated APIs Found",
      "## Patches Applied",
      "## Confidence Per Change",
      "## Before / After Snippets",
      "## Manual Review Needed",
      "## Test Results"
    ].each do |header|
      expect(report).to include(header)
    end

    expect(report).to include("hash.fetch(:key)")
    expect(report).to include("http.fetch(url)")
    expect(report).to include("HTTP.fetch(url)")
    expect(report).to include("HTTP.request(url)")
    expect(report).to include("client.fetch(url)")
    expect(report).to include("client.request(url)")
    expect(report.downcase).to include("passing tests do not prove correctness")

    # Original repo untouched
    expect(git("rev-parse", "HEAD").strip).to eq(original_head)
    expect(git("status", "--porcelain")).to eq("")
    expect(git("worktree", "list").lines.size).to eq(1)
    expect(git("branch", "--list").lines.map { |b| b.delete("*").strip }).to match_array(["main", result.branch])
  end

  it "reports FAILED when patched code breaks tests" do
    commit_file("lib/http.rb", <<~RUBY)
      # frozen_string_literal: true

      module HTTP
        Response = Struct.new(:url, :status, :body, keyword_init: true)

        def self.fetch(url)
          Response.new(url: url, status: 200, body: "fetched:\#{url}")
        end

        def self.request(_url)
          raise "HTTP.request is broken"
        end
      end
    RUBY

    result = described_class.run(
      repo: @repo_copy,
      changelog: example_changelog,
      llm_client: fake_llm_client,
      yes: true,
      output_dir: @output_dir
    )

    expect(result.status).to eq("FAILED")
    expect(result.test_result.passed?).to be(false)
    expect(fake_llm_client).to have_received(:complete).once
    expect(result.attempts.size).to eq(1)
    expect(File.read(result.report_path)).to match(/not revisable/i)
    expect(git("status", "--porcelain")).to eq("")
  end

  it "stops with BASELINE FAILED when baseline tests already fail, creating no branch or patch file" do
    commit_file("spec/failing_baseline_spec.rb", <<~RUBY)
      # frozen_string_literal: true

      RSpec.describe "Broken baseline" do
        it "fails before migration" do
          expect(1).to eq(2)
        end
      end
    RUBY
    original_head = git("rev-parse", "HEAD").strip

    result = described_class.run(
      repo: @repo_copy,
      changelog: example_changelog,
      llm_client: fake_llm_client,
      yes: true,
      output_dir: @output_dir
    )

    expect(result.status).to eq("BASELINE FAILED")
    expect(result.branch).to be_nil
    expect(result.patch_path).to be_nil
    expect(File.exist?(File.join(@output_dir, "migration.patch"))).to be(false)
    expect(File.exist?(result.report_path)).to be(true)
    expect(File.read(result.report_path)).to include("BASELINE FAILED")
    expect(git("rev-parse", "HEAD").strip).to eq(original_head)
    expect(git("branch", "--list").lines.map { |b| b.delete("*").strip }).to eq(["main"])
    expect(git("worktree", "list").lines.size).to eq(1)
  end

  it "never returns SUCCESS when the repo has zero specs" do
    FileUtils.rm_rf(File.join(@repo_copy, "spec"))
    git("add", "-A")
    git("commit", "-m", "Remove specs")

    result = described_class.run(
      repo: @repo_copy,
      changelog: example_changelog,
      llm_client: fake_llm_client,
      yes: true,
      output_dir: @output_dir
    )

    expect(result.status).not_to eq("SUCCESS")
    expect(result.status).to eq("BASELINE FAILED")
  end

  it "reports FAILED when post-patch example count is lower than baseline" do
    baseline_summary = Rubifix::TestRunner::Summary.new(examples: 4, failures: 0, pending: 0, errors_outside_examples: 0)
    baseline_res = Rubifix::TestRunner::TestResult.new(
      passed?: true, no_tests?: false, summary: baseline_summary, failures: [],
      exit_status: 0, termsig: nil, duration: 0.1, stdout: "", stderr: "", raw_output: "4 examples, 0 failures", timed_out?: false
    )
    fewer_summary = Rubifix::TestRunner::Summary.new(examples: 3, failures: 0, pending: 0, errors_outside_examples: 0)
    fewer_res = Rubifix::TestRunner::TestResult.new(
      passed?: true, no_tests?: false, summary: fewer_summary, failures: [],
      exit_status: 0, termsig: nil, duration: 0.1, stdout: "", stderr: "", raw_output: "3 examples, 0 failures", timed_out?: false
    )

    fake_runner = instance_double(Rubifix::TestRunner)
    allow(fake_runner).to receive(:run).and_return(baseline_res, fewer_res)

    result = described_class.run(
      repo: @repo_copy,
      changelog: example_changelog,
      llm_client: fake_llm_client,
      yes: true,
      output_dir: @output_dir,
      test_runner: fake_runner
    )

    expect(result.status).to eq("FAILED")
  end

  it "reports NO CHANGES NEEDED with an empty patch when there are no findings" do
    commit_file("lib/app.rb", <<~RUBY)
      # frozen_string_literal: true

      require_relative "http"

      class App
        def fetch_direct(url) = HTTP.request(url)
        def fetch_via_alias(url) = HTTP.request(url)
        def read_config = { key: "configured-value" }[:key]
        def fetch_with_client(http, url) = http.request(url)
      end
    RUBY

    result = described_class.run(
      repo: @repo_copy,
      changelog: example_changelog,
      llm_client: fake_llm_client,
      yes: true,
      output_dir: @output_dir
    )

    expect(result.status).to eq("NO CHANGES NEEDED")
    expect(result.branch).to be_nil
    expect(File.read(result.patch_path)).to eq("")
    expect(git("branch", "--list").lines.map { |b| b.delete("*").strip }).to eq(["main"])
  end

  it "runs scan and report only on --dry-run -> DRY RUN with no branch, worktree, or baseline" do
    original_head = git("rev-parse", "HEAD").strip
    events = []
    fake_runner = instance_double(Rubifix::TestRunner)
    expect(fake_runner).not_to receive(:run)

    result = described_class.run(
      repo: @repo_copy,
      changelog: example_changelog,
      llm_client: fake_llm_client,
      yes: true,
      dry_run: true,
      output_dir: @output_dir,
      test_runner: fake_runner,
      on_event: ->(e) { events << e.type }
    )

    expect(result.status).to eq("DRY RUN")
    expect(result.branch).to be_nil
    expect(events).to eq(%i[changelog_started changelog_parsed scan_started scan_finished report_written run_finished])
    expect(git("rev-parse", "HEAD").strip).to eq(original_head)
    expect(git("branch", "--list").lines.map { |b| b.delete("*").strip }).to eq(["main"])
    expect(git("worktree", "list").lines.size).to eq(1)
    expect(File.read(result.report_path)).to include("DRY RUN")
  end

  it "reports FAILED with a timeout note when post-patch tests time out" do
    baseline_summary = Rubifix::TestRunner::Summary.new(examples: 4, failures: 0, pending: 0, errors_outside_examples: 0)
    baseline_res = Rubifix::TestRunner::TestResult.new(
      passed?: true, no_tests?: false, summary: baseline_summary, failures: [],
      exit_status: 0, termsig: nil, duration: 0.1, stdout: "", stderr: "", raw_output: "4 examples, 0 failures", timed_out?: false
    )
    timeout_summary = Rubifix::TestRunner::Summary.new(examples: 0, failures: 0, pending: 0, errors_outside_examples: 0)
    timeout_res = Rubifix::TestRunner::TestResult.new(
      passed?: false, no_tests?: true, summary: timeout_summary, failures: [],
      exit_status: nil, termsig: Signal.list["TERM"], duration: 1.0, stdout: "", stderr: "", raw_output: "timed out", timed_out?: true
    )

    fake_runner = instance_double(Rubifix::TestRunner)
    allow(fake_runner).to receive(:run).and_return(baseline_res, timeout_res)

    result = described_class.run(
      repo: @repo_copy,
      changelog: example_changelog,
      llm_client: fake_llm_client,
      yes: true,
      output_dir: @output_dir,
      test_runner: fake_runner
    )

    expect(result.status).to eq("FAILED")
    expect(File.read(result.report_path)).to match(/timed out|timeout/i)
  end

  it "lists skipped syntax-error files with reasons in the report" do
    commit_file("lib/broken_syntax.rb", "def oops(\n  HTTP.fetch('x')\n")

    result = described_class.run(
      repo: @repo_copy,
      changelog: example_changelog,
      llm_client: fake_llm_client,
      yes: true,
      output_dir: @output_dir
    )

    expect(result.status).to eq("SUCCESS")
    expect(result.skipped_files.map(&:file)).to include(File.join(@repo_copy, "lib/broken_syntax.rb"))
    report = File.read(result.report_path)
    expect(report).to include("lib/broken_syntax.rb")
    expect(report).to include("### Skipped Files")
  end

  it "stops with NO CHANGES NEEDED, emits a warning on non-empty changelog, and skips scanning when changelog yields zero rules" do
    zero_client = instance_double(Rubifix::LLMClient, complete: "[]")
    scanner_double = instance_double(Rubifix::RepoScanner, validate_clean_working_tree!: nil)
    allow(Rubifix::RepoScanner).to receive(:new).and_return(scanner_double)
    expect(scanner_double).not_to receive(:scan)
    events = []

    result = described_class.run(
      repo: @repo_copy,
      changelog: example_changelog,
      llm_client: zero_client,
      yes: true,
      output_dir: @output_dir,
      on_event: ->(e) { events << e }
    )

    expect(result.status).to eq("NO CHANGES NEEDED")
    expect(File.read(result.patch_path)).to eq("")
    expect(events.map(&:type)).to include(:warning)
    expect(File.read(result.report_path)).to include("verify changelog manually")
    expect(git("branch", "--list").lines.map { |b| b.delete("*").strip }).to eq(["main"])
  end

  it "returns NEEDS REVIEW and lists unsupported changes when parser returns only unsupported changes" do
    unsupported_json = '[{"type":"argument_change","old_receiver":"HTTP","old_method":"fetch","replacement_note":"Add timeout: keyword"}]'
    unsupported_client = instance_double(Rubifix::LLMClient, complete: unsupported_json)
    scanner_double = instance_double(Rubifix::RepoScanner, validate_clean_working_tree!: nil)
    allow(Rubifix::RepoScanner).to receive(:new).and_return(scanner_double)
    expect(scanner_double).not_to receive(:scan)

    result = described_class.run(
      repo: @repo_copy,
      changelog: example_changelog,
      llm_client: unsupported_client,
      yes: true,
      output_dir: @output_dir
    )

    expect(result.status).to eq("NEEDS REVIEW")
    report = File.read(result.report_path)
    expect(report).to include("NEEDS REVIEW")
    expect(report).to include("argument_change")
    expect(report).to include("unsupported, manual")
    expect(git("branch", "--list").lines.map { |b| b.delete("*").strip }).to eq(["main"])
  end

  it "raises ChangelogParser::Error and does not scan when LLM returns malformed JSON 3 times" do
    bad_client = instance_double(Rubifix::LLMClient)
    allow(bad_client).to receive(:complete).and_return("bad1", "bad2", "bad3")
    scanner_double = instance_double(Rubifix::RepoScanner, validate_clean_working_tree!: nil)
    allow(Rubifix::RepoScanner).to receive(:new).and_return(scanner_double)
    expect(scanner_double).not_to receive(:scan)

    expect do
      described_class.run(
        repo: @repo_copy,
        changelog: example_changelog,
        llm_client: bad_client,
        yes: true,
        output_dir: @output_dir
      )
    end.to raise_error(Rubifix::ChangelogParser::Error)
  end

  it "aborts before scanning when confirmation returns false" do
    scanner_double = instance_double(Rubifix::RepoScanner, validate_clean_working_tree!: nil)
    allow(Rubifix::RepoScanner).to receive(:new).and_return(scanner_double)
    expect(scanner_double).not_to receive(:scan)

    expect do
      described_class.run(
        repo: @repo_copy,
        changelog: example_changelog,
        llm_client: fake_llm_client,
        yes: false,
        confirm: ->(_parse_result) { false },
        output_dir: @output_dir
      )
    end.to raise_error(Rubifix::Pipeline::AbortedError)
  end

  it "13. handles a mixed run (rename + removed) producing a combined validated patch" do
    commit_file("lib/http.rb", <<~RUBY)
      # frozen_string_literal: true

      module HTTP
        Response = Struct.new(:url, :status, :body, keyword_init: true)

        def self.fetch(url)
          Response.new(url: url, status: 200, body: "fetched:\#{url}")
        end

        def self.get_json(url)
          Response.new(url: url, status: 200, body: "json:\#{url}")
        end

        def self.request(url, format: :text)
          prefix = format == :json ? "json" : "fetched"
          Response.new(url: url, status: 200, body: "\#{prefix}:\#{url}")
        end
      end
    RUBY

    commit_file("lib/app.rb", <<~RUBY)
      # frozen_string_literal: true

      require_relative "http"

      class App
        def fetch_direct(url)
          HTTP.fetch(url)
        end

        def fetch_via_alias(url)
          client = HTTP
          client.fetch(url)
        end

        def read_config
          hash = { key: "configured-value" }
          hash.fetch(:key)
        end

        def fetch_with_client(http, url)
          http.fetch(url)
        end

        def fetch_json(url)
          HTTP.get_json(url)
        end
      end
    RUBY

    commit_file("spec/app_spec.rb", <<~RUBY)
      # frozen_string_literal: true

      require_relative "../lib/app"

      RSpec.describe App do
        subject(:app) { described_class.new }

        it "fetches direct" do
          expect(app.fetch_direct("https://example.com").body).to eq("fetched:https://example.com")
        end

        it "fetches via alias" do
          expect(app.fetch_via_alias("https://example.com/a").body).to eq("fetched:https://example.com/a")
        end

        it "reads config" do
          expect(app.read_config).to eq("configured-value")
        end

        it "fetches with client" do
          expect(app.fetch_with_client(HTTP, "https://example.com/p").body).to eq("fetched:https://example.com/p")
        end

        it "fetches json" do
          expect(app.fetch_json("https://example.com/j").body).to eq("json:https://example.com/j")
        end
      end
    RUBY

    mixed_changelog_json = <<~JSON
      [
        {"type": "rename", "old_receiver": "HTTP", "old_method": "fetch", "new_method": "request", "replacement_note": null},
        {"type": "removed", "old_receiver": "HTTP", "old_method": "get_json", "new_method": null, "replacement_note": "Use HTTP.request(url, format: :json) instead."}
      ]
    JSON

    mixed_llm = instance_double(Rubifix::LLMClient)
    allow(mixed_llm).to receive(:complete) do |prompt|
      if prompt.include?("Ruby changelog extractor")
        mixed_changelog_json
      else
        '{"replacement": "HTTP.request(url, format: :json)"}'
      end
    end

    result = described_class.run(
      repo: @repo_copy,
      changelog: example_changelog,
      llm_client: mixed_llm,
      yes: true,
      output_dir: @output_dir
    )

    expect(result.status).to eq("SUCCESS")
    patch = File.read(result.patch_path)
    expect(patch).to include("-    HTTP.fetch(url)")
    expect(patch).to include("+    HTTP.request(url)")
    expect(patch).to include("-    client.fetch(url)")
    expect(patch).to include("+    client.request(url)")
    expect(patch).to include("-    HTTP.get_json(url)")
    expect(patch).to include("+    HTTP.request(url, format: :json)")
    expect(result.test_result.passed?).to be(true)
    expect(result.test_result.summary.examples).to eq(5)
  end

  describe "FailureAnalyzer retry loop" do
    def setup_removed_only_repo(http_body: nil)
      commit_file("lib/http.rb", http_body || <<~RUBY)
        # frozen_string_literal: true

        module HTTP
          Response = Struct.new(:url, :status, :body, keyword_init: true)

          def self.get_json(url)
            Response.new(url: url, status: 200, body: "json:\#{url}")
          end

          def self.request(url, format: :text)
            raise "unexpected format \#{format}" unless format == :json

            Response.new(url: url, status: 200, body: "json:\#{url}")
          end
        end
      RUBY

      commit_file("lib/app.rb", <<~RUBY)
        # frozen_string_literal: true

        require_relative "http"

        class App
          def fetch_json(url)
            HTTP.get_json(url)
          end
        end
      RUBY

      commit_file("spec/app_spec.rb", <<~RUBY)
        # frozen_string_literal: true

        require_relative "../lib/app"

        RSpec.describe App do
          it "fetches json" do
            expect(described_class.new.fetch_json("https://example.com").body).to eq("json:https://example.com")
          end
        end
      RUBY
    end

    let(:removed_changelog_json) do
      '[{"type":"removed","old_receiver":"HTTP","old_method":"get_json","new_method":null,"replacement_note":"Use HTTP.request(url, format: :json) or HTTP.request(url, format: :text) or HTTP.request(url, format: :raw)."}]'
    end

    it "2. revises failing patch and passes on attempt 2 -> SUCCESS with 2 attempts in report" do
      setup_removed_only_repo

      revision_calls = 0
      fake_llm = instance_double(Rubifix::LLMClient)
      allow(fake_llm).to receive(:complete) do |prompt|
        if prompt.include?("Ruby changelog extractor")
          removed_changelog_json
        elsif prompt.include?("failing test")
          revision_calls += 1
          '{"replacement": "HTTP.request(url, format: :json)"}'
        else
          '{"replacement": "HTTP.request(url, format: :text)"}'
        end
      end

      events = []
      result = described_class.run(
        repo: @repo_copy,
        changelog: example_changelog,
        llm_client: fake_llm,
        yes: true,
        output_dir: @output_dir,
        on_event: ->(e) { events << e }
      )

      expect(result.status).to eq("SUCCESS")
      expect(revision_calls).to eq(1)
      expect(result.attempts.size).to eq(2)
      expect(events.map(&:type)).to include(:attempt_started, :attempt_finished, :revision_requested)

      report = File.read(result.report_path)
      expect(report).to include("## Attempts")
      expect(report).to include("Attempt 1")
      expect(report).to include("Attempt 2")
    end

    it "3/11/12. stops after 3 attempts total (2 LLM revisions), reports FAILED without SUCCESS, keeps original untouched" do
      setup_removed_only_repo(http_body: <<~RUBY)
        # frozen_string_literal: true

        module HTTP
          Response = Struct.new(:url, :status, :body, keyword_init: true)

          def self.get_json(url)
            Response.new(url: url, status: 200, body: "json:\#{url}")
          end

          def self.request(_url, format: :text)
            raise "request always fails (\#{format})"
          end
        end
      RUBY
      original_head = git("rev-parse", "HEAD").strip

      revision_calls = 0
      replies = [
        '{"replacement": "HTTP.request(url, format: :json)"}',
        '{"replacement": "HTTP.request(url, format: :raw)"}'
      ]
      fake_llm = instance_double(Rubifix::LLMClient)
      allow(fake_llm).to receive(:complete) do |prompt|
        if prompt.include?("Ruby changelog extractor")
          removed_changelog_json
        elsif prompt.include?("failing test")
          revision_calls += 1
          replies[revision_calls - 1]
        else
          '{"replacement": "HTTP.request(url, format: :text)"}'
        end
      end

      result = described_class.run(
        repo: @repo_copy,
        changelog: example_changelog,
        llm_client: fake_llm,
        yes: true,
        output_dir: @output_dir
      )

      expect(result.status).to eq("FAILED")
      expect(result.branch).to be_nil
      expect(result.patch_path).to be_nil
      expect(File.exist?(File.join(@output_dir, "migration.patch"))).to be(false)
      expect(revision_calls).to eq(2)
      expect(result.attempts.size).to eq(3)

      report = File.read(result.report_path)
      expect(report).not_to include("SUCCESS")
      expect(report).to include("Branch: `none`")
      expect(report).to include("Attempt 1")
      expect(report).to include("Attempt 2")
      expect(report).to include("Attempt 3")
      expect(report).to include("request always fails")

      expect(git("rev-parse", "HEAD").strip).to eq(original_head)
      expect(git("status", "--porcelain")).to eq("")
      expect(git("branch", "--list").lines.map { |b| b.delete("*").strip }).to eq(["main"])
      expect(git("worktree", "list").lines.size).to eq(1)
    end

    it "6. counts a revised patch that fails validation as an attempt without applying it" do
      setup_removed_only_repo

      revision_calls = 0
      fake_llm = instance_double(Rubifix::LLMClient)
      allow(fake_llm).to receive(:complete) do |prompt|
        if prompt.include?("Ruby changelog extractor")
          removed_changelog_json
        elsif prompt.include?("failing test")
          revision_calls += 1
          if revision_calls == 1
            '{"replacement": "Other.request(url, format: :json)"}'
          else
            '{"replacement": "HTTP.request(url, format: :json)"}'
          end
        else
          '{"replacement": "HTTP.request(url, format: :text)"}'
        end
      end

      result = described_class.run(
        repo: @repo_copy,
        changelog: example_changelog,
        llm_client: fake_llm,
        yes: true,
        output_dir: @output_dir
      )

      expect(result.status).to eq("SUCCESS")
      expect(revision_calls).to eq(2)
      expect(result.attempts.size).to eq(3)
      expect(result.attempts[1].applied).to be(false)
      expect(result.attempts[1].status).to eq(:validation_failed)
      expect(result.attempts[2].status).to eq(:passed)
    end

    it "7. stops early with FAILED when LLM returns the same patch again" do
      setup_removed_only_repo

      revision_calls = 0
      fake_llm = instance_double(Rubifix::LLMClient)
      allow(fake_llm).to receive(:complete) do |prompt|
        if prompt.include?("Ruby changelog extractor")
          removed_changelog_json
        elsif prompt.include?("failing test")
          revision_calls += 1
          '{"replacement": "HTTP.request(url, format: :text)"}'
        else
          '{"replacement": "HTTP.request(url, format: :text)"}'
        end
      end

      result = described_class.run(
        repo: @repo_copy,
        changelog: example_changelog,
        llm_client: fake_llm,
        yes: true,
        output_dir: @output_dir
      )

      expect(result.status).to eq("FAILED")
      expect(revision_calls).to eq(1)
      expect(result.attempts.size).to eq(2)
      expect(result.attempts.last.status).to eq(:duplicate)
    end

    it "8. resets the worktree cleanly to HEAD between attempts" do
      setup_removed_only_repo
      observed_before_apply = []

      applier = Rubifix::PatchApplier.new(@repo_copy)
      app_rel = "lib/app.rb"
      original_app = File.read(File.join(@repo_copy, app_rel))

      findings = Rubifix::RepoScanner.new(@repo_copy).scan(
        Rubifix::MigrationRule.new(
          type: :removed,
          old_receiver: "HTTP",
          old_method: "get_json",
          replacement_note: "Use HTTP.request(url, format: :json) or HTTP.request(url, format: :text)."
        )
      )

      fake_llm_1 = instance_double(Rubifix::LLMClient, complete: '{"replacement": "HTTP.request(url, format: :text)"}')
      edits_1 = Rubifix::PatchGenerator.new(llm_client: fake_llm_1).generate(
        Rubifix::MigrationRule.new(
          type: :removed, old_receiver: "HTTP", old_method: "get_json",
          replacement_note: "Use HTTP.request(url, format: :text)."
        ),
        findings
      )

      fake_llm_2 = instance_double(Rubifix::LLMClient, complete: '{"replacement": "HTTP.request(url, format: :json)"}')
      edits_2 = Rubifix::PatchGenerator.new(llm_client: fake_llm_2).generate(
        Rubifix::MigrationRule.new(
          type: :removed, old_receiver: "HTTP", old_method: "get_json",
          replacement_note: "Use HTTP.request(url, format: :json)."
        ),
        findings
      )

      applier.with_retry_session do |session|
        session.reset!
        observed_before_apply << File.read(File.join(session.worktree_path, app_rel))
        session.apply_edits(edits_1)
        expect(File.read(File.join(session.worktree_path, app_rel))).to include("format: :text")

        session.reset!
        observed_before_apply << File.read(File.join(session.worktree_path, app_rel))
        session.apply_edits(edits_2)
        expect(File.read(File.join(session.worktree_path, app_rel))).to include("format: :json")
        expect(File.read(File.join(session.worktree_path, app_rel))).not_to include("format: :text")
      end

      expect(observed_before_apply).to eq([original_app, original_app])
    end

    it "9. stops with FAILED on timeout without looping" do
      setup_removed_only_repo

      baseline_summary = Rubifix::TestRunner::Summary.new(examples: 1, failures: 0, pending: 0, errors_outside_examples: 0)
      baseline_res = Rubifix::TestRunner::TestResult.new(
        passed?: true, no_tests?: false, summary: baseline_summary, failures: [],
        exit_status: 0, termsig: nil, duration: 0.1, stdout: "", stderr: "", raw_output: "1 example, 0 failures", timed_out?: false
      )
      fail_summary = Rubifix::TestRunner::Summary.new(examples: 1, failures: 1, pending: 0, errors_outside_examples: 0)
      fail_res = Rubifix::TestRunner::TestResult.new(
        passed?: false, no_tests?: false, summary: fail_summary,
        failures: [{ id: "./spec/app_spec.rb[1:1]", description: "App", message: "HTTP.request failed", backtrace: ["lib/app.rb:7"] }],
        exit_status: 1, termsig: nil, duration: 0.1, stdout: "", stderr: "", raw_output: "1 example, 1 failure", timed_out?: false
      )
      timeout_summary = Rubifix::TestRunner::Summary.new(examples: 0, failures: 0, pending: 0, errors_outside_examples: 0)
      timeout_res = Rubifix::TestRunner::TestResult.new(
        passed?: false, no_tests?: true, summary: timeout_summary, failures: [],
        exit_status: nil, termsig: Signal.list["TERM"], duration: 1.0, stdout: "", stderr: "", raw_output: "timed out", timed_out?: true
      )

      fake_runner = instance_double(Rubifix::TestRunner)
      expect(fake_runner).to receive(:run).exactly(3).times.and_return(baseline_res, fail_res, timeout_res)

      fake_llm = instance_double(Rubifix::LLMClient)
      allow(fake_llm).to receive(:complete) do |prompt|
        if prompt.include?("Ruby changelog extractor")
          removed_changelog_json
        elsif prompt.include?("failing test")
          '{"replacement": "HTTP.request(url, format: :json)"}'
        else
          '{"replacement": "HTTP.request(url, format: :text)"}'
        end
      end

      result = described_class.run(
        repo: @repo_copy,
        changelog: example_changelog,
        llm_client: fake_llm,
        yes: true,
        output_dir: @output_dir,
        test_runner: fake_runner
      )

      expect(result.status).to eq("FAILED")
      expect(result.attempts.size).to eq(2)
      expect(result.attempts.last.status).to eq(:timed_out)
    end

    it "10. returns NEEDS REVIEW without retrying when failure is unrelated to any edited file or line" do
      setup_removed_only_repo

      baseline_summary = Rubifix::TestRunner::Summary.new(examples: 1, failures: 0, pending: 0, errors_outside_examples: 0)
      baseline_res = Rubifix::TestRunner::TestResult.new(
        passed?: true, no_tests?: false, summary: baseline_summary, failures: [],
        exit_status: 0, termsig: nil, duration: 0.1, stdout: "", stderr: "", raw_output: "1 example, 0 failures", timed_out?: false
      )
      unrelated_summary = Rubifix::TestRunner::Summary.new(examples: 1, failures: 1, pending: 0, errors_outside_examples: 0)
      unrelated_res = Rubifix::TestRunner::TestResult.new(
        passed?: false, no_tests?: false, summary: unrelated_summary,
        failures: [{ id: "./spec/billing_spec.rb[1:1]", description: "Billing#charge", message: "gateway down", backtrace: ["lib/billing.rb:42:in 'charge'"] }],
        exit_status: 1, termsig: nil, duration: 0.1, stdout: "", stderr: "", raw_output: "Billing#charge failed at lib/billing.rb:42", timed_out?: false
      )

      fake_runner = instance_double(Rubifix::TestRunner)
      expect(fake_runner).to receive(:run).twice.and_return(baseline_res, unrelated_res)

      revision_calls = 0
      fake_llm = instance_double(Rubifix::LLMClient)
      allow(fake_llm).to receive(:complete) do |prompt|
        if prompt.include?("Ruby changelog extractor")
          removed_changelog_json
        elsif prompt.include?("failing test")
          revision_calls += 1
          '{"replacement": "HTTP.request(url, format: :json)"}'
        else
          '{"replacement": "HTTP.request(url, format: :text)"}'
        end
      end

      result = described_class.run(
        repo: @repo_copy,
        changelog: example_changelog,
        llm_client: fake_llm,
        yes: true,
        output_dir: @output_dir,
        test_runner: fake_runner
      )

      expect(result.status).to eq("NEEDS REVIEW")
      expect(revision_calls).to eq(0)
      expect(result.attempts.size).to eq(1)
    end
  end
end
