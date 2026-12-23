# frozen_string_literal: true

require 'lib/spec_helper'
require 'opal/hike'
require 'tmpdir'

RSpec.describe Opal::Hike::Trail do
  it 'ranks matching files, skips directories and keeps index snapshots separate from live lookups' do
    Dir.mktmpdir do |dir|
      trail = described_class.new
      trail.append_paths(dir)
      trail.append_extensions('.js', '.rb')
      Dir.mkdir(File.join(dir, 'foo'))
      %w[foo.rb foo.js.rb .hidden.rb foo~ #swap#].each { |name| File.write(File.join(dir, name), '') }
      index = trail.index
      expect(index.find('foo')).to eq(File.join(dir, 'foo.rb'))
      expect(index.entries(dir)).to eq(%w[foo foo.js.rb foo.rb].map { |name| Pathname.new(name) })
      expect(index.find('.hidden')).to be_nil

      File.write(File.join(dir, 'foo.js'), '')
      expect(index.find('foo')).to eq(File.join(dir, 'foo.rb'))
      expect(trail.find('foo')).to eq(File.join(dir, 'foo.js'))
    end
  end
end
