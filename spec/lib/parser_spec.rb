# frozen_string_literal: true

require 'lib/spec_helper'

RSpec.describe Opal::Parser do
  it 'maps keyword expressions in single-statement methods after ASCII and multibyte text' do
    %w[a λ].each do |name|
      buffer = described_class::SourceBuffer.new('test.rb')
      buffer.source = "def #{name}; [self, true, false, nil]; end"
      body = described_class.default_parser.parse(buffer).children.first.children.last
      expect(body.type).to eq(:array)
      expect(body.children.map(&:type)).to eq(%i[self true false nil])
      expect(body.children.map { |child| child.loc.expression.source }).to eq(%w[self true false nil])
      expect(body.children.map(&:column)).to eq([8, 14, 20, 27])
    end
  end

  it 'maps escaped strings and distinguishes sequences from parentheses in interpolations' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = %(["λ\\n", "a\#{1; 2}\#{(x)}\#{}z"])
    literal, string = Opal::Rewriter.disable do
      described_class.default_parser.parse(buffer).children.first.children
    end
    expect(literal.children).to eq(["λ\n"])
    expect(literal.loc.expression.source).to eq('"λ\n"')
    prefix, sequence, grouped, empty, suffix = string.children
    expect(prefix.loc.begin).to be_nil
    expect(suffix.loc.expression.source).to eq('z')
    expect(sequence.children.map(&:type)).to eq(%i[int int])
    expect(sequence.loc.begin.source).to eq('#{')
    expect(sequence.loc.end.source).to eq('}')
    expect(grouped.children.first.loc.expression.source).to eq('(x)')
    expect(empty.children).to be_empty
  end

  it 'retains method and argument ranges with and without parentheses' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = 'def self.λ(x, y = 2); x; end; def plain a, b; a; end; def empty; end'
    singleton, plain, empty = Opal::Rewriter.disable do
      described_class.default_parser.parse(buffer).children.first.children
    end
    expect(singleton.type).to eq(:defs)
    expect(singleton.loc.name.source).to eq('λ')
    expect(singleton.loc.operator.source).to eq('.')
    expect(singleton.loc.expression.source).to eq('def self.λ(x, y = 2); x; end')
    args = singleton.children[-2]
    expect(args.loc.expression.source).to eq('(x, y = 2)')
    expect(args.children.first.loc.name.source).to eq('x')
    expect(plain.children[-2].loc.expression.source).to eq('a, b')
    expect(empty.children[-2].loc.expression).to be_nil
  end

  it 'maps named parameters including their defaults and prefixes' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = 'def f(λ = g(1), *rest, &blk); end'
    args = Opal::Rewriter.disable { described_class.default_parser.parse(buffer).children.first.children[1] }
    expect(args.children.map(&:type)).to eq(%i[optarg restarg blockarg])
    expect(args.children.map { |arg| arg.loc.name.source }).to eq(%w[λ rest blk])
    expect(args.children.map { |arg| arg.loc.expression.source }).to eq(['λ = g(1)', '*rest', '&blk'])
    expect(args.children.first.loc.operator.source).to eq('=')
  end

  it 'distinguishes a passed block from a literal block in call ranges' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = 'xs&.map(&:λ); xs.map { |x| x }; run 1, &blk'
    passed, literal, bare = Opal::Rewriter.disable { described_class.default_parser.parse(buffer).children.first.children }
    expect(passed.type).to eq(:csend)
    expect(passed.children.last.type).to eq(:block_pass)
    expect(passed.loc.expression.source).to eq('xs&.map(&:λ)')
    expect(literal.type).to eq(:block)
    expect(literal.children.first.loc.expression.source).to eq('xs.map')
    expect(literal.loc.expression.source).to eq('xs.map { |x| x }')
    expect(bare.loc.expression.source).to eq('run 1, &blk')
  end

  it 'retains delimiters and raw ranges of plain and interpolated x-strings' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = "`λ`; %x{call(\#{x})}"
    plain, interpolated = described_class.default_parser.parse(buffer).children.first.children
    expect(plain.loc.expression.source).to eq('`λ`')
    expect(plain.children.first.loc.expression.source).to eq('λ')
    expect(interpolated.loc.begin.source).to eq('%x{')
    expect(interpolated.loc.end.source).to eq('}')
    expect(interpolated.loc.expression.source).to eq("%x{call(\#{x})}")
  end

  it 'maps bare calls, member reads and safe navigation to their selectors' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = 'fetch.item&.size'
    call = described_class.default_parser.parse(buffer).children.first
    member = call.children.first
    bare = member.children.first
    expect([bare.type, member.type, call.type]).to eq(%i[send send csend])
    expect([bare, member, call].map { |node| node.loc.selector.source }).to eq(%w[fetch item size])
    expect(member.loc.dot.source).to eq('.')
    expect(call.loc.dot.source).to eq('&.')
    expect(call.loc.expression.source).to eq(buffer.source)
  end

  it 'maps argument lists, unparenthesized calls and binary operators' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = 'log fetch()&.store("λ", 1 + 2), key: 3'
    call = described_class.default_parser.parse(buffer).children.first
    _, name, member, keywords = call.children
    expect(name).to eq(:log)
    expect(call.loc.begin).to be_nil
    expect(call.loc.expression.source).to eq(buffer.source)
    expect(keywords.type).to eq(:hash)
    expect(member.type).to eq(:csend)
    expect(member.loc.expression.source).to eq('fetch()&.store("λ", 1 + 2)')
    expect(member.loc.dot.source).to eq('&.')
    expect(member.loc.begin.source).to eq('(')
    expect(member.loc.end.source).to eq(')')
    expect(member.children.first.loc.expression.source).to eq('fetch()')
    expect(member.children.last.loc.selector.source).to eq('+')
    expect(member.children.last.loc.expression.source).to eq('1 + 2')
  end

  it 'preserves root and nested constant ranges in reads and assignments' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = '"λ"; ::A::B = ::C::D'
    assignment = described_class.default_parser.parse(buffer).children.first.children.last
    expect(assignment.type).to eq(:casgn)
    expect(assignment.loc.name.source).to eq('B')
    expect(assignment.children.first.loc.expression.source).to eq('::A')
    value = assignment.children.last
    expect(value.loc.expression.source).to eq('::C::D')
    expect(value.loc.name.column).to eq(19)
    expect(value.loc.double_colon.source).to eq('::')
    root = value.children.first.children.first
    expect(root.type).to eq(:cbase)
    expect(root.loc.expression.column).to eq(14)
  end

  it 'maps chained variable writes and preserves local reads on the right' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = 'λ = @one = @@two = λ'
    local = Opal::Rewriter.disable { described_class.default_parser.parse(buffer).children.first }
    instance = local.children.last
    klass = instance.children.last
    writes = [local, instance, klass]
    expect(writes.map(&:type)).to eq(%i[lvasgn ivasgn cvasgn])
    expect(writes.map { |write| write.loc.name.source }).to eq(%w[λ @one @@two])
    expect(writes.map { |write| write.loc.operator.column }).to eq([2, 9, 17])
    expect(instance.loc.expression.source).to eq('@one = @@two = λ')
    expect(klass.children.last.type).to eq(:lvar)
    expect(klass.children.last.children).to eq([:λ])
  end

  it 'retains variable names and their ranges inside a nested scope' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = 'def f(x); [x, @字, @@items]; end'
    reads = described_class.default_parser.parse(buffer).children.first.children.last.children
    expect(reads.map(&:type)).to eq(%i[lvar ivar cvar])
    expect(reads.map { |read| read.children.first }).to eq(%i[x @字 @@items])
    expect(reads.map { |read| read.loc.name.source }).to eq(%w[x @字 @@items])
    expect(reads.map(&:column)).to eq([11, 14, 18])
  end

  it 'preserves physical line ranges and escaped continuations inside methods' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = "def f; `λ\n\n字`; end"
    body = described_class.default_parser.parse(buffer).children.first.children.last
    expect(body.children.map { |part| part.loc.expression.source }).to eq(%W[λ\n \n 字])
    expect(body.children.map(&:line)).to eq([1, 2, 3])

    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = "def f; \"a\\\nb\"; end"
    body = described_class.default_parser.parse(buffer).children.first.children.last
    expect(body.children).to eq(['ab'])
  end

  it 'distinguishes Unicode and byte escapes in binary source on every parse path' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = "# encoding: binary\n" + '["\u{ab}", "\xC2\xAB"]'
    parser = described_class
    trees = [parser.default_parser.parse(buffer),
             parser.default_parser.parse_with_comments(buffer).first,
             parser.default_parser.tokenize(buffer).first]
    trees.each do |tree|
      strings = tree.children.first.children.map { |node| node.children.first }
      expect(strings.map(&:encoding)).to eq([Encoding::UTF_8, Encoding::BINARY])
      expect(strings.map(&:bytes)).to eq([[194, 171], [194, 171]])
    end
  end

  it 'maps byte offsets after two-, three- and four-byte characters to source columns' do
    buffer = described_class::SourceBuffer.new('test.rb')
    buffer.source = '"λ字🍎" # ' + ('x' * 256)
    tree, comments = described_class.default_parser.parse_with_comments(buffer)
    expect(tree.children.first.loc.expression.source).to eq('"λ字🍎"')
    expect(comments.first.location.expression.column).to eq(6)
    expect(comments.first.location.expression.end_pos).to eq(buffer.source.length)
  end

  it 'preserves character positions through EOF with multibyte lines' do
    ["λ\n\n🍎x", "λ\n\n🍎x\n"].each do |source|
      buffer = described_class::SourceBuffer.new('test.rb', 7)
      buffer.source = source
      reference = ::Parser::Source::Buffer.new('test.rb', 7)
      reference.source = source
      (0..source.length).each do |position|
        expect(buffer.decompose_position(position)).to eq(reference.decompose_position(position))
      end
    end
  end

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
