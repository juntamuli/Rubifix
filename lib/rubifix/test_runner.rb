# frozen_string_literal: true

require "open3"

module Rubifix
  # Runs RSpec in a target directory via Open3 with timeout handling and output parsing.
  class TestRunner
    DEFAULT_TIMEOUT = 120
    DEFAULT_COMMAND = %w[bundle exec rspec].freeze
    SUMMARY_REGEX = /(\d+)\s+examples?,\s+(\d+)\s+failures?(?:,\s+(\d+)\s+pending)?/.freeze

    Summary = Data.define(:examples, :failures, :pending)
    TestResult = Data.define(
      :passed?,
      :summary,
      :exit_status,
      :duration,
      :stdout,
      :stderr,
      :raw_output,
      :timed_out?
    )

    def run_baseline(repo_path, timeout: DEFAULT_TIMEOUT, command: DEFAULT_COMMAND)
      run(repo_path, timeout: timeout, command: command)
    end

    def run(dir, timeout: DEFAULT_TIMEOUT, command: DEFAULT_COMMAND)
      target_dir = File.expand_path(dir)
      started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      stdout, stderr, exit_status, timed_out = execute_with_timeout(target_dir, command, timeout)
      duration = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at
      raw_output = combine_output(stdout, stderr)

      TestResult.new(
        passed?: !timed_out && exit_status == 0,
        summary: parse_summary(raw_output),
        exit_status: exit_status,
        duration: duration,
        stdout: stdout,
        stderr: stderr,
        raw_output: raw_output,
        timed_out?: timed_out
      )
    end

    private

    def execute_with_timeout(dir, command, timeout)
      timed_out = false
      stdout_str = ""
      stderr_str = ""
      status = nil

      Bundler.with_unbundled_env do
        Open3.popen3(*command, chdir: dir, pgroup: true) do |stdin, stdout, stderr, wait_thr|
          stdin.close
          out_thread = Thread.new { stdout.read }
          err_thread = Thread.new { stderr.read }

          if wait_thr.join(timeout)
            status = wait_thr.value
          else
            timed_out = true
            terminate_process_group(wait_thr)
            status = wait_thr.value
          end

          stdout_str = out_thread.value.to_s
          stderr_str = err_thread.value.to_s
        end
      end

      [stdout_str, stderr_str, status&.exitstatus, timed_out]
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

    def parse_summary(output)
      match = output.match(SUMMARY_REGEX)
      return Summary.new(examples: 0, failures: 0, pending: 0) unless match

      Summary.new(
        examples: match[1].to_i,
        failures: match[2].to_i,
        pending: (match[3] || 0).to_i
      )
    end
  end
end
