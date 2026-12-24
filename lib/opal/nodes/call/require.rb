# frozen_string_literal: true

require 'opal/nodes/base'
require 'opal/nodes/call'

module Opal
  module Nodes
    class CallNode
      add_special :require do |compile_default|
        str = DependencyResolver.new(compiler, arguments.first).resolve
        compiler.track_require str unless str.nil?
        compile_default.call
      end

      # Bundle the file named by a #load call, the same way #require does.
      # Without this the module is never emitted, so #load fails at runtime even
      # though the file was perfectly reachable at build time.
      #
      # Unlike #require, #load is a common method name on other receivers
      # (YAML.load, Marshal.load, JSON.load, ...) whose argument is not a path,
      # so only a call that can reach Kernel#load is tracked.
      #
      # A dynamic argument is always ignored, whatever #dynamic_require_severity
      # says: #load is routinely given paths computed at runtime, and the file is
      # often bundled by a separate #require, so warning here would fire on
      # perfectly correct code.
      add_special :load do |compile_default|
        next compile_default.call unless kernel_receiver?

        str = DependencyResolver.new(compiler, arguments.first, :ignore).resolve
        compiler.track_require str unless str.nil?
        compile_default.call
      end

      add_special :require_relative do
        arg = arguments.first
        file = compiler.file
        if arg.type == :str
          dir = File.dirname(file)
          compiler.track_require Pathname(dir).join(arg.children[0]).cleanpath.to_s
        end
        push fragment("#{scope.self}.$require(#{file.inspect}+ '/../' + ")
        push(arguments.size == 1 ? process(arg) : process(arglist))
        push fragment(')')
      end

      add_special :autoload do |compile_default|
        args = arguments
        if args.length == 2 && args[0].type == :sym
          str = DependencyResolver.new(compiler, args[1], :ignore).resolve
          if str.nil?
            compiler.warning "File for autoload of constant '#{args[0].children[0]}' could not be bundled!"
          else
            compiler.track_require str
            compiler.autoloads << str
          end
        end
        compile_default.call
      end

      add_special :require_tree do |compile_default|
        first_arg, *rest = *arglist.children
        if first_arg.type == :str
          relative_path = first_arg.children[0]
          compiler.required_trees << relative_path

          dir = File.dirname(compiler.file)
          full_path = Pathname(dir).join(relative_path).cleanpath.to_s
          full_path.force_encoding(relative_path.encoding)
          first_arg = first_arg.updated(nil, [full_path])
        end
        @arglist = arglist.updated(nil, [first_arg] + rest)
        compile_default.call
      end

      # Whether the call could be dispatched to Kernel, i.e. it has no explicit
      # receiver, or one that is `self`, `Kernel` or `::Kernel`.
      def kernel_receiver?
        recvr.nil? ||
          recvr == s(:self) ||
          recvr == s(:const, nil, :Kernel) ||
          recvr == s(:const, s(:cbase), :Kernel)
      end

      class DependencyResolver
        def initialize(compiler, sexp, missing_dynamic_require = nil)
          @compiler = compiler
          @sexp = sexp
          @missing_dynamic_require = missing_dynamic_require || @compiler.dynamic_require_severity
        end

        def resolve
          handle_part @sexp
        end

        def handle_part(sexp, missing_dynamic_require = @missing_dynamic_require)
          if sexp
            case sexp.type
            when :str
              return sexp.children[0]
            when :dstr
              return sexp.children.map { |i| handle_part i }.join
            when :begin
              return handle_part sexp.children[0] if sexp.children.length == 1
            when :send
              recv, meth, *args = sexp.children

              parts = args.map { |s| handle_part(s, :ignore) }

              return nil if parts.include? nil

              if recv.is_a?(::Opal::AST::Node) && recv.type == :const && recv.children.last == :File
                case meth
                when :expand_path
                  return expand_path(*parts)
                when :join
                  return expand_path parts.join('/')
                when :dirname
                  return expand_path parts[0].split('/')[0...-1].join('/')
                end
              elsif meth == :__dir__
                return File.dirname(Opal::Compiler.module_name(@compiler.file))
              end
            end
          end

          case missing_dynamic_require
          when :error
            @compiler.error 'Cannot handle dynamic require', @sexp.line
          when :warning
            @compiler.warning 'Cannot handle dynamic require', @sexp.line
          end
        end

        def expand_path(path, base = '')
          "#{base}/#{path}".split('/').each_with_object([]) do |part, p|
            if part == ''
              # we had '//', so ignore
            elsif part == '..'
              p.pop
            else
              p << part
            end
          end.join '/'
        end
      end
    end
  end
end
