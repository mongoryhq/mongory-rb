# frozen_string_literal: true

module Mongory
  module Converters
    # ValueConverter transforms query values into a standardized form.
    # It handles arrays, hashes, regex, and basic types, and delegates
    # fallback logic to DataConverter.
    # Used by ConditionConverter to prepare values in nested queries.
    #
    # - Arrays are recursively converted
    # - Hashes are interpreted as nested conditions
    # - Regex becomes a Mongo-style `$regex` hash
    # - Strings and Integers are passed through
    # - Everything else falls back to DataConverter
    #
    # @example Convert a regex
    #   ValueConverter.instance.convert(/foo/) #=> { "$regex" => "foo" }
    #
    class ValueConverter < AbstractConverter
      # Sets a fallback using DataConverter for unsupported types.
      #
      # @return [void]
      def initialize
        super
        data_convert = Mongory.data_converter.to_proc
        @fallback = Proc.new do
          data_convert.call(self)
        end
      end

      # Converts a value into its standardized form based on its type.
      # Handles arrays, hashes, regex, and basic types.
      #
      # @param target [Object] the value to convert
      # @return [Object] the converted value
      def to_proc
        return @to_proc if defined?(@to_proc)

        super_proc = super
        condition_convert = nil
        @to_proc = Proc.new do |target|
          case target
          when String, Integer, Regexp
            target
          when Array
            target.map { |x| @to_proc.call(x) }
          when Hash
            condition_convert ||= condition_converter.to_proc
            condition_convert.call(target)
          else
            super_proc.call(target, NOTHING)
          end
        end
      end

      # Returns the condition converter instance.
      #
      # @return [ConditionConverter] the condition converter instance
      def condition_converter
        @condition_converter ||= Mongory.condition_converter
      end
    end
  end
end
