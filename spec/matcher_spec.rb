# frozen_string_literal: true

require 'spec_helper'
require_relative 'shared_matcher_spec'

RSpec.describe Mongory::Matcher, type: :model do
  describe '#match?' do
    subject { described_class.new(condition) }

    it_behaves_like 'matcher behavior'
  end

  describe 'trace lifecycle edge cases' do
    subject(:matcher) { described_class.new(condition) }

    let(:condition) { { name: 'John' } }
    let(:raw_hash) { { 0 => 'admin' } }
    let(:custom_condition) { { user: DummyModel.new(raw_hash) } }

    it 'traces matching without corrupting pool owner' do
      expect(matcher.trace(name: 'John')).to be true
      expect(matcher.trace(name: 'Mary')).to be false
    end

    it 'handles DataConverter-converted hashes with integer keys' do
      custom_matcher = described_class.new(custom_condition)
      expect(custom_matcher.match?(user: %w(admin guest))).to be true
      expect(custom_matcher.match?(user: { '0' => 'admin' })).to be true
      expect(custom_matcher.match?(user: %w(guest admin))).to be false
    end

    it 'returns structured Hashes from explain_tree and trace_tree and formats/prints them' do
      explain = matcher.explain_tree
      expect(explain).to be_a(Hash)
      expect(explain[:kind]).to eq('field')
      expect(explain[:field]).to eq('name')
      expect(explain[:label]).to eq('Field("name")')
      expect(explain[:priority]).to be_a(Numeric)
      expect(explain[:children]).to be_an(Array)
      expect(matcher.explain_str).to include('name')
      expect { matcher.explain }.to output(/name/).to_stdout

      trace = matcher.trace_tree(name: 'John')
      expect(trace).to be_a(Hash)
      expect(trace[:status]).to eq('pass')
      expect(trace[:value]).to eq(name: 'John')
      expect(matcher.trace_str({ name: 'John' }, colorful: false)).to include('Matched')
      expect(matcher.trace_str({ name: 'Mary' }, colorful: false)).to include('Mismatch')
      expect { expect(matcher.trace(name: 'John')).to be true }.to output(/Matched/).to_stdout
    end

    it 'recursively marks short-circuited branches as skip in trace_tree' do
      records = [{ 'status' => 'inactive', 'age' => 20 }, { 'status' => 'active', 'age' => 25 }]
      builder = records.mongory.where('status' => 'active', 'age' => { '$gte' => 18 })

      explain = builder.explain_tree
      expect(explain).to be_a(Hash)
      expect(explain[:children]).to be_an(Array)
      expect(builder.explain_str).to include('status')
      expect { builder.explain }.to output(/status/).to_stdout

      trees = builder.trace_tree
      expect(trees).to be_an(Array)
      expect(trees.length).to eq(2)
      expect(trees[0][:status]).to eq('fail')
      expect(trees[1][:status]).to eq('pass')

      skipped_nodes = []
      collect_skips = lambda do |node|
        skipped_nodes << node if node[:status] == 'skip'
        (node[:children] || []).each { |child| collect_skips.call(child) }
      end
      collect_skips.call(trees[0])
      expect(skipped_nodes.length).to be >= 2
      expect(skipped_nodes.all? { |n| n[:status] == 'skip' }).to be true

      expect(builder.trace_str(colorful: false)).to include('Skipped')
      expect(builder.trace_str(colorful: false)).to include('Mismatch')
      expect { builder.trace { |_r| nil } }.to output(/Skipped/).to_stdout
    end
  end

  describe 'allocation and initialization lifecycle' do
    it 'supports subclassing with custom #initialize calling super' do
      subclass = Class.new(described_class) do
        attr_reader :tag

        def initialize(cond, tag:)
          super(cond)
          @tag = tag
        end
      end

      instance = subclass.new({ name: 'John' }, tag: :custom)
      expect(instance.tag).to eq(:custom)
      expect(instance.match?(name: 'John')).to be true
      expect(instance.match?(name: 'Mary')).to be false
    end

    it 'raises Mongory::Error when using an allocated but uninitialized instance' do
      uninitialized = described_class.allocate
      expect { uninitialized.match?(name: 'John') }.to raise_error(Mongory::Error, /uninitialized/)
      expect { uninitialized.condition }.to raise_error(Mongory::Error, /uninitialized/)
      expect { uninitialized.context }.to raise_error(Mongory::Error, /uninitialized/)
      expect { uninitialized.explain_tree }.to raise_error(Mongory::Error, /uninitialized/)
      expect { uninitialized.explain }.to raise_error(Mongory::Error, /uninitialized/)
      expect { uninitialized.trace_tree(name: 'John') }.to raise_error(Mongory::Error, /uninitialized/)
      expect { uninitialized.trace(name: 'John') }.to raise_error(Mongory::Error, /uninitialized/)
      GC.start
    end

    it 'cleans up safely when #initialize raises and GC runs' do
      expect { described_class.new }.to raise_error(ArgumentError)
      expect { described_class.new(name: { '$unknown' => 1 }) }.to raise_error(Mongory::TypeError)
      GC.start
    end

    it 'forbids dup and clone to prevent sharing C memory pools' do
      matcher = described_class.new(name: 'John')
      expect { matcher.dup }.to raise_error(TypeError, /can't copy/)
      expect { matcher.clone }.to raise_error(TypeError, /can't copy/)
    end

    it 'accepts bare hash conditions, context, max_depth, and max_nodes keywords' do
      ctx = Mongory::Utils::Context.new
      with_ctx = described_class.new({ name: 'John' }, context: ctx)
      bare_ctx_field = described_class.new(context: 'admin')

      expect(with_ctx.context).to equal(ctx)
      expect(with_ctx.match?(name: 'John')).to be true
      expect(bare_ctx_field.match?(context: 'admin')).to be true
      expect { described_class.new({ name: 'John' }, unknown: 1) }.to raise_error(ArgumentError, /unknown keyword/)
      expect do
        described_class.new({ a: { '$not' => { '$not' => { '$eq' => 1 } } } }, max_depth: 1)
      end.to raise_error(Mongory::Error)
      expect do
        described_class.new({ a: 1, b: 2, c: 3 }, max_nodes: 2)
      end.to raise_error(Mongory::Error)
    end
  end

  describe 'thread safety' do
    it 'safely shares a Matcher across threads with lazy array and regex matching' do
      matcher = described_class.new(
        tags: 'ruby',
        scores: { '$gt' => 5, '$lt' => 8 },
        note: { '$regex' => '^ok', '$options' => 'i' }
      )

      results = Array.new(8) do |t|
        Thread.new do
          200.times.all? do |i|
            matcher.match?(tags: %w(go ruby), scores: [3, 6, 9], note: "OK_#{t}_#{i}") &&
              !matcher.match?(tags: %w(py), scores: [1, 9], note: 'no')
          end
        end
      end.map(&:value)

      GC.start
      expect(results).to all(be true)
      expect(matcher.match?(tags: 'ruby', scores: 6, note: 'ok')).to be true
    end

    it 'protects scratch_pool on recursive re-entry from DataConverter' do
      matcher = described_class.new(score: { '$gt' => 5 }, tag: 'ok')
      nested_results = []
      nested_record = DummyModel.new(nil)
      nested_record.define_singleton_method(:as_json) do
        nested_results << matcher.match?(score: 1, tag: 'no')
        nested_results << matcher.match?(score: 9, tag: 'ok')
        10
      end

      3.times do
        nested_results.clear
        expect(matcher.match?(score: nested_record, tag: 'ok')).to be true
        expect(nested_results).to eq([false, true])
      end
      expect(matcher.match?(score: 7, tag: 'ok')).to be true
    end

    it 'protects scratch_pool when Ruby threads interleave mid-match' do
      matcher = described_class.new(score: { '$gt' => 5 }, tag: 'ok')
      entered = Queue.new
      resume = Queue.new

      slow_record = DummyModel.new(nil)
      slow_record.define_singleton_method(:as_json) do
        entered << true
        resume.pop
        10
      end

      t1 = Thread.new { matcher.match?(score: slow_record, tag: 'ok') }
      entered.pop
      expect(matcher.match?(score: 2, tag: 'no')).to be false
      expect(matcher.match?(score: 8, tag: 'ok')).to be true
      resume << true

      expect(t1.value).to be true
      expect(matcher.match?(score: 6, tag: 'ok')).to be true
    end

    it 'resets and releases scratch_pool when a callback raises an exception' do
      matcher = described_class.new(score: { '$gt' => 5 }, tag: 'ok')
      boom_record = DummyModel.new(nil)
      boom_record.define_singleton_method(:as_json) { raise 'boom' }

      expect { matcher.match?(score: boom_record, tag: 'ok') }.to raise_error(RuntimeError, 'boom')
      expect(matcher.match?(score: 8, tag: 'ok')).to be true
      expect(matcher.match?(score: 2, tag: 'ok')).to be false
    end

    it 'cleans up trace state when a callback raises during trace_tree' do
      matcher = described_class.new(score: { '$gt' => 5 }, tag: 'ok')
      boom_record = DummyModel.new(nil)
      boom_record.define_singleton_method(:as_json) { raise 'boom trace' }

      expect { matcher.trace_tree(score: boom_record, tag: 'ok') }.to raise_error(RuntimeError, 'boom trace')
      expect(matcher.match?(score: 8, tag: 'ok')).to be true
      expect(matcher.trace_tree(score: 8, tag: 'ok')[:status]).to eq('pass')
    end

    it 'survives GC.stress during DataConverter evaluation and preserves regex explain_tree' do
      matcher = described_class.new(val: '0_conv')
      ephemeral_model = lambda do |idx|
        obj = DummyModel.new(nil)
        obj.define_singleton_method(:as_json) { "#{idx}_conv" }
        obj
      end
      GC.stress = true
      begin
        5.times { |idx| expect(matcher.match?(val: ephemeral_model.call(idx))).to be idx.zero? }
      ensure
        GC.stress = false
      end

      [
        described_class.new(name: { '$regex' => '^a' }),
        described_class.new(name: { '$regex' => '^a', '$options' => 'i' }),
        described_class.new(name: /^a/i)
      ].each do |rx_matcher|
        before = rx_matcher.explain_tree
        rx_matcher.match?(name: 'Alice')
        expect(rx_matcher.explain_tree).to eq(before)
      end
    end
  end

  describe 'custom Ruby matchers via AbstractMatcher' do
    def unregister_spec_matcher(method_sym, operator, const_name)
      Mongory::Matchers.instance_variable_get(:@operator_mapping).delete(operator)
      Mongory::Matchers.instance_variable_get(:@registries).reject! { |r| r.operator == operator }
      Symbol.undef_method(method_sym) if Symbol.method_defined?(method_sym)
      Object.send(:remove_const, const_name) if Object.const_defined?(const_name)
    end

    before(:all) do
      @divisible_matcher = Class.new(Mongory::Matchers::AbstractMatcher) do
        def match(record)
          record.is_a?(Numeric) && (record % @condition).zero?
        end

        def check_validity!
          raise Mongory::TypeError, '$divisibleBy requires a non-zero Integer' unless
            @condition.is_a?(Integer) && !@condition.zero?
        end
      end
      Object.const_set(:SpecDivisibleByMatcher, @divisible_matcher)
      Mongory::Matchers.register(:divisible_by, '$divisibleBy', SpecDivisibleByMatcher)
    end

    after(:all) do
      unregister_spec_matcher(:divisible_by, '$divisibleBy', :SpecDivisibleByMatcher)
    end

    it 'evaluates custom matchers through mongory-core and supports symbol snippets' do
      matcher = described_class.new(:count.divisible_by => 3)
      expect(matcher.match?(count: 9)).to be true
      expect(matcher.match?(count: 10)).to be false
      leaf = matcher.explain_tree[:children].first
      expect(leaf[:kind]).to eq('custom')
      expect(leaf[:operator]).to eq('$divisibleBy')
      expect { described_class.new(count: { '$divisibleBy' => 0 }) }.to raise_error(Mongory::TypeError)
    end

    it 'passes integer length from $size into nested custom matchers' do
      matcher = described_class.new(tags: { '$size' => { '$divisibleBy' => 2 } })
      expect(matcher.match?(tags: %w(a b))).to be true
      expect(matcher.match?(tags: %w(a))).to be false
    end

    it 'blocks re-entrant match? and trace_tree during trace_tree and cleans up afterwards' do
      holder = []
      reenter_cls = Class.new(Mongory::Matchers::AbstractMatcher) do
        define_method(:match?) do |rec|
          holder[0].public_send(rec, x: :match)
        end
      end
      Object.const_set(:SpecReenterTraceMatcher, reenter_cls)
      Mongory::Matchers.register(:spec_reenter, '$specReenter', SpecReenterTraceMatcher)

      matcher = described_class.new(x: { '$specReenter' => true })
      holder << matcher
      expect { matcher.trace_tree(x: :match?) }.to raise_error(Mongory::Error, /re-entrantly/)
      expect { matcher.trace_tree(x: :trace_tree) }.to raise_error(Mongory::Error, /re-entrantly/)

      holder[0] = described_class.new(x: :match)
      expect(matcher.match?(x: :match?)).to be true
    ensure
      unregister_spec_matcher(:spec_reenter, '$specReenter', :SpecReenterTraceMatcher)
    end

    it 'handles missing nested parents without crashing when passing nil' do
      seen = []
      nil_matcher = Class.new(Mongory::Matchers::AbstractMatcher) do
        define_method(:match) do |record|
          seen << record
          record.nil?
        end
      end
      Object.const_set(:SpecNilCaptureMatcher, nil_matcher)
      Mongory::Matchers.register(:nil_capture, '$nilCapture', SpecNilCaptureMatcher)

      expect(described_class.new('a.b' => { '$divisibleBy' => 3 }).match?({})).to be false
      expect(described_class.new('a.b' => { '$divisibleBy' => 3 }).match?('a' => 1)).to be false
      capture = described_class.new('a.b' => { '$nilCapture' => true })
      expect(capture.match?({})).to be true
      expect(capture.match?('a' => 1)).to be true
      expect(seen).to eq([nil, nil])
    ensure
      unregister_spec_matcher(:nil_capture, '$nilCapture', :SpecNilCaptureMatcher)
    end
  end

  describe 'native memory reporting' do
    it 'reports C arena allocations via ObjectSpace.memsize_of' do
      require 'objspace'

      simple = described_class.new('age' => { '$gte' => 18 })
      large_in = described_class.new('name' => { '$in' => Array.new(500) { |i| "item-#{i}" } })

      expect(ObjectSpace.memsize_of(simple)).to be >= 4096
      expect(ObjectSpace.memsize_of(large_in)).to be > 20_000
    end

    it 'drops oversized scratch pools after matching large outlier records' do
      require 'objspace'

      matcher = described_class.new('items' => { '$elemMatch' => { 'id' => 42 } })
      oversized = { 'items' => Array.new(8_000) { |i| { 'id' => i + 100 } } }

      expect(matcher.match?(oversized)).to be(false)
      expect(ObjectSpace.memsize_of(matcher)).to be < 100_000

      expect(matcher.match?('items' => [{ 'id' => 42 }])).to be(true)
      expect(ObjectSpace.memsize_of(matcher)).to be < 100_000
    end
  end
end
