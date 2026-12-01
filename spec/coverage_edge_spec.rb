# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Mongory edge coverage' do
  describe Mongory::QueryBuilder do
    let(:records) do
      [
        { name: 'Alice', age: 30, role: 'admin', tags: %w(ruby go) },
        { name: 'Bob', age: 25, role: 'guest', tags: %w(js) },
        { name: 'Carol', age: 35, role: 'member', tags: %w(ruby py) }
      ]
    end

    it 'supports #nor, #in, #nin, #raw_condition, #with_context, and #or after #where' do
      nor_res = described_class.new(records).nor({ role: 'guest' }, { name: 'Carol' }).pluck(:name)
      expect(nor_res).to eq(%w(Alice))

      in_res = described_class.new(records).in(role: %w(admin member)).pluck(:name)
      expect(in_res).to eq(%w(Alice Carol))

      nin_res = described_class.new(records).nin(role: %w(guest)).pluck(:name)
      expect(nin_res).to eq(%w(Alice Carol))

      or_after_where = described_class.new(records).where(name: 'Alice').or(name: 'Bob').pluck(:name)
      expect(or_after_where).to eq(%w(Alice Bob))

      qb = described_class.new(records).where(role: 'admin')
      expect(qb.raw_condition).to eq('$and' => [{ 'role' => 'admin' }])

      ctx_matcher = Class.new(Mongory::Matchers::AbstractMatcher) do
        def match(record)
          context.config[:tenant] == record
        end
      end
      Object.const_set(:SpecTenantContextMatcher, ctx_matcher)
      Mongory::Matchers.register(:spec_tenant_ctx, '$specTenantCtx', SpecTenantContextMatcher)
      begin
        ctx_qb = qb.with_context(tenant: 'acme')
        expect(ctx_qb.pluck(:name)).to eq(%w(Alice))
        expect(ctx_qb.or(name: { '$specTenantCtx' => true }).pluck(:name)).to eq(%w(Alice))
        ctx_records = described_class.new([{ name: 'acme' }]).where(name: { '$specTenantCtx' => true })
        expect(ctx_records.with_context(tenant: 'acme').pluck(:name)).to eq(%w(acme))
        expect(ctx_records.pluck(:name)).to eq([])
      ensure
        Mongory::Matchers.instance_variable_get(:@operator_mapping).delete('$specTenantCtx')
        Mongory::Matchers.instance_variable_get(:@registries).reject! { |r| r.operator == '$specTenantCtx' }
        Symbol.undef_method(:spec_tenant_ctx) if Symbol.method_defined?(:spec_tenant_ctx)
        Object.send(:remove_const, :SpecTenantContextMatcher) if Object.const_defined?(:SpecTenantContextMatcher)
      end
    end
  end

  describe Mongory::Converters::Converted::Hash do
    it 'wraps nested arrays and merges leaf collisions into $and' do
      converted = described_class.new('tags' => %w(a b))
      expect(converted['tags']).to be_a(Mongory::Converters::Converted::Array)

      base = described_class.new('a' => 1)
      base.deep_merge!('a' => 2)
      expect(base['$and']).to eq([{ 'a' => 1 }, { 'a' => 2 }])

      with_and = described_class.new('a' => 1, '$and' => [{ 'b' => 1 }])
      with_and.deep_merge!('a' => 2)
      expect(with_and['$and']).to eq([{ 'b' => 1 }, { 'a' => 1 }, { 'a' => 2 }])

      with_non_array_and = described_class.new('a' => 1, '$and' => 'raw')
      with_non_array_and.deep_merge!('a' => 2)
      expect(with_non_array_and['$and']).to eq([{ '$and' => 'raw' }, { 'a' => 1 }, { 'a' => 2 }])
    end
  end

  describe Mongory::Matchers do
    it 'lists operators and validates registration arguments' do
      expect(described_class.operators).to include('$eq', '$in', '$nor')

      expect do
        Mongory::Matchers::Validator.validate_operator('bad_op')
      end.to raise_error(Mongory::TypeError)

      expect do
        Mongory::Matchers::Validator.validate_class(String)
      end.to raise_error(Mongory::TypeError)

      expect do
        Mongory::Matchers::Validator.validate_method(:BadMethod)
      end.to raise_error(Mongory::TypeError)
    end

    it 'returns false from AbstractMatcher#match? when #match raises' do
      raising_cls = Class.new(Mongory::Matchers::AbstractMatcher) do
        def match(_record)
          raise StandardError, 'boom'
        end
      end
      expect(raising_cls.new(1).match?(1)).to be(false)
    end
  end

  describe Mongory::Matcher do
    it 'converts to a proc via #to_proc' do
      matcher = Mongory.build_matcher(age: { '$gte' => 30 })
      matched = [{ age: 20 }, { age: 30 }, { age: 40 }].select(&matcher)
      expect(matched).to eq([{ age: 30 }, { age: 40 }])
    end
  end

  describe Mongory::Utils::SingletonBuilder do
    it 'renders readable inspect and to_s labels' do
      expect(Mongory.data_converter.inspect).to include('DataConverter')
      expect(Mongory.data_converter.to_s).to include('DataConverter')
    end
  end

  describe Mongory::Converters::AbstractConverter do
    it 'raises on unsupported registration strategy' do
      converter = Class.new(described_class).instance
      expect do
        converter.register(String, 123)
      end.to raise_error(RuntimeError, 'Support Symbol and block only.')
    end
  end
end
