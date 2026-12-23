# frozen_string_literal: true

require 'lib/spec_helper'

RSpec.describe Opal::Parser do
  it 'rewrites the same tree with and without tokens and keeps comment positions' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = "items.map { _1 } # comment\n"
    tree, comments = described_class.default_parser.parse_with_comments(buffer)
    token_tree, token_comments, tokens = described_class.default_parser.tokenize(buffer)

    expect(tree.type).to eq(:top)
    expect(tree.children.first.children.last.type).to eq(:iter)
    expect(token_tree).to eq(tree)
    expect(tokens).not_to be_empty
    [comments, token_comments].each do |list|
      expect(list.first.text).to eq('# comment')
      expect(list.first.location.expression.column).to eq(17)
    end
  end
end
