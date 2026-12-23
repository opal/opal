# frozen_string_literal: true

module Opal
  module Parser
    class SourceBuffer < ::Parser::Source::Buffer
      def self.recognize_encoding(string)
        super || Encoding::UTF_8
      end

      private

      if RUBY_ENGINE != 'opal'
        # String#index with a character offset rescans the prefix of a
        # multibyte string for every newline. Count characters once per line.
        def line_begins
          return super if @source.ascii_only?

          @line_begins ||= begin
            starts = [0]
            offset = 0
            @source.each_line("\n") do |line|
              offset += line.length
              starts << offset if line.end_with?("\n")
            end
            starts << offset + 1 # parser's end-of-buffer sentinel
          end
        end
      end
    end
  end
end
