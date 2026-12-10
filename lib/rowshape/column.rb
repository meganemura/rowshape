# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # One column of a table as the code declares it. The bounds, the length
  # limit, and the list of values come from the model's validators, so they
  # are facts of the code, never of the data. keys is true for a JSON
  # column whose object keys the scan was told to keep, so a reader of the
  # file knows why keys are there.
  Column = Data.define(
    :name, #: String
    :kind, #: Symbol
    :min, #: Integer?
    :max, #: Integer?
    :max_length, #: Integer?
    :listed, #: Array[String]?
    :keys #: bool
  )

  # A table and the columns its shapes describe.
  Table = Data.define(
    :name, #: String
    :columns #: Array[Column]
  )

  class Table
    # Rails sets both on create and only updated_at after, so their order
    # says only whether a row was saved again, which a copy and a test
    # database each show at random.
    UNORDERED = %w[created_at updated_at].freeze #: Array[String]

    # @rbs name: String
    # @rbs return: Column?
    def column(name) = columns.find { _1.name == name }

    # Every pair of time columns in column order, but created_at with
    # updated_at. Derived, not stored, so a file holds each fact once.
    # @rbs return: Array[[Column, Column]]
    def time_pairs
      columns.select { _1.kind == :time }.combination(2).filter_map do |first, second|
        [first, second] if first && second && [first.name, second.name].sort != UNORDERED
      end
    end

    # The name of each order feature, with the two columns it reads.
    # @rbs return: Hash[String, Array[String]]
    def orders = time_pairs.to_h { |first, second| [Order.name(first.name, second.name), [first.name, second.name]] }
  end
end
