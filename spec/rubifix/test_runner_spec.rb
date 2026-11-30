# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "spec_helper"

RSpec.describe Rubifix::TestRunner do
  subject(:runner) { described_class.new }

  let(:demo_repo_source) { File.expand_path("../../demo_repo", __dir__) }

  around do |example|
    Dir.mktmpdir("rubifix-test-runner-") do |tmpdir|
      @repo_copy = File.join(tmpdir, "demo_repo")
      FileUtils.cp_r(demo_repo_source, @repo_copy)
      example.run
    end
  end

  it "runs a passing baseline suite on the untouched repo copy" do
    result = runner.run_baseline(@repo_copy)

    expect(result.passed?).to be(true)
    expect(result.timed_out?).to be(false)
    expect(result.exit_status).to eq(0)
    expect(result.duration).to be > 0.0
    expect(result.summary.examples).to eq(4)
    expect(result.summary.failures).to eq(0)
    expect(result.summary.pending).to eq(0)
    expect(result.raw_output).to include("4 examples, 0 failures")
  end

  it "captures failures and summary counts when specs fail" do
    File.write(File.join(@repo_copy, "spec/failing_spec.rb"), <<~RUBY)
      # frozen_string_literal: true

      RSpec.describe "Failure" do
        it "fails intentionally" do
          expect(1).to eq(2)
        end
      end
    RUBY

    result = runner.run(@repo_copy)

    expect(result.passed?).to be(false)
    expect(result.timed_out?).to be(false)
    expect(result.exit_status).not_to eq(0)
    expect(result.summary.examples).to eq(5)
    expect(result.summary.failures).to eq(1)
    expect(result.raw_output).to include("5 examples, 1 failure")
  end

  it "terminates timed-out test runs and marks timed_out?" do
    result = runner.run(
      @repo_copy,
      timeout: 0.2,
      command: ["ruby", "-e", "STDOUT.sync = true; puts 'starting'; sleep 5"]
    )

    expect(result.passed?).to be(false)
    expect(result.timed_out?).to be(true)
    expect(result.duration).to be < 3.0
    expect(result.stdout).to include("starting")
  end
end
