# frozen_string_literal: true

require 'opal/rewriters/base'

module Opal
  module Rewriters
    class DumpArgs < Base
      # This pass only writes metadata. Walk the marked branches directly
      # without building replacement child arrays at every ancestor.
      def process(node)
        return super unless @rewrite_mask && instance_of?(DumpArgs) && node.is_a?(AST::Node)
        return super if node.rewrite_mask == -1 # Includes foreign AST nodes.

        visit(node)
        node
      end

      def on_def(node)
        record_args(super)
      end

      def on_defs(node)
        record_args(super)
      end

      def on_iter(node)
        record_args(super)
      end

      private

      def visit(node)
        return if (node.rewrite_mask & @rewrite_mask).zero?

        node.children.each { |child| visit(child) if child.is_a?(AST::Node) }
        record_args(node) if node.type == :def || node.type == :defs || node.type == :iter
      end

      # Methods and blocks all end in [args, body]. Metadata is mutable
      # and shared by updated nodes, so recording it needs no AST copies.
      def record_args(node)
        node.meta[:original_args] = node.children[-2]
        node
      end
    end
  end
end
