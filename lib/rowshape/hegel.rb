# rbs_inline: enabled
# frozen_string_literal: true

# The hegeltest adapter, and the one file that loads hegeltest, so the scan
# and the rest of rowshape run in an app that does not bundle it.
require "hegel"
require_relative "../rowshape"

module Rowshape
  # Rows of a census's shapes as hegeltest generators. A row is drawn
  # inside its shape: every value is drawn within its class, so the test
  # sees more than the smallest row, and Hegel shrinks each value back
  # toward it.
  module Hegel
    # The choices of Kinds.build, drawn from a test case. Each draw shrinks
    # toward the choice Kinds::Least makes: an integer toward zero, a pick
    # toward the first of its list.
    class Draws
      # @rbs @source: ::Hegel::Generators::CompositeGenerator::BlockTestCase

      # @rbs source: ::Hegel::Generators::CompositeGenerator::BlockTestCase
      # @rbs return: void
      def initialize(source)
        @source = source
      end

      # @rbs low: Integer
      # @rbs high: Integer
      # @rbs return: Integer
      def integer(low, high) = @source.draw_integer(low, high)

      #: [T] (Array[T] list) -> T
      def pick(list) = list.fetch(@source.draw_integer(0, list.size - 1))
    end

    # A generator of rows of +census+'s table, each of one of +shapes+. The
    # shapes go simplest first: the ones today's rules let in, then the
    # ones more rows have. Hegel shrinks the choice of shape toward the
    # front, so a failure is reported on the simplest shape that still
    # fails.
    # @rbs census: Census
    # @rbs shapes: Array[Shape]
    # @rbs return: ::Hegel::Generator
    def self.rows(census, shapes: census.cover)
      raise Error, "#{census.table.name} has no shapes to draw from" if shapes.empty?

      ordered = shapes.sort_by { |shape| [shape.ok? ? 0 : 1, -census.counts.fetch(shape, 0), shape.key] }
      ::Hegel::Generators.composite do |source|
        census.row(ordered.fetch(source.draw_integer(0, ordered.size - 1)), Draws.new(source))
      end
    end

    # A generator of values of +column+ in class +klass+.
    # @rbs column: Column
    # @rbs klass: String
    # @rbs return: ::Hegel::Generator
    def self.value(column, klass) = ::Hegel::Generators.composite { Kinds.build(column, klass, Draws.new(_1)) }
  end
end
