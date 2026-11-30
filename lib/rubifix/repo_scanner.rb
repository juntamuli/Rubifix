# frozen_string_literal: true

require "open3"
require "set"

module Rubifix
  # Scans tracked Ruby files in a git repository root to locate `send`/`csend` AST nodes.
  class RepoScanner
    class Error < StandardError; end

    Receiver = Data.define(:source, :kind)
    SkippedFile = Data.define(:file, :reason)
    Finding = Data.define(
      :file,
      :line,
      :column,
      :source_range,
      :selector_range,
      :receiver,
      :confidence,
      :status
    )

    attr_reader :repo_path, :scanned_files, :skipped_files

    def initialize(repo_path, allow_dirty: false)
      @repo_path = File.expand_path(repo_path)
      raise Error, "#{@repo_path} is not a git repository" unless Dir.exist?(@repo_path)

      @allow_dirty = allow_dirty
      @scanned_files = []
      @skipped_files = []
      validate_git_root!
    end

    def validate_clean_working_tree!
      check_dirty_working_tree!
    end

    def scan(target)
      check_dirty_working_tree!

      rule, target_method = resolve_target(target)
      @scanned_files = []
      @skipped_files = []
      findings = []

      ruby_files.each do |file|
        file_findings = scan_file(file, target_method, rule)
        @scanned_files << file
        findings.concat(file_findings)
      rescue Parser::SyntaxError => e
        @skipped_files << SkippedFile.new(file: file, reason: e.message)
      end

      findings
    end

    private

    def validate_git_root!
      stdout, _stderr, status = Open3.capture3("git", "rev-parse", "--show-toplevel", chdir: @repo_path)
      raise Error, "#{@repo_path} is not a git repository" unless status.success?

      toplevel = File.realpath(stdout.strip)
      return if File.realpath(@repo_path) == toplevel

      raise Error, "#{@repo_path} is a subdirectory; repo_path must equal git repository root (#{toplevel})"
    end

    def check_dirty_working_tree!
      stdout, stderr, status = Open3.capture3("git", "status", "--porcelain", chdir: @repo_path)
      raise Error, "git status failed in #{@repo_path}: #{stderr.strip}" unless status.success?
      return if stdout.strip.empty?

      if @allow_dirty
        warn "Warning: working tree in #{@repo_path} is dirty (--allow-dirty)"
      else
        raise Error, "Working tree in #{@repo_path} is dirty. Commit/stash changes or pass --allow-dirty."
      end
    end

    def resolve_target(target)
      if target.is_a?(MigrationRule)
        [target, target.old_method.to_sym]
      else
        [nil, target.to_sym]
      end
    end

    def ruby_files
      stdout, stderr, status = Open3.capture3("git", "ls-files", "-z", "*.rb", chdir: @repo_path)
      raise Error, "git ls-files failed in #{@repo_path}: #{stderr.strip}" unless status.success?

      stdout.split("\0").filter_map do |rel_path|
        next if rel_path.empty?
        next if rel_path.split("/").include?("vendor")

        File.join(@repo_path, rel_path)
      end.sort
    end

    def scan_file(file, target_method, rule)
      source = File.binread(file).force_encoding(Encoding::UTF_8)
      buffer = Parser::Source::Buffer.new(file, source: source)
      ast = Rubifix.build_parser.parse(buffer)
      return [] unless ast

      collector = SendCollector.new(file, target_method, rule)
      collector.process(ast)
      collector.findings
    end

    # AST processor that collects matching `send`/`csend` nodes and tracks local variable scope.
    class SendCollector < Parser::AST::Processor
      ARG_TYPES = %i[arg optarg restarg kwarg kwoptarg kwrestarg blockarg shadowarg].freeze
      AssignmentState = Struct.new(:count, :straight_line, :matches_target, keyword_init: true)

      attr_reader :findings

      def initialize(file, target_method, rule)
        super()
        @file = file
        @target_method = target_method
        @rule = rule
        @target_receiver = normalize_constant(rule&.old_receiver)
        @scope_stack = [{}]
        @non_straight_line_depth = 0
        @findings = []
      end

      def on_def(node)
        with_isolated_scope { super }
      end

      def on_defs(node)
        receiver_node, _name, args_node, body_node = *node
        process(receiver_node)
        with_isolated_scope do
          process(args_node)
          process(body_node)
        end
        node
      end

      def on_class(node)
        with_isolated_scope { super }
      end

      def on_module(node)
        with_isolated_scope { super }
      end

      def on_sclass(node)
        with_isolated_scope { super }
      end

      def on_if(node)
        with_non_straight_line { super }
      end

      def on_case(node)
        with_non_straight_line { super }
      end

      def on_while(node)
        with_non_straight_line { super }
      end

      def on_until(node)
        with_non_straight_line { super }
      end

      def on_while_post(node)
        with_non_straight_line { super }
      end

      def on_until_post(node)
        with_non_straight_line { super }
      end

      def on_for(node)
        with_non_straight_line { super }
      end

      def on_rescue(node)
        with_non_straight_line { super }
      end

      def on_resbody(node)
        with_non_straight_line { super }
      end

      def on_ensure(node)
        with_non_straight_line { super }
      end

      def on_or_asgn(node)
        with_non_straight_line { super }
      end

      def on_and_asgn(node)
        with_non_straight_line { super }
      end

      def on_op_asgn(node)
        with_non_straight_line { super }
      end

      def on_block(node)
        send_node, args_node, body_node = *node
        process(send_node)
        with_block_scope(args_node) do
          process(args_node)
          process(body_node)
        end
        node
      end

      def on_numblock(node)
        send_node, _count, body_node = *node
        process(send_node)
        with_block_scope(nil) { process(body_node) }
        node
      end

      def on_itblock(node)
        send_node, _count, body_node = *node
        process(send_node)
        with_block_scope(nil) { process(body_node) }
        node
      end

      def on_lvasgn(node)
        var_name, rhs = *node
        process(rhs) if rhs
        record_assignment(var_name, rhs)
        node
      end

      def on_send(node)
        handle_call_node(node)
        super
      end

      def on_csend(node)
        handle_call_node(node)
        super
      end

      private

      def handle_call_node(node)
        receiver_node, method_name, = *node
        return unless method_name == @target_method

        expr = node.loc.expression
        confidence, status = classify_match(receiver_node)

        @findings << Finding.new(
          file: @file,
          line: expr.line,
          column: expr.column,
          source_range: expr,
          selector_range: node.loc.selector,
          receiver: build_receiver(receiver_node),
          confidence: confidence,
          status: status
        )
      end

      def record_assignment(var_name, rhs)
        straight_line = @non_straight_line_depth.zero?
        matches_target = straight_line && @target_receiver && constant_name(rhs) == @target_receiver
        scope = @scope_stack.last
        state = scope[var_name]

        if state
          state.count += 1
          state.straight_line = false unless straight_line
          state.matches_target = false
        else
          scope[var_name] = AssignmentState.new(
            count: 1,
            straight_line: straight_line,
            matches_target: matches_target
          )
        end
      end

      def with_isolated_scope
        prev_depth = @non_straight_line_depth
        @non_straight_line_depth = 0
        @scope_stack.push({})
        yield
      ensure
        @scope_stack.pop
        @non_straight_line_depth = prev_depth
      end

      def with_non_straight_line
        @non_straight_line_depth += 1
        yield
      ensure
        @non_straight_line_depth -= 1
      end

      def with_block_scope(args_node)
        shadowed = extract_arg_names(args_node).to_set
        child_scope = @scope_stack.last.dup
        shadowed.each { |name| child_scope.delete(name) }

        @scope_stack.push(child_scope)
        with_non_straight_line { yield }
      ensure
        @scope_stack.pop
        child_scope&.each do |var_name, state|
          @scope_stack.last[var_name] = state unless shadowed.include?(var_name)
        end
      end

      def extract_arg_names(node)
        return [] unless node.is_a?(Parser::AST::Node)

        names = []
        names << node.children[0] if ARG_TYPES.include?(node.type) && node.children[0].is_a?(Symbol)
        node.children.each { |child| names.concat(extract_arg_names(child)) }
        names
      end

      def classify_match(receiver_node)
        return [nil, nil] unless @rule

        if @target_receiver && constant_name(receiver_node) == @target_receiver
          [:high, :applicable]
        elsif medium_confidence_lvar?(receiver_node)
          [:medium, :applicable]
        else
          [:low, :needs_review]
        end
      end

      def medium_confidence_lvar?(receiver_node)
        return false unless @target_receiver && receiver_node&.type == :lvar

        state = @scope_stack.last[receiver_node.children[0]]
        return false unless state

        state.count == 1 && state.straight_line && state.matches_target
      end

      def build_receiver(receiver_node)
        return Receiver.new(source: nil, kind: :none) if receiver_node.nil?

        kind = case receiver_node.type
               when :const then :constant
               when :lvar then :local_variable
               else :other
               end

        Receiver.new(
          source: receiver_node.loc.expression.source,
          kind: kind
        )
      end

      def constant_name(node)
        return nil unless node.is_a?(Parser::AST::Node) && node.type == :const

        parent, name = *node
        return name.to_s if parent.nil? || parent.type == :cbase

        parent_name = constant_name(parent)
        parent_name ? "#{parent_name}::#{name}" : nil
      end

      def normalize_constant(name)
        return nil if name.nil? || name.to_s.empty?

        name.to_s.delete_prefix("::")
      end
    end
  end
end
