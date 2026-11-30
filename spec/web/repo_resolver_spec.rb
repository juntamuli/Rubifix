# frozen_string_literal: true

require "fileutils"
require "open3"
require "tmpdir"
require "spec_helper"
require_relative "../../lib/rubifix/web"

RSpec.describe Rubifix::Web::RepoResolver do
  subject(:resolver) { described_class.new }

  around do |example|
    Dir.mktmpdir("rubifix-resolver-") do |tmpdir|
      @tmpdir = tmpdir
      @repo = File.join(tmpdir, "repo")
      create_fresh_demo_repo(@repo)
      example.run
    end
  end

  it "canonicalizes a valid clean git repository with File.realpath" do
    resolved = resolver.resolve(@repo)
    expect(resolved.path).to eq(File.realpath(@repo))
    expect(resolved.cloned_root).to be_nil
  end

  it "rejects path traversal segments" do
    traversal_path = File.join(@repo, "..", "repo")
    expect { resolver.resolve(traversal_path) }.to raise_error(Rubifix::Web::ApiError) do |err|
      expect(err.code).to eq("bad_request")
      expect(err.http_status).to eq(400)
    end
  end

  it "rejects symlink escapes on the repo path" do
    outside = File.join(@tmpdir, "outside")
    create_fresh_demo_repo(outside)
    symlink_repo = File.join(@tmpdir, "repo_link")
    File.symlink(outside, symlink_repo)

    expect { resolver.resolve(symlink_repo) }.to raise_error(Rubifix::Web::ApiError) do |err|
      expect(err.code).to eq("bad_request")
      expect(err.http_status).to eq(400)
    end
  end

  it "rejects intermediate symlink path components" do
    outside_parent = File.join(@tmpdir, "outside_parent")
    nested_repo = File.join(outside_parent, "nested")
    create_fresh_demo_repo(nested_repo)

    link_parent = File.join(@tmpdir, "link_parent")
    File.symlink(outside_parent, link_parent)

    expect { resolver.resolve(File.join(link_parent, "nested")) }.to raise_error(Rubifix::Web::ApiError) do |err|
      expect(err.code).to eq("bad_request")
    end
  end

  it "rejects non-https git URLs" do
    %w[
      http://example.com/org/repo.git
      git://example.com/org/repo.git
      ssh://git@example.com/org/repo.git
      file:///tmp/repo
      git@github.com:org/repo.git
    ].each do |url|
      expect { resolver.resolve(url) }.to raise_error(Rubifix::Web::ApiError) do |err|
        expect(err.code).to eq("bad_request")
      end
    end
  end

  it "raises repo_not_found when path does not exist" do
    expect { resolver.resolve(File.join(@tmpdir, "missing")) }.to raise_error(Rubifix::Web::ApiError) do |err|
      expect(err.code).to eq("repo_not_found")
      expect(err.http_status).to eq(404)
    end
  end

  it "raises not_git for a non-git directory" do
    plain_dir = File.join(@tmpdir, "plain")
    FileUtils.mkdir_p(plain_dir)

    expect { resolver.resolve(plain_dir) }.to raise_error(Rubifix::Web::ApiError) do |err|
      expect(err.code).to eq("not_git")
    end
  end

  it "raises dirty_tree for a dirty working tree unless allow_dirty is true" do
    File.write(File.join(@repo, "lib", "http_client.rb"), "# modified\n")

    expect { resolver.resolve(@repo, allow_dirty: false) }.to raise_error(Rubifix::Web::ApiError) do |err|
      expect(err.code).to eq("dirty_tree")
    end

    resolved = resolver.resolve(@repo, allow_dirty: true)
    expect(resolved.path).to eq(File.realpath(@repo))
  end

  it "clones an https:// URL into a Rubifix-owned temp directory without hitting real network in unit test" do
    allow(Open3).to receive(:capture3).and_wrap_original do |orig, env_or_cmd, *cmd|
      if env_or_cmd.is_a?(Hash) && cmd[0] == "git" && cmd[1] == "clone"
        expect(env_or_cmd["GIT_TERMINAL_PROMPT"]).to eq("0")
        target = cmd.last
        create_fresh_demo_repo(target)
        ["", "", instance_double(Process::Status, success?: true)]
      else
        orig.call(env_or_cmd, *cmd)
      end
    end

    resolved = resolver.resolve("https://example.com/org/demo_repo.git")
    expect(resolved.cloned_root).not_to be_nil
    expect(Dir.exist?(resolved.path)).to be(true)
  ensure
    FileUtils.rm_rf(resolved.cloned_root) if resolved&.cloned_root
  end
end
