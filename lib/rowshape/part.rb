# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # The rows of a table that one scan reads: those whose key is at least
  # +from+ and below +to+, either end open when nil. The end is left out,
  # so ranges laid end to end, [a, b) then [b, c), read every row of
  # [a, c) once, and their files merge into the file of one scan. A key of
  # several columns is bounded by its first.
  Part = Data.define(
    :from, #: untyped
    :to #: untyped
  )

  class Part
    WHOLE = new(from: nil, to: nil) #: Part

    # @rbs return: bool
    def whole? = from.nil? && to.nil?
  end
end
