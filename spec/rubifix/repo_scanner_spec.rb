# frozen_string_literal: true

require "spec_helper"
require "fileutils"
require "open3"
require "tmpdir"

RSpec.describe Rubifix::RepoScanner do
  def init_git_repo(dir)
    [
      ["git", "init"],
      ["git", "config", "user.name", "Rubifix Test"],
      ["git", "config", "user.email", "test@example.com"],
      ["git", "add", "."],
      ["git", "commit", "-m", "Initial commit"]
    ].each do |cmd|
      _out, err, status = Open3.capture3(*cmd, chdir: dir)
      raise "#{cmd.join(' ')} failed: #{err}" unless status.success?
    end
  end

  describe "#scan on demo_repo" do
    around do |example|
      Dir.mktmpdir("rubifix-scanner-demo-") do |tmpdir|
        @demo_repo_copy = create_fresh_demo_repo(File.join(tmpdir, "demo_repo"))
        example.run
      end
    end

    let(:demo_repo_path) { @demo_repo_copy }
    let(:app_file) { File.join(demo_repo_path, "lib/app.rb") }
    let(:scanner) { described_class.new(demo_repo_path) }
    let(:findings) { scanner.scan(:fetch) }

    it "tracks scanned Ruby files and skips .git and vendor" do
      findings

      expect(scanner.scanned_files).to include(
        app_file,
        File.join(demo_repo_path, "lib/http.rb"),
        File.join(demo_repo_path, "spec/app_spec.rb")
      )
      expect(scanner.scanned_files).not_to include(a_string_matching(%r{/(?:\.git|vendor)/}))
    end

    it "finds all four fetch shapes in demo_repo/lib/app.rb with expected receiver kinds" do
      app_findings = findings.select { |finding| finding.file == app_file }

      expect(app_findings.size).to eq(4)

      direct, aliased, decoy, param = app_findings

      # (a) direct HTTP.fetch(url)
      expect(direct.line).to eq(8)
      expect(direct.column).to eq(4)
      expect(direct.source_range).to be_a(Parser::Source::Range)
      expect(direct.source_range.source).to eq("HTTP.fetch(url)")
      expect(direct.receiver.source).to eq("HTTP")
      expect(direct.receiver.kind).to eq(:constant)

      # (b) client = HTTP; client.fetch(url)
      expect(aliased.line).to eq(13)
      expect(aliased.column).to eq(4)
      expect(aliased.source_range.source).to eq("client.fetch(url)")
      expect(aliased.receiver.source).to eq("client")
      expect(aliased.receiver.kind).to eq(:local_variable)

      # (c) decoy hash.fetch(:key)
      expect(decoy.line).to eq(18)
      expect(decoy.column).to eq(4)
      expect(decoy.source_range.source).to eq("hash.fetch(:key)")
      expect(decoy.receiver.source).to eq("hash")
      expect(decoy.receiver.kind).to eq(:local_variable)

      # (d) unknown receiver method parameter http.fetch(url)
      expect(param.line).to eq(22)
      expect(param.column).to eq(4)
      expect(param.source_range.source).to eq("http.fetch(url)")
      expect(param.receiver.source).to eq("http")
      expect(param.receiver.kind).to eq(:local_variable)
    end
  end

  describe "#scan receiver classifications and directory skipping" do
    it "classifies :other and :none receivers and skips vendor and .git directories" do
      Dir.mktmpdir do |tmpdir|
        FileUtils.mkdir_p(File.join(tmpdir, "lib"))
        FileUtils.mkdir_p(File.join(tmpdir, "vendor/bundle"))
        FileUtils.mkdir_p(File.join(tmpdir, ".git/hooks"))

        File.write(File.join(tmpdir, "lib/sample.rb"), <<~RUBY)
          build_client.fetch("https://example.com")
          fetch("https://example.com")
        RUBY
        File.write(File.join(tmpdir, "vendor/bundle/dep.rb"), 'HTTP.fetch("ignored")')
        init_git_repo(tmpdir)
        File.write(File.join(tmpdir, ".git/hooks/hook.rb"), 'HTTP.fetch("ignored")')

        scanner = described_class.new(tmpdir)
        findings = scanner.scan(:fetch)

        expect(scanner.scanned_files).to eq([File.join(tmpdir, "lib/sample.rb")])
        expect(findings.size).to eq(2)

        other_finding, none_finding = findings

        expect(other_finding.receiver.source).to eq("build_client")
        expect(other_finding.receiver.kind).to eq(:other)
        expect(other_finding.line).to eq(1)

        expect(none_finding.receiver.source).to be_nil
        expect(none_finding.receiver.kind).to eq(:none)
        expect(none_finding.line).to eq(2)
      end
    end
  end

  describe "#scan with MigrationRule confidence matching" do
    around do |example|
      Dir.mktmpdir("rubifix-scanner-conf-") do |tmpdir|
        @demo_repo_copy = create_fresh_demo_repo(File.join(tmpdir, "demo_repo"))
        example.run
      end
    end

    let(:demo_repo_path) { @demo_repo_copy }
    let(:app_file) { File.join(demo_repo_path, "lib/app.rb") }
    let(:rule) do
      Rubifix::MigrationRule.new(
        type: :rename,
        old_receiver: "HTTP",
        old_method: "fetch",
        new_method: "request"
      )
    end

    it "assigns :high, :medium, and :low/:needs_review on demo_repo/lib/app.rb" do
      scanner = described_class.new(demo_repo_path)
      findings = scanner.scan(rule).select { |finding| finding.file == app_file }

      expect(findings.size).to eq(4)

      direct, aliased, decoy, param = findings

      expect(direct.confidence).to eq(:high)
      expect(direct.status).to eq(:applicable)
      expect(direct.selector_range.source).to eq("fetch")

      expect(aliased.confidence).to eq(:medium)
      expect(aliased.status).to eq(:applicable)
      expect(aliased.selector_range.source).to eq("fetch")

      expect(decoy.confidence).to eq(:low)
      expect(decoy.status).to eq(:needs_review)

      expect(param.confidence).to eq(:low)
      expect(param.status).to eq(:needs_review)
    end

    it "resets lvar bindings across method scopes and upon reassignment" do
      Dir.mktmpdir do |tmpdir|
        File.write(File.join(tmpdir, "scoped.rb"), <<~RUBY)
          def first
            client = HTTP
            client.fetch("a")
            client = OtherClient
            client.fetch("b")
          end

          def second
            client.fetch("c")
          end
        RUBY
        init_git_repo(tmpdir)

        findings = described_class.new(tmpdir).scan(rule)

        expect(findings.map(&:confidence)).to eq(%i[medium low low])
        expect(findings.map(&:status)).to eq(%i[applicable needs_review needs_review])
      end
    end

    it "handles safe-navigation (&.) calls with the same confidence rules" do
      Dir.mktmpdir do |tmpdir|
        File.write(File.join(tmpdir, "safe_nav.rb"), <<~RUBY)
          def direct_safe(url)
            HTTP&.fetch(url)
          end

          def alias_safe(url)
            client = HTTP
            client&.fetch(url)
          end

          def param_safe(http, url)
            http&.fetch(url)
          end
        RUBY
        init_git_repo(tmpdir)

        findings = described_class.new(tmpdir).scan(rule)

        expect(findings.size).to eq(3)
        expect(findings.map { |f| f.receiver.source }).to eq(%w[HTTP client http])
        expect(findings.map(&:confidence)).to eq(%i[high medium low])
        expect(findings.map(&:status)).to eq(%i[applicable applicable needs_review])
      end
    end

    it "requires :medium assignments to be single, straight-line, and preceding the call" do
      Dir.mktmpdir do |tmpdir|
        File.write(File.join(tmpdir, "confidence_cases.rb"), <<~RUBY)
          def conditional_reassignment(cond)
            client = HTTP
            client = OtherClient if cond
            client.fetch("a")
          end

          def reassigned_before_call
            client = HTTP
            client = OtherClient
            client.fetch("b")
          end

          def assigned_inside_block_used_outside
            1.times { client = HTTP }
            client.fetch("c")
          end

          def reassigned_after_call
            client = HTTP
            client.fetch("d")
            client = OtherClient
          end

          def parameter_named_client(client)
            client.fetch("e")
          end

          def conditional_only(cond)
            if cond
              client = HTTP
              client.fetch("f")
            end
          end

          def conditional_second_same_const(cond)
            client = HTTP
            client = HTTP if cond
            client.fetch("g")
          end
        RUBY
        init_git_repo(tmpdir)

        findings = described_class.new(tmpdir).scan(rule)

        expect(findings.size).to eq(7)
        expect(findings.map(&:confidence)).to eq(%i[low low low medium low low low])
        expect(findings.map(&:status)).to eq(
          %i[needs_review needs_review needs_review applicable needs_review needs_review needs_review]
        )
      end
    end
  end

  describe "git repo validation, git ls-files, and syntax error resilience" do
    let(:rule) do
      Rubifix::MigrationRule.new(
        type: :rename,
        old_receiver: "HTTP",
        old_method: "fetch",
        new_method: "request"
      )
    end

    it "rejects a non-git directory with a clear error" do
      Dir.mktmpdir do |tmpdir|
        expect do
          described_class.new(tmpdir).scan(rule)
        end.to raise_error(Rubifix::RepoScanner::Error, /not a git repository/i)
      end
    end

    it "rejects a subdirectory path that is not the git repository root" do
      Dir.mktmpdir do |tmpdir|
        FileUtils.mkdir_p(File.join(tmpdir, "lib"))
        File.write(File.join(tmpdir, "lib/a.rb"), 'HTTP.fetch("a")')
        init_git_repo(tmpdir)

        expect do
          described_class.new(File.join(tmpdir, "lib")).scan(rule)
        end.to raise_error(Rubifix::RepoScanner::Error, /root|toplevel|subdirectory/i)
      end
    end

    it "refuses a dirty working tree unless allow_dirty is true and skips untracked files" do
      Dir.mktmpdir do |tmpdir|
        File.write(File.join(tmpdir, "tracked.rb"), 'HTTP.fetch("tracked")')
        init_git_repo(tmpdir)

        File.write(File.join(tmpdir, "untracked.rb"), 'HTTP.fetch("untracked")')

        expect do
          described_class.new(tmpdir).scan(rule)
        end.to raise_error(Rubifix::RepoScanner::Error, /dirty/i)

        findings = nil
        scanner = described_class.new(tmpdir, allow_dirty: true)
        expect do
          findings = scanner.scan(rule)
        end.to output(/dirty/i).to_stderr

        expect(scanner.scanned_files).to eq([File.join(tmpdir, "tracked.rb")])
        expect(findings.size).to eq(1)
      end
    end

    it "records files with Parser::SyntaxError in skipped_files and excludes them from scanned_files" do
      Dir.mktmpdir do |tmpdir|
        File.write(File.join(tmpdir, "valid.rb"), 'HTTP.fetch("ok")')
        File.write(File.join(tmpdir, "broken.rb"), "def broken(\n  HTTP.fetch('bad')\n")
        init_git_repo(tmpdir)

        scanner = described_class.new(tmpdir)
        findings = scanner.scan(rule)

        expect(findings.size).to eq(1)
        expect(scanner.scanned_files).to eq([File.join(tmpdir, "valid.rb")])
        expect(scanner.skipped_files.size).to eq(1)
        expect(scanner.skipped_files.first.file).to eq(File.join(tmpdir, "broken.rb"))
        expect(scanner.skipped_files.first.reason).not_to be_empty
      end
    end
  end
end
