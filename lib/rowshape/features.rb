# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # A feature function turns a batch of records into the features of each,
  # in the batch's order, and a row's shape is the features of every
  # function in order. A function takes the batch, not one record, so one
  # that reads other tables says so in its signature and asks once per
  # batch, never once per row. Columns and Rule read each record alone, and
  # Children reads other tables; a further function (the branches a method
  # takes on the row) is one more object with the same call.
  module Features
    # @rbs!
    #   interface _Record
    #     def attributes_before_type_cast: () -> Hash[String, untyped]
    #     def valid?: () -> bool
    #     def errors: () -> untyped
    #   end
    #
    #   interface _Function
    #     def call: (Array[_Record] batch) -> Array[Array[Feature]]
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

      # @rbs batch: Array[_Record]
      # @rbs return: Array[Array[Feature]]
      def call(batch) = batch.map { of(_1.attributes_before_type_cast) }

      # @rbs raw: Hash[String, untyped]
      # @rbs return: Array[Feature]
      def of(raw)
        @table.columns.map { |column| Feature.new(column: column.name, klass: Kinds.classify(column, raw[column.name])) } + Order.features(@table, raw)
      end
    end

    # How many children each record has through each association its table
    # counts. +count+ is the one part that queries: it counts the children
    # of the whole batch, one grouped query per association, and gives the
    # counts in the batch's order. It comes from the source, so this class
    # reads no database itself.
    class Children
      # @rbs @children: Array[String]
      # @rbs @count: ^(Array[_Record]) -> Hash[String, Array[Integer]]

      # @rbs table: Table
      # @rbs count: ^(Array[_Record]) -> Hash[String, Array[Integer]]
      # @rbs return: void
      def initialize(table, count)
        @children = table.children
        @count = count
      end

      # @rbs batch: Array[_Record]
      # @rbs return: Array[Array[Feature]]
      def call(batch)
        counts = @count.call(batch)
        batch.each_index.map do |at|
          @children.map { |name| Feature.new(column: Count.name(name), klass: Count.classify(counts.fetch(name).fetch(at))) }
        end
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

      # @rbs batch: Array[_Record]
      # @rbs return: Array[Array[Feature]]
      def call(batch) = batch.map { [Feature.new(column: Feature::RULE, klass: verdict(_1))] }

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
