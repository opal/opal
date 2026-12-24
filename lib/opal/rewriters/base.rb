# frozen_string_literal: true

require 'parser'
require 'opal/ast/node'

module Opal
  module Rewriters
    class Base < ::Parser::AST::Processor
      class << self
        attr_accessor :rewrite_mask
      end
      attr_writer :rewrite_mask

      class DummyLocation
        def node=(*)
          # stub
        end

        def expression
          self
        end

        def begin_pos
          0
        end

        def end_pos
          0
        end

        def source
          ''
        end

        def line
          0
        end

        def column
          0
        end

        def last_line
          Float::INFINITY
        end
      end
      DUMMY_LOCATION = DummyLocation.new

      def s(type, *children)
        loc = current_node ? current_node.loc : DUMMY_LOCATION
        ::Opal::AST::Node.new(type, children, location: loc)
      end

      def self.s(type, *children)
        ::Opal::AST::Node.new(type, children, location: DUMMY_LOCATION)
      end

      # For built-in passes, visit only the marked children of common
      # containers. Keep the original array until a child actually changes.
      # Extensions and foreign nodes still use parser's own handlers.
      def process_marked_children(node)
        children = node.children
        changed = nil
        children.each_index do |index|
          child = children[index]
          next unless child.is_a?(AST::Node) && (child.rewrite_mask & @rewrite_mask) != 0

          replacement = process(child)
          next if replacement.equal?(child)

          changed ||= children.dup
          changed[index] = replacement
        end
        # As in #process, even a skipped child clears the current location.
        self.current_node = nil
        changed ? node.updated(nil, changed) : node
      end
      private :process_marked_children

      # For passes with a dedicated visitor, descendants of a fully marked
      # Opal tree need no further checks for extensions or foreign nodes.
      def visit_marked_children(node)
        children = node.children
        changed = nil
        children.each_index do |index|
          child = children[index]
          next unless child.is_a?(AST::Node) && (child.rewrite_mask & @rewrite_mask) != 0

          replacement = visit(child)
          next if replacement.equal?(child)

          changed ||= children.dup
          changed[index] = replacement
        end
        changed ? node.updated(nil, changed) : node
      end
      private :visit_marked_children

      def process_regular_node(node)
        return super unless @rewrite_mask && node.is_a?(AST::Node) && node.rewrite_mask != -1

        process_marked_children(node)
      end

      def on_def(node)
        return super unless @rewrite_mask && node.is_a?(AST::Node) && node.rewrite_mask != -1

        process_marked_children(node)
      end

      def on_defs(node)
        return super unless @rewrite_mask && node.is_a?(AST::Node) && node.rewrite_mask != -1

        process_marked_children(node)
      end

      def on_send(node)
        # DotJsSyntax also calls super with a rewritten property access.
        return super unless @rewrite_mask && node.is_a?(AST::Node) && node.rewrite_mask != -1 && node.type == :send

        process_marked_children(node)
      end

      alias on_begin      process_regular_node
      alias on_if         process_regular_node
      alias on_class      process_regular_node
      alias on_module     process_regular_node
      alias on_iter       process_regular_node
      alias on_zsuper     process_regular_node
      alias on_jscall     on_send
      alias on_jsattr     process_regular_node
      alias on_jsattrasgn process_regular_node
      alias on_kwsplat    process_regular_node

      # Prepends given +node+ to +body+ node.
      #
      # Supports +body+ to be one of:
      # 1. nil                     - empty body
      # 2. s(:begin) / s(:kwbegin) - multiline body
      # 3. s(:anything_else)       - singleline body
      #
      # Returns a new body with +node+ injected as a first statement.
      #
      def prepend_to_body(body, node)
        stmts = stmts_of(node) + stmts_of(body)
        begin_with_stmts(stmts)
      end

      # Appends given +node+ to +body+ node.
      #
      # Supports +body+ to be one of:
      # 1. nil                     - empty body
      # 2. s(:begin) / s(:kwbegin) - multiline body
      # 3. s(:anything_else)       - singleline body
      #
      # Returns a new body with +node+ injected as a last statement.
      #
      def append_to_body(body, node)
        stmts = stmts_of(body) + stmts_of(node)
        begin_with_stmts(stmts)
      end

      def stmts_of(node)
        if node.nil?
          []
        elsif %i[begin kwbegin].include?(node.type)
          node.children
        else
          [node]
        end
      end

      def begin_with_stmts(stmts)
        case stmts.length
        when 0
          nil
        when 1
          stmts[0]
        else
          s(:begin, *stmts)
        end
      end

      # Store the current node for reporting.
      attr_accessor :current_node

      # Intercept the main call and assign current node.
      def process(node)
        return node if @rewrite_mask && node.is_a?(AST::Node) && (node.rewrite_mask & @rewrite_mask).zero?

        self.current_node = node
        super
      ensure
        self.current_node = nil
      end

      # This is called when a rewriting error occurs.
      def error(msg)
        error = ::Opal::RewritingError.new(msg)
        error.location = current_node.loc if current_node
        raise error
      end

      def on_top(node)
        node = process_regular_node(node)
        node.meta[:dynamic_cache_result] = true if @dynamic_cache_result
        node
      end

      # Called when a given transformation is deemed to be dynamic, so
      # that cache is conditionally disabled for a given file.
      def dynamic!
        @dynamic_cache_result = true
      end
    end
  end
end
