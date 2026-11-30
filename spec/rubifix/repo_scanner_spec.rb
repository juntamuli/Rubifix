# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe Rubifix::RepoScanner do
  describe "#scan on demo_repo" do
    let(:demo_repo_path) { File.expand_path("../../demo_repo", __dir__) }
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
    let(:demo_repo_path) { File.expand_path("../../demo_repo", __dir__) }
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

        findings = described_class.new(tmpdir).scan(rule)

        expect(findings.map(&:confidence)).to eq(%i[medium low low])
        expect(findings.map(&:status)).to eq(%i[applicable needs_review needs_review])
      end
    end
  end
end
