# frozen_string_literal: true

module Opal
  module Nodes
    class XStringNode < Base
      handle :xstr

      def compile
        if compiler.backtick_javascript_or_warn?
          compile_javascript
        else
          compile_send
        end
      end

      def compile_send
        parts = children.flat_map do |child|
          if child.meta[:multiline_xstr]
            XStringNode.expand_lines(child)
          else
            child
          end
        end
        sexp = s(:send, nil, :`, s(:dstr, *parts))
        push process(sexp, @level)
      end

      def self.expand_lines(child)
        range = child.loc.expression
        start = range.begin_pos
        raw_lines = child.meta[:multiline_xstr].lines("\n")
        child.children.first.each_line("\n").with_index.map do |line, index|
          finish = start + raw_lines[index].length
          location = ::Parser::Source::Range.new(range.source_buffer, start, finish)
          start = finish
          AST::Node.new(:str, [line], ::Parser::Source::Map::Collection.new(nil, nil, location))
        end
      end

      def compile_javascript
        @should_add_semicolon = false
        unpacked_children = unpack_return(children)
        child = unpacked_children.first
        if unpacked_children.size == 1 && child.type == :str && !child.meta[:multiline_xstr]
          # A single literal needs its raw source for both return detection
          # and emission. Preserve JS escapes instead of using the Ruby value.
          value = child.loc.expression.source.rstrip
          compile_single_line(value.empty? ? [] : [child], value)
        else
          stripped_children = XStringNode.strip_empty_children(unpacked_children)
          if XStringNode.single_line?(stripped_children)
            compile_single_line(stripped_children)
          else
            # Multiline JavaScript supplies its own return statements.
            unpacked_children.each { |c| compile_child(c) }
          end
        end

        wrap '(', ')' if recv?
        push ';' if @should_add_semicolon
      end

      # Check if there's only one child or if they're all part of
      # the same line (e.g. because of interpolations)
      def self.single_line?(children)
        return false if children.any? { |child| child.meta[:multiline_xstr] }

        (children.size == 1) || children.none? do |c|
          c.type == :str && c.loc.expression.source.end_with?("\n")
        end
      end

      # Will remove empty :str lines coming from cosmetic newlines in x-strings
      #
      # @example
      #   # this will generate two additional empty
      #   # children before and after `foo()`
      #   %x{
      #     foo()
      #   }
      def self.strip_empty_children(children)
        children = children.dup
        empty_line = ->(child) { child.nil? || (child.type == :str && child.loc.expression.source.rstrip.empty?) }

        children.shift while children.any? && empty_line[children.first]
        children.pop while children.any? && empty_line[children.last]

        children
      end

      private

      def compile_child(child)
        case child.type
        when :str
          value = child.meta[:multiline_xstr] || child.loc.expression.source
          scope.self if value.include? 'self'
          @fragments << Fragment.new(value, scope, child)
        when :begin, :gvar, :ivar, :nil
          @fragments << expr(child)
        else
          raise "Unsupported xstr part: #{child.type}"
        end
      end

      def compile_single_line(children, literal = nil)
        has_embeded_return = false

        first_child  = children.shift
        single_child = children.empty?

        first_child ||= s(:nil)

        if @returning && first_child.type == :str
          first_value = literal || first_child.loc.expression.source
          has_embeded_return = first_value.lstrip.match?(/^return\b/)
        end

        push('return ') if @returning && !has_embeded_return

        last_child = children.pop || first_child
        last_value = extract_last_value(last_child, literal) if last_child.type == :str

        unless single_child
          # assuming there's an interpolation somewhere (type != :str)
          @should_add_semicolon = false
          compile_child(first_child)
          children.each { |c| compile_child(c) }
        end

        if last_child.type == :str
          @fragments << Fragment.new(last_value, scope, last_child)
        else
          compile_child(last_child)
        end
      end

      # Will drop the trailing semicolon if all conditions are met
      def extract_last_value(last_child, last_value)
        last_value ||= last_child.loc.expression.source.rstrip

        scope.self if last_value.include? 'self'

        if (@returning || expr?) && last_value.end_with?(';')
          compiler.warning(
            'Removed semicolon ending x-string expression, interpreted as unintentional',
            last_child.line,
          )
          last_value = last_value[0..-2]
        end

        @should_add_semicolon = true if @returning

        last_value
      end

      # A case for manually created :js_return statement in Compiler#returns
      # Since we need to take original source of :str we have to use raw source
      # so we need to combine "return" with "raw_source"
      def unpack_return(children)
        first_child = children.first
        @returning  = false

        if first_child.type == :js_return
          @returning = true
          children = first_child.children
        end

        children
      end
    end
  end
end
