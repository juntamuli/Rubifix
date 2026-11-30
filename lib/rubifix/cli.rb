# frozen_string_literal: true

require "thor"

module Rubifix
  # Command-line interface for Rubifix.
  class CLI < Thor
    def self.exit_on_failure?
      true
    end

    desc "migrate", "Migrate deprecated API calls in a repository based on a changelog"
    option :repo, type: :string, required: true, desc: "Path to the target git repository"
    option :changelog, type: :string, required: true, desc: "Path to the changelog file"
    option :provider, type: :string, default: "ollama", desc: "LLM provider name"
    option :model, type: :string, default: "llama3", desc: "LLM model name"
    def migrate
      puts "repo: #{options[:repo]}"
      puts "changelog: #{options[:changelog]}"
      puts "provider: #{options[:provider]}"
      puts "model: #{options[:model]}"
    end

    default_task :migrate
  end
end
