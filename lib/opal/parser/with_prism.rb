# frozen_string_literal: true

require 'prism/translation/parser'

module Opal
  module Parser
    class WithPrism < ::Prism::Translation::Parser33
      include DefaultConfig

      class Builder < ::Prism::Translation::Parser::Builder
        self.emit_lambda = true

        def n(type, children, location)
          ::Opal::AST::Node.new(type, children, location: location)
        end
      end

      def initialize(*)
        super(Builder.new)
      end

      # Embedded JavaScript can read locals that appear unused to Ruby.
      def valid_warning?(warning)
        warning.level != :verbose
      end

      # Unlike parser's lexer, Prism doesn't call #parse for these APIs.
      def parse_with_comments(buffer)
        tree, comments = super
        [rewrite_root(tree), comments]
      end

      def tokenize(buffer, recover = false)
        tree, comments, tokens = super
        [rewrite_root(tree), comments, tokens]
      end
    end
  end
end
