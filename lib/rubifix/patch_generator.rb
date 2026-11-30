# frozen_string_literal: true

require "set"

module Rubifix
  # Generates deterministic in-memory edits for `:rename` rules and validates them.
  class PatchGenerator
    METHOD_NAME_TOKEN_TYPES = %i[tIDENTIFIER tFID].freeze

    Edit = Struct.new(:file, :byte_range, :old_text, :new_text, :finding, keyword_init: true)
    ValidationResult = Data.define(:valid?, :patched_source, :error)

    def generate(rule, findings)
      return [] unless rule.type == :rename

      findings.filter_map do |finding|
        next unless %i[high medium].include?(finding.confidence)
        next unless finding.selector_range

        selector = finding.selector_range
        source = selector.source_buffer.source

        Edit.new(
          file: finding.file,
          byte_range: byte_range_for(source, selector),
          old_text: selector.source,
          new_text: rule.new_method.to_s,
          finding: finding
        )
      end
    end

    def apply_in_memory(source, edits)
      return source.dup if edits.empty?

      sorted_edits = edits.sort_by { |edit| edit.byte_range.begin }.reverse
      validate_edit_bounds!(source, sorted_edits)

      binary = source.b
      sorted_edits.each do |edit|
        actual = binary.byteslice(edit.byte_range)
        unless actual == edit.old_text.b
          raise ArgumentError, "Expected #{edit.old_text.inspect} at #{edit.byte_range}, found #{actual.inspect}"
        end

        binary[edit.byte_range] = edit.new_text.b
      end

      binary.force_encoding(source.encoding)
    end

    def validate_edits(source, edits)
      patched = apply_in_memory(source, edits)
      orig_ast, _orig_comments, orig_tokens = tokenize(source, "<original>")
      _new_ast, _new_comments, new_tokens = tokenize(patched, "<patched>")

      error = verify_token_diff(source, orig_ast, orig_tokens, new_tokens, edits)
      ValidationResult.new(valid?: error.nil?, patched_source: patched, error: error)
    rescue ArgumentError => e
      ValidationResult.new(valid?: false, patched_source: nil, error: e.message)
    rescue Parser::SyntaxError => e
      ValidationResult.new(valid?: false, patched_source: patched, error: "Syntax error: #{e.message}")
    end

    def valid_edits?(source, edits)
      validate_edits(source, edits).valid?
    end

    private

    def byte_range_for(source, source_range)
      byte_begin = source[0...source_range.begin_pos].bytesize
      byte_end = byte_begin + source_range.source.bytesize
      byte_begin...byte_end
    end

    def validate_edit_bounds!(source, descending_edits)
      total_bytes = source.bytesize
      previous_begin = nil

      descending_edits.each do |edit|
        range = edit.byte_range
        raise ArgumentError, "Invalid byte range #{range}" if range.begin.negative? || range.end > total_bytes
        raise ArgumentError, "Overlapping edits at #{range}" if previous_begin && range.end > previous_begin

        previous_begin = range.begin
      end
    end

    def tokenize(source, name)
      buffer = Parser::Source::Buffer.new(name, source: source)
      Rubifix.build_parser.tokenize(buffer)
    end

    def verify_token_diff(source, orig_ast, orig_tokens, new_tokens, edits)
      return "Token count changed (#{orig_tokens.size} -> #{new_tokens.size})" unless orig_tokens.size == new_tokens.size

      selector_ranges = collect_selector_ranges(orig_ast)
      edits_by_range = edits.each_with_object({}) { |edit, map| map[edit.byte_range] = edit }
      matched_ranges = Set.new

      orig_tokens.zip(new_tokens).each do |orig_token, new_token|
        orig_type, (orig_val, orig_range) = orig_token
        new_type, (new_val, _new_range) = new_token
        next if orig_type == new_type && orig_val == new_val

        unless METHOD_NAME_TOKEN_TYPES.include?(orig_type) && orig_type == new_type
          return "Non-method token changed: #{orig_type} -> #{new_type}"
        end

        unless selector_ranges.include?([orig_range.begin_pos, orig_range.end_pos])
          return "Changed identifier #{orig_val.inspect} is not a method name"
        end

        byte_range = byte_range_for(source, orig_range)
        edit = edits_by_range[byte_range]
        return "Unexpected token change at #{byte_range}" unless edit
        return "Token mismatch for edit at #{byte_range}" unless orig_val == edit.old_text && new_val == edit.new_text

        matched_ranges << byte_range
      end

      return "Not all edits matched changed method tokens" unless matched_ranges.size == edits_by_range.size

      nil
    end

    def collect_selector_ranges(ast)
      return Set.new unless ast

      collector = SelectorCollector.new
      collector.process(ast)
      collector.ranges
    end

    # Collects character ranges of all `send` selector tokens in an AST.
    class SelectorCollector < Parser::AST::Processor
      attr_reader :ranges

      def initialize
        super()
        @ranges = Set.new
      end

      def on_send(node)
        selector = node.loc.selector
        @ranges << [selector.begin_pos, selector.end_pos] if selector
        super
      end
    end
  end
end
