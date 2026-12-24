# frozen_string_literal: true

require 'lib/spec_helper'
require 'support/rewriters_helper'
require 'opal/rewriters/base'

RSpec.describe Opal::Rewriters::Base do
  include RewritersHelper

  def body_ast_of(method_source)
    def_ast = parse_without_rewriting(method_source).children.first
    _, _, body_ast = *def_ast
    body_ast
  end

  let(:node) { ast_of('INJECTED') } # s(:const, nil, :INJECTED)
  let(:rewriter) { described_class.new }

  it 'visits only marked children while rewriting nested calls' do
    tree = parse_without_rewriting('def f; outer(keep(a), inner(a && b)); end')
    untouched = tree.children.first.children.last.children[2]
    pass = Opal::Rewriters::ReturnableLogic.new
    pass.rewrite_mask = pass.class.rewrite_mask
    allow(pass).to receive(:process).and_call_original
    call = pass.process(tree).children.first.children.last
    expect(pass).not_to have_received(:process).with(untouched)
    expect(call.children[2]).to equal(untouched)
    expect(call.children[3].children.last.type).to eq(:if)
  end

  it 'still visits both the receiver and arguments for extension passes' do
    pass = Class.new(described_class) do
      def on_int(node)
        node.updated(nil, [node.children.first + 1])
      end
    end.new
    expect(pass.process(parse_without_rewriting('1.foo(2)'))).to eq(parse_without_rewriting('2.foo(3)'))
  end

  it 'records original arguments on nested methods without rebuilding them' do
    tree = parse_without_rewriting('def f(a); def self.g(b = 1); b; end; end')
    outer = tree.children.first
    inner = outer.children.last
    pass = Opal::Rewriters::DumpArgs.new
    pass.rewrite_mask = Opal::Rewriters::DumpArgs.rewrite_mask
    expect(pass.process(tree)).to equal(tree)
    expect(outer.meta[:original_args]).to equal(outer.children[1])
    expect(inner.meta[:original_args]).to equal(inner.children[2])
  end

  it 'retains original arguments of blocks inside optional argument values' do
    method = ast_of('def f(a = items.map { |x| x }); a; end')
    default = method.meta[:original_args].children.first.children.last
    expect(default.children.last.meta[:original_args].children.first.children).to eq([:x])
  end

  it 'rewrites native operations and reserved locals nested in ordinary calls' do
    call = ast_of('def f(var); wrap(obj.JS.foo(var)); end').children.last
    native = call.children.last
    expect(native.type).to eq(:jscall)
    expect(native.children.last).to eq(s(:lvar, :'var$'))
  end

  it 'visits blocks introduced by an earlier numbered block rewrite' do
    call = ast_of('items.map { _1 }')
    expect(call.children.last.type).to eq(:iter)
    expect(call.children.last.meta[:original_args].children.first.children).to eq([:_1])
  end

  it 'tracks syntax added by updating an existing subtree' do
    tree = parse_without_rewriting('1')
    updated = tree.updated(nil, [s(:op_asgn, s(:lvasgn, :x), :+, s(:int, 2))])
    expect(Opal::Rewriter.new(updated).process).to eq(parse('x = x + 2'))
  end

  describe '#prepend_to_body' do
    context 'for empty body' do
      it 'replaces body with provided node' do
        body = body_ast_of('def m(a); end')
        rewritten = rewriter.prepend_to_body(body, node)
        expect(rewritten).to eq(body_ast_of('def m; INJECTED; end'))
      end
    end

    context 'for single-line body' do
      it 'prepends a node to the body and wraps it with begin; end' do
        body = body_ast_of('def m; 1; end')
        rewritten = rewriter.prepend_to_body(body, node)
        expect(rewritten).to eq(body_ast_of('def m; INJECTED; 1; end'))
      end
    end

    context 'for multi-line body' do
      it 'prepends a node to the body' do
        body = body_ast_of('def m(a); 1; 2; end')
        rewritten = rewriter.prepend_to_body(body, node)
        expect(rewritten).to eq(body_ast_of('def m; INJECTED; 1; 2; end'))
      end
    end
  end

  describe '#append_to_body' do
    context 'for empty body' do
      it 'replaces body with provided node' do
        body = body_ast_of('def m(a); end')
        rewritten = rewriter.append_to_body(body, node)
        expect(rewritten).to eq(body_ast_of('def m; INJECTED; end'))
      end
    end

    context 'for single-line body' do
      it 'appends a node to the body and wraps it with begin; end' do
        body = body_ast_of('def m(a); 1; end')
        rewritten = rewriter.append_to_body(body, node)
        expect(rewritten).to eq(body_ast_of('def m; 1; INJECTED; end'))
      end
    end

    context 'for multi-line body' do
      it 'appends a node to the body' do
        body = body_ast_of('def m(a); 1; 2; end')
        rewritten = rewriter.append_to_body(body, node)
        expect(rewritten).to eq(body_ast_of('def m; 1; 2; INJECTED; end'))
      end
    end
  end
end
