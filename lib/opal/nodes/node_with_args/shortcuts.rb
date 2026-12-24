# frozen_string_literal: true

module Opal
  module Nodes
    class NodeWithArgs < ScopeNode
      # Shortcuts for the simplest kinds of methods
      Shortcut = Struct.new(:name, :for, :when, :transform, :types) do
        def match?(node)
          !self.when || node.instance_exec(&self.when)
        end

        def compile(node)
          node.helper name
          node.instance_exec(&transform)
        end
      end

      @shortcuts = []
      @shortcuts_for = {}
      def self.define_shortcut(name, on: nil, **kwargs, &block)
        @shortcuts << Shortcut.new(name, kwargs[:for] || :def, kwargs[:when], block, on)
        @shortcuts_for.clear
      end

      # Most bodies are sequences or calls. Only run predicates for shortcuts
      # that can match the body, preserving registration order and wildcards.
      def self.shortcuts_for(node_type, body_type = nil)
        by_body = @shortcuts_for[node_type] ||= {}
        by_body[body_type] ||=
          @shortcuts.select do |shortcut|
            (shortcut.for == node_type || shortcut.for == :*) &&
              (!body_type || !shortcut.types || shortcut.types.include?(body_type))
          end
      end

      def compile_body_or_shortcut
        # The shortcuts don't check arity. If we want to check arity,
        # we can't use them.
        return compile_body if compiler.arity_check?

        node_type = is_a?(DefNode) ? :def : :iter

        NodeWithArgs.shortcuts_for(node_type, stmts.type).each do |shortcut|
          if shortcut.match?(self)
            if ENV['OPAL_DEBUG_SHORTCUTS']
              node_desc = node_type == :def ? "def #{mid}" : "iter"
              warn "* shortcut #{shortcut.name} used for #{node_desc}"
            end

            return shortcut.compile(self)
          end
        end

        compile_body
      end

      # Shortcut definitions
      # --------------------

      # def a; self; end
      define_shortcut :return_self, on: [:self] do
        push '$return_self'
      end

      SIMPLE_VALUES = %i[true false nil int float str sym].freeze

      # def a; 123; end
      define_shortcut :return_val, for: :*, on: SIMPLE_VALUES do
        push '$return_val(', expr(stmts), ')'
      end

      # def a; @x; end
      define_shortcut :return_ivar, on: [:ivar] do
        name = stmts.children.first.to_s[1..-1].to_sym
        push '$return_ivar(', expr(stmts.updated(:sym, [name])), ')'
      end

      # def a(x); @x = x; end
      define_shortcut :assign_ivar, on: [:ivasgn], when: -> {
        inline_args.children.length == 1 &&
          inline_args.children.last.type == :arg &&
          stmts.children.last.type == :lvar &&
          stmts.children.last.children.last == inline_args.children.last.children.last
      } do
        name = stmts.children.first.to_s[1..-1].to_sym
        name = expr(stmts.updated(:sym, [name]))
        push '$assign_ivar(', name, ')'
      end

      # def a; @x = 5; end
      define_shortcut :assign_ivar_val, on: [:ivasgn], when: -> {
        SIMPLE_VALUES.include?(stmts.children.last.type)
      } do
        name = stmts.children.first.to_s[1..-1].to_sym
        name = expr(stmts.updated(:sym, [name]))
        push '$assign_ivar_val(', name, ', ', expr(stmts.children.last), ')'
      end
    end
  end
end
