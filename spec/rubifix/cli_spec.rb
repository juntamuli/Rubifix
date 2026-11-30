# frozen_string_literal: true

require "fileutils"
require "open3"
require "tmpdir"
require "spec_helper"

RSpec.describe Rubifix::CLI do
  let(:dummy_result) do
    Rubifix::Pipeline::Result.new(
      status: "SUCCESS",
      output_dir: "/tmp/out",
      report_path: "/tmp/out/MIGRATION_REPORT.md",
      patch_path: "/tmp/out/migration.patch",
      branch: "rubifix/migration-123",
      diff: "",
      scanned_files: [],
      skipped_files: [],
      findings: [],
      applied_edits: [],
      review_findings: [],
      baseline_result: nil,
      test_result: nil
    )
  end

  it "forwards default provider/model options to Pipeline.run" do
    expect(Rubifix::Pipeline).to receive(:run).with(
      hash_including(
        repo: "/tmp/demo",
        changelog: "CHANGELOG.md",
        provider: "ollama",
        model: "llama3",
        dry_run: false,
        allow_dirty: false,
        output_dir: nil
      )
    ).and_return(dummy_result)

    expect do
      described_class.start(["--repo", "/tmp/demo", "--changelog", "CHANGELOG.md"])
    end.to output(/Status: SUCCESS/).to_stdout
  end

  it "forwards custom provider, model, dry-run, allow-dirty, and output-dir options" do
    expect(Rubifix::Pipeline).to receive(:run).with(
      hash_including(
        repo: "/tmp/demo",
        changelog: "CHANGELOG.md",
        provider: "anthropic",
        model: "claude-3-5-sonnet",
        dry_run: true,
        allow_dirty: true,
        output_dir: "/tmp/custom-out"
      )
    ).and_return(dummy_result)

    expect do
      described_class.start(
        [
          "--repo", "/tmp/demo",
          "--changelog", "CHANGELOG.md",
          "--provider", "anthropic",
          "--model", "claude-3-5-sonnet",
          "--dry-run",
          "--allow-dirty",
          "--output-dir", "/tmp/custom-out"
        ]
      )
    end.to output(/Status: SUCCESS/).to_stdout
  end

  it "exits nonzero with a clear error for missing, non-git, or dirty repositories" do
    root_dir = File.expand_path("../..", __dir__)
    bin_path = File.join(root_dir, "bin/rubifix")

    Dir.mktmpdir("rubifix-cli-errors-") do |tmpdir|
      missing_repo = File.join(tmpdir, "does-not-exist")
      _out, err, status = Open3.capture3(
        "bundle", "exec", bin_path,
        "--repo", missing_repo, "--changelog", "examples/changelog.md",
        chdir: root_dir
      )
      expect(status.exitstatus).not_to eq(0)
      expect(err).to match(/not a git repository/i)

      non_git = File.join(tmpdir, "plain-dir")
      FileUtils.mkdir_p(non_git)
      _out, err, status = Open3.capture3(
        "bundle", "exec", bin_path,
        "--repo", non_git, "--changelog", "examples/changelog.md",
        chdir: root_dir
      )
      expect(status.exitstatus).not_to eq(0)
      expect(err).to match(/not a git repository/i)

      dirty_repo = File.join(tmpdir, "dirty-repo")
      FileUtils.cp_r(File.join(root_dir, "demo_repo"), dirty_repo)
      File.write(File.join(dirty_repo, "dirty.rb"), "puts 1\n")
      _out, err, status = Open3.capture3(
        "bundle", "exec", bin_path,
        "--repo", dirty_repo, "--changelog", "examples/changelog.md",
        chdir: root_dir
      )
      expect(status.exitstatus).not_to eq(0)
      expect(err).to match(/dirty/i)
    end
  end

  it "forwards --base-url and --yes options to Pipeline.run" do
    expect(Rubifix::Pipeline).to receive(:run).with(
      hash_including(
        repo: "/tmp/demo",
        changelog: "CHANGELOG.md",
        provider: "lmstudio",
        model: "qwen2.5",
        base_url: "http://127.0.0.1:9999/v1",
        yes: true
      )
    ).and_return(dummy_result)

    expect do
      described_class.start(
        [
          "--repo", "/tmp/demo",
          "--changelog", "CHANGELOG.md",
          "--provider", "lmstudio",
          "--model", "qwen2.5",
          "--base-url", "http://127.0.0.1:9999/v1",
          "--yes"
        ]
      )
    end.to output(/Status: SUCCESS/).to_stdout
  end

  it "prints extracted rules and handles --yes, declining at TTY prompt, and non-TTY without --yes" do
    Dir.mktmpdir("rubifix-cli-confirm-") do |tmpdir|
      repo_copy = File.join(tmpdir, "demo_repo")
      out_dir = File.join(tmpdir, "out")
      FileUtils.cp_r(File.expand_path("../../demo_repo", __dir__), repo_copy)
      changelog_path = File.expand_path("../../examples/changelog.md", __dir__)

      fake_json = '[{"type":"rename","old_receiver":"HTTP","old_method":"fetch","new_method":"request","replacement_note":null}]'
      fake_client = instance_double(Rubifix::LLMClient, complete: fake_json)
      allow(Rubifix::LLMClient).to receive(:new).and_return(fake_client)

      # Declining at interactive TTY prompt aborts nonzero without scanning
      scanner_double = instance_double(Rubifix::RepoScanner, validate_clean_working_tree!: nil)
      allow(Rubifix::RepoScanner).to receive(:new).and_return(scanner_double)
      expect(scanner_double).not_to receive(:scan)
      allow($stdin).to receive(:tty?).and_return(true)
      allow($stdin).to receive(:gets).and_return("n\n")

      expect do
        expect do
          described_class.start(["--repo", repo_copy, "--changelog", changelog_path, "--dry-run", "--output-dir", out_dir])
        end.to output(/HTTP\.fetch.*->.*HTTP\.request/).to_stdout
      end.to raise_error(SystemExit) { |err| expect(err.status).not_to eq(0) }

      # Non-TTY stdin without --yes aborts nonzero without scanning
      allow($stdin).to receive(:tty?).and_return(false)
      expect do
        expect do
          described_class.start(["--repo", repo_copy, "--changelog", changelog_path, "--dry-run", "--output-dir", out_dir])
        end.to output(/HTTP\.fetch.*->.*HTTP\.request/).to_stdout
      end.to raise_error(SystemExit) { |err| expect(err.status).not_to eq(0) }

      # With --yes on non-TTY stdin, proceeds and writes report
      allow(Rubifix::RepoScanner).to receive(:new).and_call_original
      expect do
        described_class.start(
          ["--repo", repo_copy, "--changelog", changelog_path, "--dry-run", "--yes", "--output-dir", out_dir]
        )
      end.to output(/Status: DRY RUN/).to_stdout
    end
  end

  it "exits nonzero with a clear error when LLM output is malformed 3 times" do
    Dir.mktmpdir("rubifix-cli-malformed-") do |tmpdir|
      repo_copy = File.join(tmpdir, "demo_repo")
      FileUtils.cp_r(File.expand_path("../../demo_repo", __dir__), repo_copy)
      changelog_path = File.expand_path("../../examples/changelog.md", __dir__)

      bad_client = instance_double(Rubifix::LLMClient)
      allow(bad_client).to receive(:complete).and_return("bad 1", "bad 2", "bad 3")
      allow(Rubifix::LLMClient).to receive(:new).and_return(bad_client)
      scanner_double = instance_double(Rubifix::RepoScanner, validate_clean_working_tree!: nil)
      allow(Rubifix::RepoScanner).to receive(:new).and_return(scanner_double)
      expect(scanner_double).not_to receive(:scan)

      expect do
        expect do
          described_class.start(["--repo", repo_copy, "--changelog", changelog_path, "--yes"])
        end.to output(/Failed to parse valid JSON array/i).to_stderr
      end.to raise_error(SystemExit) { |err| expect(err.status).not_to eq(0) }
    end
  end

  it "exits 0 only for SUCCESS, NO CHANGES NEEDED, and DRY RUN, and nonzero otherwise" do
    %w[SUCCESS NO\ CHANGES\ NEEDED DRY\ RUN].each do |ok_status|
      res = Rubifix::Pipeline::Result.new(
        status: ok_status,
        output_dir: "/tmp/out",
        report_path: "/tmp/out/MIGRATION_REPORT.md",
        patch_path: nil,
        branch: nil
      )
      allow(Rubifix::Pipeline).to receive(:run).and_return(res)

      expect do
        described_class.start(["--repo", "/tmp/demo", "--changelog", "CHANGELOG.md"])
      end.to output(/Status: #{Regexp.escape(ok_status)}/).to_stdout
    end

    %w[FAILED BASELINE\ FAILED NEEDS\ REVIEW].each do |fail_status|
      res = Rubifix::Pipeline::Result.new(
        status: fail_status,
        output_dir: "/tmp/out",
        report_path: "/tmp/out/MIGRATION_REPORT.md",
        patch_path: nil,
        branch: nil
      )
      allow(Rubifix::Pipeline).to receive(:run).and_return(res)

      expect do
        expect do
          described_class.start(["--repo", "/tmp/demo", "--changelog", "CHANGELOG.md"])
        end.to output(/Status: #{Regexp.escape(fail_status)}/).to_stdout
      end.to raise_error(SystemExit) { |err| expect(err.status).to eq(1) }
    end
  end

  it "exits nonzero with a clear error when Ollama/LM Studio is not running or model is missing" do
    allow(Rubifix::Pipeline).to receive(:run).and_raise(
      Rubifix::LLMClient::ModelNotFoundError,
      "Model 'missing-model' was not found on ollama. Run `ollama pull missing-model`."
    )

    expect do
      expect do
        described_class.start(["--repo", "/tmp/demo", "--changelog", "CHANGELOG.md"])
      end.to output(/missing-model/).to_stderr
    end.to raise_error(SystemExit) { |err| expect(err.status).to eq(1) }
  end
end
