# frozen_string_literal: true

require "parser"

module Rubifix
  VERSION = "0.1.0"

  MigrationRule = Struct.new(
    :type,
    :old_receiver,
    :old_method,
    :new_method,
    :replacement_note,
    keyword_init: true
  )

  def self.build_parser
    parser = parser_class.new
    parser.diagnostics.all_errors_are_fatal = true
    parser.diagnostics.ignore_warnings = true
    parser
  end

  def self.parser_class
    major, minor = RUBY_VERSION.split(".").first(2)
    require "parser/ruby#{major}#{minor}"
    Parser.const_get("Ruby#{major}#{minor}")
  rescue LoadError, NameError
    require "parser/current"
    Parser::CurrentRuby
  end
  private_class_method :parser_class
end

require_relative "rubifix/cli"
require_relative "rubifix/llm_client"
require_relative "rubifix/changelog_parser"
require_relative "rubifix/repo_scanner"
require_relative "rubifix/patch_generator"
require_relative "rubifix/patch_applier"
require_relative "rubifix/test_runner"
require_relative "rubifix/failure_analyzer"
require_relative "rubifix/report_builder"
require_relative "rubifix/pipeline"
