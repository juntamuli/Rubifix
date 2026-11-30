# frozen_string_literal: true

require "fileutils"
require "open3"
require "timeout"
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
    expect(result.failures).to match(
      [
        a_hash_including(
          id: a_string_including("failing_spec.rb"),
          description: a_string_including("fails intentionally"),
          message: a_string_including("expected: 2")
        )
      ]
    )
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

  it "treats zero-example runs and outside-example errors as failed even on exit 0" do
    no_tests_result = runner.run(
      @repo_copy,
      command: ["ruby", "-e", 'puts "0 examples, 0 failures"']
    )

    expect(no_tests_result.exit_status).to eq(0)
    expect(no_tests_result.no_tests?).to be(true)
    expect(no_tests_result.passed?).to be(false)

    outside_err_result = runner.run(
      @repo_copy,
      command: ["ruby", "-e", 'puts "1 example, 0 failures, 1 error occurred outside of examples"']
    )

    expect(outside_err_result.exit_status).to eq(0)
    expect(outside_err_result.summary.errors_outside_examples).to eq(1)
    expect(outside_err_result.passed?).to be(false)
  end

  it "works when required outside Bundler without bundle exec" do
    lib_dir = File.expand_path("../../lib", __dir__)
    script = 'result = Rubifix::TestRunner.new.run(".", command: ["ruby", "-e", "puts \"1 example, 0 failures\""]); exit(result.passed? ? 0 : 1)'

    _stdout, stderr, status = Bundler.with_unbundled_env do
      Open3.capture3("ruby", "-I#{lib_dir}", "-rrubifix/test_runner", "-e", script, chdir: @repo_copy)
    end

    expect(status.exitstatus).to eq(0), "Expected unbundled run to succeed, stderr: #{stderr}"
  end

  it "joins and kills reader threads on timeout when a background child holds the pipe open" do
    pid_file = File.join(@repo_copy, "bg_child.pid")
    script = <<~RUBY
      STDOUT.sync = true
      puts "before-timeout"
      pid = spawn("ruby", "-e", "sleep 10", pgroup: true)
      File.write(#{pid_file.inspect}, pid.to_s)
      Process.detach(pid)
      sleep 10
    RUBY

    result = Timeout.timeout(3.0) do
      runner.run(@repo_copy, timeout: 0.2, command: ["ruby", "-e", script])
    end

    expect(result.timed_out?).to be(true)
    expect(result.passed?).to be(false)
    expect(result.raw_output).to include("before-timeout")
  ensure
    begin
      if File.exist?(pid_file)
        pid = File.read(pid_file).to_i
        Process.kill("KILL", -pid) if pid.positive?
      end
    rescue Errno::ESRCH
      nil
    end
  end

  it "records termsig when signaled and truncates raw_output keeping head and tail" do
    signaled_result = runner.run(
      @repo_copy,
      command: ["ruby", "-e", 'Process.kill("TERM", Process.pid)']
    )

    expect(signaled_result.passed?).to be(false)
    expect(signaled_result.termsig).to eq(Signal.list["TERM"])

    bounded_runner = described_class.new(max_output_bytes: 200)
    big_script = 'puts "HEAD_MARKER"; puts("x" * 1000); puts "TAIL_MARKER"; puts "1 example, 0 failures"'
    truncated_result = bounded_runner.run(@repo_copy, command: ["ruby", "-e", big_script])

    expect(truncated_result.raw_output.bytesize).to be <= 200
    expect(truncated_result.raw_output).to include("HEAD_MARKER")
    expect(truncated_result.raw_output).to include("TAIL_MARKER")
  end

  it "treats a spec load error as failed" do
    File.write(File.join(@repo_copy, "spec/load_error_spec.rb"), <<~RUBY)
      # frozen_string_literal: true

      require "nonexistent_rubifix_missing_file"
    RUBY

    result = runner.run(@repo_copy)

    expect(result.passed?).to be(false)
    expect(result.summary.errors_outside_examples).to be >= 1
  end
end
