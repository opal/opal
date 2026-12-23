# frozen_string_literal: true

require 'ast'
require 'parser/ast/node'

module Opal
  module AST
    class Node < ::Parser::AST::Node
      attr_reader :meta, :rewrite_mask

      REWRITE_MASKS = Hash.new(0)

      # AST::Node eagerly hashes the children of every new or updated node.
      # Only a small fraction of compiler nodes are ever used as Hash keys.
      def initialize(type, children = [], properties = {})
        @type = type.to_sym
        @children = children.to_a.freeze
        assign_properties(properties)
        freeze
      end

      def hash
        [@type, @children, self.class].hash
      end

      def assign_properties(properties)
        # Node#updated also calls this hook. Recompute from the new children:
        # an earlier pass can introduce syntax needed by a later pass.
        # A .JS call marks every enclosing send, including the operation
        # that consumes it. Ordinary method calls need no DotJsSyntax pass.
        target = @type == :send && @children[1] == :JS ? :js_receiver : @type
        mask = REWRITE_MASKS.frozen? ? REWRITE_MASKS[target] : -1
        @children.each do |child|
          if child.is_a?(Node)
            mask |= child.rewrite_mask
          elsif child.is_a?(::AST::Node)
            mask = -1 # Foreign nodes have no summary.
          end
        end
        @rewrite_mask = mask

        if meta = properties[:meta]
          meta = meta.dup if meta.frozen?
          @meta.merge!(meta)
        else
          @meta ||= {}
        end

        super
      end

      def line
        loc.line if loc
      end

      def column
        loc.column if loc
      end
    end
  end
end
