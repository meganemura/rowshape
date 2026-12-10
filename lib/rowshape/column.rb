# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # One column of a table as the code declares it. The bounds, the length
  # limit, and the list of values come from the model's validators, so they
  # are facts of the code, never of the data.
  Column = Data.define(
    :name, #: String
    :kind, #: Symbol
    :min, #: Integer?
    :max, #: Integer?
    :max_length, #: Integer?
    :listed #: Array[String]?
  )

  # A table and the columns its shapes describe.
  Table = Data.define(
    :name, #: String
    :columns #: Array[Column]
  )

  class Table
    # @rbs name: String
    # @rbs return: Column?
    def column(name) = columns.find { _1.name == name }
  end
end
