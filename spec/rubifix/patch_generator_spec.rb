# frozen_string_literal: true

require "spec_helper"

RSpec.describe Rubifix::PatchGenerator do
  subject(:generator) { described_class.new }

  let(:demo_repo_path) { File.expand_path("../../demo_repo", __dir__) }
  let(:app_file) { File.join(demo_repo_path, "lib/app.rb") }
  let(:rename_rule) do
    Rubifix::MigrationRule.new(
      type: :rename,
      old_receiver: "HTTP",
      old_method: "fetch",
      new_method: "request"
    )
  end

  describe "#generate and in-memory validation against demo_repo" do
    let(:findings) { Rubifix::RepoScanner.new(demo_repo_path).scan(rename_rule) }
    let(:edits) { generator.generate(rename_rule, findings) }

    it "generates deterministic edits only for :high and :medium findings" do
      expect(edits.size).to eq(2)
      expect(edits.map(&:file).uniq).to eq([app_file])

      direct_edit, alias_edit = edits

      expect(direct_edit.old_text).to eq("fetch")
      expect(direct_edit.new_text).to eq("request")
      expect(direct_edit.byte_range).to be_a(Range)
      expect(direct_edit.finding.confidence).to eq(:high)

      expect(alias_edit.old_text).to eq("fetch")
      expect(alias_edit.new_text).to eq("request")
      expect(alias_edit.byte_range).to be_a(Range)
      expect(alias_edit.finding.confidence).to eq(:medium)
    end

    it "validates in-memory edits so patched source parses and only renames method tokens" do
      original_source = File.read(app_file)
      result = generator.validate_edits(original_source, edits)

      expect(result.valid?).to be(true)
      expect(result.error).to be_nil
      expect(result.patched_source).to include("HTTP.request(url)")
      expect(result.patched_source).to include("client.request(url)")
      expect(result.patched_source).to include("hash.fetch(:key)")
      expect(result.patched_source).to include("http.fetch(url)")

      # Original file on disk must remain untouched
      expect(File.read(app_file)).to eq(original_source)
    end

    it "does not generate deterministic edits for :removed rules" do
      removed_rule = Rubifix::MigrationRule.new(
        type: :removed,
        old_receiver: "HTTP",
        old_method: "fetch",
        replacement_note: "Use HTTP.request instead"
      )

      expect(generator.generate(removed_rule, findings)).to eq([])
    end
  end

  describe "#validate_edits failure cases" do
    let(:source) { File.read(app_file) }

    it "rejects edits that produce invalid Ruby syntax" do
      findings = Rubifix::RepoScanner.new(demo_repo_path).scan(rename_rule)
      bad_rule = Rubifix::MigrationRule.new(
        type: :rename,
        old_receiver: "HTTP",
        old_method: "fetch",
        new_method: "123_invalid"
      )
      bad_edits = generator.generate(bad_rule, findings)

      result = generator.validate_edits(source, bad_edits)

      expect(result.valid?).to be(false)
      expect(result.error).to match(/Syntax error|Token count changed/)
    end

    it "rejects edits that touch a non-method token such as a constant or argument" do
      const_offset = source.index("HTTP")
      const_edit = described_class::Edit.new(
        file: app_file,
        byte_range: const_offset...(const_offset + 4),
        old_text: "HTTP",
        new_text: "Client",
        finding: nil
      )

      expect(generator.valid_edits?(source, [const_edit])).to be(false)

      arg_offset = source.index("(url)") + 1
      arg_edit = described_class::Edit.new(
        file: app_file,
        byte_range: arg_offset...(arg_offset + 3),
        old_text: "url",
        new_text: "uri",
        finding: nil
      )

      expect(generator.valid_edits?(source, [arg_edit])).to be(false)
    end
  end
end
