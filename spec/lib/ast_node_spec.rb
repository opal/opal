# frozen_string_literal: true

require 'lib/spec_helper'

RSpec.describe Opal::AST::Node do
  it 'retains source and metadata while recomputing rewrite targets for changed children' do
    map = ::Parser::Source::Map.new(nil)
    node = described_class.new(:begin, [described_class.new(:nil)], map)
    node.meta[:kind] = :eval
    changed = node.updated(nil, [described_class.new(:for)])
    expect(changed.loc).to equal(map)
    expect(changed.meta[:kind]).to eq(:eval)
    expect(changed.rewrite_mask).not_to eq(node.rewrite_mask)
    expect(changed).to be_frozen
  end

  it 'links parser maps to their owners even when a frozen map is reused' do
    map = ::Parser::Source::Map.new(nil)
    first = described_class.new(:nil, [], map)
    second = described_class.new(:self, [], map)
    expect(first.loc).to equal(map)
    expect(first.loc.node).to equal(first)
    expect(second.loc.node).to equal(second)
    expect(second.loc).to be_frozen
  end

  it 'reuses equivalent nodes but still applies metadata-only updates' do
    node = described_class.new(:int, [1])
    expect(node.updated(:int, [1])).to equal(node)
    updated = node.updated(nil, nil, meta: { kind: :eval }.freeze)
    expect(updated).not_to equal(node)
    expect(updated.meta[:kind]).to eq(:eval)
  end

  it 'does not hash children when constructing or updating a tree' do
    value = Object.new
    expect(value).not_to receive(:hash)
    node = described_class.new(:str, [value])
    expect(node).to be_frozen
    expect(node.children).to be_frozen
    expect(node.updated(:sym).type).to eq(:sym)
  end

  it 'keeps equivalent trees interchangeable as keys across updates' do
    child = described_class.new(:int, [1])
    tree = described_class.new(:array, [child])
    keys = { tree => :original }
    tree.meta[:line] = 2
    expect(keys[described_class.new(:array, [described_class.new(:int, [1])])]).to eq(:original)
    expect(keys[tree.updated(nil, [child.updated(nil, [2])])]).to be_nil
  end
end
