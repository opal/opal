# frozen_string_literal: true

require 'opal/nodes/node_with_args'

module Opal
  module Nodes
    class DefNode < NodeWithArgs
      handle :def

      children :mid, :inline_args, :stmts

      def compile
        compile_body_or_shortcut

        if compiler.arity_check? || compiler.parse_comments? || compiler.enable_source_location?
          compile_metadata
        elsif arity < 0
          push ", #{arity}"
        end

        wrap_with_definition
        wrap_with_postprocessor_directives

        scope.nesting if @define_nesting
        scope.relative_access if @define_relative_access
      end

      def compile_metadata
        options = []
        options << "$$arity: #{arity}" if arity < 0
        options << "$$parameters: #{parameters_code}" if compiler.arity_check?
        options << "$$comments: #{comments_code}" if compiler.parse_comments?
        options << "$$source_location: #{source_location}" if compiler.enable_source_location?
        push ', {', options.join(', '), '}'
      end

      def compile_body
        inline_params = nil

        in_scope do
          @mid = mid
          @defs = true if @type == :defs
          identify!

          # Setting a default block name (later can be overwritten by a blockarg)
          @block_name = '$yield'

          inline_params = process(inline_args)

          in_closure(Closure::DEF | Closure::JS_FUNCTION) do
            stmt_code = stmt(compiler.returns(stmts))

            compile_block_arg

            add_temp 'self = this' if @define_self

            compile_arity_check

            @fragments.unshift(fragment(compiler.space), to_vars)
            @fragments << fragment(compiler.space, loc: false) << stmt_code
          end
        end

        @fragments.unshift(fragment("function #{@identity}("), inline_params, fragment(') {'))
        @fragments.unshift(fragment('async ')) if await_encountered
        @fragments << fragment(compiler.space, loc: false) << fragment('}')
      end

      def wrap_with_definition
        helper :def
        @fragments.unshift fragment("$def(#{scope.self}, '$#{mid}', ")
        @fragments.unshift fragment(compiler.space) unless expr?
        @fragments << fragment(')')
      end

      def wrap_with_postprocessor_directives
        @fragments.unshift dce_def_begin(mid)
        @fragments << dce_def_end(mid)
      end

      def comments_code
        '[' + comments.map { |comment| comment.text.inspect }.join(', ') + ']'
      end
    end
  end
end
