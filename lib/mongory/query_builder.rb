# frozen_string_literal: true

require_relative 'utils'

module Mongory
  # QueryBuilder provides a Mongo-like in-memory query interface.
  #
  # It supports condition chaining (`where`, `or`, `not`),
  # limiting, and plucking fields.
  #
  # Internally it compiles all conditions and invokes `Matcher` (backed by `mongory-core`).
  #
  # @example Basic query
  #   records.mongory
  #     .where(:age.gte => 18)
  #     .or({ :name => /J/ }, { :name.eq => 'Bob' })
  #     .limit(2)
  #     .to_a
  #
  # @example Complex query
  #   records.mongory
  #     .where(:status => 'active')
  #     .not(:age.lt => 18)
  #     .any_of({ :role => 'admin' }, { :role => 'moderator' })
  #     .pluck(:name, :email)
  class QueryBuilder
    include ::Enumerable

    # Initializes a new query builder with the given record set.
    #
    # @param records [Enumerable] the collection to query against
    def initialize(records, context: Utils::Context.new, max_depth: nil, max_nodes: nil)
      @records = records
      @context = context
      @max_depth = max_depth
      @max_nodes = max_nodes
      @limit = nil
      set_matcher
    end

    # Iterates through all records that match the current matcher.
    #
    # @yieldparam record [Object] each matching record
    # @return [Enumerator] if no block given
    # @return [void] if block given
    def each
      return to_enum(:each) unless block_given?
      return if @limit && @limit <= 0

      yielded = 0
      @records.each do |record|
        @context.current_record = record
        next unless @matcher.match?(record)

        yield record
        yielded += 1
        break if @limit && yielded >= @limit
      end
    end

    # Traces matcher evaluation for all records and returns an Array of structured trace tree Hashes.
    # If a block is given, matched records are also yielded.
    #
    # @yieldparam record [Object] each matching record
    # @return [Array<Hash>] structured trace tree per evaluated record
    def trace_tree
      trees = []
      yielded = 0
      @records.each do |record|
        break if @limit && yielded >= @limit

        @context.current_record = record
        tree = @matcher.trace_tree(record)
        trees << tree if tree
        next unless tree && tree[:status] == 'pass'

        yield record if block_given?
        yielded += 1
      end
      trees
    end

    # Returns formatted trace strings for evaluated records without writing to STDOUT.
    #
    # @param colorful [Boolean] whether to colorize status labels
    # @return [String]
    def trace_str(colorful: true)
      trace_tree.map { |tree| Utils::TreeRenderer.format_trace(tree, colorful: colorful) }.join("\n")
    end

    # Prints each record's trace tree to STDOUT and yields matching records.
    #
    # @yieldparam record [Object] each matching record
    # @return [Enumerator] if no block given
    # @return [void] if block given
    def trace
      return to_enum(:trace) unless block_given?

      yielded = 0
      @records.each do |record|
        break if @limit && yielded >= @limit

        @context.current_record = record
        tree = @matcher.trace_tree(record)
        puts Utils::TreeRenderer.format_trace(tree) if tree
        next unless tree && tree[:status] == 'pass'

        yield record
        yielded += 1
      end
    end

    # Adds a condition to filter records using the given condition.
    # This is an alias for `and`.
    #
    # @param condition [Hash] the condition to add
    # @return [QueryBuilder] a new builder instance
    def where(condition)
      self.and(condition)
    end

    # Adds a negated condition to the current query.
    # Wraps the condition in a `$not` operator.
    #
    # @param condition [Hash] the condition to negate
    # @return [QueryBuilder] a new builder instance
    def not(condition)
      self.and('$not' => condition)
    end

    # Adds one or more conditions combined with `$and`.
    # All conditions must match for a record to be included.
    #
    # @param conditions [Array<Hash>] the conditions to add
    # @return [QueryBuilder] a new builder instance
    def and(*conditions)
      dup_instance_exec do
        add_conditions('$and', conditions)
      end
    end

    # Adds one or more conditions combined with `$or`.
    # Any condition can match for a record to be included.
    #
    # @param conditions [Array<Hash>] the conditions to add
    # @return [QueryBuilder] a new builder instance
    def or(*conditions)
      operator = '$or'
      dup_instance_exec do
        if @matcher.condition.each_key.all? { |k| k == operator }
          add_conditions(operator, conditions)
        else
          set_matcher(operator => [@matcher.condition.dup, *conditions])
        end
      end
    end

    # Adds a `$or` query combined inside an `$and` block.
    # This is a semantic alias for `.and('$or' => [...])`
    #
    # @param conditions [Array<Hash>] the conditions to add
    # @return [QueryBuilder] a new builder instance
    def any_of(*conditions)
      self.and('$or' => conditions)
    end

    # Adds a `$nor` query combined inside an `$and` block.
    # None of the given conditions may match for a record to be included.
    #
    # @param conditions [Array<Hash>] the conditions to add
    # @return [QueryBuilder] a new builder instance
    def nor(*conditions)
      self.and('$nor' => conditions)
    end

    # Adds an `$in` condition to the query.
    # Matches records where the field value is in the given array.
    #
    # @param condition [Hash] the field and values to match
    # @return [QueryBuilder] a new builder instance
    def in(condition)
      self.and(wrap_values_with_key(condition, '$in'))
    end

    # Adds a `$nin` condition to the query.
    # Matches records where the field value is not in the given array.
    #
    # @param condition [Hash] the field and values to exclude
    # @return [QueryBuilder] a new builder instance
    def nin(condition)
      self.and(wrap_values_with_key(condition, '$nin'))
    end

    # Limits the number of matching records yielded by the query lazily.
    #
    # @param count [Integer] the maximum number of records to return
    # @return [QueryBuilder] a new builder instance
    def limit(count)
      dup_instance_exec do
        @limit = count
      end
    end

    # Extracts selected fields from matching records.
    #
    # @param field [Symbol, String] the first field to extract
    # @param fields [Array<Symbol, String>] additional fields to extract
    # @return [Array<Object>] array of single field values if one field given
    # @return [Array<Array<Object>>] array of field value arrays if multiple fields given
    def pluck(field, *fields)
      if fields.empty?
        map { |record| extract_field(record, field) }
      else
        fields.unshift(field)
        map { |record| fields.map { |key| extract_field(record, key) } }
      end
    end

    # Returns the raw parsed condition for this query.
    #
    # @return [Hash] the raw compiled condition
    def raw_condition
      @matcher.condition
    end

    # Creates a new query builder with additional context configuration.
    #
    # @param addon_context [Hash] Additional context configuration to merge
    # @return [QueryBuilder] A new query builder instance with merged context
    # @note Creates a new query builder with the current matcher's condition and merged context
    # @example
    #   query.with_context(tenant: current_tenant) #=> Returns a new query builder with merged context
    def with_context(addon_context = {})
      dup_instance_exec do
        @context = @context.dup
        @context.config.merge!(addon_context)
        set_matcher(@matcher.condition)
      end
    end

    # Returns the internal matcher tree structure as a structured Hash without touching records.
    #
    # @return [Hash] structured matcher tree
    def explain_tree
      @matcher.explain_tree
    end

    # Returns the formatted execution plan string without writing to STDOUT.
    #
    # @return [String]
    def explain_str
      @matcher.explain_str
    end

    # Prints the internal matcher tree structure for the current query.
    # Will output a human-readable visual tree of matchers.
    # This is useful for debugging and visualizing complex conditions.
    #
    # @return [void]
    def explain
      puts explain_str
    end

    private

    # @private
    # Duplicates the query and executes the block in context.
    #
    # @return [QueryBuilder] the modified duplicate
    def dup_instance_exec(&block)
      dup.tap do |obj|
        obj.instance_exec(&block)
      end
    end

    # @private
    # Builds the internal matcher tree from a condition hash.
    # Used to eagerly parse conditions to improve inspect/debug visibility.
    #
    # @param condition [Hash] the condition to build the matcher from
    # @return [void]
    def set_matcher(condition = {})
      @matcher = Matcher.new(condition, context: @context, max_depth: @max_depth, max_nodes: @max_nodes)
    end

    # @private
    # Merges additional conditions into the matcher.
    #
    # @param key [String, Symbol] the operator key (e.g. '$and', '$or')
    # @param conditions [Array<Hash>] the conditions to add
    # @return [void]
    def add_conditions(key, conditions)
      condition_dup = {}.merge!(@matcher.condition)
      condition_dup[key] ||= []
      condition_dup[key] += conditions
      set_matcher(condition_dup)
    end

    # @private
    # Wraps values in a condition hash with a given operator key.
    #
    # @param condition [Hash] the condition to transform
    # @param key [String] the operator key to wrap with
    # @return [Hash] the transformed condition
    def wrap_values_with_key(condition, key)
      condition.transform_values do |sub_condition|
        { key => sub_condition }
      end
    end

    def extract_field(record, field)
      if record.is_a?(Hash)
        return record[field] if record.key?(field)

        alt_key = field.is_a?(Symbol) ? field.to_s : field.to_sym
        return record[alt_key] if record.key?(alt_key)

        path = field.to_s
        return extract_nested_field(record, path.split('.')) if path.include?('.')

        return nil
      end

      record[field]
    end

    def extract_nested_field(current, segments)
      segments.each do |segment|
        current = step_nested_field(current, segment)
        return nil if current.nil?
      end
      current
    end

    def step_nested_field(current, segment)
      if current.is_a?(Hash)
        return current[segment] if current.key?(segment)
        return current[segment.to_sym] if current.key?(segment.to_sym)
      elsif current.is_a?(Array) && /\A-?\d+\z/.match?(segment)
        return current[segment.to_i]
      end

      nil
    end
  end
end
