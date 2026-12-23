# frozen_string_literal: true

require 'opal/rewriters/opal_engine_check'
require 'opal/rewriters/targeted_patches'
require 'opal/rewriters/for_rewriter'
require 'opal/rewriters/js_reserved_words'
require 'opal/rewriters/block_to_iter'
require 'opal/rewriters/dot_js_syntax'
require 'opal/rewriters/pattern_matching'
require 'opal/rewriters/logical_operator_assignment'
require 'opal/rewriters/binary_operator_assignment'
require 'opal/rewriters/hashes/key_duplicates_rewriter'
require 'opal/rewriters/dump_args'
require 'opal/rewriters/deduplicate_arg_name'
require 'opal/rewriters/mlhs_args'
require 'opal/rewriters/inline_args'
require 'opal/rewriters/numblocks'
require 'opal/rewriters/returnable_logic'
require 'opal/rewriters/forward_args'
require 'opal/rewriters/thrower_finder'

module Opal
  class Rewriter
    @disabled = false

    class << self
      def list
        @list ||= []
      end

      def use(rewriter)
        list << rewriter
      end

      def delete(rewriter)
        list.delete(rewriter)
      end

      def disable(except: nil)
        old_disabled = @disabled
        @disabled = except || true
        yield
      ensure
        @disabled = old_disabled
      end

      def disabled?
        @disabled == true
      end

      def rewritter_disabled?(rewriter)
        return false if @disabled == false
        @disabled != rewriter
      end
    end

    # Each bit means a pass may have work in this subtree. Only opt in
    # built-in passes; extensions continue to see the entire tree.
    def self.use_for(rewriter, *types)
      bit = 1 << list.size
      types.each { |type| AST::Node::REWRITE_MASKS[type] |= bit }
      rewriter.rewrite_mask = bit
      use(rewriter)
    end
    private_class_method :use_for

    use_for Rewriters::OpalEngineCheck, :engine_constant
    use_for Rewriters::ForRewriter, :for
    use_for Rewriters::Numblocks, :numblock
    use_for Rewriters::ForwardArgs, :forward_args, :forward_arg, :forwarded_args,
            :forwarded_restarg, :forwarded_kwrestarg, :restarg, :kwrestarg, :blockarg, :block_pass
    use_for Rewriters::BlockToIter, :block
    # A reducible method must contain the assignment it returns.
    use_for Rewriters::TargetedPatches, :lvasgn, :large_array
    use_for Rewriters::DotJsSyntax, :js_receiver
    use_for Rewriters::PatternMatching, :match_pattern, :match_pattern_p, :case_match
    use_for Rewriters::JsReservedWords, :lvar, :lvasgn, :ivar, :ivasgn,
            :arg, :optarg, :restarg, :blockarg, :shadowarg, :kwarg, :kwoptarg,
            :kwrestarg, :forward_arg, :procarg0
    use_for Rewriters::LogicalOperatorAssignment, :or_asgn, :and_asgn
    use_for Rewriters::BinaryOperatorAssignment, :op_asgn
    use_for Rewriters::Hashes::KeyDuplicatesRewriter, :pair, :kwsplat
    use_for Rewriters::ReturnableLogic, :if, :case, :or, :and, :begin
    use_for Rewriters::DeduplicateArgName, :multiple_args, :mlhs
    use_for Rewriters::DumpArgs, :def, :defs, :iter
    use_for Rewriters::MlhsArgs, :mlhs
    use_for Rewriters::InlineArgs, :def, :defs, :iter
    use_for Rewriters::ThrowerFinder, :break, :retry, :redo, :rescue
    AST::Node::REWRITE_MASKS.freeze

    def initialize(sexp)
      @sexp = sexp
    end

    def process
      return @sexp if self.class.disabled?

      self.class.list.each do |rewriter_class|
        next if self.class.rewritter_disabled?(rewriter_class)
        rewriter = rewriter_class.new
        if rewriter.is_a?(Rewriters::Base)
          rewriter.rewrite_mask = rewriter_class.rewrite_mask
        end
        @sexp = rewriter.process(@sexp)
      end

      @sexp
    end
  end
end
