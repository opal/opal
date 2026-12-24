# frozen_string_literal: true

require 'prism/translation/parser'

module Opal
  module Parser
    class WithPrism < ::Prism::Translation::Parser33
      include DefaultConfig

      class Builder < ::Prism::Translation::Parser::Builder
        self.emit_lambda = true

        def n(type, children, location)
          ::Opal::AST::Node.new(type, children, location)
        end
      end

      def initialize(*)
        super(Builder.new)
      end

      # Embedded JavaScript can read locals that appear unused to Ruby.
      def valid_warning?(warning)
        warning.level != :verbose
      end

      def parse(buffer)
        return ruby_lexer.parse(buffer) if buffer.source.encoding == Encoding::BINARY

        super
      end

      # Unlike parser's lexer, Prism doesn't call #parse for these APIs.
      def parse_with_comments(buffer)
        return ruby_lexer.parse_with_comments(buffer) if buffer.source.encoding == Encoding::BINARY

        tree, comments = super
        [rewrite_root(tree), comments]
      end

      def tokenize(buffer, recover = false)
        return ruby_lexer.tokenize(buffer, recover) if buffer.source.encoding == Encoding::BINARY

        tree, comments, tokens = super
        [rewrite_root(tree), comments, tokens]
      end

      attr_accessor :compact_xstrings

      private

      # The visitor and its copy hook are internal to Prism 1.9. Leave
      # other versions on their own translator until verified.
      if ::Prism::VERSION.start_with?('1.9.')
        class Translator < Compiler
          # A single statement has no surrounding :begin or collection map.
          def visit_statements_node(node)
            node.body.length == 1 ? visit(node.body.first) : super
          end

          # Both Prism nodes and locations expose byte offsets. Pass whole
          # nodes to srange when possible to keep their locations unallocated.
          def visit_self_node(node)
            keyword(:self, node)
          end

          def visit_nil_node(node)
            keyword(:nil, node)
          end

          # The parser AST represents literal keywords with symbol tags.
          # rubocop:disable Lint/BooleanSymbol
          def visit_true_node(node)
            keyword(:true, node)
          end

          def visit_false_node(node)
            keyword(:false, node)
          end
          # rubocop:enable Lint/BooleanSymbol

          # Ordinary methods start with the same empty forwarding state as
          # their enclosing class. Reuse this visitor and Prism's interned
          # names. Keep the builder's checks for numbered parameters,
          # arbitrary singleton receivers and forwarding declarations.
          def visit_def_node(node)
            return super if node.equal_loc || (node.receiver && !node.receiver.is_a?(::Prism::SelfNode))
            return super if node.name.match?(/\A_[1-9]\z/) || !forwarding.empty?
            return super if node.parameters && !find_forwarding(node.parameters).empty?

            receiver = visit(node.receiver)
            parameters = visit(node.parameters) || []
            opening = srange(node.lparen_loc)
            closing = srange(node.rparen_loc)
            args = arguments(parameters, opening, closing)
            body = visit(node.body)
            location = ::Parser::Source::Map::MethodDefinition.new(
              srange(node.def_keyword_loc), srange(node.operator_loc), srange(node.name_loc),
              srange(node.end_keyword_loc), nil, nil
            )
            if receiver
              builder.n(:defs, [receiver, node.name, args, body], location)
            else
              builder.n(:def, [node.name, args, body], location)
            end
          end

          def visit_required_parameter_node(node)
            return super if node.name.match?(/\A_[1-9]\z/)

            variable_read(:arg, node)
          end

          def visit_optional_parameter_node(node)
            return super if node.name.match?(/\A_[1-9]\z/)

            variable_write(:optarg, node)
          end

          # Keep the parser's distinct representations for anonymous * and &.
          def visit_rest_parameter_node(node)
            return super unless node.name && !node.name.match?(/\A_[1-9]\z/)

            prefixed_parameter(:restarg, node)
          end

          def visit_block_parameter_node(node)
            return super unless node.name && !node.name.match?(/\A_[1-9]\z/)

            prefixed_parameter(:blockarg, node)
          end

          # A single physical line needs no splitting or string composition.
          # This includes the unquoted pieces on either side of #{...}.
          def visit_string_node(node)
            case node.opening
            when nil, "'", '"'
              return super if node.content.include?("\n")

              builder.n(:str, [node.unescaped], string_map(node))
            else
              super
            end
          end

          def visit_embedded_statements_node(node)
            body = visit(node.statements)
            # Only unwrap a sequence synthesized by compstmt. Parentheses
            # have their own delimiters and must stay inside the interpolation.
            if body && (body.type == :mlhs || (body.type == :begin && !body.loc.begin && !body.loc.end))
              builder.n(body.type, body.children, string_map(node))
            else
              builder.n(:begin, body ? [body] : [], string_map(node))
            end
          end

          def visit_x_string_node(node)
            return super if node.heredoc?

            content = node.content
            parts = if content.empty?
                      []
                    elsif content.include?("\n")
                      string_nodes_from_line_continuations(node.unescaped, content, node.content_loc.start_offset, node.opening)
                    else
                      [builder.string_internal([node.unescaped, srange(node.content_loc)])]
                    end
            builder.n(:xstr, parts, string_map(node))
          end

          def visit_interpolated_x_string_node(node)
            return super if node.heredoc?

            builder.n(:xstr, string_nodes_from_interpolation(node, node.opening), string_map(node))
          end

          def visit_block_argument_node(node)
            operator = srange(node.operator_loc)
            value = visit(node.expression)
            expression = value ? operator.join(value.loc.expression) : operator
            builder.n(:block_pass, [value], ::Parser::Source::Map::Operator.new(operator, expression))
          end

          # Append ordinary arguments directly to the send's children. Let
          # Prism handle indexing and assignments.
          def visit_call_node(node)
            return super if node.attribute_write? || !node.message_loc
            if node.receiver && !node.call_operator_loc
              return super unless node.arguments
              return super if %i[[] []= =~ ! -@].include?(node.name)
            end
            block = node.block
            return super if (node.arguments || block) && builder.class.emit_kwargs

            receiver = visit(node.receiver) if node.receiver
            children = [receiver, node.name]
            node.arguments&.arguments&.each { |argument| children << visit(argument) }
            if block.is_a?(::Prism::BlockArgumentNode)
              children << visit(block)
              block = nil
            end

            selector = srange(node.message_loc)
            opening = srange(node.opening_loc)
            closing = srange(node.closing_loc)
            first = receiver ? receiver.loc.expression : selector
            last = closing || (children.length > 2 ? children.last.loc.expression : selector)
            expression = first.equal?(last) ? first : first.join(last)
            location = ::Parser::Source::Map::Send.new(srange(node.call_operator_loc), selector, opening, closing, expression)
            call = builder.n(node.safe_navigation? ? :csend : :send, children, location)
            block ? literal_block(call, block) : call
          end

          # A constant path already supplies its interned name and both
          # ranges. Avoid slicing the delimiter and building token pairs.
          def visit_constant_path_node(node)
            scope = visit(node.parent) if node.parent
            delimiter = srange(node.delimiter_loc)
            scope ||= builder.n(:cbase, [], ::Parser::Source::Map.new(delimiter))
            name = srange(node.name_loc)
            expression = scope.loc.expression.join(name)
            location = ::Parser::Source::Map::Constant.new(delimiter, name, expression)
            builder.n(:const, [scope, node.name], location)
          end

          # Prism already resolves variable reads and interns their names.
          # Avoid creating an :ident and copying it to :lvar, or slicing
          # the source to recover the name of an instance or class variable.
          def visit_local_variable_read_node(node)
            variable_read(:lvar, node)
          end

          def visit_instance_variable_read_node(node)
            variable_read(:ivar, node)
          end

          def visit_class_variable_read_node(node)
            variable_read(:cvar, node)
          end

          # A plain write already has a name and a value. Build the final
          # node once, without an intermediate read and assignment target.
          def visit_local_variable_write_node(node)
            return super if node.name.match?(/\A_[1-9]\z/)

            parser.static_env.declare(node.name)
            variable_write(:lvasgn, node)
          end

          def visit_instance_variable_write_node(node)
            variable_write(:ivasgn, node)
          end

          def visit_class_variable_write_node(node)
            variable_write(:cvasgn, node)
          end

          private

          def arguments(parameters, opening, closing)
            expression = if opening
                           opening.join(closing)
                         elsif !parameters.empty?
                           parameters.first.loc.expression.join(parameters.last.loc.expression)
                         end
            builder.n(:args, parameters, ::Parser::Source::Map::Collection.new(opening, closing, expression))
          end

          # Keep Prism's handling of implicit parameters, procarg0 and
          # diagnostics for a forwarded block combined with a literal one.
          def literal_block(call, block)
            params = block.parameters
            return visit_block(call, block) if params && (!params.is_a?(::Prism::BlockParametersNode) || builder.class.emit_procarg0)
            return visit_block(call, block) if call.children.length > 2 && call.children.last.type == :forwarded_args

            args = if params
                     arguments(visit(params), srange(params.opening_loc), srange(params.closing_loc))
                   else
                     arguments([], nil, nil)
                   end
            closing = srange(block.closing_loc)
            expression = call.loc.expression.join(closing)
            location = ::Parser::Source::Map::Collection.new(srange(block.opening_loc), closing, expression)
            builder.n(:block, [call, args, visit(block.body)], location)
          end

          def keyword(type, node)
            builder.n(type, [], ::Parser::Source::Map.new(srange(node)))
          end

          def string_map(node)
            ::Parser::Source::Map::Collection.new(
              srange(node.opening_loc), srange(node.closing_loc), srange(node)
            )
          end

          def variable_read(type, node)
            location = ::Parser::Source::Map::Variable.new(srange(node))
            builder.n(type, [node.name], location)
          end

          def prefixed_parameter(type, node)
            location = ::Parser::Source::Map::Variable.new(srange(node.name_loc), srange(node))
            builder.n(type, [node.name], location)
          end

          def variable_write(type, node)
            name = srange(node.name_loc)
            value = visit(node.value)
            expression = name.join(value.loc.expression)
            location = ::Parser::Source::Map::Variable.new(name, expression)
            builder.n(type, [node.name, value], location.with_operator(srange(node.operator_loc)))
          end

          # Prism constructs the base visitor explicitly for nested scopes.
          def copy_compiler(**options)
            self.class.new(
              parser, offset_cache, forwarding: forwarding,
              in_destructure: in_destructure, in_pattern: in_pattern, **options
            )
          end

          # Keep the raw source for JavaScript and the decoded value for
          # shell commands. Both must split at the same physical lines.
          def compact_xstring?(escaped, unescaped)
            lines = escaped.count("\n")
            return false if lines < 3 || !escaped.match?(/\A\s*\S[^\n]*\n\s*\S/)
            return true if escaped == unescaped

            unescaped.valid_encoding? && !escaped.include?("\\\n") && !escaped.include?("\\\r\n") &&
              !escaped.include?('\\n') && unescaped.count("\n") == lines
          end

          def string_nodes_from_line_continuations(unescaped, escaped, start_offset, opening)
            if parser.compact_xstrings && opening&.start_with?('%x') && compact_xstring?(escaped, unescaped)
              range = srange_offsets(start_offset, start_offset + escaped.bytesize)
              part = builder.string_internal([unescaped, range])
              part.meta[:multiline_xstr] = escaped
              return [part]
            end

            return super if escaped.include?('\\') || escaped != unescaped

            parts = []
            unescaped.each_line("\n") do |line|
              finish = start_offset + line.bytesize
              parts << builder.string_internal([line, srange_offsets(start_offset, finish)])
              start_offset = finish
            end
            parts
          end
        end

        # With one byte per character, offsets need no conversion. Avoid
        # calling Prism's identity proc twice for every token and expression.
        class SingleByteTranslator < Translator
          private

          def srange(location)
            ::Parser::Source::Range.new(source_buffer, location.start_offset, location.end_offset) if location
          end

          def srange_offsets(start_offset, end_offset)
            ::Parser::Source::Range.new(source_buffer, start_offset, end_offset)
          end
        end

        def build_ast(program, offset_cache)
          translator = source_buffer.source.ascii_only? ? SingleByteTranslator : Translator
          program.accept(translator.new(self, offset_cache))
        end
      end

      # Prism's translation loses the UTF-8 encoding of Unicode escapes
      # inside binary source. Keep byte escapes and Unicode escapes distinct.
      def ruby_lexer
        parser = WithRubyLexer.default_parser
        parser.diagnostics.consumer = diagnostics.consumer
        parser.diagnostics.all_errors_are_fatal = diagnostics.all_errors_are_fatal
        parser.diagnostics.ignore_warnings = diagnostics.ignore_warnings
        parser
      end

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
