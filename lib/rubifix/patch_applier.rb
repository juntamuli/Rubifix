# frozen_string_literal: true

require "fileutils"
require "open3"
require "pathname"
require "tmpdir"

module Rubifix
  # Applies validated edits inside an isolated temporary git worktree on a new branch,
  # and runs pristine baseline checks from HEAD.
  class PatchApplier
    class Error < StandardError; end

    ApplyResult = Data.define(:branch, :diff, :applied_files, :block_result)

    # Manages clean resets, edit applications, and commits inside a single worktree session.
    class Session
      attr_reader :worktree_path, :branch

      def initialize(applier, worktree_path, branch, base_sha)
        @applier = applier
        @worktree_path = worktree_path
        @branch = branch
        @base_sha = base_sha
      end

      def reset!
        @applier.reset_worktree!(@worktree_path, @base_sha)
      end

      def apply_edits(edits)
        reset!
        applied_files = @applier.write_worktree_edits(@worktree_path, edits)
        diff = @applier.diff_worktree(@worktree_path)
        [applied_files, diff]
      end

      def commit!(applied_files)
        return if applied_files.empty?

        @applier.commit_worktree(@worktree_path, applied_files)
      end
    end

    def initialize(repo_path, patch_generator: PatchGenerator.new)
      @repo_path = File.realpath(File.expand_path(repo_path))
      @patch_generator = patch_generator
      validate_git_repo!
    end

    def with_pristine_worktree(&block)
      with_worktree(branch: nil, &block)
    end

    def run_baseline(test_runner: TestRunner.new, **runner_options)
      with_pristine_worktree do |worktree_path|
        test_runner.run(worktree_path, **runner_options)
      end
    end

    def with_retry_session
      branch = generate_branch_name
      base_sha = run_git!("rev-parse", "HEAD", chdir: @repo_path).strip

      with_worktree(branch: branch) do |worktree_path|
        yield(Session.new(self, worktree_path, branch, base_sha))
      end
    end

    def apply(edits)
      with_retry_session do |session|
        applied_files, diff = session.apply_edits(edits)
        session.commit!(applied_files)
        block_result = block_given? ? yield(session.worktree_path, diff, session.branch) : nil

        ApplyResult.new(
          branch: session.branch,
          diff: diff,
          applied_files: applied_files,
          block_result: block_result
        )
      end
    end

    def reset_worktree!(worktree_path, base_sha)
      run_git!("reset", "--hard", base_sha, chdir: worktree_path)
      run_git!("clean", "-fd", chdir: worktree_path)
    end

    def write_worktree_edits(worktree_path, edits)
      edits_by_relative_file(edits).map do |relative_path, file_edits|
        target_file = File.join(worktree_path, relative_path)
        source = File.binread(target_file).force_encoding(Encoding::UTF_8)
        validation = @patch_generator.validate_edits(source, file_edits)
        raise Error, "Invalid edits for #{relative_path}: #{validation.error}" unless validation.valid?

        File.binwrite(target_file, validation.patched_source)
        relative_path
      end
    end

    def diff_worktree(worktree_path)
      run_git!("diff", "--no-color", "--no-ext-diff", chdir: worktree_path)
    end

    def commit_worktree(worktree_path, applied_files)
      run_git!("add", "--", *applied_files, chdir: worktree_path)
      commit_cmd = committer_identity_args(worktree_path) + ["commit", "-m", "Rubifix migration"]
      run_git!(*commit_cmd, chdir: worktree_path)
    end

    private

    def with_worktree(branch:)
      temp_root = Dir.mktmpdir("rubifix-worktree-")
      worktree_path = File.join(temp_root, "repo")
      worktree_created = false
      base_sha = branch ? run_git!("rev-parse", "HEAD", chdir: @repo_path).strip : nil

      if branch
        run_git!("worktree", "add", "-b", branch, worktree_path, "HEAD", chdir: @repo_path)
      else
        run_git!("worktree", "add", "--detach", worktree_path, "HEAD", chdir: @repo_path)
      end
      worktree_created = true

      yield(worktree_path)
    ensure
      cleanup_worktree(worktree_path, temp_root, worktree_created, branch: branch, base_sha: base_sha)
    end

    def validate_git_repo!
      output = run_git!("rev-parse", "--is-inside-work-tree", chdir: @repo_path)
      raise Error, "#{@repo_path} is not a git work tree" unless output.strip == "true"
    end

    def generate_branch_name
      "rubifix/migration-#{Time.now.utc.strftime('%Y%m%d%H%M%S%L')}"
    end

    def committer_identity_args(worktree_path)
      args = []
      args.push("-c", "user.name=Rubifix") unless git_config_present?(worktree_path, "user.name")
      args.push("-c", "user.email=rubifix@localhost") unless git_config_present?(worktree_path, "user.email")
      args
    end

    def git_config_present?(worktree_path, key)
      stdout, _stderr, status = Open3.capture3("git", "config", "--get", key, chdir: worktree_path)
      status.success? && !stdout.strip.empty?
    end

    def edits_by_relative_file(edits)
      repo_root = Pathname.new(@repo_path)

      edits.group_by do |edit|
        file_path = Pathname.new(File.realpath(File.expand_path(edit.file)))
        relative = file_path.relative_path_from(repo_root).to_s
        if relative.start_with?("..") || Pathname.new(relative).absolute?
          raise Error, "Edit path #{edit.file} is outside repository #{@repo_path}"
        end

        relative
      end
    end

    def cleanup_worktree(worktree_path, temp_root, worktree_created, branch: nil, base_sha: nil)
      if worktree_created && worktree_path
        Open3.capture3("git", "worktree", "remove", "--force", worktree_path, chdir: @repo_path)
        Open3.capture3("git", "worktree", "prune", chdir: @repo_path)
      end

      if branch && base_sha
        count_out, _err, status = Open3.capture3("git", "rev-list", "--count", "#{base_sha}..#{branch}", chdir: @repo_path)
        if status.success? && count_out.strip == "0"
          Open3.capture3("git", "branch", "-D", branch, chdir: @repo_path)
        end
      end
    ensure
      FileUtils.rm_rf(temp_root) if temp_root && Dir.exist?(temp_root)
    end

    def run_git!(*args, chdir:)
      stdout, stderr, status = Open3.capture3("git", *args, chdir: chdir)
      return stdout if status.success?

      raise Error, "git #{args.join(' ')} failed (#{status.exitstatus}): #{stderr.strip}"
    end
  end
end
