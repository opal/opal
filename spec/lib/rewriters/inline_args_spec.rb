# frozen_string_literal: true

require 'lib/spec_helper'
require 'support/rewriters_helper'

RSpec.describe Opal::Rewriters::InlineArgs do
  include RewritersHelper

  it 'keeps an empty method from returning its last initializer' do
    body = ast_of('def f(a = 1); end').children.last
    expect(body).to eq(s(:begin, s(:extract_optarg, :a, s(:int, 1)), s(:nil)))
  end

  it 'extracts block and post arguments before a singleton method body' do
    method = ast_of('def self.f(a = 3, *items, b, &blk); first; last; end')
    expect(method.children.last).to eq(
      s(:begin,
        s(:extract_blockarg, :blk),
        s(:prepare_post_args, 0),
        s(:extract_post_optarg, :a, s(:int, 3), 1),
        s(:extract_restarg, :items, 1),
        s(:extract_post_arg, :b),
        s(:send, nil, :first),
        s(:send, nil, :last)
      )
    )
  end

  it 'initializes block locals before positional arguments and unwraps begin' do
    block = ast_of('foo { |x; y| begin; bar; baz; end }').children.last
    expect(block.children.last).to eq(
      s(:begin,
        s(:initialize_shadowarg, :y),
        s(:initialize_iter_arg, :x),
        s(:send, nil, :bar),
        s(:send, nil, :baz)
      )
    )
  end

  it 'initializes every positional block argument in order' do
    block = ast_of('foo { |x, y| x }').children.last
    args, body = block.children
    expect(args).to eq(s(:args, s(:arg, :x), s(:arg, :y)))
    expect(body).to eq(s(:begin, s(:initialize_iter_arg, :x), s(:initialize_iter_arg, :y), s(:lvar, :x)))
  end

  it 'lowers nested blocks in defaults before extracting the argument' do
    body = ast_of('def f(a = foo { |x| x }); a; end').children.last
    block = body.children.first.children.last.children.last
    expect(block.children.last).to eq(s(:begin, s(:initialize_iter_arg, :x), s(:lvar, :x)))
  end
end
