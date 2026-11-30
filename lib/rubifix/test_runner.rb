# frozen_string_literal: true

require "bundler"
require "fileutils"
require "json"
require "open3"
require "tmpdir"

module Rubifix
  # Runs RSpec in a target directory via Open3 with timeout handling, JSON parsing, and output bounds.
  class TestRunner
    DEFAULT_TIMEOUT = 120
    DEFAULT_COMMAND = %w[bundle exec rspec].freeze
    DEFAULT_MAX_OUTPUT_BYTES = 65_536
    READER_JOIN_TIMEOUT = 1.0
    SUMMARY_REGEX = /(\d+)\s+examples?,\s+(\d+)\s+failures?(?:,\s+(\d+)\s+pending)?/.freeze
    OUTSIDE_ERROR_REGEX = /(\d+)\s+errors?\s+occurred\s+outside\s+of\s+examples/.freeze

    Summary = Data.define(:examples, :failures, :pending, :errors_outside_examples)
    TestResult = Data.define(
      :passed?,
      :no_tests?,
      :summary,
      :failures,
      :exit_status,
      :termsig,
      :duration,
      :stdout,
      :stderr,
      :raw_output,
      :timed_out?
    )

    CANCEL_POLL_INTERVAL = 0.15

    def initialize(max_output_bytes: DEFAULT_MAX_OUTPUT_BYTES, cancel_check: nil)
      @max_output_bytes = max_output_bytes
      @cancel_check = cancel_check
    end

    def run_baseline(repo_path, timeout: DEFAULT_TIMEOUT, command: DEFAULT_COMMAND, max_output_bytes: @max_output_bytes)
      run(repo_path, timeout: timeout, command: command, max_output_bytes: max_output_bytes)
    end

    def run(dir, timeout: DEFAULT_TIMEOUT, command: DEFAULT_COMMAND, max_output_bytes: @max_output_bytes)
      target_dir = File.expand_path(dir)
      started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      with_optional_json_report(command) do |exec_command, json_path|
        stdout, stderr, status, timed_out = execute_with_timeout(target_dir, exec_command, timeout)
        duration = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at

        full_raw = combine_output(stdout, stderr)
        json_data = read_json_report(json_path)
        summary = build_summary(full_raw, json_data)
        failures = extract_failures(json_data)
        exit_status = status&.exitstatus
        termsig = status&.termsig
        no_tests = summary.examples.zero?
        passed = !timed_out &&
                 exit_status == 0 &&
                 !no_tests &&
                 summary.failures.zero? &&
                 summary.errors_outside_examples.zero?

        TestResult.new(
          passed?: passed,
          no_tests?: no_tests,
          summary: summary,
          failures: failures,
          exit_status: exit_status,
          termsig: termsig,
          duration: duration,
          stdout: stdout,
          stderr: stderr,
          raw_output: truncate_output(full_raw, max_output_bytes),
          timed_out?: timed_out
        )
      end
    end

    private

    def with_optional_json_report(command)
      return yield(command, nil) unless rspec_command?(command)

      tmp_dir = Dir.mktmpdir("rubifix-rspec-json-")
      json_path = File.join(tmp_dir, "report.json")
      exec_command = [*command, "--format", "progress", "--format", "json", "--out", json_path]
      yield(exec_command, json_path)
    ensure
      FileUtils.rm_rf(tmp_dir) if tmp_dir && Dir.exist?(tmp_dir)
    end

    def rspec_command?(command)
      command.any? { |arg| File.basename(arg.to_s) == "rspec" }
    end

    def execute_with_timeout(dir, command, timeout)
      timed_out = false
      status = nil
      out_buf = +""
      err_buf = +""

      Bundler.with_unbundled_env do
        Open3.popen3(*command, chdir: dir, pgroup: true) do |stdin, stdout, stderr, wait_thr|
          stdin.close
          out_thread = start_reader(stdout, out_buf)
          err_thread = start_reader(stderr, err_buf)

          status, timed_out = await_process(wait_thr, timeout)

          await_reader(out_thread)
          await_reader(err_thread)
        ensure
          stdout.close unless stdout.closed?
          stderr.close unless stderr.closed?
        end
      end

      [normalize_utf8(out_buf), normalize_utf8(err_buf), status, timed_out]
    end

    def await_process(wait_thr, timeout)
      unless @cancel_check
        if wait_thr.join(timeout)
          return [wait_thr.value, false]
        end

        terminate_process_group(wait_thr)
        return [wait_thr.value, true]
      end

      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      loop do
        if @cancel_check.call
          terminate_process_group(wait_thr)
          return [wait_thr.value, false]
        end

        remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        if remaining <= 0
          terminate_process_group(wait_thr)
          return [wait_thr.value, true]
        end

        slice = [remaining, CANCEL_POLL_INTERVAL].min
        return [wait_thr.value, false] if wait_thr.join(slice)
      end
    end

    def start_reader(io, buffer)
      buffer.force_encoding(Encoding::BINARY)
      thread = Thread.new do
        loop do
          buffer << io.readpartial(4096)
        end
      rescue EOFError, IOError
        nil
      end
      thread.report_on_exception = false
      thread
    end

    def await_reader(thread)
      return if thread.join(READER_JOIN_TIMEOUT)

      thread.kill
      thread.join(0.5)
    end

    def terminate_process_group(wait_thr)
      pid = wait_thr.pid
      Process.kill("TERM", -pid)
      return if wait_thr.join(1)

      Process.kill("KILL", -pid)
      wait_thr.join(1)
    rescue Errno::ESRCH
      nil
    end

    def combine_output(stdout, stderr)
      [stdout, stderr].reject(&:empty?).join("\n")
    end

    def read_json_report(json_path)
      return nil unless json_path && File.exist?(json_path)

      content = File.read(json_path)
      return nil if content.strip.empty?

      JSON.parse(content)
    rescue JSON::ParserError
      nil
    end

    def build_summary(output, json_data)
      if json_data.is_a?(Hash) && json_data["summary"].is_a?(Hash)
        s = json_data["summary"]
        return Summary.new(
          examples: s["example_count"].to_i,
          failures: s["failure_count"].to_i,
          pending: s["pending_count"].to_i,
          errors_outside_examples: s["errors_outside_of_examples_count"].to_i
        )
      end

      parse_summary(output)
    end

    def parse_summary(output)
      match = output.match(SUMMARY_REGEX)
      outside_match = output.match(OUTSIDE_ERROR_REGEX)
      outside_errors = outside_match ? outside_match[1].to_i : 0

      return Summary.new(examples: 0, failures: 0, pending: 0, errors_outside_examples: outside_errors) unless match

      Summary.new(
        examples: match[1].to_i,
        failures: match[2].to_i,
        pending: (match[3] || 0).to_i,
        errors_outside_examples: outside_errors
      )
    end

    def extract_failures(json_data)
      return [] unless json_data.is_a?(Hash) && json_data["examples"].is_a?(Array)

      json_data["examples"].filter_map do |example|
        next unless example["status"] == "failed"

        {
          id: example["id"],
          description: example["full_description"] || example["description"],
          message: example.dig("exception", "message"),
          backtrace: example.dig("exception", "backtrace") || []
        }
      end
    end

    def truncate_output(text, max_bytes)
      return text if max_bytes.nil? || text.bytesize <= max_bytes

      binary = text.b
      reserve = 48
      if max_bytes <= reserve
        return normalize_utf8(binary.byteslice(0, max_bytes))
      end

      head_bytes = (max_bytes - reserve) / 2
      tail_bytes = max_bytes - reserve - head_bytes
      omitted = binary.bytesize - head_bytes - tail_bytes
      marker = "\n... [truncated #{omitted} bytes] ...\n".b

      if marker.bytesize > max_bytes - head_bytes - tail_bytes
        marker = "\n... [truncated] ...\n".b
        available = [max_bytes - marker.bytesize, 0].max
        head_bytes = available / 2
        tail_bytes = available - head_bytes
      end

      head = binary.byteslice(0, head_bytes) || "".b
      tail = tail_bytes.positive? ? (binary.byteslice(-tail_bytes, tail_bytes) || "".b) : "".b
      normalize_utf8(head + marker + tail)
    end

    def normalize_utf8(bytes)
      bytes.dup.force_encoding(Encoding::UTF_8).scrub
    end
  end
end
