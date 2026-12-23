# frozen_string_literal: true

require 'opal/ast/builder'
require 'opal/rewriter'
require 'opal/parser/source_buffer'
require 'opal/parser/default_config'
require 'opal/parser/with_ruby_lexer'

if RUBY_ENGINE != 'opal'
  # Prism's translation layer exits on an incompatible parser gem.
  compatible_parser = defined?(Gem::Version) && Gem::Version.new(::Parser::VERSION) >= Gem::Version.new('3.3.7.2')
  if compatible_parser && !ENV['OPAL_PRISM_DISABLE']
    begin
      require 'prism'
    rescue LoadError
      # Prism is optional on older Rubies.
    else
      if Gem::Version.new(Prism::VERSION) >= Gem::Version.new('1.9.0')
        require 'opal/parser/with_prism'
        Opal::Parser.default_parser_class = Opal::Parser::WithPrism
      end
    end
  end
end

require 'opal/parser/patch'
