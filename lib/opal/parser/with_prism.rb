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

      private

      # Prism reports byte offsets; parser ranges count characters. Avoid
      # allocating a String for every character of a multibyte source file.
      def build_offset_cache(source)
        return super unless source.encoding == Encoding::UTF_8 && !source.ascii_only? && source.valid_encoding?

        # Copy consecutive character offsets in runs between continuation
        # bytes. For dense multibyte text use Prism's regular linear scan.
        length = source.length
        return super if source.bytesize - length > length / 32

        offsets = []
        next_character = 0
        source.b.scan(/[\x80-\xbf]/n) do
          byte = Regexp.last_match.begin(0)
          finish = next_character + byte - offsets.length
          offsets.concat((next_character...finish).to_a)
          offsets << finish - 1
          next_character = finish
        end
        offsets.concat((next_character..length).to_a)
      end
    end
  end
end
