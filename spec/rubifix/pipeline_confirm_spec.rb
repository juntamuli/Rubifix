# frozen_string_literal: true

require "fileutils"
require "open3"
require "tmpdir"
require "spec_helper"

RSpec.describe Rubifix::Pipeline, "confirmation callback" do
  let(:two_rule_llm_json) do
    '[' \
      '{"type":"rename","old_receiver":"HTTP","old_method":"fetch","new_method":"request","replacement_note":null},' \
      '{"type":"removed","old_receiver":"HTTP","old_method":"legacy_ping","new_method":null,"replacement_note":"Use HTTP.ping"}' \
      ']'
  end
  let(:fake_llm_client) do
    client = instance_double(Rubifix::LLMClient)
    allow(client).to receive(:complete).and_return(two_rule_llm_json)
    client
  end

  around do |example|
    Dir.mktmpdir("rubifix-pipeline-confirm-") do |tmpdir|
      @tmpdir = tmpdir
      @repo_copy = File.join(tmpdir, "demo_repo")
      @output_dir = File.join(tmpdir, "output")
      @changelog = File.join(tmpdir, "CHANGELOG.md")
      File.write(@changelog, "HTTP.fetch renamed to HTTP.request. HTTP.legacy_ping removed.")
      create_fresh_demo_repo(@repo_copy)
      example.run
    end
  end

  it "emits :confirmation_required and :rules_confirmed and applies only the approved rule subset" do
    events = []
    seen_rules = nil

    result = described_class.run(
      repo: @repo_copy,
      changelog: @changelog,
      output_dir: @output_dir,
      llm_client: fake_llm_client,
      yes: false,
      confirm: lambda { |parse_result|
        seen_rules = parse_result.rules
        [parse_result.rules.first]
      },
      on_event: ->(event) { events << event }
    )

    expect(seen_rules.size).to eq(2)
    expect(result.status).to eq("SUCCESS")
    expect(fake_llm_client).to have_received(:complete).once

    event_types = events.map(&:type)
    parse_idx = event_types.index(:changelog_parsed)
    req_idx = event_types.index(:confirmation_required)
    conf_idx = event_types.index(:rules_confirmed)
    scan_idx = event_types.index(:scan_started)

    expect(parse_idx).to be < req_idx
    expect(req_idx).to be < conf_idx
    expect(conf_idx).to be < scan_idx
    expect(events[conf_idx].data[:rules].size).to eq(1)
  end

  it "finishes with NO CHANGES NEEDED if the confirmation callback approves zero rules" do
    result = described_class.run(
      repo: @repo_copy,
      changelog: @changelog,
      output_dir: @output_dir,
      llm_client: fake_llm_client,
      yes: false,
      confirm: ->(_parse_result) { [] }
    )

    expect(result.status).to eq("NO CHANGES NEEDED")
    expect(result.findings).to eq([])
    expect(File.exist?(result.report_path)).to be(true)
  end
end
