# frozen_string_literal: true

require 'lib/spec_helper'

RSpec.describe Opal::AST::Node do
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
