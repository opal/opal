# frozen_string_literal: true

require 'opal/rewriters/base'

module Opal
  module Rewriters
    class DumpArgs < Base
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

      # Methods and blocks all end in [args, body]. Metadata is mutable
      # and shared by updated nodes, so recording it needs no AST copies.
      def record_args(node)
        node.meta[:original_args] = node.children[-2]
        node
      end
    end
  end
end
