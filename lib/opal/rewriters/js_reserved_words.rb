# frozen_string_literal: true

require 'opal/rewriters/base'
require 'opal/regexp_anchors'

module Opal
  module Rewriters
    class JsReservedWords < Base
      # Reserved javascript keywords - we cannot create variables with the
      # same name (ref: http://stackoverflow.com/a/9337272/601782)
      ES51_RESERVED_WORD = /#{REGEXP_START}(?:do|if|in|for|let|new|try|var|case|else|enum|eval|false|null|this|true|void|with|break|catch|class|const|super|throw|while|yield|delete|export|import|public|return|static|switch|typeof|default|extends|finally|package|private|continue|debugger|function|arguments|interface|protected|implements|instanceof)#{REGEXP_END}/.freeze

      # ES3 reserved words that aren’t ES5.1 reserved words
      ES3_RESERVED_WORD_EXCLUSIVE = /#{REGEXP_START}(?:int|byte|char|goto|long|final|float|short|double|native|throws|boolean|abstract|volatile|transient|synchronized)#{REGEXP_END}/.freeze

      # Prototype special properties.
      PROTO_SPECIAL_PROPS = /#{REGEXP_START}(?:constructor|displayName|__proto__|__parent__|__noSuchMethod__|__count__)#{REGEXP_END}/.freeze

      # Prototype special methods.
      PROTO_SPECIAL_METHODS = /#{REGEXP_START}(?:hasOwnProperty|valueOf)#{REGEXP_END}/.freeze

      # Immutable properties of the global object
      IMMUTABLE_PROPS = /#{REGEXP_START}(?:NaN|Infinity|undefined)#{REGEXP_END}/.freeze

      # Doesn't take in account utf8
      BASIC_IDENTIFIER_RULES = /#{REGEXP_START}[$_a-z][$_a-z\d]*#{REGEXP_END}/i.freeze

      # Defining a local function like Array may break everything
      RESERVED_FUNCTION_NAMES = /#{REGEXP_START}(?:Array)#{REGEXP_END}/.freeze

      def self.valid_name?(name)
        BASIC_IDENTIFIER_RULES.match?(name) && !(
          ES51_RESERVED_WORD.match?(name) ||
          ES3_RESERVED_WORD_EXCLUSIVE.match?(name) ||
          IMMUTABLE_PROPS.match?(name)
        )
      end

      def self.valid_ivar_name?(name)
        !(PROTO_SPECIAL_PROPS.match?(name) || PROTO_SPECIAL_METHODS.match?(name))
      end

      # Most names are unchanged. Keep their ancestor arrays intact, even
      # when the pass records the original names of method arguments.
      def process(node)
        return super unless @rewrite_mask && instance_of?(JsReservedWords) && node.is_a?(AST::Node)
        return super if node.rewrite_mask == -1
        return node if (node.rewrite_mask & @rewrite_mask).zero?

        visit(node)
      end

      def visit(node)
        # Use the normal handlers for names, including default expressions.
        # All other nodes only pass changes up from their children.
        case node.type
        when :lvar then return on_lvar(node)
        when :ivar then return on_ivar(node)
        when :lvasgn then return on_lvasgn(node)
        when :ivasgn then return on_ivasgn(node)
        when :procarg0 then return on_procarg0(node)
        when :restarg, :kwrestarg then return on_restarg(node)
        when :arg, :optarg, :blockarg, :shadowarg, :kwarg, :kwoptarg, :forward_arg
          return on_argument(node)
        end

        changed = nil
        children = node.children
        children.each_index do |index|
          child = children[index]
          next unless child.is_a?(AST::Node) && (child.rewrite_mask & @rewrite_mask) != 0

          replacement = visit(child)
          next if replacement.equal?(child)

          changed ||= children.dup
          changed[index] = replacement
        end
        changed ? node.updated(nil, changed) : node
      end
      private :visit

      def fix_var_name(name)
        self.class.valid_name?(name) ? name : "#{name}$".to_sym
      end

      def fix_ivar_name(name)
        self.class.valid_ivar_name?(name.to_s[1..-1]) ? name : "#{name}$".to_sym
      end

      def on_lvar(node)
        name = node.children.first
        fixed = fix_var_name(name)
        fixed == name ? super : super(node.updated(nil, [fixed]))
      end

      def on_lvasgn(node)
        name, value = *node

        fixed = fix_var_name(name)
        return super if fixed == name

        super(node.updated(nil, value ? [fixed, value] : [fixed]))
      end

      def on_ivar(node)
        name = node.children.first
        fixed = fix_ivar_name(name)
        fixed == name ? super : super(node.updated(nil, [fixed]))
      end

      def on_ivasgn(node)
        name, value = *node

        fixed = fix_ivar_name(name)
        return super if fixed == name

        super(node.updated(nil, value ? [fixed, value] : [fixed]))
      end

      # Restarg and kwrestarg are special cases
      # because they may have no name
      # def m(*, **); end
      def on_restarg(node)
        node.children.first ? rename_argument(node) : node
      end

      alias on_kwrestarg on_restarg

      def on_argument(node)
        rename_argument(super)
      end

      private

      def rename_argument(node)
        name, value = node.children
        node.meta[:arg_name] = name
        fixed_name = fix_var_name(name)
        return node if fixed_name == name

        node.updated(nil, value ? [fixed_name, value] : [fixed_name])
      end
    end
  end
end
