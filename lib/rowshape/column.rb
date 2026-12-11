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

  # A table, the columns its shapes describe, children, the associations
  # whose counts its shapes hold beside the columns, and parents, the
  # belongs_to associations whose parent its shapes hold. A count or a
  # parent is no column, so the file names the associations: nothing else
  # tells a reader that "loans count" was counted and not read.
  Table = Data.define(
    :name, #: String
    :columns, #: Array[Column]
    :children, #: Array[String]
    :parents #: Array[Parent]
  )

  class Table
    # Rails sets both on create and only updated_at after, so their order
    # says only whether a row was saved again, which a copy and a test
    # database each show at random.
    UNORDERED = %w[created_at updated_at].freeze #: Array[String]

    # A table built by hand in a test most often counts no children and
    # reads no parent.
    # @rbs name: String
    # @rbs columns: Array[Column]
    # @rbs children: Array[String]
    # @rbs parents: Array[Parent]
    # @rbs return: void
    def initialize(name:, columns:, children: [], parents: []) = super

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

    # The columns each feature reads that are not its own name: an order
    # reads its two times, and each feature of a parent the keys that find
    # it. Two features that read a common column hold together or apart
    # by construction, as a parent present and its key nil never do.
    # @rbs return: Hash[String, Array[String]]
    def reads = parents.each_with_object(orders) { |parent, reads| parent.names.each { reads[_1] = parent.reads } }
  end
end
