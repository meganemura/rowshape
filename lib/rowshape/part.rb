# rbs_inline: enabled
# frozen_string_literal: true

require "digest"

module Rowshape
  # The rows of a table that one scan reads: those whose key is at least
  # +from+ and below +to+, either end open when nil, and of those, with
  # +sample+, one row in that many, chosen by key. The end is left out, so
  # ranges laid end to end, [a, b) then [b, c), read every row of [a, c)
  # once, and their files merge into the file of one scan. A key of
  # several columns is bounded by its first.
  Part = Data.define(
    :from, #: untyped
    :to, #: untyped
    :sample #: Integer?
  )

  class Part
    # A sample of 1 in 1 is every row, which a file says by naming no
    # sample, so it is refused rather than written as one.
    # @rbs from: untyped
    # @rbs to: untyped
    # @rbs sample: Integer?
    # @rbs return: void
    def initialize(from: nil, to: nil, sample: nil)
      raise Error, "a sample is 1 row in 2 or more, not in #{sample}" if sample && sample < 2

      super
    end

    WHOLE = new(from: nil, to: nil, sample: nil) #: Part

    # @rbs return: bool
    def ranged? = !(from.nil? && to.nil?)

    # Whether the row whose key holds +values+ is in the sample. The choice
    # reads the key alone, not the place of the row in a page, so a range,
    # a resumed scan, and every database choose the same rows, and the
    # sampled parts of a table merge into the sample of the whole. It is a
    # digest of the key, not the key modulo N, which takes the same place
    # in every run of N rows that a job wrote together.
    # @rbs values: Array[untyped]
    # @rbs return: bool
    def sampled?(values)
      every = sample or return true
      text = values.map { _1.is_a?(String) ? _1.b : _1.to_s.b }.join("\0")
      Integer(Digest::SHA256.digest(text).unpack1("Q>")) % every == 0
    end
  end
end
