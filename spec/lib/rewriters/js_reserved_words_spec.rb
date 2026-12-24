require 'lib/spec_helper'
require 'support/rewriters_helper'

RSpec.describe Opal::Rewriters::JsReservedWords do
  include RewritersHelper

  it 'copies only the paths to renamed locals and retains argument metadata' do
    kept = s(:send, nil, :keep, s(:lvar, :item))
    changed = s(:lvasgn, :result, s(:ivar, :@constructor))
    args = s(:args, s(:arg, :item), s(:optarg, :var, s(:lvar, :int)))
    tree = s(:def, :f, args, s(:begin, kept, changed, s(:lvar, :var)))
    pass = described_class.new
    pass.rewrite_mask = described_class.rewrite_mask
    _, rewritten_args, body = pass.process(tree).children

    expect(rewritten_args.children.first.meta[:arg_name]).to eq(:item)
    expect(rewritten_args.children.last.meta[:arg_name]).to eq(:var)
    expect(rewritten_args.children.last).to eq(s(:optarg, :'var$', s(:lvar, :'int$')))
    expect(body.children.first).to equal(kept)
    expect(body.children[1]).to eq(s(:lvasgn, :result, s(:ivar, :'@constructor$')))
    expect(body.children.last).to eq(s(:lvar, :'var$'))
    expect(tree.children.last.children[1]).to equal(changed)
  end

  reserved_lvars = %i(
    do if in for let new try var case else enum eval false
    null this true void with break catch class const super
    throw while yield delete export import public return
    static switch typeof default extends finally package
    private continue debugger function arguments interface
    protected implements instanceof

    int byte char goto long final float short double native
    throws boolean abstract volatile transient synchronized

    NaN Infinity undefined
  )

  reserved_ivars = %i(
    @constructor @displayName
    @hasOwnProperty @valueOf
    @__proto__ @__parent__
    @__noSuchMethod__ @__count__
  )

  context 'reserved lvars' do
    reserved_lvars.each do |lvar_name|
      context 'as lvars' do
        it "appends '$'" do
          expect_rewritten(
            s(:lvar, lvar_name)
          ).to eq(
            s(:lvar, :"#{lvar_name}$")
          )

          expect_rewritten(
            s(:lvasgn, lvar_name, s(:int, 1))
          ).to eq(
            s(:lvasgn, :"#{lvar_name}$", s(:int, 1))
          )
        end
      end

      context 'as arguments' do
        it "appends '$'" do
          [:arg, :restarg, :blockarg, :shadowarg, :kwrestarg, :kwarg].each do |type|
            rewritten = rewrite(s(type, lvar_name))
            expect(rewritten).to eq(s(type, :"#{lvar_name}$"))
            expect(rewritten.meta[:arg_name]).to eq(lvar_name)
          end

          [:optarg, :kwoptarg].each do |type|
            rewritten = rewrite(s(type, lvar_name, s(:nil)))
            expect(rewritten).to eq(s(type, :"#{lvar_name}$", s(:nil)))
            expect(rewritten.meta[:arg_name]).to eq(lvar_name)
          end
        end
      end
    end
  end

  context 'reserved ivars' do
    reserved_ivars.each do |ivar_name|
      it "appends '$' to :ivar #{ivar_name}" do
        expect_rewritten(
          s(:ivar, ivar_name)
        ).to eq(
          s(:ivar, :"#{ivar_name}$")
        )
      end

      it "appends '$' to :ivasgn #{ivar_name}" do
        expect_rewritten(
          s(:ivasgn, ivar_name, s(:nil))
        ).to eq(
          s(:ivasgn, :"#{ivar_name}$", s(:nil))
        )
      end
    end
  end

  context 'normal lvar name' do
    it 'keeps unchanged arguments and still rewrites their default expressions' do
      [:arg, :restarg, :kwrestarg].each do |type|
        arg = s(type, :items)
        expect(rewrite(arg)).to equal(arg)
        expect(arg.meta[:arg_name]).to eq(:items)
      end

      optional = rewrite(s(:optarg, :items, s(:lvar, :var)))
      expect(optional.children.last).to eq(s(:lvar, :'var$'))
      expect(optional.meta[:arg_name]).to eq(:items)
    end

    it 'does not modify AST' do
      expect_no_rewriting_for(s(:lvar, :a))
      expect_no_rewriting_for(s(:lvasgn, :a))
    end
  end

  context 'normal ivar name' do
    it 'does not modify AST' do
      [:arg, :restarg, :blockarg, :shadowarg, :kwarg, :kwrestarg].each do |type|
        rewritten = rewrite(s(type, :a))
        expect(rewritten).to eq(s(type, :a))
        expect(rewritten.meta[:arg_name]).to eq(:a)
      end

      [:optarg, :kwoptarg].each do |type|
        rewritten = rewrite(s(type, :a, s(:nil)))
        expect(rewritten).to eq(s(type, :a, s(:nil)))
        expect(rewritten.meta[:arg_name]).to eq(:a)
      end
    end
  end
end
