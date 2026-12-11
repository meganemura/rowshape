# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # One fact about a row: the class of one column's value, or, under the
  # column "rule", what today's validations say about the row.
  Feature = Data.define(
    :column, #: String
    :klass #: String
  )

  class Feature
    RULE = "rule" #: String

    # @rbs return: [String, String]
    def to_a = [column, klass]

    # @rbs return: String
    def to_s = "#{column} #{klass}"
  end

  # A row as features, never values. Rows with the same features are one
  # shape.
  Shape = Data.define(
    :features #: Array[Feature]
  )

  class Shape
    # Each pair in one order, whatever order the features came in, so two
    # files can be compared pair by pair. The features are sorted once,
    # so each pair comes out in order without a sort of its own.
    # @rbs return: Array[Array[Feature]]
    def pairs = features.sort_by(&:to_a).combination(2).to_a

    # @rbs return: Hash[String, String]
    def to_h = features.to_h(&:to_a)

    # @rbs return: String?
    def rule = to_h[Feature::RULE]

    # Today's rules let the row in, or the shape carries no rule.
    # @rbs return: bool
    def ok? = [nil, "ok"].include?(rule)

    # @rbs return: Array[[String, String]]
    def key = features.map(&:to_a)
  end
end
