# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # A feature function turns one record into features, and a row's shape
  # is the features of every function in order. Columns and Rule ship; a
  # third (the branches a method takes on the row) is one more object with
  # the same call.
  module Features
    # @rbs!
    #   interface _Record
    #     def attributes_before_type_cast: () -> Hash[String, untyped]
    #     def valid?: () -> bool
    #     def errors: () -> untyped
    #   end
    #
    #   interface _Function
    #     def call: (_Record record) -> Array[Feature]
    #   end

    # The class of each column's stored value, then the order of each pair
    # of times. It reads values as the driver handed them over, before
    # ActiveRecord cast them, so neither normalizes nor an enum rewrites
    # what the database holds.
    class Columns
      # @rbs @table: Table

      # @rbs table: Table
      # @rbs return: void
      def initialize(table)
        @table = table
      end

      # @rbs record: _Record
      # @rbs return: Array[Feature]
      def call(record) = of(record.attributes_before_type_cast)

      # @rbs raw: Hash[String, untyped]
      # @rbs return: Array[Feature]
      def of(raw)
        @table.columns.map { |column| Feature.new(column: column.name, klass: Kinds.classify(column, raw[column.name])) } + Order.features(@table, raw)
      end
    end

    # What today's validations say about the row itself: ok, or each
    # attribute:error on the row's own columns. An error that depends on
    # other rows (taken, a missing parent) is left out, because a shape is
    # about one row.
    class Rule
      # @rbs @columns: Array[String]

      # @rbs table: Table
      # @rbs return: void
      def initialize(table)
        @columns = table.columns.map(&:name)
      end

      # @rbs record: _Record
      # @rbs return: Array[Feature]
      def call(record) = [Feature.new(column: Feature::RULE, klass: verdict(record))]

      private

      # A validator that raises on an old row is a shape too, and one
      # such row must not stop the scan of the rest.
      # @rbs record: _Record
      # @rbs return: String
      def verdict(record)
        return "ok" if record.valid?

        own = record.errors.filter_map do |error|
          "#{error.attribute}:#{error.type}" if error.type != :taken && @columns.include?(error.attribute.to_s)
        end
        own.empty? ? "ok" : own.uniq.sort.join(",")
      rescue StandardError => e
        "raised #{e.class}"
      end
    end
  end
end
