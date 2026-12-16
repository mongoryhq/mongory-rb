# frozen_string_literal: true

require 'time'
require 'date'
require 'singleton'
require_relative 'mongory/version'
require_relative 'mongory/utils'
require_relative 'mongory/matchers'
require_relative 'mongory/query_operator'
require_relative 'mongory/converters'
require_relative 'mongory/mongoid' if defined?(Mongoid)

# Main namespace for Mongory DSL and configuration.
#
# Provides access to core converters, query construction, and optional
# integrations with frameworks like Rails or Mongoid.
#
# @example Basic usage
#   Mongory.build_query(records).where(age: { :$gt => 18 })
#
# @example Enabling DSL snippets
#   Mongory.enable_symbol_snippets!
#   Mongory.register(Array)
module Mongory
  class Error < StandardError; end
  class TypeError < Error; end

  # Yields Mongory for configuration and freezes key components.
  #
  # @example Configure converters
  #   Mongory.configure do |mc|
  #     mc.data_converter.configure do |dc|
  #       dc.register(MyType) { transform(self) }
  #     end
  #
  #     mc.condition_converter.key_converter.configure do |kc|
  #       kc.register(MyKeyType) { normalize_key(self) }
  #     end
  #
  #     mc.condition_converter.value_converter.configure do |vc|
  #       vc.register(MyValueType) { cast_value(self) }
  #     end
  #   end
  #
  # @yieldparam self [Mongory]
  # @return [self]
  def self.configure
    yield self
    freeze
  end

  # Freezes Mongory configuration, converters, and matchers.
  #
  # @return [self]
  def self.freeze
    data_converter.freeze
    condition_converter.freeze
    Matchers.freeze
    super
  end

  # Returns the data converter instance.
  #
  # @return [Converters::DataConverter]
  def self.data_converter
    @data_converter ||= Converters::DataConverter.instance
  end

  # Returns the condition converter instance.
  #
  # @return [Converters::ConditionConverter]
  def self.condition_converter
    @condition_converter ||= Converters::ConditionConverter.instance
  end

  # Builds a new query builder over the given record set.
  #
  # @example
  #   Mongory.query(records).where(:age.gte => 18).pluck(:name)
  #
  # @param records [Enumerable] any enumerable object (Array, AR::Relation, etc.)
  # @param context [Utils::Context] optional query context
  # @param max_depth [Integer, nil] optional per-compile depth limit
  # @param max_nodes [Integer, nil] optional per-compile node limit
  # @return [QueryBuilder] a new query builder
  def self.query(records, context: Utils::Context.new, max_depth: nil, max_nodes: nil)
    QueryBuilder.new(records, context: context, max_depth: max_depth, max_nodes: max_nodes)
  end

  singleton_class.alias_method :build_query, :query

  # Compiles a reusable matcher for the given condition.
  #
  # @example
  #   ADULT = Mongory.compile(:age.gte => 18)
  #   ADULT.match?(age: 20) #=> true
  #
  # @return [Matcher] a new compiled matcher
  def self.compile(*args, **kwargs)
    return Matcher.new(kwargs) if args.empty? && !kwargs.empty?
    return Matcher.new(*args) if kwargs.empty?

    Matcher.new(*args, **kwargs)
  end

  singleton_class.alias_method :build_matcher, :compile

  # One-shot convenience helper: compiles `condition` and evaluates `record`.
  #
  # @param condition [Hash] the query condition
  # @param record [Object] the record to evaluate
  # @return [Boolean]
  def self.match?(condition, record, **options)
    matcher = options.empty? ? Matcher.new(condition) : Matcher.new(condition, **options)
    matcher.match?(record)
  end

  # Registers a class to support `.mongory` query DSL.
  # This injects a `#mongory` method into the given class.
  #
  # @param klass [Class] the class to register (e.g., Array, ActiveRecord::Relation)
  # @return [void]
  def self.register(klass)
    klass.include(ClassExtension)
  end

  # Enables symbol snippets like `:age.gte` or `:name.regex`
  # by dynamically defining methods on `Symbol` for query operators.
  #
  # Skips operators that already exist to avoid patching Mongoid or other gems.
  #
  # @return [void]
  def self.enable_symbol_snippets!
    Matchers.enable_symbol_snippets!
  end

  # Adds a `#mongory` method to the target class via inclusion.
  #
  # Typically used internally by `Mongory.register(...)`.
  module ClassExtension
    # Returns a query builder scoped to `self`.
    #
    # @return [QueryBuilder]
    def mongory
      Mongory.build_query(self)
    end
  end

  # Backward-compatible alias for the original misspelled constant name.
  ClassExtention = ClassExtension
end

abi = RUBY_VERSION.split('.').first(2).join('.')
begin
  require_relative "core/#{abi}/mongory_ext"
rescue LoadError
  require 'mongory_ext'
end

unless defined?(Mongory::Matcher) && Mongory::Matcher.method_defined?(:match?)
  raise LoadError,
        "Incompatible or outdated mongory_ext loaded for Ruby #{abi} (Mongory::Matcher not defined). " \
        'Please recompile the C extension (e.g. `bundle exec rake compile`).'
end

require_relative 'mongory/matcher'
require_relative 'mongory/query_builder'
