# frozen_string_literal: true

require "fileutils"
require "open3"
require "pathname"
require "tmpdir"
require "uri"

module Rubifix
  module Web
    # Validates and resolves local git repository paths and https:// git URLs
    # without executing code from the target repository.
    class RepoResolver
      ResolvedRepo = Data.define(:path, :display_name, :cloned_root)

      MACOS_ROOT_SYMLINKS = %w[/tmp /var].freeze
      URL_PREFIX_REGEX = /\A[A-Za-z][A-Za-z0-9+.-]*:\/\//.freeze

      def initialize(allowed_roots: nil)
        @allowed_roots = allowed_roots&.map { |root| File.realpath(File.expand_path(root)) }
      end

      def resolve(repo_input, allow_dirty: false)
        raw = validate_raw_input!(repo_input)

        if url_input?(raw)
          resolve_git_url(raw)
        else
          resolve_local_path(raw, allow_dirty: allow_dirty)
        end
      end

      private

      def validate_raw_input!(repo_input)
        unless repo_input.is_a?(String)
          raise ApiError.new("bad_request", "repo must be a non-empty string", http_status: 400)
        end

        raw = repo_input.strip
        if raw.empty? || raw.include?("\0")
          raise ApiError.new("bad_request", "repo must be a non-empty valid path or https URL", http_status: 400)
        end

        raw
      end

      def url_input?(raw)
        raw.match?(URL_PREFIX_REGEX) || raw.start_with?("git@", "-")
      end

      def resolve_git_url(raw)
        if raw.start_with?("-") || raw.match?(/\s/)
          raise ApiError.new("bad_request", "Invalid git URL", http_status: 400)
        end

        uri = parse_https_uri!(raw)
        tmpdir = Dir.mktmpdir("rubifix-clone-")
        clone_dir = File.join(tmpdir, "repo")

        _stdout, stderr, status = Open3.capture3(
          { "GIT_TERMINAL_PROMPT" => "0" },
          "git", "clone", "--", uri.to_s, clone_dir
        )

        unless status.success?
          FileUtils.rm_rf(tmpdir)
          raise ApiError.new(
            "repo_not_found",
            "Failed to clone git repository #{uri}: #{stderr.strip}",
            http_status: 404
          )
        end

        real_clone = File.realpath(clone_dir)
        validate_git_repository!(real_clone, allow_dirty: true)
        ResolvedRepo.new(path: real_clone, display_name: uri.to_s, cloned_root: tmpdir)
      rescue ApiError
        raise
      rescue StandardError => e
        FileUtils.rm_rf(tmpdir) if tmpdir && Dir.exist?(tmpdir)
        raise ApiError.new("repo_not_found", "Failed to clone git repository: #{e.message}", http_status: 404)
      end

      def parse_https_uri!(raw)
        uri = URI.parse(raw)
        unless uri.is_a?(URI::HTTPS) && uri.host && !uri.host.strip.empty?
          raise ApiError.new(
            "bad_request",
            "Only https:// git URLs or local directory paths are supported",
            http_status: 400
          )
        end

        uri
      rescue URI::InvalidURIError
        raise ApiError.new("bad_request", "Invalid https:// git URL", http_status: 400)
      end

      def resolve_local_path(raw, allow_dirty:)
        reject_traversal!(raw)

        expanded = File.expand_path(raw)
        unless File.exist?(expanded)
          raise ApiError.new("repo_not_found", "Repository path does not exist: #{raw}", http_status: 404)
        end

        reject_symlinks!(expanded)
        real_path = File.realpath(expanded)
        enforce_allowed_roots!(real_path)

        unless Dir.exist?(real_path)
          raise ApiError.new("not_git", "#{real_path} is not a git repository directory", http_status: 422)
        end

        validate_git_repository!(real_path, allow_dirty: allow_dirty)
        ResolvedRepo.new(path: real_path, display_name: real_path, cloned_root: nil)
      end

      def reject_traversal!(raw)
        segments = raw.split(%r{[/\\]})
        return unless segments.include?("..")

        raise ApiError.new(
          "bad_request",
          "Path traversal ('..') is not allowed in repository path",
          http_status: 400
        )
      end

      def reject_symlinks!(expanded)
        if File.symlink?(expanded) || File.symlink?(File.join(expanded, ".git"))
          raise ApiError.new(
            "bad_request",
            "Symlink repository paths are not allowed",
            http_status: 400
          )
        end

        parts = Pathname.new(expanded).each_filename.to_a
        prefix = expanded.start_with?("/") ? +"" : +"."

        parts.each_with_index do |part, idx|
          prefix = expanded.start_with?("/") ? "#{prefix}/#{part}" : File.join(prefix, part)
          depth = idx + 1
          next if depth == 1 && MACOS_ROOT_SYMLINKS.include?(prefix)
          next unless File.symlink?(prefix)

          raise ApiError.new(
            "bad_request",
            "Symlink path components are not allowed in repository path",
            http_status: 400
          )
        end
      end

      def enforce_allowed_roots!(real_path)
        return unless @allowed_roots

        allowed = @allowed_roots.any? do |root|
          real_path == root || real_path.start_with?("#{root}/")
        end
        return if allowed

        raise ApiError.new(
          "bad_request",
          "Repository path resolves outside allowed roots",
          http_status: 400
        )
      end

      def validate_git_repository!(real_path, allow_dirty:)
        scanner = RepoScanner.new(real_path, allow_dirty: allow_dirty)
        scanner.validate_clean_working_tree!
      rescue RepoScanner::Error => e
        if e.message.include?("is dirty")
          raise ApiError.new("dirty_tree", e.message, http_status: 422)
        end

        raise ApiError.new("not_git", e.message, http_status: 422)
      end
    end
  end
end
