# frozen_string_literal: true

require "spec_helper"

RSpec.describe Rubifix::CLI do
  it "prints the provided repo, changelog, and default provider/model" do
    expect do
      described_class.start(["--repo", "/tmp/demo", "--changelog", "CHANGELOG.md"])
    end.to output(
      <<~OUTPUT
        repo: /tmp/demo
        changelog: CHANGELOG.md
        provider: ollama
        model: llama3
      OUTPUT
    ).to_stdout
  end

  it "prints custom provider and model options when given" do
    expect do
      described_class.start(
        [
          "--repo", "/tmp/demo",
          "--changelog", "CHANGELOG.md",
          "--provider", "anthropic",
          "--model", "claude-3-5-sonnet"
        ]
      )
    end.to output(
      <<~OUTPUT
        repo: /tmp/demo
        changelog: CHANGELOG.md
        provider: anthropic
        model: claude-3-5-sonnet
      OUTPUT
    ).to_stdout
  end
end
