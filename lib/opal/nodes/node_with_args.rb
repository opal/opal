# frozen_string_literal: true

require 'opal/nodes/scope'
require 'opal/nodes/args/parameters'
require 'opal/nodes/node_with_args/shortcuts'

module Opal
  module Nodes
    class NodeWithArgs < ScopeNode
      attr_reader :used_kwargs
      attr_accessor :arity
      attr_reader :original_args

      def initialize(*)
        super

        @original_args = @sexp.meta[:original_args]
        @used_kwargs = []
        @arity = 0
      end

      def arity_check_node
        s(:arity_check, original_args)
      end

      # Returns code used in debug mode to check arity of method call
      def compile_arity_check
        return if compiler.runtime_mode?

        @arity = argument_arity
        push process(arity_check_node) if compiler.arity_check?
      end

      # Count the original parameters without building argument groups
      # or a check node when only the arity metadata is needed.
      def argument_arity
        required = 0
        optional = required_keywords = optional_keywords = false
        original_args.children.each do |arg|
          case arg.type
          when :arg, :mlhs
            required += 1
          when :optarg, :restarg
            optional = true
          when :kwarg
            required_keywords = true
          when :kwoptarg, :kwrestarg
            optional_keywords = true
          end
        end
        # All keywords together count as one argument.
        required += 1 if required_keywords
        optional || (optional_keywords && !required_keywords) ? -required - 1 : required
      end

      def compile_block_arg
        if scope.uses_block?
          scope.prepare_block
        end
      end

      def parameters_code
        Args::Parameters.new(original_args).to_code
      end
    end
  end
end
