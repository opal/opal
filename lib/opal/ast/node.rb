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
      def initialize(type, children = [], properties = nil)
        @type = type.to_sym
        @children = children.to_a.freeze
        @meta ||= {}
        # Parser builders already have a source map. Passing it directly
        # avoids a one-entry properties hash for each parsed node.
        if properties.is_a?(::Parser::Source::Map)
          @location = properties.frozen? ? properties.dup : properties
          @location.node = self
        elsif properties
          assign_properties(properties)
        end
        set_rewrite_mask
        freeze
      end

      def hash
        [@type, @children, self.class].hash
      end

      # AST::Node#updated allocates an empty properties hash even when
      # a visitor returns the original children. Most passes do just that.
      def updated(type = nil, children = nil, properties = nil)
        if properties.nil? && (!type || type == @type) && (!children || @children == children)
          return self
        end

        super
      end

      def assign_properties(properties)
        @meta.merge!(properties[:meta]) if properties[:meta]
        super
      end

      def set_rewrite_mask
        # Node#updated also calls this hook. Recompute from the new children:
        # an earlier pass can introduce syntax needed by a later pass.
        # A .JS call marks every enclosing send, including the operation
        # that consumes it. Ordinary method calls need no DotJsSyntax pass.
        target = case @type
                 when :send
                   @children[1] == :JS ? :js_receiver : :send
                 when :const
                   %i[RUBY_ENGINE RUBY_PLATFORM].include?(@children[1]) ? :engine_constant : :const
                 when :args
                   # A single destructured argument can contain duplicate names.
                   @children.size > 1 ? :multiple_args : :args
                 when :array
                   @children.size > 32 ? :large_array : :array
                 else
                   @type
                 end
        mask = REWRITE_MASKS.frozen? ? REWRITE_MASKS[target] : -1
        @children.each do |child|
          if child.is_a?(Node)
            mask |= child.rewrite_mask
          elsif child.is_a?(::AST::Node)
            mask = -1 # Foreign nodes have no summary.
          end
        end
        @rewrite_mask = mask
      end
      private :set_rewrite_mask

      def line
        loc.line if loc
      end

      def column
        loc.column if loc
      end
    end
  end
end
