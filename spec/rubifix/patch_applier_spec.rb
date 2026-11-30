# frozen_string_literal: true

require "fileutils"
require "open3"
require "tmpdir"
require "spec_helper"

RSpec.describe Rubifix::PatchApplier do
  let(:demo_repo_source) { File.expand_path("../../demo_repo", __dir__) }
  let(:rule) do
    Rubifix::MigrationRule.new(
      type: :rename,
      old_receiver: "HTTP",
      old_method: "fetch",
      new_method: "request"
    )
  end

  around do |example|
    Dir.mktmpdir("rubifix-spec-repo-") do |tmpdir|
      @repo_copy = File.join(tmpdir, "demo_repo")
      FileUtils.cp_r(demo_repo_source, @repo_copy)
      example.run
    end
  end

  def git(*args)
    stdout, stderr, status = Open3.capture3("git", *args, chdir: @repo_copy)
    raise "git #{args.join(' ')} failed: #{stderr}" unless status.success?

    stdout
  end

  it "applies edits in an isolated worktree, produces a git diff, keeps the branch, and leaves original untouched" do
    original_app_content = File.read(File.join(@repo_copy, "lib/app.rb"))
    original_branch = git("rev-parse", "--abbrev-ref", "HEAD").strip

    findings = Rubifix::RepoScanner.new(@repo_copy).scan(rule)
    edits = Rubifix::PatchGenerator.new.generate(rule, findings)

    observed_worktree_path = nil
    worktree_test_result = nil

    result = described_class.new(@repo_copy).apply(edits) do |worktree_path, _diff, branch|
      observed_worktree_path = worktree_path
      expect(branch).to match(/\Arubifix\/migration-\d+\z/)
      expect(Dir.exist?(worktree_path)).to be(true)

      patched_app = File.read(File.join(worktree_path, "lib/app.rb"))
      expect(patched_app).to include("HTTP.request(url)")
      expect(patched_app).to include("client.request(url)")
      expect(patched_app).to include("hash.fetch(:key)")
      expect(patched_app).to include("http.fetch(url)")

      # Original repo must still be untouched even while worktree is active
      expect(File.read(File.join(@repo_copy, "lib/app.rb"))).to eq(original_app_content)

      worktree_test_result = Rubifix::TestRunner.new.run(worktree_path)
    end

    expect(result.branch).to match(/\Arubifix\/migration-\d+\z/)
    expect(result.applied_files).to eq(["lib/app.rb"])
    expect(result.diff).to include("-    HTTP.fetch(url)")
    expect(result.diff).to include("+    HTTP.request(url)")
    expect(result.diff).to include("-    client.fetch(url)")
    expect(result.diff).to include("+    client.request(url)")
    expect(result.diff).not_to include("hash.fetch")
    expect(result.diff).not_to include("http.fetch")

    expect(worktree_test_result.passed?).to be(true)
    expect(worktree_test_result.summary.examples).to eq(4)
    expect(worktree_test_result.summary.failures).to eq(0)

    # Worktree directory removed, branch preserved, original repo untouched
    expect(Dir.exist?(observed_worktree_path)).to be(false)
    expect(git("worktree", "list").lines.size).to eq(1)
    expect(git("branch", "--list", result.branch).strip).to eq(result.branch)
    expect(git("rev-parse", "--abbrev-ref", "HEAD").strip).to eq(original_branch)
    expect(git("status", "--porcelain")).to eq("")
    expect(File.read(File.join(@repo_copy, "lib/app.rb"))).to eq(original_app_content)
  end

  it "cleans up the temporary worktree even when the yielded block raises" do
    findings = Rubifix::RepoScanner.new(@repo_copy).scan(rule)
    edits = Rubifix::PatchGenerator.new.generate(rule, findings)
    captured_worktree = nil
    captured_branch = nil

    expect do
      described_class.new(@repo_copy).apply(edits) do |worktree_path, _diff, branch|
        captured_worktree = worktree_path
        captured_branch = branch
        raise "boom"
      end
    end.to raise_error(RuntimeError, "boom")

    expect(Dir.exist?(captured_worktree)).to be(false)
    expect(git("worktree", "list").lines.size).to eq(1)
    expect(git("branch", "--list", captured_branch).strip).to eq(captured_branch)
    expect(git("status", "--porcelain")).to eq("")
  end

  it "runs baseline in a pristine HEAD worktree with the same runner and options as the patched run" do
    findings = Rubifix::RepoScanner.new(@repo_copy).scan(rule)
    edits = Rubifix::PatchGenerator.new.generate(rule, findings)

    # Dirty the original working tree with a failing spec that should not affect HEAD baseline
    File.write(File.join(@repo_copy, "spec/dirty_spec.rb"), <<~RUBY)
      # frozen_string_literal: true

      RSpec.describe "Dirty" do
        it "fails in dirty working tree" do
          expect(1).to eq(2)
        end
      end
    RUBY

    runner = Rubifix::TestRunner.new(max_output_bytes: 4096)
    runner_options = { timeout: 30 }

    expect(runner).to receive(:run).with(
      satisfy { |dir| Dir.exist?(dir) && File.realpath(dir) != File.realpath(@repo_copy) },
      **runner_options
    ).twice.and_call_original

    applier = described_class.new(@repo_copy)
    baseline_result = applier.run_baseline(test_runner: runner, **runner_options)

    expect(baseline_result.passed?).to be(true)
    expect(baseline_result.summary.examples).to eq(4)
    expect(baseline_result.summary.failures).to eq(0)

    patched_result = nil
    apply_result = applier.apply(edits) do |worktree_path|
      patched_result = runner.run(worktree_path, **runner_options)
    end

    expect(patched_result.passed?).to be(true)
    expect(patched_result.summary.examples).to eq(4)
    expect(git("worktree", "list").lines.size).to eq(1)
    expect(git("branch", "--list").lines.map { |b| b.delete("*").strip }).to match_array(["main", apply_result.branch])
  end

  it "commits applied edits on the migration branch (even without git user config) and leaves HEAD unchanged" do
    original_head = git("rev-parse", "HEAD").strip
    original_branch = git("rev-parse", "--abbrev-ref", "HEAD").strip

    git("config", "--unset-all", "user.name") if Open3.capture3("git", "config", "--local", "--get", "user.name", chdir: @repo_copy)[2].success?
    git("config", "--unset-all", "user.email") if Open3.capture3("git", "config", "--local", "--get", "user.email", chdir: @repo_copy)[2].success?

    findings = Rubifix::RepoScanner.new(@repo_copy).scan(rule)
    edits = Rubifix::PatchGenerator.new.generate(rule, findings)

    result = Dir.mktmpdir("empty-home-") do |empty_home|
      prev_env = {
        "HOME" => ENV.fetch("HOME", nil),
        "GIT_CONFIG_GLOBAL" => ENV.fetch("GIT_CONFIG_GLOBAL", nil),
        "GIT_CONFIG_SYSTEM" => ENV.fetch("GIT_CONFIG_SYSTEM", nil)
      }
      ENV["HOME"] = empty_home
      ENV["GIT_CONFIG_GLOBAL"] = File::NULL
      ENV["GIT_CONFIG_SYSTEM"] = File::NULL
      described_class.new(@repo_copy).apply(edits)
    ensure
      prev_env.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
    end

    expect(git("rev-list", "--count", "HEAD..#{result.branch}").strip).to eq("1")
    commit_diff = git("diff", "--no-color", "--no-ext-diff", "HEAD..#{result.branch}")
    expect(commit_diff).to eq(result.diff)
    expect(commit_diff).not_to match(/\e\[/)
    expect(git("rev-parse", "HEAD").strip).to eq(original_head)
    expect(git("rev-parse", "--abbrev-ref", "HEAD").strip).to eq(original_branch)
    expect(git("status", "--porcelain")).to eq("")
    expect(git("worktree", "list").lines.size).to eq(1)
  end

  it "leaves no worktree leftovers when an exception is raised mid-apply before commit" do
    bad_edit = Rubifix::PatchGenerator::Edit.new(
      file: File.join(@repo_copy, "lib/app.rb"),
      byte_range: 0...4,
      old_text: "NOPE",
      new_text: "FAIL",
      finding: nil
    )

    expect do
      described_class.new(@repo_copy).apply([bad_edit])
    end.to raise_error(Rubifix::PatchApplier::Error, /Invalid edits/)

    expect(git("worktree", "list").lines.size).to eq(1)
    expect(git("status", "--porcelain")).to eq("")
  end

  it "patches CRLF files inside the worktree without corrupting line endings" do
    crlf_file = File.join(@repo_copy, "lib/crlf_client.rb")
    File.binwrite(
      crlf_file,
      "# frozen_string_literal: true\r\n\r\nclass CrlfClient\r\n  def call\r\n    HTTP.fetch(\"https://example.com\")\r\n  end\r\nend\r\n"
    )
    git("add", "lib/crlf_client.rb")
    git("commit", "-m", "Add CRLF file")

    findings = Rubifix::RepoScanner.new(@repo_copy).scan(rule).select { |f| File.basename(f.file) == "crlf_client.rb" }
    edits = Rubifix::PatchGenerator.new.generate(rule, findings)

    result = described_class.new(@repo_copy).apply(edits)

    committed_content = git("show", "#{result.branch}:lib/crlf_client.rb")
    expect(committed_content).to include("HTTP.request(\"https://example.com\")\r\n")
    expect(committed_content.lines.all? { |line| line.end_with?("\r\n") }).to be(true)
  end
end
