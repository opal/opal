# frozen_string_literal: true

require 'opal/nodes/base'

module Opal
  module Nodes
    class ScopeNode < Base
      # Every scope can have a parent scope
      attr_accessor :parent

      # The class or module name if this scope is a class scope
      attr_accessor :name

      # The given block name for a def scope
      attr_accessor :block_name

      attr_reader :scope_name
      attr_reader :locals

      def ivars
        @ivars ||= []
      end

      def gvars
        @gvars ||= []
      end

      attr_accessor :mid

      # true if singleton def, false otherwise
      attr_accessor :defs

      # used by modules to know what methods to donate to includees
      def methods
        @methods ||= []
      end

      attr_accessor :catch_return, :has_break, :has_retry

      attr_accessor :rescue_else_sexp

      def initialize(*)
        super

        @locals   = []
        @temps    = []
        @args     = []
        @ivars    = nil
        @gvars    = nil
        @parent   = nil
        @queue    = nil
        @unique   = 'a'
        @while_stack = nil
        @identity = nil
        @defs     = nil

        @methods = nil

        @uses_block = false
        @in_ensure = false

        # used by classes to store all ivars used in direct def methods
        @proto_ivars = nil
      end

      def in_scope
        indent do
          @parent = compiler.scope
          # A nested scope inherits the refinements active at its definition.
          # Only refined calls need the actual list of temporaries.
          @inherited_refinements = @parent&.refinements?
          compiler.scope = self
          yield self
          compiler.scope = @parent
        end
      end

      # Returns true if this scope is a class/module body scope
      def class_scope?
        @type == :class || @type == :module
      end

      # Returns true if this is strictly a class scope
      def class?
        @type == :class
      end

      # True if this is a module scope
      def module?
        @type == :module
      end

      def sclass?
        @type == :sclass
      end

      # Returns true if this is a top scope (main file body)
      def top?
        @type == :top
      end

      # True if a block/iter scope
      def iter?
        @type == :iter
      end

      def def?
        @type == :def || @type == :defs
      end

      def lambda?
        iter? && @is_lambda
      end

      # rubocop:disable Naming/PredicatePrefix
      def is_lambda!
        @is_lambda = true
      end
      # rubocop:enable Naming/PredicatePrefix

      def defines_lambda
        @lambda_definition = true
        yield
        @lambda_definition = false
      end

      def lambda_definition?
        @lambda_definition
      end

      # Is this a normal def method directly inside a class? This is
      # used for optimizing ivars as we can set them to nil in the
      # class body
      def def_in_class?
        !@defs && @type == :def && @parent && @parent.class?
      end

      ##
      # Vars to use inside each scope
      def to_vars
        fragments = []
        proto = class? && @proto_ivars
        if proto || !@temps.empty? || !@locals.empty?
          fragments << fragment('var ')
        end
        @temps.each do |t|
          if t =~ /\A\$([a-z][a-zA-Z0-9_]*) = Opal.\1\z/
            helper = ::Regexp.last_match(1).to_sym
          end
          fragments << dce_def_begin(helper, placeholder: '') if helper
          fragments << fragment(t) << fragment(', ')
          fragments << dce_def_end(helper) if helper
        end
        @locals.each do |local|
          fragments << fragment("#{local} = nil") << fragment(', ')
        end
        fragments << fragment('$proto = self.$$prototype') if proto
        unless fragments.empty?
          fragments.pop if fragments.last.code == ', '
          fragments << fragment(";\n")
        end

        indent = @compiler.parser_indent
        if @ivars && !@ivars.empty?
          iv = ivars.map { |ivar| "if (self#{ivar} == null) self#{ivar} = nil;\n" }
          fragments << fragment("#{indent}#{iv.join indent}")
        end
        if @gvars && !@gvars.empty?
          gv = gvars.map { |gvar| "if ($gvars#{gvar} == null) $gvars#{gvar} = nil;\n" }
          fragments << fragment("#{indent}#{gv.join indent}")
        end
        if proto
          pvars = @proto_ivars.map { |i| "$proto#{i}" }.join(' = ')
          fragments << fragment("\n#{indent}#{pvars} = nil;")
        end

        fragments
      end

      def add_scope_ivar(ivar)
        if def_in_class?
          @parent.add_proto_ivar ivar
        else
          ivars << ivar unless ivars.include? ivar
        end
      end

      def add_scope_gvar(gvar)
        gvars << gvar unless gvars.include? gvar
      end

      def add_proto_ivar(ivar)
        @proto_ivars ||= []
        @proto_ivars << ivar unless @proto_ivars.include? ivar
      end

      def add_arg(arg)
        @args << arg unless @args.include? arg
        arg
      end

      def add_scope_local(local)
        return if has_local? local

        @locals << local
      end

      def has_local?(local)
        return true if @locals.include?(local) || @args.include?(local) || @temps.include?(local)
        return @parent.has_local?(local) if @parent && @type == :iter
        false
      end

      def scope_locals
        locals = @locals | @args | (@parent && @type == :iter ? @parent.scope_locals : [])
        locals.reject { |i| i.to_s.start_with?('$') }
      end

      def add_scope_temp(tmp)
        return if has_temp?(tmp)

        @temps.push(tmp)
      end

      def prepend_scope_temp(tmp)
        return if has_temp?(tmp)

        @temps.unshift(tmp)
      end

      def has_temp?(tmp)
        @temps.include? tmp
      end

      def new_temp
        return @queue.pop if @queue && !@queue.empty?

        tmp = next_temp
        @temps << tmp
        tmp
      end

      def next_temp
        tmp = nil
        loop do
          tmp = "$#{@unique}"
          @unique = @unique.succ
          break unless has_local?(tmp)
        end
        tmp
      end

      def queue_temp(name)
        (@queue ||= []) << name
      end

      def push_while
        info = {}
        (@while_stack ||= []).push info
        info
      end

      def pop_while
        @while_stack&.pop
      end

      def in_while?
        !@while_stack.nil? && !@while_stack.empty?
      end

      def uses_block!
        if @type == :iter && @parent
          @parent.uses_block!
        else
          @uses_block = true
          identify!
        end
      end

      def identify!(name = nil)
        return @identity if @identity

        if valid_name? mid
          # There are some special utf8 chars that can be used as valid JS
          # identifiers, some examples:
          #
          # utf8_pond = 'ⵌ'
          # utf8_question = 'ʔ̣'
          # utf8_exclamation 'ǃ'
          #
          # For now we're just using $$, to maintain compatibility with older IEs.
          @identity = "$$#{mid}"
        else
          # Parent scope is the defining module/class
          name ||= [parent && (parent.name || parent.scope_name), mid].compact.join('_')
          @identity = @compiler.unique_temp(name)
        end

        @identity
      end

      attr_reader :identity

      def find_parent_def
        scope = self
        while scope = scope.parent
          if scope.def? || scope.lambda?
            return scope
          end
        end

        nil
      end

      def super_chain
        chain, scope, defn, mid = [], self, 'null', 'null'

        while scope
          if scope.type == :iter
            chain << scope.identify!
            scope = scope.parent if scope.parent

          elsif %i[def defs].include?(scope.type)
            defn = scope.identify!
            mid  = "'#{scope.mid}'"
            break
          else
            break
          end
        end

        [chain, defn, mid]
      end

      def uses_block?
        @uses_block
      end

      def has_rescue_else?
        !rescue_else_sexp.nil?
      end

      def in_rescue(node)
        @rescues ||= []

        @rescues.push(node)
        result = yield
        @rescues.pop

        result
      end

      def current_rescue
        @rescues.last
      end

      def in_resbody
        return unless block_given?

        @in_resbody = true
        result = yield
        @in_resbody = false

        result
      end

      def in_resbody?
        @in_resbody
      end

      def in_ensure
        return unless block_given?

        @in_ensure = true
        result = yield
        @in_ensure = false

        result
      end

      def in_ensure?
        @in_ensure
      end

      def gen_retry_id
        @next_retry_id ||= 'retry_0'
        @next_retry_id = @next_retry_id.succ
      end

      def accepts_using?
        # IterNode of a special kind of Module.new {} is accepted...
        # though we don't check for it that thoroughly.
        [TopNode, ModuleNode, ClassNode, IterNode].include? self.class
      end

      def refinements?
        @inherited_refinements || !@refinements_temp.nil?
      end

      def collect_refinements_temps(temps = [])
        temps << @refinements_temp if @refinements_temp
        return parent.collect_refinements_temps(temps) if parent
        temps
      end

      def new_refinements_temp
        var = compiler.unique_temp("$refn")
        add_scope_local(var)
        var
      end

      def refinements_temp
        prev, curr = @refinements_temp, new_refinements_temp
        @refinements_temp = curr
        [prev, curr]
      end

      # Returns 'self', but also ensures that the self variable is set
      def self
        @define_self = true
        'self'
      end

      # Returns '$nesting', but also ensures we compile the nesting chain
      def nesting
        @define_nesting = true
        '$nesting'
      end

      # Returns '$$', but also ensures we compile it
      def relative_access
        @define_relative_access = @define_nesting = true
        '$$'
      end

      def prepare_block(block_name = nil)
        scope_name = scope.identity
        self.block_name = block_name if block_name

        add_temp "#{self.block_name} = #{scope_name}.$$p || nil"

        unless @block_prepared
          line "#{scope_name}.$$p = null;"
          @block_prepared = true
        end
      end

      attr_accessor :await_encountered
    end
  end
end
