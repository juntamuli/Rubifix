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

    def apply(edits)
      branch = generate_branch_name

      with_worktree(branch: branch) do |worktree_path|
        applied_files = write_edits_to_worktree(worktree_path, edits)
        diff = run_git!("diff", chdir: worktree_path)
        block_result = block_given? ? yield(worktree_path, diff, branch) : nil

        ApplyResult.new(
          branch: branch,
          diff: diff,
          applied_files: applied_files,
          block_result: block_result
        )
      end
    end

    private

    def with_worktree(branch:)
      temp_root = Dir.mktmpdir("rubifix-worktree-")
      worktree_path = File.join(temp_root, "repo")
      worktree_created = false

      if branch
        run_git!("worktree", "add", "-b", branch, worktree_path, "HEAD", chdir: @repo_path)
      else
        run_git!("worktree", "add", "--detach", worktree_path, "HEAD", chdir: @repo_path)
      end
      worktree_created = true

      yield(worktree_path)
    ensure
      cleanup_worktree(worktree_path, temp_root, worktree_created)
    end

    def validate_git_repo!
      output = run_git!("rev-parse", "--is-inside-work-tree", chdir: @repo_path)
      raise Error, "#{@repo_path} is not a git work tree" unless output.strip == "true"
    end

    def generate_branch_name
      "rubifix/migration-#{Time.now.utc.strftime('%Y%m%d%H%M%S%L')}"
    end

    def write_edits_to_worktree(worktree_path, edits)
      edits_by_relative_file(edits).map do |relative_path, file_edits|
        target_file = File.join(worktree_path, relative_path)
        source = File.read(target_file)
        validation = @patch_generator.validate_edits(source, file_edits)
        raise Error, "Invalid edits for #{relative_path}: #{validation.error}" unless validation.valid?

        File.write(target_file, validation.patched_source)
        relative_path
      end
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

    def cleanup_worktree(worktree_path, temp_root, worktree_created)
      if worktree_created && worktree_path
        Open3.capture3("git", "worktree", "remove", "--force", worktree_path, chdir: @repo_path)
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
