# frozen_string_literal: true

require "find"

module Rubifix
  # Scans Ruby files in a repository to locate `send` AST nodes matching a method or rule.
  class RepoScanner
    SKIP_DIRS = %w[vendor .git].freeze

    Receiver = Data.define(:source, :kind)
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

    attr_reader :repo_path, :scanned_files

    def initialize(repo_path)
      @repo_path = File.expand_path(repo_path)
      @scanned_files = []
    end

    def scan(target)
      rule, target_method = resolve_target(target)
      @scanned_files = []
      findings = []

      ruby_files.each do |file|
        @scanned_files << file
        findings.concat(scan_file(file, target_method, rule))
      end

      findings
    end

    private

    def resolve_target(target)
      if target.is_a?(MigrationRule)
        [target, target.old_method.to_sym]
      else
        [nil, target.to_sym]
      end
    end

    def ruby_files
      files = []

      Find.find(@repo_path) do |path|
        if File.directory?(path)
          Find.prune if SKIP_DIRS.include?(File.basename(path))
          next
        end

        files << path if File.extname(path) == ".rb"
      end

      files.sort
    end

    def scan_file(file, target_method, rule)
      source = File.read(file)
      buffer = Parser::Source::Buffer.new(file, source: source)
      ast = Rubifix.build_parser.parse(buffer)
      return [] unless ast

      collector = SendCollector.new(file, target_method, rule)
      collector.process(ast)
      collector.findings
    end

    # AST processor that collects matching `send` nodes and tracks local variable scope.
    class SendCollector < Parser::AST::Processor
      ARG_TYPES = %i[arg optarg restarg kwarg kwoptarg kwrestarg blockarg shadowarg].freeze

      attr_reader :findings

      def initialize(file, target_method, rule)
        super()
        @file = file
        @target_method = target_method
        @rule = rule
        @target_receiver = normalize_constant(rule&.old_receiver)
        @scope_stack = [{}]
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

      def on_block(node)
        send_node, args_node, body_node = *node
        process(send_node)
        with_child_scope(args_node) do
          process(args_node)
          process(body_node)
        end
        node
      end

      def on_numblock(node)
        send_node, _count, body_node = *node
        process(send_node)
        with_child_scope(nil) { process(body_node) }
        node
      end

      def on_lvasgn(node)
        var_name, rhs = *node
        process(rhs) if rhs

        if @target_receiver && constant_name(rhs) == @target_receiver
          @scope_stack.last[var_name] = @target_receiver
        else
          @scope_stack.last.delete(var_name)
        end

        node
      end

      def on_send(node)
        receiver_node, method_name, = *node

        if method_name == @target_method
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

        super
      end

      private

      def with_isolated_scope
        @scope_stack.push({})
        yield
      ensure
        @scope_stack.pop
      end

      def with_child_scope(args_node)
        child_scope = @scope_stack.last.dup
        extract_arg_names(args_node).each { |name| child_scope.delete(name) }
        @scope_stack.push(child_scope)
        yield
      ensure
        @scope_stack.pop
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
        elsif @target_receiver && receiver_node&.type == :lvar &&
              @scope_stack.last[receiver_node.children[0]] == @target_receiver
          [:medium, :applicable]
        else
          [:low, :needs_review]
        end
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
