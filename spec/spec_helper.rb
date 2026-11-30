# frozen_string_literal: true

require "fileutils"
require "open3"
require_relative "../lib/rubifix"

module DemoRepoFixture
  DEMO_REPO_SOURCE = File.expand_path("../demo_repo", __dir__)

  def create_fresh_demo_repo(target_dir)
    FileUtils.mkdir_p(target_dir)
    Dir.children(DEMO_REPO_SOURCE).each do |entry|
      next if entry == ".git"

      FileUtils.cp_r(File.join(DEMO_REPO_SOURCE, entry), File.join(target_dir, entry))
    end

    [
      ["git", "init", "-b", "main"],
      ["git", "config", "user.name", "Rubifix Test"],
      ["git", "config", "user.email", "test@example.com"],
      ["git", "add", "."],
      ["git", "commit", "-m", "Initial demo_repo commit"]
    ].each do |cmd|
      _out, err, status = Open3.capture3(*cmd, chdir: target_dir)
      raise "#{cmd.join(' ')} failed: #{err}" unless status.success?
    end

    target_dir
  end
end

RSpec.configure do |config|
  config.include DemoRepoFixture

  demo_repo_path = DemoRepoFixture::DEMO_REPO_SOURCE
  initial_demo_branches = nil

  config.before(:suite) do
    stdout, stderr, status = Open3.capture3("git", "-C", demo_repo_path, "branch", "--list")
    raise "Failed to inspect demo_repo branches before suite: #{stderr}" unless status.success?

    initial_demo_branches = stdout
  end

  config.after(:suite) do
    stdout, stderr, status = Open3.capture3("git", "-C", demo_repo_path, "branch", "--list")
    raise "Failed to inspect demo_repo branches after suite: #{stderr}" unless status.success?

    if stdout != initial_demo_branches
      raise "Spec suite modified demo_repo branches!\nBefore:\n#{initial_demo_branches}\nAfter:\n#{stdout}"
    end
  end

  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  config.shared_context_metadata_behavior = :apply_to_host_groups
end
